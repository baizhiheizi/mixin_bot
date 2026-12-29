# frozen_string_literal: true

module MixinBot
  class API
    module Transaction
      SAFE_TX_VERSION = 0x05
      OUTPUT_TYPE_SCRIPT = 0x00
      OUTPUT_TYPE_WITHDRAW_SUBMIT = 0xa1
      XIN_ASSET_ID = 'c94ac88f-4671-3976-b60a-09064f1811e8'
      EXTRA_SIZE_STORAGE_CAPACITY = MixinBot::Transaction::SAFE_MAX_EXTRA_SIZE
      EXTRA_STORAGE_PRICE_STEP = BigDecimal('0.0001')
      EXTRA_SIZE_GENERAL_LIMIT = 256

      def create_safe_keys(*payload, access_token: nil)
        raise ArgumentError, 'payload should be an array' unless payload.is_a? Array
        raise ArgumentError, 'payload should not be empty' unless payload.size.positive?
        raise ArgumentError, 'invalid payload' unless payload.all?(&lambda { |param|
                                                                      param.key?(:receivers) && param.key?(:index)
                                                                    })

        payload.each do |param|
          receivers = param[:receivers]
          raise ArgumentError, 'invalid receivers' unless receivers.is_a?(Array) && Support.present?(receivers) && receivers.all?(String)
          raise ArgumentError, 'invalid index' unless param[:index].is_a?(Integer) && param[:index] >= 0

          param[:hint] ||= SecureRandom.uuid
          raise ArgumentError, 'invalid hint' unless param[:hint].is_a?(String) && Support.present?(param[:hint])
        end

        path = '/safe/keys'

        client.post path, *payload, access_token:
      end
      alias create_ghost_keys create_safe_keys

      def generate_safe_keys(recipients, trace_id: nil, spend_key: nil)
        raise ArgumentError, 'recipients should be an array' unless recipients.is_a? Array

        ghost_keys = []
        uuid_recipients = []

        recipients.each_with_index do |recipient, index|
          next if Support.blank?(recipient[:mix_address])

          if recipient[:members].all?(&->(m) { m.start_with? MixinBot::MAIN_ADDRESS_PREFIX })
            ghost_keys[index] = Support::IndifferentHash.from(
              MixinBot.utils.generate_xin_ghost_keys(recipient[:members], index, trace_id:, spend_key:)
            )

          elsif recipient[:members].none?(&->(m) { m.start_with? MixinBot::MAIN_ADDRESS_PREFIX })
            receivers = recipient[:members].map { |member| MixinBot.utils.normalize_uuid_member(member) }.sort
            hint = Support.present?(trace_id) ? MixinBot.utils.safe_ghost_hint(trace_id, index) : SecureRandom.uuid
            uuid_recipients.push(
              Support::IndifferentHash.from(
                receivers:,
                index:,
                hint:
              )
            )
          end
        end

        if Support.present?(uuid_recipients)
          keys = create_safe_keys(*uuid_recipients)['data']
          keys.each_with_index do |key, index|
            ghost_keys[uuid_recipients[index][:index]] = key
          end
        end

        ghost_keys
      end

      # kwargs:
      # {
      #  utxos: [ utxo ],
      #  receivers: [ {
      #   members: [ uuid ],
      #   threshold: integer,
      #   amount: string,
      #  } ],
      #  ghosts: [ ghost ],
      #  extra: string,
      #  trace_id: string,
      # }
      SAFE_RAW_TRANSACTION_ARGUMENTS = %i[utxos receivers].freeze
      def build_safe_transaction(**kwargs)
        unless SAFE_RAW_TRANSACTION_ARGUMENTS.all? do |param|
                 kwargs.keys.include? param
               end
          raise ArgumentError,
                "#{SAFE_RAW_TRANSACTION_ARGUMENTS.join(', ')} are needed for build safe transaction"
        end
        raise ArgumentError, 'receivers should be an array' unless kwargs[:receivers].is_a? Array
        raise ArgumentError, 'utxos should be an array' unless kwargs[:utxos].is_a? Array

        utxos = kwargs[:utxos].map { |utxo| Support::IndifferentHash.from(utxo) }
        receivers = kwargs[:receivers].map { |receiver| Support::IndifferentHash.from(receiver) }

        senders = utxos.map { |utxo| utxo['receivers'] }.uniq
        raise ArgumentError, 'utxos should have same senders' if senders.size > 1

        senders_threshold = utxos.map { |utxo| utxo['receivers_threshold'] }.uniq
        raise ArgumentError, 'utxos should have same senders_threshold' if senders_threshold.size > 1

        raise ArgumentError, 'utxos should not be empty' if utxos.empty?
        raise ArgumentError, 'utxos too many' if utxos.size > 256

        recipients = receivers.map do |receiver|
          if Support.present?(receiver[:destination])
            next Support::IndifferentHash.from(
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

        inputs_sum = utxos.sum { |utxo| MixinBot.utils.safe_amount_units(utxo['amount']) }
        outputs_sum = recipients.sum { |recipient| MixinBot.utils.safe_amount_units(recipient['amount']) }
        change = inputs_sum - outputs_sum
        if change.negative?
          inputs_amount = MixinBot.utils.format_safe_amount(inputs_sum)
          outputs_amount = MixinBot.utils.format_safe_amount(outputs_sum)
          raise InsufficientBalanceError, "inputs sum #{inputs_amount} < outputs sum #{outputs_amount}"
        end

        if change.positive?
          change_receiver = Support.indifferent_hash(kwargs[:change_receiver])
          recipients << Support::IndifferentHash.from(
            MixinBot.utils.build_safe_recipient(
              members: change_receiver ? change_receiver[:members] : utxos.first['receivers'],
              threshold: change_receiver ? change_receiver[:threshold] : utxos.first['receivers_threshold'],
              amount: MixinBot.utils.format_safe_amount(change)
            )
          )
        end
        raise ArgumentError, 'recipients too many' if recipients.size > 256

        mixin_asset_for = lambda do |u|
          h = Support::IndifferentHash.from(u)
          next h[:asset] if Support.present?(h[:asset])

          aid = h[:asset_id]
          raise ArgumentError, 'utxo asset_id or asset is required' if Support.blank?(aid)

          MixinBot.utils.sha3_256_hex(aid)
        end

        asset = mixin_asset_for.call(utxos[0])
        extra = (kwargs[:extra] || '').to_s
        if extra.bytesize > EXTRA_SIZE_GENERAL_LIMIT
          storage = recipients.select do |recipient|
            recipient[:threshold] == 64 && recipient[:members]&.one? && recipient[:members].first.start_with?(MAIN_ADDRESS_PREFIX)
          end
          storage_amount = storage.map { |recipient| recipient[:amount].to_d }.max
          unless storage_amount && asset == MixinBot.utils.sha3_256_hex(XIN_ASSET_ID)
            raise ArgumentError, "extra exceeds general transaction limit (#{EXTRA_SIZE_GENERAL_LIMIT} bytes)"
          end

          paid_limit = (storage_amount / EXTRA_STORAGE_PRICE_STEP).floor * 1024
          raise ArgumentError, 'extra exceeds paid storage capacity' if extra.bytesize > [paid_limit, EXTRA_SIZE_STORAGE_CAPACITY].min
        end

        inputs = []
        utxos.each do |utxo|
          raise ArgumentError, 'utxo asset not match' unless mixin_asset_for.call(utxo) == asset

          inputs << {
            hash: utxo['transaction_hash'],
            index: utxo['output_index']
          }
        end

        ghosts = kwargs[:ghosts] || generate_safe_keys(recipients, trace_id: kwargs[:trace_id],
                                                                   spend_key: Support.presence(kwargs[:spend_key]) || config.spend_key)

        outputs = []
        recipients.each_with_index do |recipient, index|
          outputs << if recipient['destination']
                       {
                         type: OUTPUT_TYPE_WITHDRAW_SUBMIT,
                         amount: recipient['amount'],
                         withdrawal: {
                           address: recipient['destination'],
                           tag: recipient['tag'] || ''
                         }
                       }
                     else
                       ghost = Support.indifferent_hash(ghosts[index])
                       raise InvalidTransactionFormatError, "missing ghost keys for output #{index}" unless ghost

                       {
                         type: OUTPUT_TYPE_SCRIPT,
                         amount: recipient['amount'],
                         keys: ghost['keys'],
                         mask: ghost['mask'],
                         script: build_threshold_script(recipient['threshold'])
                       }
                     end
        end

        {
          version: SAFE_TX_VERSION,
          asset:,
          inputs:,
          outputs:,
          extra:,
          references: kwargs[:references] || []
        }
      end

      def verify_raw_transaction(requests)
        requests = Array(requests).map do |r|
          r = Support::IndifferentHash.from(r)
          { request_id: r[:request_id], raw: r[:raw] }
        end
        path = '/safe/transaction/requests'
        client.post path, *requests
      end

      def create_safe_transaction_request(request_id, raw)
        path = '/safe/transaction/requests'
        payload = [{
          request_id:,
          raw:
        }]

        client.post path, *payload
      end

      def send_safe_transaction(request_id, raw = nil, requests: nil)
        path = '/safe/transactions'
        payload =
          if Support.present?(requests)
            Array(requests).map { |r| Support::IndifferentHash.from(r).slice(:request_id, :raw) }
          else
            [{ request_id:, raw: }]
          end

        client.post path, *payload
      end

      def safe_transaction(request_id, access_token: nil)
        path = format('/safe/transactions/%<request_id>s', request_id:)

        client.get path, access_token:
      end
      alias get_transaction_by_id safe_transaction
      alias get_transaction_by_id_with_safe_user safe_transaction

      def estimate_storage_cost(extra)
        step = BigDecimal(EXTRA_STORAGE_PRICE_STEP)
        len = extra.to_s.bytesize
        steps = (len / 1024) + 1
        step * steps
      end

      def storage_recipient
        MixinBot::MixAddress.from_members(
          members: [MixinBot.utils.burning_address],
          threshold: 64
        )
      end

      def create_object_storage_transaction(extra:, trace_id:, _references: nil, limit: nil, utxos: nil, **transfer_opts)
        amount = estimate_storage_cost(extra)
        amount = [amount, BigDecimal(limit.to_s)].max if Support.present?(limit)
        kwargs = {
          asset_id: XIN_ASSET_ID,
          amount: amount.to_s('F'),
          trace_id:,
          memo: extra.to_s,
          **transfer_opts
        }
        kwargs[:utxos] = utxos if Support.present?(utxos)
        kwargs[:members] = [config.app_id] unless kwargs.key?(:members)
        create_safe_transfer(**kwargs)
      end

      def request_ghost_recipients_with_trace_id(recipients, trace_id, spend_key: nil)
        generate_safe_keys(
          recipients.map do |r|
            r = Support::IndifferentHash.from(r)
            { members: r[:members], threshold: r[:threshold], mix_address: r[:mix_address] }
          end,
          trace_id:,
          spend_key:
        )
      end

      SIGN_SAFE_TRANSACTION_ARGUMENTS = %i[raw utxos request spend_key].freeze
      def sign_safe_transaction(**kwargs)
        unless SIGN_SAFE_TRANSACTION_ARGUMENTS.all? do |param|
                 kwargs.keys.include? param
               end
          raise ArgumentError,
                "#{SIGN_SAFE_TRANSACTION_ARGUMENTS.join(', ')} are needed for sign safe transaction"
        end

        raw = kwargs[:raw]
        transaction = MixinBot::Transaction.new(hex: raw).decode
        raise ArgumentError, 'expected an unsigned transaction' if Support.present?(transaction.signatures) || transaction.aggregated

        encoder = MixinBot::Transaction::Encoder.new(transaction)
        unless encoder.encode(compute_hash: false).hex.casecmp?(raw)
          raise ArgumentError, 'transaction does not have canonical unsigned bytes'
        end

        request = kwargs[:request]
        verify_safe_sign_request!(raw:, request:)

        utxos = kwargs[:utxos]
        spend_key = MixinBot.utils.decode_key(kwargs[:spend_key]) || config.spend_key
        spend_key = Digest::SHA512.digest spend_key[...32]

        msg = transaction.safe_wire? ? [transaction.hash].pack('H*') : Digest::Blake3.digest([raw].pack('H*'))

        y_scalar = JOSE::JWA::FieldElement.new(
          JOSE::JWA::X25519.clamp_scalar(spend_key[...32]).x,
          JOSE::JWA::Edwards25519Point::L
        )

        transaction.signatures = []
        transaction.inputs.each_with_index do |input, index|
          utxo = utxos[index]
          unless utxo && input['hash'] == utxo['transaction_hash'] && input['index'] == utxo['output_index']
            raise ArgumentError, 'utxo not match'
          end

          view_hex = request['views']&.[](index)
          raise ArgumentError, 'invalid transaction view scalar' unless view_hex.is_a?(String) && view_hex.match?(/\A\h{64}\z/)

          view = [view_hex].pack('H*')
          x_scalar = MixinBot.utils.scalar_from_bytes(view)
          raise ArgumentError, 'invalid transaction view scalar' unless view == x_scalar.to_bytes(256)

          t_scalar = x_scalar + y_scalar
          key = t_scalar.to_bytes(JOSE::JWA::Edwards25519Point::B)

          pub = MixinBot.utils.shared_public_key key
          key_index = utxo['keys'].index pub.unpack1('H*')
          raise ArgumentError, 'cannot find valid key' unless key_index.is_a? Integer

          signature = MixinBot.utils.sign_transaction_hash(msg, key:, public_key: pub)
          signature = signature.unpack1('H*')
          sig = {}
          sig[key_index] = signature
          transaction.signatures << sig
        end

        signature_bytes = encoder.signature_bytes
        if transaction.safe_wire? && (raw.bytesize / 2) - 2 + signature_bytes.bytesize > transaction.max_extra_size
          raise ArgumentError, 'signed transaction is too large'
        end

        raw[...-4].downcase + signature_bytes.unpack1('H*')
      end

      def build_object_transaction(extra, **)
        extra = extra.to_s
        raise ArgumentError, 'Extra too large' if extra.bytesize > EXTRA_SIZE_STORAGE_CAPACITY

        # calculate fee base on extra length
        amount = EXTRA_STORAGE_PRICE_STEP * ((extra.bytesize / 1024) + 1)

        # Kernel storage recipient
        receivers = [
          {
            members: [MixinBot::MainAddress::STORAGE_ADDRESS],
            threshold: 64,
            amount:
          }
        ]

        # find XIN utxos
        utxos = build_utxos(asset_id: XIN_ASSET_ID, amount:)

        # build transaction
        build_safe_transaction utxos:, receivers:, extra:, **
      end

      INSCRIBE_TRANSACTION_ARGUMENTS = %i[content collection_hash].freeze
      def build_inscribe_transaction(**kwargs)
        unless INSCRIBE_TRANSACTION_ARGUMENTS.all? do |param|
                 kwargs.keys.include? param
               end
          raise ArgumentError,
                "#{INSCRIBE_TRANSACTION_ARGUMENTS.join(', ')} are needed for inscribe transaction"
        end

        receivers = Support.presence(kwargs[:receivers]) || [config.app_id]
        receivers_threshold = kwargs[:receivers_threshold] || receivers.length
        recipient = MixinBot.utils.build_mix_address(members: receivers, threshold: receivers_threshold)

        content = kwargs[:content]
        collection_hash = kwargs[:collection_hash]

        data = {
          operation: 'inscribe',
          recipient:,
          content:
        }

        build_object_transaction data.to_json, references: [collection_hash]
      end

      OCCUPY_INSCRIPTION_TRANSACTION_ARGUMENTS = %i[amount inscription_hash sequence utxos].freeze
      def build_occupy_transaction(**kwargs)
        unless OCCUPY_INSCRIPTION_TRANSACTION_ARGUMENTS.all? do |param|
                 kwargs.keys.include? param
               end
          raise ArgumentError,
                "#{OCCUPY_INSCRIPTION_TRANSACTION_ARGUMENTS.join(', ')} are needed for occupy NFT transaction"
        end

        members = Support.presence(kwargs[:members]) || [config.app_id]
        threshold = kwargs[:threshold] || members.length
        amount = kwargs[:amount]
        inscription_hash = kwargs[:inscription_hash]
        sequence = kwargs[:sequence]

        receivers = [
          {
            members:,
            threshold:,
            amount:
          }
        ]

        extra = {
          operation: 'occupy',
          sequence:
        }.to_json

        build_safe_transaction(utxos: kwargs[:utxos], receivers:, extra:, references: [inscription_hash])
      end

      def send_kernel_transaction_from_account(**_kwargs)
        raise NotImplementedError,
              'send_kernel_transaction_from_account requires kernel UTXO signing; use native mixin CLI or build manually'
      end
    end
  end
end
