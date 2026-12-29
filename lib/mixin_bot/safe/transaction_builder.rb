# frozen_string_literal: true

module MixinBot
  module Safe
    # Builds Safe v5 transactions, storage payments, inscriptions, and occupy payloads.
    module TransactionBuilder
      SAFE_TX_VERSION = 0x05
      OUTPUT_TYPE_SCRIPT = 0x00
      OUTPUT_TYPE_WITHDRAW_SUBMIT = 0xa1
      XIN_ASSET_ID = 'c94ac88f-4671-3976-b60a-09064f1811e8'
      EXTRA_SIZE_STORAGE_CAPACITY = MixinBot::Transaction::SAFE_MAX_EXTRA_SIZE
      EXTRA_STORAGE_PRICE_STEP = BigDecimal('0.0001')
      EXTRA_SIZE_GENERAL_LIMIT = 256

      REQUIRED_ARGUMENTS = %i[utxos receivers].freeze
      INSCRIBE_ARGUMENTS = %i[content collection_hash].freeze
      OCCUPY_ARGUMENTS = %i[amount inscription_hash sequence utxos].freeze

      module_function

      def build(api, **kwargs)
        validate_build_args!(kwargs)
        utxos = normalize_utxos!(kwargs[:utxos])
        receivers = kwargs[:receivers].map { |receiver| Support::IndifferentHash.from(receiver) }
        recipients = build_recipients(receivers, utxos, kwargs[:change_receiver])
        asset = mixin_asset_for(utxos.first)
        extra = (kwargs[:extra] || '').to_s

        validate_extra_limit!(extra, recipients, asset)
        inputs = build_inputs(utxos, asset)
        ghosts = resolve_ghosts(api, recipients, kwargs)
        outputs = build_outputs(api, recipients, ghosts)

        {
          version: SAFE_TX_VERSION,
          asset:,
          inputs:,
          outputs:,
          extra:,
          references: kwargs[:references] || []
        }
      end

      def estimate_storage_cost(extra)
        step = BigDecimal(EXTRA_STORAGE_PRICE_STEP)
        steps = (extra.to_s.bytesize / 1024) + 1
        step * steps
      end

      def storage_recipient
        MixinBot::MixAddress.from_members(members: [MixinBot.utils.burning_address], threshold: 64)
      end

      def build_object(api, extra, **)
        text = extra.to_s
        raise ArgumentError, 'Extra too large' if text.bytesize > EXTRA_SIZE_STORAGE_CAPACITY

        amount = EXTRA_STORAGE_PRICE_STEP * ((text.bytesize / 1024) + 1)
        receivers = [{ members: [MixinBot::MainAddress::STORAGE_ADDRESS], threshold: 64, amount: }]
        utxos = api.build_utxos(asset_id: XIN_ASSET_ID, amount:)
        api.build_safe_transaction(utxos:, receivers:, extra: text, **)
      end

      def build_inscribe(api, **kwargs)
        require_keys!(kwargs, INSCRIBE_ARGUMENTS, 'inscribe transaction')
        receivers = Support.presence(kwargs[:receivers]) || [api.config.app_id]
        threshold = kwargs[:receivers_threshold] || receivers.length
        data = {
          operation: 'inscribe',
          recipient: MixinBot.utils.build_mix_address(members: receivers, threshold:),
          content: kwargs[:content]
        }
        api.build_object_transaction(data.to_json, references: [kwargs[:collection_hash]])
      end

      def build_occupy(api, **kwargs)
        require_keys!(kwargs, OCCUPY_ARGUMENTS, 'occupy NFT transaction')
        members = Support.presence(kwargs[:members]) || [api.config.app_id]
        threshold = kwargs[:threshold] || members.length
        receivers = [{ members:, threshold:, amount: kwargs[:amount] }]
        extra = { operation: 'occupy', sequence: kwargs[:sequence] }.to_json
        api.build_safe_transaction(utxos: kwargs[:utxos], receivers:, extra:, references: [kwargs[:inscription_hash]])
      end

      def require_keys!(kwargs, required, label)
        return if required.all? { |param| kwargs.key?(param) }

        raise ArgumentError, "#{required.join(', ')} are needed for #{label}"
      end

      def validate_build_args!(kwargs)
        require_keys!(kwargs, REQUIRED_ARGUMENTS, 'build safe transaction')
        raise ArgumentError, 'receivers should be an array' unless kwargs[:receivers].is_a?(Array)
        raise ArgumentError, 'utxos should be an array' unless kwargs[:utxos].is_a?(Array)
      end

      def normalize_utxos!(raw_utxos)
        utxos = raw_utxos.map { |utxo| Support::IndifferentHash.from(utxo) }
        raise ArgumentError, 'utxos should have same senders' if utxos.map { |u| u['receivers'] }.uniq.size > 1
        raise ArgumentError, 'utxos should have same senders_threshold' if utxos.map { |u| u['receivers_threshold'] }.uniq.size > 1
        raise ArgumentError, 'utxos should not be empty' if utxos.empty?
        raise ArgumentError, 'utxos too many' if utxos.size > 256

        utxos
      end

      def build_recipients(receivers, utxos, change_receiver_arg)
        recipients = receivers.map { |receiver| normalize_recipient(receiver) }
        change = compute_change!(utxos, recipients)
        if change.positive?
          change_receiver = Support.indifferent_hash(change_receiver_arg)
          recipients << Support::IndifferentHash.from(
            MixinBot.utils.build_safe_recipient(
              members: change_receiver ? change_receiver[:members] : utxos.first['receivers'],
              threshold: change_receiver ? change_receiver[:threshold] : utxos.first['receivers_threshold'],
              amount: MixinBot.utils.format_safe_amount(change)
            )
          )
        end
        raise ArgumentError, 'recipients too many' if recipients.size > 256

        recipients
      end

      def normalize_recipient(receiver)
        if Support.present?(receiver[:destination])
          return Support::IndifferentHash.from(
            destination: receiver[:destination],
            tag: receiver[:tag].to_s,
            amount: MixinBot.utils.safe_amount(receiver[:amount])
          )
        end

        Support::IndifferentHash.from(
          MixinBot.utils.build_safe_recipient(
            members: receiver[:members],
            threshold: receiver[:threshold],
            amount: receiver[:amount]
          )
        )
      end

      def compute_change!(utxos, recipients)
        inputs_sum = utxos.sum { |utxo| MixinBot.utils.safe_amount_units(utxo['amount']) }
        outputs_sum = recipients.sum { |recipient| MixinBot.utils.safe_amount_units(recipient['amount']) }
        change = inputs_sum - outputs_sum
        return change unless change.negative?

        raise InsufficientBalanceError,
              "inputs sum #{MixinBot.utils.format_safe_amount(inputs_sum)} < " \
              "outputs sum #{MixinBot.utils.format_safe_amount(outputs_sum)}"
      end

      def mixin_asset_for(utxo)
        hash = Support::IndifferentHash.from(utxo)
        return hash[:asset] if Support.present?(hash[:asset])

        asset_id = hash[:asset_id]
        raise ArgumentError, 'utxo asset_id or asset is required' if Support.blank?(asset_id)

        MixinBot.utils.sha3_256_hex(asset_id)
      end

      def validate_extra_limit!(extra, recipients, asset)
        return unless extra.bytesize > EXTRA_SIZE_GENERAL_LIMIT

        storage = recipients.select do |recipient|
          recipient[:threshold] == 64 && recipient[:members]&.one? &&
            recipient[:members].first.start_with?(MixinBot::MAIN_ADDRESS_PREFIX)
        end
        storage_amount = storage.map { |recipient| recipient[:amount].to_d }.max
        unless storage_amount && asset == MixinBot.utils.sha3_256_hex(XIN_ASSET_ID)
          raise ArgumentError, "extra exceeds general transaction limit (#{EXTRA_SIZE_GENERAL_LIMIT} bytes)"
        end

        paid_limit = (storage_amount / EXTRA_STORAGE_PRICE_STEP).floor * 1024
        return unless extra.bytesize > [paid_limit, EXTRA_SIZE_STORAGE_CAPACITY].min

        raise ArgumentError, 'extra exceeds paid storage capacity'
      end

      def build_inputs(utxos, asset)
        utxos.map do |utxo|
          raise ArgumentError, 'utxo asset not match' unless mixin_asset_for(utxo) == asset

          { hash: utxo['transaction_hash'], index: utxo['output_index'] }
        end
      end

      def resolve_ghosts(api, recipients, kwargs)
        return kwargs[:ghosts] if kwargs[:ghosts]

        spend_key = Support.presence(kwargs[:spend_key]) || api.config.spend_key
        api.generate_safe_keys(recipients, trace_id: kwargs[:trace_id], spend_key:)
      end

      def build_outputs(api, recipients, ghosts)
        recipients.each_with_index.map do |recipient, index|
          if recipient['destination']
            build_withdrawal_output(recipient)
          else
            build_ghost_output(api, recipient, Support.indifferent_hash(ghosts[index]), index)
          end
        end
      end

      def build_withdrawal_output(recipient)
        {
          type: OUTPUT_TYPE_WITHDRAW_SUBMIT,
          amount: recipient['amount'],
          withdrawal: { address: recipient['destination'], tag: recipient['tag'] || '' }
        }
      end

      def build_ghost_output(api, recipient, ghost, index)
        raise InvalidTransactionFormatError, "missing ghost keys for output #{index}" unless ghost

        {
          type: OUTPUT_TYPE_SCRIPT,
          amount: recipient['amount'],
          keys: ghost['keys'],
          mask: ghost['mask'],
          script: api.build_threshold_script(recipient['threshold'])
        }
      end
    end
  end
end
