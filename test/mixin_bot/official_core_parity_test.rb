# frozen_string_literal: true

require 'test_helper'
require 'mvm'

module MixinBot
  class OfficialCoreParityTest < Minitest::Test
    include WebMock::API

    VECTORS = JSON.parse(File.read(File.expand_path('../fixtures/golden/official_core.json', __dir__))).freeze
    MEMBER = 'aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee'
    XIN_ID = 'c94ac88f-4671-3976-b60a-09064f1811e8'

    def test_large_amount_is_preserved_in_signed_bytes_and_transaction_id
      tx = decode('large_raw')
      assert_equal '99999999.99999999', tx.outputs.first.fetch('amount')
      utxo = {
        'transaction_hash' => tx.inputs.first.fetch('hash'),
        'output_index' => tx.inputs.first.fetch('index'),
        'keys' => tx.outputs.first.fetch('keys')
      }

      signed = SIGN_SAFE_TRANSACTION.bind_call(
        MixinBot.api,
        raw: tx.hex.upcase,
        utxos: [utxo],
        request: { 'views' => [VECTORS.fetch('view')] },
        spend_key: VECTORS.fetch('spend_seed')
      )

      assert_equal VECTORS.fetch('large_signed'), signed
      assert_equal VECTORS.fetch('large_hash'), tx.hash
      assert_equal tx.hash, decode('large_signed').hash
    end

    def test_signing_rejects_noncanonical_v5_amount
      raw = VECTORS.fetch('large_raw').sub('00072386f26fc0ffff', '0008002386f26fc0ffff')
      refute_equal VECTORS.fetch('large_raw'), raw

      error = assert_raises(MixinBot::ArgumentError) do
        SIGN_SAFE_TRANSACTION.bind_call(MixinBot.api, raw:, utxos: [], request: {}, spend_key: VECTORS.fetch('spend_seed'))
      end
      assert_equal 'non-canonical transaction amount', error.message
    end

    def test_v5_withdrawal_builder_preserves_destination_and_tag
      raw = VECTORS.fetch('withdrawal')
      tx = decode('withdrawal')
      utxo = { asset: tx.asset, transaction_hash: tx.inputs.first.fetch('hash'), output_index: 0, amount: '1' }
      recipient = { destination: 'destination', tag: 'tag-42', amount: '1.000000009' }
      built = MixinBot.api.build_safe_transaction(utxos: [utxo], receivers: [recipient])

      assert_equal raw, MixinBot.utils.encode_raw_transaction(built)
      assert_equal({ 'address' => 'destination', 'tag' => 'tag-42' }, tx.outputs.first.fetch('withdrawal'))
    end

    def test_v5_deposit_and_mint_round_trip
      tx = decode('deposit_mint')
      expected_deposit = {
        'chain' => 'ab' * 32, 'asset' => 'asset-key', 'transaction' => 'external-tx', 'index' => 1 << 63, 'amount' => '1.23456789'
      }
      assert_equal expected_deposit, tx.inputs.first.fetch('deposit')
      assert_equal({ 'group' => 'group', 'batch' => 5, 'amount' => '0' }, tx.inputs.last.fetch('mint'))
      assert_equal VECTORS.fetch('deposit_mint'), tx.encode.hex
    end

    def test_v5_aggregate_uses_sparse_mask_and_validates_framing
      tx = decode('aggregate')
      assert_equal [0, 40], tx.aggregated.fetch('signers')
      assert_equal VECTORS.fetch('aggregate'), tx.encode.hex
      assert_raises(MixinBot::ArgumentError) { MixinBot.utils.decode_raw_transaction("#{tx.hex}ff") }
      tx.aggregated['signers'] = [0, 0]
      assert_raises(MixinBot::ArgumentError) { tx.encode }
    end

    def test_xin_ghost_keys_against_go_and_recipient_recovery
      address = MixAddress.new(members: [VECTORS.fetch('xin')], threshold: 1)
      api = MixinBot.api
      with_singleton_methods(SecureRandom, random_bytes: ->(size) { "\x07".b * size }) do
        VECTORS.fetch('ghost').each do |index, key|
          index = Integer(index)
          ghost = address.request_or_generate_ghost_keys(index, api:)
          assert_equal VECTORS.fetch('ghost_mask'), ghost.fetch('mask')
          assert_equal [key], ghost.fetch('keys')

          private_key = MixinBot.utils.derive_ghost_private_key(
            [ghost.fetch('mask')].pack('H*'), unpack('private_view'), unpack('spend'), index
          )
          assert_equal key, MixinBot.utils.shared_public_key(private_key).unpack1('H*')
        end
        keys = api.generate_safe_keys([{ mix_address: address.address, members: address.xin_members }])
        assert_equal [VECTORS.fetch('ghost').fetch('0')], keys.first.fetch('keys')
      end
    end

    def test_paid_storage_uses_official_address_and_supports_large_extra
      api = MixinBot.api
      utxo = { asset_id: XIN_ID, transaction_hash: 'cd' * 32, output_index: 0, amount: '0.0001' }
      extra = 'x' * 513
      recipient = MixAddress.new(members: [MainAddress::STORAGE_ADDRESS], threshold: 64)
      assert_equal VECTORS.fetch('storage_mix'), recipient.address

      with_singleton_methods(api, build_utxos: ->(**) { [utxo] }) do
        tx = api.build_object_transaction(extra)
        assert_equal extra, MixinBot.utils.decode_raw_transaction(MixinBot.utils.encode_raw_transaction(tx)).fetch(:extra)
        assert_equal 'fffe40', tx.fetch(:outputs).first.fetch(:script)
      end

      general_limit = assert_raises(MixinBot::ArgumentError) do
        api.build_safe_transaction(utxos: [utxo], receivers: [{ destination: 'test', amount: '0.0001' }], extra:)
      end
      assert_equal 'extra exceeds general transaction limit (256 bytes)', general_limit.message

      paid_limit = assert_raises(MixinBot::ArgumentError) do
        api.build_safe_transaction(
          utxos: [utxo], receivers: [{ members: recipient.xin_members, threshold: 64, amount: '0.0001' }],
          extra: 'x' * 1025
        )
      end
      assert_equal 'extra exceeds paid storage capacity', paid_limit.message
    end

    def test_single_transaction_verification_posts_once
      request = stub_request(:post, 'https://api.mixin.one/safe/transaction/requests')
                .to_return(status: 200, body: '{"data":[]}', headers: { 'Content-Type' => 'application/json' })
      MixinBot.api.verify_raw_transaction([{ request_id: MEMBER, raw: VECTORS.fetch('large_raw') }])

      assert_requested request, times: 1
    end

    def test_mixin_invoice_against_go
      recipient = MixAddress.new(members: [MEMBER], threshold: 1)
      entry = InvoiceEntry.new(trace_id: MEMBER, asset_id: XIN_ID, amount: '1', extra: '')
      assert_equal VECTORS.fetch('invoice'), Invoice.new(recipient:, entries: [entry]).address
      assert_equal BigDecimal('1'), Invoice.new(address: VECTORS.fetch('invoice')).entries.first.amount

      entry.index_references = [0]
      assert_raises(InvalidInvoiceFormatError) { Invoice.new(recipient:, entries: [entry]) }
    end

    def test_nfo_zero_against_node
      nfo = Nfo.new(collection: '4d6d5171-de60-4dfa-bbca-8072b2df87d8', token: 0, extra: 'ab' * 32)
      nfo.mint_memo
      assert_equal VECTORS.fetch('nfo_hex'), nfo.hex
      assert_equal VECTORS.fetch('nfo_id'), nfo.unique_token_id
      assert_equal 0, Nfo.new(hex: nfo.hex).decode.token
    end

    def test_reads_go_ciphertexts_and_rejects_an_unknown_version
      api = MixinBot.api
      keys = { si: VECTORS.fetch('message_session'), sk: unpack('message_seed') }
      assert_equal 'YQ==', api.decrypt_message(VECTORS.fetch('message'), **keys)
      assert_equal '', api.decrypt_message(VECTORS.fetch('message_empty'), **keys)

      corrupted = Base64.urlsafe_decode64(VECTORS.fetch('message'))
      corrupted.setbyte(0, 2)
      assert_raises(MixinBot::DecryptionError) { api.decrypt_message(Base64.urlsafe_encode64(corrupted), **keys) }
      assert_raises(MixinBot::ArgumentError) { api.encrypt_message('YQ', []) }
      assert_raises(MixinBot::ArgumentError) { api.encrypt_message('YQ', Array.new(65_536)) }
    end

    def test_rejects_wrapped_key_with_bad_padding_even_when_payload_authenticates
      api = MixinBot.api
      keys = { si: VECTORS.fetch('message_session'), sk: unpack('message_seed') }
      message = Base64.urlsafe_decode64(VECTORS.fetch('message'))
      secret = JOSE::JWA::Ed25519.secret_to_curve25519(keys.fetch(:sk))
      shared = MixinBot.utils.x25519(secret, message.byteslice(3, 32))
      iv = message.byteslice(51, 16)

      decrypt = OpenSSL::Cipher.new('AES-256-CBC').decrypt
      decrypt.padding = 0
      decrypt.key = shared
      decrypt.iv = iv
      wrapped_key = decrypt.update(message.byteslice(67, 32)) + decrypt.final
      wrapped_key.setbyte(31, 0)

      encrypt = OpenSSL::Cipher.new('AES-256-CBC').encrypt
      encrypt.padding = 0
      encrypt.key = shared
      encrypt.iv = iv
      message[67, 32] = encrypt.update(wrapped_key) + encrypt.final
      bad_padding = assert_raises(MixinBot::DecryptionError) { api.decrypt_message(Base64.urlsafe_encode64(message), **keys) }

      message = Base64.urlsafe_decode64(VECTORS.fetch('message'))
      message.setbyte(-1, message.getbyte(-1) ^ 1)
      bad_tag = assert_raises(MixinBot::DecryptionError) { api.decrypt_message(Base64.urlsafe_encode64(message), **keys) }
      assert_equal bad_tag.message, bad_padding.message
      assert_kind_of OpenSSL::Cipher::CipherError, bad_tag.cause
    end

    def test_decrypt_message_failures_are_rescuable_as_mixin_bot_error
      api = MixinBot.api
      keys = { si: VECTORS.fetch('message_session'), sk: unpack('message_seed') }
      message = Base64.urlsafe_decode64(VECTORS.fetch('message'))

      bad_version = message.dup
      bad_version.setbyte(0, 2)
      bad_tag = message.dup
      bad_tag.setbyte(-1, bad_tag.getbyte(-1) ^ 1)

      cases = {
        'another session' => -> { api.decrypt_message(VECTORS.fetch('message'), **keys, si: XIN_ID) },
        'bad version byte' => -> { api.decrypt_message(Base64.urlsafe_encode64(bad_version), **keys) },
        'truncated payload' => -> { api.decrypt_message(Base64.urlsafe_encode64(message.byteslice(0, 40)), **keys) },
        'bad GCM tag' => -> { api.decrypt_message(Base64.urlsafe_encode64(bad_tag), **keys) },
        'invalid base64' => -> { api.decrypt_message('***', **keys) }
      }
      cases.each do |label, decrypt|
        error = assert_raises(MixinBot::DecryptionError, label, &decrypt)

        assert_kind_of MixinBot::Error, error, label
        assert_kind_of MixinBot::ArgumentError, error, label
        refute MixinBot.retryable?(error), label
      end
    end

    def test_argument_error_failures_are_rescuable_as_mixin_bot_error
      assert_kind_of MixinBot::Error, assert_raises(MixinBot::ArgumentError) { MixinBot::Utils::Cursor.new(''.b).read_uint8 }
      assert_kind_of MixinBot::Error,
                     assert_raises(MixinBot::ArgumentError) { MixinBot.utils.decode_raw_transaction('ff') }
      assert_kind_of MixinBot::Error, assert_raises(MixinBot::ArgumentError) { MVM::Registry.decode_users(''.b) }
      refute_kind_of ::ArgumentError, MixinBot::ArgumentError.new('x')
    end

    def test_pin_uses_distinct_uint64_fields_and_go_ciphertext_can_be_read
      api = MixinBot::API.new(session_private_key: VECTORS.fetch('pin_seed'), server_public_key: VECTORS.fetch('pin_server'))
      iterator = (1 << 40) + 123
      go_message = api.decrypt_pin(VECTORS.fetch('pin'))
      assert_equal ['aabbcc', iterator], [go_message.byteslice(0, 3).unpack1('H*'), go_message.unpack1('Q<', offset: 11)]

      now = Time.at(1_800_000_000)
      with_singleton_methods(Time, now: -> { now }) do
        pin = api.decrypt_pin(api.encrypt_pin('123456', iterator:))
        assert_equal '123456', pin.byteslice(0, 6)
        assert_equal [now.to_i, iterator], pin.byteslice(-16, 16).unpack('Q<2')

        tip_key = 'aabb' * 20
        tip = api.decrypt_pin(api.encrypt_pin(tip_key, iterator: iterator + 1))
        assert_equal tip_key, tip.byteslice(0, 40).unpack1('H*')
        assert_raises(MixinBot::ArgumentError) { api.encrypt_pin('abcdef') }
        assert_raises(MixinBot::ArgumentError) { api.encrypt_pin('a1b2c3') }

        iterators = Array.new(2) { api.decrypt_pin(api.encrypt_pin('123456')).byteslice(-8, 8).unpack1('Q<') }
        assert_equal iterators.first + 1, iterators.last
      end
    end

    private

    def decode(name)
      Transaction.new(hex: VECTORS.fetch(name)).decode
    end

    def unpack(name)
      [VECTORS.fetch(name)].pack('H*')
    end
  end
end
