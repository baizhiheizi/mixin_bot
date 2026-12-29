# frozen_string_literal: true

module MixinApiStubs
  module Stubs
    # Assets, network metadata, external RPC/proxy, payments, codes, withdrawals, and collectibles.
    module AssetsAndNetwork
      module_function

      def call(ctx)
        asset_and_network_route(ctx) || external_route(ctx) || payment_and_address_route(ctx) || collectible_route(ctx)
      end

      def asset_and_network_route(ctx)
        m = ctx[:method]
        path = ctx[:path]

        return { 'data' => [], 'error' => nil } if m == :get && %w[/assets /network/assets/top /network/chains].include?(path)
        if m == :get && path.start_with?('/assets/') && !path.end_with?('/addresses')
          return { 'data' => { 'asset_id' => path.delete_prefix('/assets/'), 'symbol' => 'TST' }, 'error' => nil }
        end
        return { 'data' => [], 'error' => nil } if m == :get && path =~ %r{\A/assets/[^/]+/addresses\z}
        if m == :get && path.start_with?('/network/assets/')
          return { 'data' => { 'asset_id' => path.delete_prefix('/network/assets/'), 'price_usd' => '1' }, 'error' => nil }
        end
        return { 'data' => { 'assets' => [] }, 'error' => nil } if m == :get && path == '/network'
        return { 'data' => { 'chain_id' => path.split('/').last }, 'error' => nil } if m == :get && path.start_with?('/network/chains/')
        return { 'data' => [{ 'url' => 'turn:test' }], 'error' => nil } if m == :get && path == '/turn'

        nil
      end

      def external_route(ctx)
        m = ctx[:method]
        path = ctx[:path]
        body = ctx[:body]

        return { 'data' => [], 'error' => nil } if m == :get && %w[/external/transactions /external/fiats].include?(path)
        return { 'data' => { 'destination' => 'ok' }, 'error' => nil } if m == :get && path.start_with?('/external/addresses/check')
        return { 'data' => { 'commitments' => [] }, 'error' => nil } if m == :get && path.start_with?('/external/tip/')
        return external_proxy(body) if m == :post && path == '/external/proxy'
        return external_kernel(body) if m == :post && path == '/external/kernel'

        nil
      end

      def external_proxy(body)
        case body['method']
        when 'sendrawtransaction'
          { 'data' => { 'hash' => 'deadbeef' }, 'error' => nil }
        when 'gettransaction'
          { 'data' => { 'hash' => (body['params'] || [])[0] }, 'error' => nil }
        else
          { 'data' => {}, 'error' => nil }
        end
      end

      def external_kernel(body)
        params = body['params'] || []
        case body['method']
        when 'gettransaction', 'getutxo'
          { 'data' => { 'hash' => params[0] }, 'error' => nil }
        when 'sendrawtransaction'
          { 'data' => { 'hash' => 'deadbeef' }, 'error' => nil }
        when 'getsnapshot'
          { 'data' => { 'snapshot' => {} }, 'error' => nil }
        when 'listsnapshots', 'listmintworks', 'listmintdistributions'
          { 'data' => [], 'error' => nil }
        end
      end

      def payment_and_address_route(ctx)
        m = ctx[:method]
        path = ctx[:path]
        body = ctx[:body]

        return payment_route(body) if m == :post && path == '/payments'
        if m == :get && path.start_with?('/codes/')
          return { 'data' => { 'code_id' => path.delete_prefix('/codes/'), 'type' => 'payment', 'status' => 'paid' }, 'error' => nil }
        end
        return { 'data' => { 'scheme' => body['target'] }, 'error' => nil } if m == :post && path == '/schemes'
        return { 'data' => { 'withdrawal_id' => SecureRandom.uuid }, 'error' => nil } if m == :post && path == '/withdrawals'
        return { 'data' => [], 'error' => nil } if m == :get && path == '/withdrawals'
        return address_route(m, path, body) if path.start_with?('/addresses')

        nil
      end

      def payment_route(body)
        return { 'data' => {}, 'error' => nil } unless body.is_a?(Hash)
        if body['opponent_multisig']
          return { 'data' => { 'type' => 'payment', 'trace_id' => body['trace_id'],
                               'code_id' => SecureRandom.uuid, 'status' => 'pending' }, 'error' => nil }
        end

        trace = body['trace_id']
        status = trace == 'de72d37a-b867-481f-90b4-cb5f06926c8b' ? 'paid' : 'pending'
        { 'data' => { 'status' => status, 'trace_id' => trace }, 'error' => nil }
      end

      def address_route(method, path, body)
        if method == :get && path.start_with?('/addresses/') && !path.end_with?('/delete')
          return { 'data' => { 'address_id' => path.delete_prefix('/addresses/'), 'label' => 'x',
                               'destination' => WITHDRAW_ETH_ADDRESS }, 'error' => nil }
        end
        if method == :post && path == '/addresses'
          return { 'data' => { 'address_id' => SecureRandom.uuid, 'label' => body['label'],
                               'destination' => body['destination'] }, 'error' => nil }
        end
        return { 'data' => {}, 'error' => nil } if method == :post && path =~ %r{\A/addresses/[^/]+/delete\z}

        nil
      end

      def collectible_route(ctx)
        m = ctx[:method]
        path = ctx[:path]

        if m == :get && path.start_with?('/safe/inscriptions/items/')
          return { 'data' => { 'token_id' => path.delete_prefix('/safe/inscriptions/items/'), 'nfo' => 'aa' * 64 }, 'error' => nil }
        end
        if m == :get && path.start_with?('/safe/inscriptions/collections/')
          return { 'data' => { 'collection_id' => path.delete_prefix('/safe/inscriptions/collections/'), 'name' => 'col' }, 'error' => nil }
        end
        return { 'data' => { 'request_id' => SecureRandom.uuid }, 'error' => nil } if m == :post && path == '/collectibles/requests'
        return { 'data' => { 'signed' => true }, 'error' => nil } if m == :post && path =~ %r{\A/collectibles/requests/[^/]+/sign\z}
        return { 'data' => { 'unlocked' => true }, 'error' => nil } if m == :post && path =~ %r{\A/collectibles/requests/[^/]+/unlock\z}
        if m == :get && path.start_with?('/collectibles/tokens/')
          return { 'data' => { 'token_id' => path.delete_prefix('/collectibles/tokens/') }, 'error' => nil }
        end
        if m == :get && path.start_with?('/collectibles/collections/')
          return { 'data' => { 'collection_id' => path.delete_prefix('/collectibles/collections/') }, 'error' => nil }
        end
        return { 'data' => [], 'error' => nil } if m == :get && path == '/collectibles/outputs'

        nil
      end
    end
  end
end
