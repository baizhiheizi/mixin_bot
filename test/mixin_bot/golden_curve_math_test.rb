# frozen_string_literal: true

require 'test_helper'

module MixinBot
  ##
  # Replays test/fixtures/golden/curve_math.json, which the JOSE
  # pure-Ruby curve math produced at 38826ca, against the libsodium-backed
  # implementation. Inputs libsodium refuses take the JOSE fallback, so their
  # results and errors have to match as well.
  class GoldenCurveMathTest < Minitest::Test
    FIXTURE = File.expand_path('../fixtures/golden/curve_math.json', __dir__)

    CAROL_ID = '0508a116-1239-4e28-b150-85a8e3e6b400'

    HEX = ->(bytes) { bytes.unpack1('H*') }
    PAIR = ->(pair) { { 'public_key' => HEX.call(pair[0]), 'signing_key' => HEX.call(pair[1]) } }
    AS_IS = ->(value) { value }
    GHOST_KEYS = lambda do |value|
      [value].flatten.map { |ghost_key| { 'mask' => ghost_key[:mask] || ghost_key['mask'], 'keys' => ghost_key[:keys] || ghost_key['keys'] } }
    end

    def setup
      super
      @data = JSON.parse(File.read(FIXTURE))
    end

    def test_ed25519_keypair
      (@data['ed25519_keypair'] + @data['ed25519_keypair_bad_seed']).each do |recorded|
        assert_golden(recorded, PAIR) { MixinBot.utils.ed25519_keypair(unhex(recorded['seed'])) }
      end
    end

    def test_ed25519_pk_to_curve25519
      (@data['ed25519_pk_to_curve25519'] + @data['ed25519_pk_to_curve25519_bad']).each do |recorded|
        assert_golden(recorded) { MixinBot.utils.ed25519_pk_to_curve25519(unhex(recorded['public_key'])) }
      end
    end

    def test_ed25519_sign
      @data['ed25519_sign'].each do |recorded|
        assert_golden(recorded) { MixinBot.utils.ed25519_sign(unhex(recorded['message']), unhex(recorded['signing_key'])) }
      end

      # signing keys of 63 and 65 bytes, then a nil and an Integer message
      [['a', 63], ['a', 65], [nil, 64], [123, 64]].zip(@data['ed25519_sign_bad']) do |(message, size), recorded|
        assert_equal size, recorded['signing_key'].size / 2
        assert_golden(recorded) { MixinBot.utils.ed25519_sign(message, unhex(recorded['signing_key'])) }
      end
    end

    def test_x25519
      @data['x25519'].each do |recorded|
        assert_golden(recorded) { MixinBot.utils.x25519(unhex(recorded['scalar']), unhex(recorded['point'])) }
      end
    end

    # low-order and non-canonical points, wrong sizes: the JOSE fallback decides
    def test_x25519_inputs_libsodium_refuses
      @data['x25519_odd'].each do |recorded|
        scalar = recorded['scalar'] && unhex(recorded['scalar'])
        point = recorded['point'] && unhex(recorded['point'])
        assert_golden(recorded) { MixinBot.utils.x25519(scalar, point) }
      end
    end

    def test_shared_public_key
      @data['shared_public_key'].each do |recorded|
        assert_golden(recorded) { MixinBot.utils.shared_public_key(unhex(recorded['key'])) }
      end
    end

    def test_sign
      @data['sign'].each do |recorded|
        assert_golden(recorded) { MixinBot.utils.sign(unhex(recorded['message']), key: unhex(recorded['key'])) }
      end
    end

    def test_multiply_keys
      @data['multiply_keys'].each do |recorded|
        assert_golden(recorded) do
          MixinBot.utils.multiply_keys(public_key: unhex(recorded['public_key']), private_key: unhex(recorded['private_key']))
        end
      end
    end

    def test_multiply_keys_inputs_libsodium_refuses
      @data['multiply_keys_odd'].each do |recorded|
        private_key = recorded['private_key'].is_a?(String) ? unhex(recorded['private_key']) : recorded['private_key']
        assert_golden(recorded) { MixinBot.utils.multiply_keys(public_key: unhex(recorded['public_key']), private_key:) }
      end
    end

    def test_derive_ghost_key
      @data['derive_ghost_key'].each do |recorded|
        private_key = unhex(recorded['private_key'])
        view_key = unhex(recorded['view_key'])
        spend_key = unhex(recorded['spend_key'])
        index = recorded['index']

        assert_golden(recorded['public']) { MixinBot.utils.derive_ghost_public_key(private_key, view_key, spend_key, index) }
        assert_golden(recorded['private']) { MixinBot.utils.derive_ghost_private_key(view_key, private_key, unhex(recorded['spend_seed']), index) }
      end
    end

    def test_derive_ghost_public_key_inputs_libsodium_refuses
      @data['derive_ghost_public_key_odd'].each do |recorded|
        assert_golden(recorded) do
          MixinBot.utils.derive_ghost_public_key(unhex(recorded['private_key']), unhex(recorded['view_key']), unhex(recorded['spend_key']), 3)
        end
      end
    end

    def test_configuration_key_conversion
      @data['configuration'].each do |recorded|
        config = MixinBot::Configuration.new(**configuration_options(recorded))

        assert_equal recorded['session_private_key_full'], HEX.call(config.session_private_key)
        assert_equal recorded['session_private_key_curve25519'], HEX.call(config.session_private_key_curve25519)
        server_curve_key = config.server_public_key_curve25519
        assert_equal recorded['server_public_key_curve25519'], server_curve_key && HEX.call(server_curve_key)
      end
    end

    def test_generate_shared_key_with_server
      @data['configuration'].each do |recorded|
        assert_equal recorded['shared_key_with_server'], HEX.call(MixinBot::API.new(**configuration_options(recorded)).generate_shared_key_with_server)
      end
    end

    def test_sign_safe_transaction
      @data['sign_safe_transaction'].each do |recorded|
        signed = SIGN_SAFE_TRANSACTION.bind_call(
          message_api,
          raw: recorded['raw'], utxos: recorded['utxos'].map(&:with_indifferent_access),
          request: { 'views' => recorded['views'] }, spend_key: recorded['spend_key']
        )
        assert_equal recorded['result'], signed, recorded['label']
      end
    end

    def test_generate_safe_keys_for_a_xin_recipient
      fixed_seed = unhex(@data['fixed_random_seed'])
      keys = with_singleton_methods(SecureRandom, random_bytes: ->(_n) { fixed_seed }) do
        message_api.generate_safe_keys([{ members: [@data['xin_member']], threshold: 1, mix_address: MixAddress.new(members: [@data['xin_member']], threshold: 1).address }])
      end

      assert_golden(@data['generate_safe_keys_xin'], GHOST_KEYS) { keys }
    end

    def test_request_or_generate_ghost_keys_for_a_xin_recipient
      mix_address = MixAddress.new(members: [@data['xin_member']], threshold: 1)
      fixed_seed = unhex(@data['fixed_random_seed'])

      keys = with_singleton_methods(SecureRandom, random_bytes: ->(_n) { fixed_seed }) do
        mix_address.request_or_generate_ghost_keys(2, api: message_api)
      end

      assert_golden(@data['request_or_generate_ghost_keys_xin'], GHOST_KEYS) { keys }
    end

    def test_decrypts_messages_encrypted_before_the_change
      @data['encrypted_messages'].each do |recorded|
        recorded['recipients'].each do |recipient|
          plaintext = message_api.decrypt_message(recorded['ciphertext'], sk: unhex(recipient['sk']), si: recipient['si'])
          assert_equal Base64.urlsafe_decode64(recorded['data']), Base64.urlsafe_decode64(plaintext), "#{recorded['label']}: #{recipient['si']}"
        end
      end
    end

    def test_decrypt_message_outcomes
      @data['decrypt_cases'].each do |recorded|
        assert_golden(recorded, AS_IS) { message_api.decrypt_message(recorded['data'], sk: unhex(recorded['sk']), si: recorded['si']) }
      end
    end

    def test_encrypt_message_errors
      message = @data['encrypted_messages'][0]
      sk = unhex(message['sk'])
      pk = unhex(message['pk'])
      session = message['sessions'][0]
      curve_key = Base64.urlsafe_encode64(unhex(session['public_key']), padding: false)
      sender_session = { 'session_id' => session['session_id'], 'public_key' => curve_key }

      args = {
        'sk too short' => ['aGk', [sender_session], { sk: "\0".b * 31, pk: }],
        'pk too short' => ['aGk', [sender_session], { sk:, pk: "\0".b * 31 }],
        'pk off curve' => ['aGk', [sender_session], { sk:, pk: unhex(@data['ed25519_pk_to_curve25519_bad'][2]['public_key']) }],
        'pk is the identity' => ['aGk', [sender_session], { sk:, pk: "\x01".b + ("\0".b * 31) }],
        'session key too short' => ['aGk', [{ 'session_id' => session['session_id'], 'public_key' => Base64.urlsafe_encode64("\0".b * 31, padding: false) }], { sk:, pk: }],
        'session key is u=1' => ['aGk', [{ 'session_id' => session['session_id'], 'public_key' => Base64.urlsafe_encode64([1].pack('C') + ("\0".b * 31), padding: false) }], { sk:, pk: }],
        'session key non-canonical' => ['aGk', [{ 'session_id' => session['session_id'], 'public_key' => Base64.urlsafe_encode64(unhex(@data['x25519_odd'][7]['point']), padding: false) }], { sk:, pk: }],
        'session key invalid base64' => ['aGk', [{ 'session_id' => session['session_id'], 'public_key' => '***' }], { sk:, pk: }],
        'session id too short' => ['aGk', [{ 'session_id' => 'abc', 'public_key' => curve_key }], { sk:, pk: }],
        'session missing key' => ['aGk', [{ 'session_id' => session['session_id'] }], { sk:, pk: }],
        'invalid data' => ['***', [sender_session], { sk:, pk: }]
      }

      @data['encrypt_errors'].each do |recorded|
        data, sessions, keys = args.fetch(recorded['label'])
        next assert_equal 129, Base64.urlsafe_decode64(message_api.encrypt_message(data, sessions, **keys)).bytesize if recorded['result']

        assert_golden(recorded, AS_IS) { message_api.encrypt_message(data, sessions, **keys) }
      end
    end

    # Cross-check in the other direction: what encrypt_message produces now is
    # read by decrypt_message as it was before the change (JOSE curve math, Integer arrays).
    def test_messages_encrypted_now_are_read_by_the_previous_implementation
      @data['encrypted_messages'].each do |recorded|
        ciphertext = message_api.encrypt_message(recorded['data'], sessions(recorded), sk: unhex(recorded['sk']), pk: unhex(recorded['pk']))

        recorded['recipients'].each do |recipient|
          plaintext = previous_decrypt_message(ciphertext, unhex(recipient['sk']), recipient['si'])
          assert_equal Base64.urlsafe_decode64(recorded['data']), Base64.urlsafe_decode64(plaintext), "#{recorded['label']}: #{recipient['si']}"
        end
      end
    end

    # The session count is a little-endian uint16; its high byte used to be ignored.
    def test_decrypts_a_message_addressed_to_256_sessions
      sender = @data['encrypted_messages'][0]
      first = sessions(sender)[0]
      filler = { 'session_id' => '00000000-0000-0000-0000-000000000000', 'public_key' => first['public_key'] }
      sessions = Array.new(255) { |i| filler.merge('session_id' => format('00000000-0000-0000-0000-%012d', i)) }
      sessions << first
      bob = sender['recipients'][0]
      decrypt = ->(data, si) { message_api.decrypt_message(data, sk: unhex(bob['sk']), si:) }

      ciphertext = message_api.encrypt_message('aGVsbG8', sessions, sk: unhex(sender['sk']), pk: unhex(sender['pk']))

      assert_equal 'aGVsbG8=', decrypt.call(ciphertext, bob['si']) # decrypt_message returns padded base64
      assert_equal '', decrypt.call(ciphertext, TEST_UID)
    end

    # A session slot that the payload cuts in two is skipped, where the
    # previous code raised from inside the UUID parser.
    def test_decrypt_message_ignores_a_slot_cut_short
      message = @data['encrypted_messages'][0]
      third_session = sessions(message)[0].merge('session_id' => CAROL_ID)
      bob = message['recipients'][0]
      decrypt = ->(data) { message_api.decrypt_message(data, sk: unhex(bob['sk']), si: CAROL_ID) }

      ciphertext = message_api.encrypt_message(message['data'], [*sessions(message), third_session], sk: unhex(message['sk']), pk: unhex(message['pk']))
      assert_equal Base64.urlsafe_decode64(message['data']), Base64.urlsafe_decode64(decrypt.call(ciphertext))

      # keep the header, two whole slots and 10 bytes of the third
      cut = Base64.urlsafe_encode64(Base64.urlsafe_decode64(ciphertext).byteslice(0, 35 + (2 * 64) + 10), padding: false)
      assert_equal '', decrypt.call(cut)
    end

    # After the recipient's slot the payload has to be whole: the previous
    # code raised NoMethodError for a nonce of under 12 bytes.
    def test_decrypt_message_rejects_a_payload_cut_after_the_recipients_slot
      message = @data['encrypted_messages'][0]
      bob = message['recipients'][0]
      ciphertext = message_api.encrypt_message(message['data'], sessions(message), sk: unhex(message['sk']), pk: unhex(message['pk']))

      # the header, both slots and 6 bytes of the GCM nonce
      cut = Base64.urlsafe_encode64(Base64.urlsafe_decode64(ciphertext).byteslice(0, 35 + (2 * 64) + 6), padding: false)

      error = assert_raises(::ArgumentError) { message_api.decrypt_message(cut, sk: unhex(bob['sk']), si: bob['si']) }
      assert_equal 'iv must be 12 bytes', error.message
    end

    # Anything libsodium accepts must not reach the pure-Ruby curve math.
    def test_valid_inputs_do_not_touch_the_ruby_curve_math
      refusing = ->(name) { ->(*_args) { raise "pure-Ruby JOSE curve math was called: #{name}" } }
      message = @data['encrypted_messages'][0]
      recipient = message['recipients'][0]
      signed = @data['sign_safe_transaction'][0]
      seed = unhex(@data['ed25519_keypair'][0]['seed'])
      peer = unhex(@data['multiply_keys'][0]['public_key'])
      xin = @data['xin_member']
      fixed_seed = unhex(@data['fixed_random_seed'])
      seed_random_bytes = ->(_n) { fixed_seed }

      with_singleton_methods(
        JOSE::JWA::Ed25519,
        keypair: refusing.call('Ed25519.keypair'), sign: refusing.call('Ed25519.sign'), pk_to_curve25519: refusing.call('Ed25519.pk_to_curve25519')
      ) do
        with_singleton_methods(JOSE::JWA::X25519, shared_secret: refusing.call('X25519.shared_secret')) do
          with_singleton_methods(JOSE::JWA::Edwards25519Point, stdbase: refusing.call('Edwards25519Point.stdbase')) do
            public_key, signing_key = MixinBot.utils.ed25519_keypair(seed)
            curve_key = MixinBot.utils.ed25519_pk_to_curve25519(public_key)
            MixinBot.utils.ed25519_sign('message', signing_key)
            MixinBot.utils.x25519(JOSE::JWA::Ed25519.secret_to_curve25519(seed), curve_key)
            MixinBot.utils.shared_public_key(signing_key)
            MixinBot.utils.sign('message', key: seed)
            MixinBot.utils.multiply_keys(public_key: peer, private_key: seed)
            MixinBot.utils.derive_ghost_public_key(seed, peer, public_key, 1)

            ciphertext = message_api.encrypt_message(message['data'], sessions(message), sk: unhex(message['sk']), pk: unhex(message['pk']))
            assert_equal Base64.urlsafe_decode64(message['data']), Base64.urlsafe_decode64(message_api.decrypt_message(ciphertext, sk: unhex(recipient['sk']), si: recipient['si']))

            SIGN_SAFE_TRANSACTION.bind_call(
              message_api,
              raw: signed['raw'], utxos: signed['utxos'].map(&:with_indifferent_access),
              request: { 'views' => signed['views'] }, spend_key: signed['spend_key']
            )
            with_singleton_methods(SecureRandom, random_bytes: seed_random_bytes) do
              MixAddress.new(members: [xin], threshold: 1).request_or_generate_ghost_keys(1, api: message_api)
            end
            message_api.generate_shared_key_with_server
            message_api.encrypt_tip_pin(signing_key, 'TIP:VERIFY:', '123')
          end
        end
      end
    end

    # Beyond the fixture: the point arithmetic against JOSE on random inputs.
    # The scalar decomposition behind the libsodium calls holds below 2**254,
    # which covers every scalar the gem passes (reduced modulo L, L < 2**253);
    # wider ones are refused here and reach the JOSE code.
    def test_point_arithmetic_matches_jose_on_random_inputs
      sodium = MixinBot::Utils.const_get(:Sodium)
      rng = Random.new(20_251_205)
      base = JOSE::JWA::Edwards25519Point.stdbase
      scalar = -> { rng.bytes(32).unpack1('H*').to_i(16) >> 2 }

      8.times do |i|
        a = scalar.call
        point = (base * scalar.call).encode
        other = (base * scalar.call).encode

        assert_equal (base * a).encode, sodium.ed25519_base_mult(a), "base mult #{i}"
        assert_equal (base.decode(point) * a).encode, sodium.ed25519_point_mult(point, a), "point mult #{i}"
        assert_equal (base.decode(point) + base.decode(other)).encode, sodium.ed25519_add(point, other), "add #{i}"
      end

      assert_equal (base * ((1 << 254) - 1)).encode, sodium.ed25519_base_mult((1 << 254) - 1)
      assert_equal (base * JOSE::JWA::Edwards25519Point::L).encode, sodium.ed25519_base_mult(JOSE::JWA::Edwards25519Point::L)
      assert_nil sodium.ed25519_base_mult(1 << 254)
      assert_nil sodium.ed25519_base_mult(-1)
      assert_nil sodium.ed25519_point_mult((base * 7).encode, 1 << 254)
      assert_equal (base * 0).encode, sodium.ed25519_base_mult(0)
      assert_nil sodium.ed25519_add("\0".b * 32, "\0".b * 32)
    end

    # The noclamp multiplications refuse a product that is the identity, which
    # is what a scalar that is a multiple of L multiplies to; the gem answers
    # those itself rather than falling back to the pure-Ruby curve math.
    def test_a_zero_scalar_multiplies_to_the_identity
      sodium = MixinBot::Utils.const_get(:Sodium)
      base = JOSE::JWA::Edwards25519Point.stdbase
      order = JOSE::JWA::Edwards25519Point::L
      point = (base * 12_345).encode
      identity = (base * 0).encode

      [0, order, 2 * order].each do |scalar|
        assert_equal identity, sodium.ed25519_base_mult(scalar), "base mult #{scalar}"
        assert_equal identity, sodium.ed25519_point_mult(point, scalar), "point mult #{scalar}"
      end

      # a point libsodium does not multiply stays refused, zero scalar or not
      assert_nil sodium.ed25519_point_mult("\0".b * 32, 0)
      assert_nil sodium.ed25519_point_mult("\0".b * 32, order)
    end

    # +other_is_valid+ is for a point the gem produced itself: only the first
    # operand is checked, and a low-order one is still refused.
    def test_ed25519_add_trusts_a_point_the_gem_produced
      sodium = MixinBot::Utils.const_get(:Sodium)
      base = JOSE::JWA::Edwards25519Point.stdbase
      point = (base * 12_345).encode
      other = (base * 67_890).encode

      assert_equal (base.decode(point) + base.decode(other)).encode, sodium.ed25519_add(point, other, other_is_valid: true)
      assert_nil sodium.ed25519_add("\0".b * 32, other, other_is_valid: true)

      # the identity, which ed25519_base_mult returns for a zero scalar, adds as the identity
      identity = sodium.ed25519_base_mult(0)
      assert_equal point, sodium.ed25519_add(point, identity, other_is_valid: true)
    end

    private

    def unhex(string)
      [string].pack('H*')
    end

    def sessions(recorded)
      recorded['sessions'].map { |s| { 'session_id' => s['session_id'], 'public_key' => Base64.urlsafe_encode64(unhex(s['public_key']), padding: false) } }
    end

    # Replaces singleton methods for the duration of the block, as the
    # offline stubs in test_helper do.
    def with_singleton_methods(target, **replacements)
      originals = replacements.keys.to_h { |name| [name, target.method(name)] }
      replacements.each { |name, replacement| target.define_singleton_method(name, replacement) }
      yield
    ensure
      originals&.each { |name, method| target.define_singleton_method(name, method) }
    end

    # Asserts that the block yields the recorded result, or raises the recorded error with the same message.
    def assert_golden(recorded, encode = HEX)
      actual =
        begin
          { 'result' => encode.call(yield) }
        rescue StandardError => e
          { 'error' => e.class.name, 'message' => e.message }
        end

      expected = recorded.slice('result') if recorded.key?('result')
      expected ||= recorded.slice('error', 'message')
      assert_equal expected, actual, recorded.to_s[0, 160]
    end

    def configuration_options(recorded)
      {
        app_id: TEST_UID, session_id: TEST_UID_2, session_private_key: recorded['session_private_key'],
        server_public_key: if recorded['server_public_key_format'] == 'hex'
                             recorded['server_public_key']
                           else
                             Base64.urlsafe_encode64(unhex(recorded['server_public_key']), padding: false)
                           end
      }
    end

    def message_api
      @message_api ||= MixinBot::API.new(**configuration_options(@data['configuration'][0]))
    end

    # decrypt_message as it was at 38826ca.
    def previous_decrypt_message(data, secret, session_id)
      bytes = Base64.urlsafe_decode64(data).bytes
      size = 16 + 48
      return '' if bytes.size < 1 + 2 + 32 + size + 12

      session_length = bytes[1...3].pack('v*').unpack1('C*')
      prefix_size = 35 + (session_length * size)

      i = 35
      key = ''
      while i < prefix_size
        uuid = MixinBot::UUID.new(raw: bytes[i...(i + 16)].pack('C*')).unpacked
        if uuid == session_id
          aes_key = JOSE::JWA::X25519.shared_secret(bytes[3...35].pack('C*'), JOSE::JWA::Ed25519.secret_to_curve25519(secret))
          iv = bytes[(i + 16)...(i + 32)].pack('C*')
          encrypted_key = bytes[(i + 32)...(i + size)].pack('C*')

          decrypter = OpenSSL::Cipher.new('AES-256-CBC').decrypt
          decrypter.iv = iv
          decrypter.key = aes_key
          key = decrypter.update(encrypted_key)[...16]
          break
        end
        i += size
      end

      return '' unless key.size == 16

      decrypter = OpenSSL::Cipher.new('AES-128-GCM').decrypt
      decrypter.key = key
      decrypter.iv = bytes[prefix_size...(prefix_size + 12)].pack('C*')
      decrypter.auth_tag = bytes.last(16).pack('C*')
      decrypted = decrypter.update(bytes[(prefix_size + 12)...-16].pack('C*'))
      decrypter.final

      Base64.urlsafe_encode64 decrypted
    end
  end
end
