# frozen_string_literal: true

module MixinApiStubs
  module Stubs
    # Safe UTXOs, keys, transactions, multisigs, fees, deposits, snapshots, and legacy outputs.
    module SafeAndTransactions
      XIN_ASSET_ID = 'c94ac88f-4671-3976-b60a-09064f1811e8'

      module_function

      def call(ctx)
        safe_route(ctx) || multisig_route(ctx) || snapshot_route(ctx) || legacy_tx_route(ctx)
      end

      def safe_route(ctx)
        m = ctx[:method]
        path = ctx[:path]
        array = ctx[:array]

        return { 'data' => [], 'error' => nil } if m == :get && %w[/safe/addresses /safe/deposits].include?(path)
        return { 'data' => [], 'error' => nil } if m == :post && path == '/safe/assets/fetch'
        return { 'data' => safe_fees, 'error' => nil } if m == :get && path == '/safe/fees'
        if m == :post && path == '/safe/keys'
          return { 'data' => (array || []).map { { 'mask' => '33' * 32, 'keys' => ['44' * 32] } }, 'error' => nil }
        end
        return safe_output(path.split('/').last) if m == :get && path =~ %r{\A/safe/outputs/[^/]+\z}
        return safe_outputs(ctx[:query]) if m == :get && path == '/safe/outputs'
        return safe_transaction_requests(array) if m == :post && path == '/safe/transaction/requests'

        if m == :post && path == '/safe/transactions'
          rid = (array&.first || {})['request_id']
          return { 'data' => [{ 'request_id' => rid, 'transaction_hash' => 'aa' * 32, 'raw' => RAW_TX_HEX }], 'error' => nil }
        end

        nil
      end

      def multisig_route(ctx)
        m = ctx[:method]
        path = ctx[:path]
        body = ctx[:body]
        array = ctx[:array]

        if m == :post && path == '/multisigs/requests'
          return { 'data' => { 'signers' => [], 'request_id' => SecureRandom.uuid }, 'error' => nil }
        end
        return { 'data' => [], 'error' => nil } if m == :get && path == '/multisigs/outputs'
        return create_safe_multisigs(array) if m == :post && path == '/safe/multisigs'

        if m == :post && path =~ %r{\A/safe/multisigs/([^/]+)/sign\z}
          rid = Regexp.last_match(1)
          raw = body['raw'].to_s
          return { 'data' => { 'type' => 'transaction_request', 'request_id' => rid,
                               'transaction_hash' => MixinApiStubs.raw_transaction_hash(raw), 'raw_transaction' => raw,
                               'signers' => [MixinBot.config.app_id], 'senders_threshold' => 1, 'revoked_by' => '' },
                   'error' => nil }
        end
        if m == :get && path =~ %r{\A/safe/multisigs/([^/]+)\z}
          return { 'data' => { 'type' => 'transaction_request', 'request_id' => Regexp.last_match(1),
                               'signers' => [MixinBot.config.app_id], 'senders_threshold' => 1, 'revoked_by' => '' },
                   'error' => nil }
        end

        nil
      end

      def snapshot_route(ctx)
        m = ctx[:method]
        path = ctx[:path]

        if m == :get && path == '/safe/snapshots'
          return { 'data' => [{ 'type' => 'snapshot', 'snapshot_id' => 'safe-snap-1' }], 'error' => nil }
        end
        return { 'data' => { 'sent' => true }, 'error' => nil } if m == :post && path == '/safe/snapshots/notifications'
        return { 'data' => { 'snapshot_id' => path.split('/').last }, 'error' => nil } if m == :get && path.start_with?('/safe/snapshots/')
        if m == :get && path == '/network/snapshots'
          return { 'data' => [{ 'type' => 'snapshot', 'snapshot_id' => 'net-snap-1' }], 'error' => nil }
        end
        if m == :get && path =~ %r{\A/network/snapshots/[^/]+\z}
          return { 'data' => { 'snapshot_id' => path.split('/').last, 'type' => 'snapshot' }, 'error' => nil }
        end
        if m == :get && path == '/snapshots'
          return { 'data' => [{ 'type' => 'transfer', 'trace_id' => 'bbbbbbbb-bbbb-4bbb-bbbb-bbbbbbbbbbbb' }], 'error' => nil }
        end
        return { 'data' => { 'snapshot_id' => 'snap' }, 'error' => nil } if m == :get && path.start_with?('/snapshots/trace/')

        nil
      end

      def legacy_tx_route(ctx)
        m = ctx[:method]
        path = ctx[:path]
        body = ctx[:body]

        if m == :post && path == '/outputs'
          return { 'data' => { 'type' => 'ghost_key', 'mask' => '11' * 32, 'keys' => ['22' * 32] }, 'error' => nil }
        end
        if m == :post && path == '/transactions'
          return { 'data' => { 'transaction_hash' => 'aa' * 32, 'trace_id' => body['trace_id'] }, 'error' => nil }
        end
        return { 'data' => { 'trace_id' => body['trace_id'], 'status' => 'success' }, 'error' => nil } if m == :post && path == '/transfers'
        if m == :get && path.start_with?('/transfers/trace/')
          return { 'data' => { 'trace_id' => path.delete_prefix('/transfers/trace/') }, 'error' => nil }
        end

        nil
      end

      def safe_fees
        [{ 'asset_id' => CNB_ASSET_ID, 'chain_id' => ETH_ASSET_ID,
           'fee_asset_id' => XIN_ASSET_ID, 'fee_amount' => '0.01', 'priority' => 'SLOW' }]
      end

      def safe_output(oid)
        { 'data' => { 'output_id' => oid, 'amount' => '10.0', 'asset_id' => CNB_ASSET_ID,
                      'transaction_hash' => 'ab' * 32, 'output_index' => 0,
                      'receivers' => [MixinBot.config.app_id], 'receivers_threshold' => 1 }, 'error' => nil }
      end

      def safe_outputs(query)
        st = MixinBot::Support.presence(query['state']) || 'unspent'
        return { 'data' => [xin_utxo(st)], 'error' => nil } if MixinBot::Support.presence(query['asset']) == XIN_ASSET_ID
        return { 'data' => [signed_collectible_utxo], 'error' => nil } if st == 'signed'

        { 'data' => [plain_utxo(st), collectible_utxo], 'error' => nil }
      end

      def xin_utxo(state)
        { 'output_id' => 'xin-utxo-1', 'transaction_hash' => 'ef' * 32, 'output_index' => 0,
          'amount' => '1000.0', 'asset_id' => XIN_ASSET_ID,
          'receivers' => [MixinBot.config.app_id], 'receivers_threshold' => 1, 'state' => state }
      end

      def signed_collectible_utxo
        { 'output_id' => 'signed-coll-1', 'signed_tx' => RAW_TX_HEX, 'inscription_hash' => 'ff' * 32,
          'token_id' => 'abfe580a-1fa0-3237-8c43-52c7de5c80ae', 'transaction_hash' => 'aa' * 32, 'output_index' => 0,
          'amount' => '1', 'asset_id' => CNB_ASSET_ID, 'receivers' => [TEST_UID],
          'receivers_threshold' => 1, 'state' => 'signed' }
      end

      def plain_utxo(state)
        { 'output_id' => 'plain-utxo-1', 'transaction_hash' => 'ab' * 32, 'output_index' => 0,
          'amount' => '10.0', 'asset_id' => CNB_ASSET_ID,
          'receivers' => [MixinBot.config.app_id], 'receivers_threshold' => 1, 'state' => state }
      end

      def collectible_utxo
        { 'output_id' => 'coll-utxo-1', 'transaction_hash' => 'cd' * 32, 'output_index' => 0,
          'amount' => '1', 'asset_id' => CNB_ASSET_ID, 'inscription_hash' => 'ee' * 32,
          'token_id' => 'abfe580a-1fa0-3237-8c43-52c7de5c80ae',
          'receivers' => [MixinBot.config.app_id], 'receivers_threshold' => 1, 'state' => 'unspent' }
      end

      def safe_transaction_requests(array)
        first = array&.first || {}
        raw = first['raw'].to_s
        { 'data' => [{ 'request_id' => first['request_id'],
                       'transaction_hash' => MixinApiStubs.raw_transaction_hash(raw),
                       'raw_transaction' => raw, 'state' => 'pending',
                       'views' => Array.new(MixinApiStubs.raw_input_count(raw)) { '55' * 32 } }], 'error' => nil }
      end

      def create_safe_multisigs(array)
        data = (array || []).map do |item|
          raw = item['raw'].to_s
          { 'type' => 'transaction_request', 'request_id' => item['request_id'],
            'transaction_hash' => MixinApiStubs.raw_transaction_hash(raw), 'raw_transaction' => raw,
            'signers' => [], 'senders_threshold' => 1, 'revoked_by' => '',
            'views' => Array.new(MixinApiStubs.raw_input_count(raw)) { '55' * 32 } }
        end
        { 'data' => data, 'error' => nil }
      end
    end
  end
end
