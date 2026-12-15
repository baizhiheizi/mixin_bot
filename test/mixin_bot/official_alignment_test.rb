# frozen_string_literal: true

require 'test_helper'

module MixinBot
  class OfficialAlignmentTest < Minitest::Test
    include WebMock::API

    VECTORS = JSON.parse(File.read(File.expand_path('../fixtures/golden/official_alignment.json', __dir__))).freeze

    def teardown
      WebMock.reset!
      MixinApiStubs.register!
    end

    def test_tip_body_sha256_golden
      api = MixinBot.api
      vectors = VECTORS.fetch('tip_body_basic')

      assert_equal vectors.fetch('verify_ping'), api.tip_body('TIP:VERIFY:ping').unpack1('H*')
      assert_equal vectors.fetch('empty'), api.tip_body('').unpack1('H*')
      assert_equal vectors.fetch('42'), api.tip_body(42).unpack1('H*')
    end

    def test_tip_bodies_match_official_go
      api = MixinBot.api
      bodies = VECTORS.fetch('tip_bodies')

      assert_equal bodies.fetch('verify_42'), api.tip_body_for_verify(42)
      assert_equal bodies.fetch('verify_large'), api.tip_body_for_verify(1_700_000_000_000_000_000)
      assert_equal bodies.fetch('transfer'),
                   api.tip_body_for_transfer('asset-id', 'counter-user', '1.2300', 'trace-id', 'memo').unpack1('H*')
      assert_equal bodies.fetch('withdrawal'),
                   api.tip_body_for_withdrawal_create('address-id', '1.2300', '0.000100', 'trace-id', 'memo').unpack1('H*')
      assert_equal bodies.fetch('raw_transaction'),
                   api.tip_body_for_raw_transaction_create(
                     'asset-id', 'opponent-key', %w[r1 r2], 2, '7.5000', 'trace-id', 'memo'
                   ).unpack1('H*')
      assert_equal bodies.fetch('phone'), api.tip_body_for_phone_number_update('verification', '1234').unpack1('H*')
      assert_equal bodies.fetch('emergency'),
                   api.tip_body_for_emergency_contact_create('verification', '1234').unpack1('H*')
      assert_equal bodies.fetch('address_add'),
                   api.tip_body_for_address_add('asset', 'destination', 'tag', 'label').unpack1('H*')
      assert_equal bodies.fetch('provisioning'),
                   api.tip_body_for_provisioning_update('device', 'secret').unpack1('H*')
      assert_equal bodies.fetch('ownership'), api.tip_body_for_ownership_transfer('receiver').unpack1('H*')
      assert_equal bodies.fetch('sequencer'),
                   api.tip_body_for_sequencer_register('user', 'public').unpack1('H*')

      migrate = bodies.fetch('migrate')
      pub_hex = migrate[0, 64]
      assert_equal migrate, api.tip_migrate_body(pub_hex)
      assert_equal migrate, api.tip_migrate_body([pub_hex].pack('H*'))
      assert_raises(MixinBot::ArgumentError) { api.tip_migrate_body('aabbcc') }
    end

    def test_tip_amounts_use_official_decimal_persist
      api = MixinBot.api
      VECTORS.fetch('decimals').each do |input, entry|
        raise "unexpected decimal error for #{input}: #{entry.inspect}" if entry.key?('error')

        expected = Digest::SHA256.digest("TIP:TRANSFER:CREATE:ab#{entry.fetch('persist')}cd")
        assert_equal expected, api.tip_body_for_transfer('a', 'b', input, 'c', 'd'), input
      end
    end

    def test_tip_signatures_and_encryption_match_go
      api = MixinBot.api
      vectors = VECTORS.fetch('tip_signatures')
      seed = '61' * 32
      verify_message = '00000000000000000000000000000042'
      now = Time.at(1_800_000_000)

      with_singleton_methods(Time, now: -> { now }) do
        plain = api.decrypt_pin(api.encrypt_tip_pin(seed, 'TIP:VERIFY:', verify_message, iterator: 42))
        assert_equal vectors.fetch('verify_42_seed'), plain.byteslice(0, 64).unpack1('H*')
        assert_equal [now.to_i, 42], plain.byteslice(-16, 16).unpack('Q<2')

        plain = api.decrypt_pin(
          api.encrypt_tip_pin(seed, 'TIP:ADDRESS:ADD:', 'asset', 'destination', 'tag', 'label', iterator: 43)
        )
        assert_equal vectors.fetch('address_add_seed'), plain.byteslice(0, 64).unpack1('H*')

        canonical = api.decrypt_pin(
          api.encrypt_tip_pin(
            vectors.fetch('canonical_scalar'), 'TIP:VERIFY:', verify_message,
            iterator: 44, is_spend_private_sum: true
          )
        )
        assert_equal vectors.fetch('verify_42_canonical'), canonical.byteslice(0, 64).unpack1('H*')

        assert_raises(MixinBot::ArgumentError) do
          api.encrypt_tip_pin('ff' * 32, 'TIP:VERIFY:', verify_message, is_spend_private_sum: true)
        end
      end
    end

    def test_verify_pin_tip_reuses_timestamp_as_encrypt_iterator
      api = MixinBot.api
      captured = nil
      stub_request(:post, 'https://api.mixin.one/pin/verify').to_return do |request|
        captured = JSON.parse(request.body)
        {
          status: 200,
          headers: { 'Content-Type' => 'application/json' },
          body: JSON.generate('data' => { 'user_id' => 'verified' }, 'error' => nil)
        }
      end

      now = Time.at(1_700_000_000, 123_456_789, :nsec)
      seed = '61' * 32
      with_singleton_methods(Time, now: -> { now }) do
        result = api.verify_pin(seed)
        assert_equal 'verified', result.dig('data', 'user_id')
      end

      timestamp = 1_700_000_000_123_456_789
      assert_equal timestamp, captured.fetch('timestamp')
      plain = api.decrypt_pin(captured.fetch('pin_base64'))
      assert_equal [now.to_i, timestamp], plain.byteslice(-16, 16).unpack('Q<2')
      assert_equal timestamp, plain.unpack1('Q<', offset: 72)

      body = api.tip_body_for_verify(timestamp)
      signing_key = MixinBot.utils.ed25519_keypair([seed].pack('H*')).last
      assert_equal MixinBot.utils.ed25519_sign(body, signing_key), plain.byteslice(0, 64)
    end

    def test_oauth_access_token_matches_go_and_uses_request_id
      vectors = VECTORS.fetch('oauth_token')
      now = Time.at(vectors.fetch('iat').to_i).utc
      signing_key = MixinBot.utils.ed25519_keypair([vectors.fetch('seed')].pack('H*')).last

      with_singleton_methods(Time, now: -> { now }) do
        token = MixinBot.utils.oauth_access_token(
          vectors.fetch('method'), vectors.fetch('uri'), vectors.fetch('body'),
          app_id: vectors.fetch('app_id'),
          authorization_id: vectors.fetch('authorization_id'),
          scope: vectors.fetch('scope'),
          request_id: vectors.fetch('request_id'),
          private_key: signing_key
        )
        assert_equal vectors.fetch('token'), token

        api = MixinBot::API.new(
          app_id: vectors.fetch('app_id'),
          session_id: 'bbbbbbbb-bbbb-4ccc-dddd-ffffffffffff',
          session_private_key: vectors.fetch('seed'),
          server_public_key: OfflineConfig.server_public_key_hex,
          spend_key: OfflineConfig.spend_key_hex
        )
        token = api.sign_oauth_access_token(
          authorization_id: vectors.fetch('authorization_id'),
          method: vectors.fetch('method'),
          uri: vectors.fetch('uri'),
          body: vectors.fetch('body'),
          scope: vectors.fetch('scope'),
          request_id: vectors.fetch('request_id')
        )
        assert_equal vectors.fetch('token'), token
      end
    end

    def test_authentication_token_uses_request_id
      api = MixinBot.api
      now = Time.at(1_700_000_000).utc
      request_id = '66666666-6666-4666-8666-666666666666'

      with_singleton_methods(Time, now: -> { now }) do
        token = api.sign_authentication_token_with_request_id('GET', '/me', '', request_id)
        claims = JSON.parse(Base64.urlsafe_decode64(token.split('.')[1]))

        assert_equal request_id, claims.fetch('jti')
        assert_equal api.config.app_id, claims.fetch('uid')
        assert_equal api.config.session_id, claims.fetch('sid')
        assert_equal 1_700_000_000, claims.fetch('iat')
        assert_equal 1_700_000_300, claims.fetch('exp')
        assert_equal 'FULL', claims.fetch('scp')
        assert_equal Digest::SHA256.hexdigest('GET/me'), claims.fetch('sig')

        keyword_token = api.access_token('GET', '/me', '', request_id:)
        assert_equal claims, JSON.parse(Base64.urlsafe_decode64(keyword_token.split('.')[1]))

        keyword_alias_token = api.sign_authentication_token_with_request_id('GET', '/me', '', request_id:)
        assert_equal claims, JSON.parse(Base64.urlsafe_decode64(keyword_alias_token.split('.')[1]))
      end
    end

    def test_deterministic_xin_ghost_keys_match_go
      vectors = VECTORS.fetch('deterministic_ghost')
      address = MixAddress.new(members: [vectors.fetch('xin')], threshold: 1)

      vectors.fetch('ghosts').each do |index, expected|
        index = Integer(index)
        generated = MixinBot.utils.generate_xin_ghost_keys(
          [vectors.fetch('xin')], index,
          trace_id: vectors.fetch('trace_id'), spend_key: vectors.fetch('spend_key')
        )
        assert_equal expected.fetch('mask'), generated.fetch('mask')
        assert_equal expected.fetch('keys'), generated.fetch('keys')

        recipients = Array.new(index + 1) { { mix_address: nil, members: [], threshold: 1 } }
        recipients[index] = { mix_address: address.address, members: address.xin_members, threshold: 1 }

        from_api = MixinBot.api.generate_safe_keys(
          recipients,
          trace_id: vectors.fetch('trace_id'), spend_key: vectors.fetch('spend_key')
        ).at(index)
        assert_equal expected.fetch('mask'), from_api['mask']
        assert_equal expected.fetch('keys'), from_api['keys']

        requested = MixinBot.api.request_ghost_recipients_with_trace_id(
          recipients,
          vectors.fetch('trace_id'), spend_key: vectors.fetch('spend_key')
        ).at(index)
        assert_equal expected.fetch('mask'), requested['mask']
        assert_equal expected.fetch('keys'), requested['keys']
      end

      zero = vectors.fetch('ghosts').fetch('0')
      trace_id = vectors.fetch('trace_id')
      spend_key = vectors.fetch('spend_key')
      ghost = address.request_or_generate_ghost_keys(0, api: MixinBot.api, trace_id:, spend_key:)
      assert_equal zero.fetch('mask'), ghost.fetch('mask')
      assert_equal zero.fetch('keys'), ghost.fetch('keys')
    end

    def test_build_and_sign_safe_transaction_matches_go
      vectors = VECTORS.fetch('build_tx')
      ghost = VECTORS.dig('deterministic_ghost', 'ghosts', '0')
      utxo = {
        'asset' => vectors.fetch('asset'),
        'transaction_hash' => vectors.fetch('utxo_hash'),
        'output_index' => vectors.fetch('utxo_index'),
        'amount' => vectors.fetch('amount'),
        'receivers' => [MixinBot.config.app_id],
        'receivers_threshold' => 1
      }

      tx = MixinBot.api.build_safe_transaction(
        utxos: [utxo],
        receivers: [{ members: [vectors.fetch('xin')], threshold: 1, amount: vectors.fetch('amount') }],
        extra: vectors.fetch('extra'),
        trace_id: vectors.fetch('trace_id'),
        spend_key: vectors.fetch('spend_key'),
        references: [vectors.fetch('reference')]
      )
      raw = MixinBot.utils.encode_raw_transaction(tx)
      assert_equal vectors.fetch('unsigned_raw'), raw
      assert_equal vectors.fetch('hash'), Transaction.new(hex: raw).decode.hash

      sign_utxo = {
        'transaction_hash' => vectors.fetch('utxo_hash'),
        'output_index' => vectors.fetch('utxo_index'),
        'keys' => ghost.fetch('keys')
      }
      signed = SIGN_SAFE_TRANSACTION.bind_call(
        MixinBot.api,
        raw:,
        utxos: [sign_utxo],
        request: { 'views' => [vectors.fetch('view')] },
        spend_key: vectors.fetch('spend_key')
      )
      assert_equal vectors.fetch('signed_raw'), signed
      assert_equal vectors.fetch('hash'), Transaction.new(hex: signed).decode.hash
    end

    def test_multi_session_message_decryption_matches_go
      vectors = VECTORS.fetch('message_multi')
      expected = Base64.urlsafe_decode64(vectors.fetch('plaintext_b64'))

      vectors.fetch('sessions').each do |session|
        plaintext = MixinBot.api.decrypt_message(
          vectors.fetch('ciphertext'),
          sk: [session.fetch('seed')].pack('H*'),
          si: session.fetch('session_id')
        )
        assert_equal expected, Base64.urlsafe_decode64(plaintext)
      end
    end

    def test_safe_outputs_query_matches_go
      vectors = VECTORS.fetch('safe_outputs_query')
      queries = []
      stub_request(:get, %r{\Ahttps://api\.mixin\.one/safe/outputs}).to_return do |request|
        queries << request.uri.query
        {
          status: 200,
          headers: { 'Content-Type' => 'application/json' },
          body: JSON.generate('data' => [], 'error' => nil)
        }
      end

      MixinBot.api.safe_outputs(asset: vectors.fetch('asset'), state: vectors.fetch('state'))
      MixinBot.api.safe_outputs(limit: 250, offset: '', state: '', order: nil, asset: nil)
      MixinBot.api.safe_outputs(offset: 42, asset: vectors.fetch('asset'), state: vectors.fetch('state'))

      assert_equal vectors.fetch('query'), queries[0]
      assert_equal "limit=250&members=#{vectors.fetch('members_hash')}&threshold=1", queries[1]
      assert_equal(
        "asset=#{vectors.fetch('asset')}&limit=250&members=#{vectors.fetch('members_hash')}&offset=42&state=#{vectors.fetch('state')}&threshold=1",
        queries[2]
      )
    end

    def test_build_utxos_matches_go_selection_order_and_limit
      vectors = VECTORS.fetch('utxo_selection')
      captured = nil
      stub_request(:get, %r{\Ahttps://api\.mixin\.one/safe/outputs}).to_return do |request|
        captured = request.uri.query
        {
          status: 200,
          headers: { 'Content-Type' => 'application/json' },
          body: JSON.generate('data' => vectors.fetch('outputs'), 'error' => nil)
        }
      end

      selected = MixinBot.api.build_utxos(asset_id: 'asset-id', amount: vectors.fetch('needed'))
      selected_ids = selected.map { |output| output.fetch('output_id') }
      assert_equal vectors.fetch('selected_ids'), selected_ids
      assert_includes captured, 'limit=250'
      assert_includes captured, 'state=unspent'
      assert_includes captured, 'asset=asset-id'

      stub_request(:get, %r{\Ahttps://api\.mixin\.one/safe/outputs}).to_return do
        {
          status: 200,
          headers: { 'Content-Type' => 'application/json' },
          body: JSON.generate('data' => [vectors.fetch('outputs').first], 'error' => nil)
        }
      end
      error = assert_raises(MixinBot::UtxoInsufficientError) do
        MixinBot.api.build_utxos(asset_id: 'asset-id', amount: vectors.fetch('needed'))
      end
      assert_equal BigDecimal('0.5'), error.total_input
      assert_equal BigDecimal('1'), error.total_output
      assert_equal 1, error.output_size
    end
  end
end
