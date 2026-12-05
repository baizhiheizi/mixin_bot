# frozen_string_literal: true

require 'test_helper'
require 'json'

module MixinBot
  # Wire bytes and decoded transactions captured from the Array-of-Integers
  # codec (fixtures/transactions/golden_encodes.json): the binary String codec
  # must reproduce both, and cut-short input must fail instead of decoding.
  class TestTransactionGolden < Minitest::Test
    FIXTURE = File.expand_path('../fixtures/transactions/golden_encodes.json', __dir__)
    CASES = JSON.parse(File.read(FIXTURE))['cases'].freeze
    CHAIN = '43d61dcde413450d80b8101d5e90335743d61dcde413450d80b8101d5e903357'

    def test_encodes_match_the_captured_wire_bytes
      CASES.each do |kase|
        attributes = restore_transaction(kase['tx'])
        attributes[:version] = 4 if kase['label'] == 'genesis+deposit+mint'
        raw = MixinBot::Transaction.new(**attributes).encode.hex

        assert_equal legacy_raw(kase), raw, kase['label']
      end
    end

    def test_decodes_match_the_captured_transactions
      CASES.reject { |kase| kase['decoded'].is_a?(Hash) }.each do |kase|
        actual = JSON.parse(json(MixinBot::Transaction.new(hex: kase['raw']).decode))
        expected = JSON.parse(kase['decoded'])
        if kase.dig('tx', 'version') == 5
          # v5 now returns the Kernel transaction ID; covered by the official fixture.
          actual.delete('hash')
          expected.delete('hash')
        end
        assert_equal expected, actual, kase['label']
      end
    end

    def test_decodes_deposit_and_mint_inputs
      # The Array-based decoder raised NoMethodError (Array#unpack1) on this shape.
      kase = CASES.find { |c| c['label'] == 'genesis+deposit+mint' }
      inputs = MixinBot::Transaction.new(hex: legacy_raw(kase)).decode.inputs

      assert_equal '7777', inputs[0]['genesis']
      assert_equal({ 'chain' => CHAIN, 'asset' => 'a1b2', 'transaction' => 'cc' * 8, 'index' => 2**63, 'amount' => 12_345 },
                   inputs[0]['deposit'])
      assert_equal({ 'group' => 'dd' * 3, 'batch' => 9, 'amount' => 123_456_789 }, inputs[0]['mint'])
      assert_equal({ 'batch' => 0, 'amount' => 0 }, inputs[1]['mint'])
      assert_equal({ 'chain' => CHAIN, 'asset' => 'ee' * 32, 'transaction' => '', 'index' => 1, 'amount' => 0 },
                   inputs[2]['deposit'])
    end

    def test_cut_short_raw_raises_instead_of_decoding_short_values
      signed = CASES.find { |c| c['label'] == 'signed' }['raw']

      (0...signed.length).step(2) do |cut|
        error = assert_raises(MixinBot::ArgumentError, "raw cut to #{cut / 2} bytes") do
          MixinBot::Transaction.new(hex: signed[0, cut]).decode
        end

        assert_match(/\Anot enough bytes: need \d+ at \d+, have \d+\z/, error.message)
      end
    end

    def test_bytes_after_the_signatures_are_still_ignored
      signed = CASES.find { |c| c['label'] == 'signed' }['raw']
      decoded = MixinBot::Transaction.new(hex: signed).decode.to_h

      # hash covers the whole raw, so it is the only field that differs
      assert_equal decoded.except(:hash), MixinBot::Transaction.new(hex: "#{signed}ffff").decode.to_h.except(:hash)
    end

    def test_extra_keeps_its_bytes_and_the_buffer_stays_binary
      kase = CASES.find { |c| c['label'] == 'plain' }
      raw = MixinBot::Transaction.new(**restore_transaction(kase['tx'])).encode.hex
      extra = MixinBot::Transaction.new(hex: raw).decode.extra

      assert_equal Encoding::ASCII_8BIT, extra.encoding
      assert_equal 'memo 中文'.b, extra
    end

    private

    def legacy_raw(kase)
      raw = kase.fetch('raw')
      kase['label'] == 'genesis+deposit+mint' ? "77770004#{raw[8..]}" : raw
    end

    # The decoded extra is ASCII-8BIT; the fixture stores it as text.
    def json(transaction)
      hash = transaction.to_h
      hash[:extra] = hash[:extra].dup.force_encoding(Encoding::UTF_8)
      JSON.generate(hash)
    end

    # JSON turns the top-level keys and the Integer signature key indexes into Strings.
    def restore_transaction(attributes)
      attributes = attributes.transform_keys(&:to_sym)
      (attributes[:signatures] || []).each { |signature| signature.transform_keys! { |key| Integer(key) } }
      attributes
    end
  end
end
