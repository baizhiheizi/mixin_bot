# frozen_string_literal: true

require 'test_helper'
require 'timeout'

module MixinBot
  # Binary codec primitives: the pack_*/unpack_* String helpers, the Array
  # encode_*/decode_* helpers they back, and the bounds-checked Cursor.
  class TestBinaryCodec < Minitest::Test
    # Every width edge, plus values that overflow the fixed-width encoders.
    VALUES = [0, 1, 127, 128, 255, 256, 65_535, 65_536, (2**31), ((2**32) - 1), ((2**63) - 1), ((2**64) - 1), (2**64), ((2**128) + 7), -1, -255].freeze
    WIDTHS = [16, 32, 64].freeze

    def test_pack_uint_is_big_endian_and_encode_uint_is_its_array_form
      {
        16 => { 0 => [0, 0], 300 => [1, 44], 65_535 => [255, 255], 65_536 => [0, 0], 150_000_000 => [209, 128], -1 => [255, 255] },
        32 => { 0 => [0, 0, 0, 0], 65_536 => [0, 1, 0, 0], 150_000_000 => [8, 240, 209, 128], -255 => [255, 255, 255, 1] },
        64 => { 0 => [0] * 8, 2**63 => [128, 0, 0, 0, 0, 0, 0, 0], 2**64 => [0] * 8, -1 => [255] * 8 }
      }.each do |bits, vectors|
        vectors.each do |value, bytes|
          assert_equal bytes, MixinBot.utils.public_send(:"encode_uint#{bits}", value), "encode_uint#{bits}(#{value})"
          assert_equal bytes.pack('C*'), MixinBot.utils.public_send(:"pack_uint#{bits}", value), "pack_uint#{bits}(#{value})"
        end
      end
    end

    def test_encode_uint_matches_pack_uint_for_every_edge
      WIDTHS.each do |bits|
        VALUES.each do |value|
          packed = MixinBot.utils.public_send(:"pack_uint#{bits}", value)

          assert_equal bits / 8, packed.bytesize, "pack_uint#{bits}(#{value})"
          assert_equal Encoding::ASCII_8BIT, packed.encoding
          assert_equal packed.bytes, MixinBot.utils.public_send(:"encode_uint#{bits}", value), "encode_uint#{bits}(#{value})"
        end
      end
    end

    def test_unpack_reads_what_pack_writes
      {
        16 => :unpack_uint16,
        32 => :unpack_uint32,
        64 => :unpack_uint64
      }.each do |bits, reader|
        [0, 0x0123_4567_89AB_CDEF & ((1 << bits) - 1), (1 << bits) - 1].each do |value|
          packed = MixinBot.utils.public_send(:"pack_uint#{bits}", value)

          assert_equal value, MixinBot.utils.public_send(reader, packed), "#{reader}(#{value})"
        end
      end

      assert_equal 0x08F0, MixinBot.utils.unpack_uint16("\x08\xF0".b)
      assert_equal 150_000_000, MixinBot.utils.unpack_uint32("\x08\xF0\xD1\x80".b)
      assert_equal 2**63, MixinBot.utils.unpack_uint64("\x80\x00\x00\x00\x00\x00\x00\x00".b)
    end

    def test_unpack_reads_the_leading_bytes_and_returns_nil_when_short
      assert_equal 0x08F0, MixinBot.utils.unpack_uint16("\x08\xF0\xD1\x80".b)
      assert_nil MixinBot.utils.unpack_uint16("\x08".b)
      assert_nil MixinBot.utils.unpack_uint64(''.b)
    end

    def test_pack_int_is_minimal_big_endian_and_encode_int_is_its_array_form
      {
        0 => [0], 1 => [1], 127 => [127], 128 => [128], 255 => [255], 256 => [1, 0], 150_000_000 => [8, 240, 209, 128],
        (2**128) + 7 => [1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 7]
      }.each do |value, bytes|
        assert_equal bytes.pack('C*'), MixinBot.utils.pack_int(value), "pack_int(#{value})"
        assert_equal bytes, MixinBot.utils.encode_int(value), "encode_int(#{value})"
      end

      assert_equal [8, 240, 209, 128], MixinBot.utils.bytes_of('150000000')
    end

    def test_unpack_int_reads_every_byte
      assert_equal 0, MixinBot.utils.unpack_int(''.b)
      assert_equal 150_000_000, MixinBot.utils.unpack_int("\x08\xF0\xD1\x80".b)
      assert_equal 2**64, MixinBot.utils.unpack_int("\x01#{"\x00".b * 8}".b)

      VALUES.reject(&:negative?).each do |value|
        assert_equal value, MixinBot.utils.unpack_int(MixinBot.utils.pack_int(value))
      end
    end

    def test_encode_int_rejects_negative_integers_instead_of_looping_forever
      [-1, -255, -2**64].each do |value|
        # The Array-based loop never terminated on a negative Integer.
        error = Timeout.timeout(5) { assert_raises(MixinBot::ArgumentError) { MixinBot.utils.encode_int(value) } }

        assert_equal "not non-negative integer #{value}", error.message
        assert_equal error.message, assert_raises(MixinBot::ArgumentError) { MixinBot.utils.pack_int(value) }.message
      end
    end

    def test_pack_and_unpack_reject_arguments_of_the_wrong_type
      ['1', 1.5, nil].each do |value|
        assert_raises(MixinBot::ArgumentError) { MixinBot.utils.pack_uint16(value) }
        assert_raises(MixinBot::ArgumentError) { MixinBot.utils.encode_uint32(value) }
        assert_raises(MixinBot::ArgumentError) { MixinBot.utils.pack_int(value) }
      end

      [[8, 240], nil].each do |value|
        assert_raises(MixinBot::ArgumentError) { MixinBot.utils.unpack_uint16(value) }
        assert_raises(MixinBot::ArgumentError) { MixinBot.utils.unpack_int(value) }
      end
    end

    def test_array_helpers_keep_their_array_contracts
      assert_equal [8, 240], MixinBot.utils.encode_uint16(0x08F0)
      assert_equal 0x08F0, MixinBot.utils.decode_uint16([8, 240])
      assert_equal 150_000_000, MixinBot.utils.decode_int([8, 240, 209, 128])
      assert_equal 2**63, MixinBot.utils.decode_uint64([128, 0, 0, 0, 0, 0, 0, 0])
      assert_raises(MixinBot::ArgumentError) { MixinBot.utils.decode_uint16("\x08\xF0".b) }
    end

    def test_cursor_reads_fields_in_order
      cursor = MixinBot::Utils::Cursor.new("\x08\xF0\x00\x04test\x07\x00\x00\x00\x07\x00\x00\x00\x00\x00\x00\x00\x07\x80".b)

      assert_equal 0x08F0, cursor.read_uint16
      assert_equal 4, cursor.read_uint16
      assert_equal 'test', cursor.read(4)
      assert_equal 7, cursor.read_uint8
      assert_equal 7, cursor.read_uint32
      assert_equal 7, cursor.read_uint64
      assert_equal 0x80, cursor.read_int(1)

      assert_equal 22, cursor.pos
      assert_equal 0, cursor.size
      assert cursor.empty?
    end

    def test_cursor_read_int_handles_wide_values_and_zero_length
      cursor = MixinBot::Utils::Cursor.new("\x01#{"\x00".b * 8}\x00\x05".b)

      assert_equal 2**64, cursor.read_int(9)
      assert_equal 0, cursor.read_int(0)
      assert_equal 5, cursor.read_int(2)
    end

    def test_cursor_reads_unsigned_and_wide_fields_at_nonzero_offsets
      cursor = MixinBot::Utils::Cursor.new("a#{"\xff".b * 8}\0#{"\xff".b * 127}z".b, 1)
      assert_equal (2**64) - 1, cursor.read_int(8)
      assert_raises(MixinBot::ArgumentError) { cursor.read_int(130) }
      assert_equal (2**1016) - 1, cursor.read_int(128)
      assert_equal 'z', cursor.read(1)
    end

    def test_cursor_peek_does_not_advance_and_never_raises
      cursor = MixinBot::Utils::Cursor.new("\x00\x00\x01".b)

      assert_equal "\x00\x00".b, cursor.peek(2)
      assert_equal "\x00\x00\x01".b, cursor.peek(8)
      assert_equal 0, cursor.pos

      assert_equal "\x00\x00".b, cursor.read(2)

      assert_equal "\x01".b, cursor.peek(2)
      assert_equal 1, cursor.size
      refute cursor.empty?
    end

    def test_cursor_starts_at_the_given_offset_and_leaves_the_input_untouched
      input = +'abcdef'.b
      cursor = MixinBot::Utils::Cursor.new(input, 3)

      assert_equal 'def', cursor.read(3)

      assert_equal 0, cursor.size
      assert_equal 'abcdef', input
    end

    def test_cursor_raises_when_a_field_is_cut_short_and_keeps_its_position
      cursor = MixinBot::Utils::Cursor.new("\x08\xF0\x00".b)

      assert_equal 0x08F0, cursor.read_uint16

      error = assert_raises(MixinBot::ArgumentError) { cursor.read(2) }

      assert_equal 'not enough bytes: need 2 at 2, have 1', error.message
      assert_equal 2, cursor.pos

      assert_raises(MixinBot::ArgumentError) { cursor.read_uint16 }
      assert_raises(MixinBot::ArgumentError) { cursor.read_uint32 }
      assert_raises(MixinBot::ArgumentError) { cursor.read_uint64 }
      assert_raises(MixinBot::ArgumentError) { cursor.read_int(2) }
      assert_raises(MixinBot::ArgumentError) { cursor.read(-1) }

      assert_equal "\x00".b, cursor.read(1)

      assert_raises(MixinBot::ArgumentError) { MixinBot::Utils::Cursor.new(''.b).read_uint8 }
    end

    def test_cursor_yields_binary_slices_whatever_the_input_encoding
      assert_equal Encoding::ASCII_8BIT, MixinBot::Utils::Cursor.new("\xE4\xB8".b).read(2).encoding

      # "中" is E4 B8 AD in UTF-8: a non-binary input reads the same bytes as binary slices
      assert_equal 0xE4B8, MixinBot::Utils::Cursor.new('中文').read_uint16

      slice = MixinBot::Utils::Cursor.new('中文').read(3)

      assert_equal Encoding::ASCII_8BIT, slice.encoding
      assert_equal '中'.b, slice
      assert_equal '中'.b, MixinBot::Utils::Cursor.new('中文').peek(3)
    end
  end
end
