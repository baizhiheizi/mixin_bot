# frozen_string_literal: true

module MixinBot
  class API
    module Transaction
      SAFE_TX_VERSION = Safe::TransactionBuilder::SAFE_TX_VERSION
      OUTPUT_TYPE_SCRIPT = Safe::TransactionBuilder::OUTPUT_TYPE_SCRIPT
      OUTPUT_TYPE_WITHDRAW_SUBMIT = Safe::TransactionBuilder::OUTPUT_TYPE_WITHDRAW_SUBMIT
      XIN_ASSET_ID = Safe::TransactionBuilder::XIN_ASSET_ID
      EXTRA_SIZE_STORAGE_CAPACITY = Safe::TransactionBuilder::EXTRA_SIZE_STORAGE_CAPACITY
      EXTRA_STORAGE_PRICE_STEP = Safe::TransactionBuilder::EXTRA_STORAGE_PRICE_STEP
      EXTRA_SIZE_GENERAL_LIMIT = Safe::TransactionBuilder::EXTRA_SIZE_GENERAL_LIMIT

      SAFE_RAW_TRANSACTION_ARGUMENTS = Safe::TransactionBuilder::REQUIRED_ARGUMENTS
      SIGN_SAFE_TRANSACTION_ARGUMENTS = Safe::TransactionSigner::REQUIRED_ARGUMENTS
      INSCRIBE_TRANSACTION_ARGUMENTS = Safe::TransactionBuilder::INSCRIBE_ARGUMENTS
      OCCUPY_INSCRIPTION_TRANSACTION_ARGUMENTS = Safe::TransactionBuilder::OCCUPY_ARGUMENTS

      def create_safe_keys(*payload, access_token: nil)
        raise ArgumentError, 'payload should be an array' unless payload.is_a?(Array)
        raise ArgumentError, 'payload should not be empty' unless payload.size.positive?
        raise ArgumentError, 'invalid payload' unless payload.all? { |param| param.key?(:receivers) && param.key?(:index) }

        payload.each do |param|
          receivers = param[:receivers]
          raise ArgumentError, 'invalid receivers' unless receivers.is_a?(Array) && Support.present?(receivers) && receivers.all?(String)
          raise ArgumentError, 'invalid index' unless param[:index].is_a?(Integer) && param[:index] >= 0

          param[:hint] ||= SecureRandom.uuid
          raise ArgumentError, 'invalid hint' unless param[:hint].is_a?(String) && Support.present?(param[:hint])
        end

        client.post '/safe/keys', *payload, access_token:
      end
      alias create_ghost_keys create_safe_keys

      def generate_safe_keys(recipients, trace_id: nil, spend_key: nil)
        raise ArgumentError, 'recipients should be an array' unless recipients.is_a?(Array)

        ghost_keys = []
        uuid_recipients = []

        recipients.each_with_index do |recipient, index|
          next if Support.blank?(recipient[:mix_address])

          if recipient[:members].all? { |m| m.start_with?(MixinBot::MAIN_ADDRESS_PREFIX) }
            ghost_keys[index] = Support::IndifferentHash.from(
              MixinBot.utils.generate_xin_ghost_keys(recipient[:members], index, trace_id:, spend_key:)
            )
          elsif recipient[:members].none? { |m| m.start_with?(MixinBot::MAIN_ADDRESS_PREFIX) }
            receivers = recipient[:members].map { |member| MixinBot.utils.normalize_uuid_member(member) }.sort
            hint = Support.present?(trace_id) ? MixinBot.utils.safe_ghost_hint(trace_id, index) : SecureRandom.uuid
            uuid_recipients << Support::IndifferentHash.from(receivers:, index:, hint:)
          end
        end

        if Support.present?(uuid_recipients)
          keys = create_safe_keys(*uuid_recipients)['data']
          keys.each_with_index { |key, index| ghost_keys[uuid_recipients[index][:index]] = key }
        end

        ghost_keys
      end

      def build_safe_transaction(**)
        Safe::TransactionBuilder.build(self, **)
      end

      def verify_raw_transaction(requests)
        payload = Array(requests).map do |r|
          normalized = Support::IndifferentHash.from(r)
          { request_id: normalized[:request_id], raw: normalized[:raw] }
        end
        client.post '/safe/transaction/requests', *payload
      end

      def create_safe_transaction_request(request_id, raw)
        client.post '/safe/transaction/requests', { request_id:, raw: }
      end

      def send_safe_transaction(request_id, raw = nil, requests: nil)
        payload =
          if Support.present?(requests)
            Array(requests).map { |r| Support::IndifferentHash.from(r).slice(:request_id, :raw) }
          else
            [{ request_id:, raw: }]
          end
        client.post '/safe/transactions', *payload
      end

      def safe_transaction(request_id, access_token: nil)
        client.get format('/safe/transactions/%<request_id>s', request_id:), access_token:
      end
      alias get_transaction_by_id safe_transaction
      alias get_transaction_by_id_with_safe_user safe_transaction

      def estimate_storage_cost(extra)
        Safe::TransactionBuilder.estimate_storage_cost(extra)
      end

      def storage_recipient
        Safe::TransactionBuilder.storage_recipient
      end

      def create_object_storage_transaction(extra:, trace_id:, references: nil, limit: nil, utxos: nil, **transfer_opts) # rubocop:disable Lint/UnusedMethodArgument
        transfer_opts.delete(:_references)
        amount = estimate_storage_cost(extra)
        amount = [amount, BigDecimal(limit.to_s)].max if Support.present?(limit)
        kwargs = { asset_id: XIN_ASSET_ID, amount: amount.to_s('F'), trace_id:, memo: extra.to_s, **transfer_opts }
        kwargs[:utxos] = utxos if Support.present?(utxos)
        kwargs[:members] = [config.app_id] unless kwargs.key?(:members)
        create_safe_transfer(**kwargs)
      end

      def request_ghost_recipients_with_trace_id(recipients, trace_id, spend_key: nil)
        normalized = recipients.map do |r|
          h = Support::IndifferentHash.from(r)
          { members: h[:members], threshold: h[:threshold], mix_address: h[:mix_address] }
        end
        generate_safe_keys(normalized, trace_id:, spend_key:)
      end

      def sign_safe_transaction(**)
        Safe::TransactionSigner.sign(config:, **)
      end

      def build_object_transaction(extra, **)
        Safe::TransactionBuilder.build_object(self, extra, **)
      end

      def build_inscribe_transaction(**)
        Safe::TransactionBuilder.build_inscribe(self, **)
      end

      def build_occupy_transaction(**)
        Safe::TransactionBuilder.build_occupy(self, **)
      end

      def send_kernel_transaction_from_account(**_kwargs)
        raise NotImplementedError,
              'send_kernel_transaction_from_account requires kernel UTXO signing; use native mixin CLI or build manually'
      end
    end
  end
end
