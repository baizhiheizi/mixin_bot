# frozen_string_literal: true

module MixinBot
  module Crypto
    # Pure-Ruby implementation of the BLAKE3 cryptographic hash function
    # (v1.0 default hash mode, 32-byte digest).
    module Blake3
      IV = [
        0x6A09E667, 0xBB67AE85, 0x3C6EF372, 0xA54FF53A,
        0x510E527F, 0x9B05688C, 0x1F83D9AB, 0x5BE0CD19
      ].freeze

      MSG_PERMUTATION = [2, 6, 3, 10, 7, 0, 4, 13, 1, 11, 12, 5, 9, 14, 15, 8].freeze

      SCHEDULE = begin
        rounds = [(0..15).to_a.freeze]
        6.times do
          prev = rounds.last
          rounds << MSG_PERMUTATION.map { |i| prev[i] }.freeze
        end
        rounds.freeze
      end

      ZERO_BLOCK = Array.new(16, 0).freeze
      BLOCK_LEN = 64
      CHUNK_LEN = 1024
      CHUNK_START = 1
      CHUNK_END = 2
      PARENT = 4
      ROOT = 8
      MASK32 = 0xFFFFFFFF

      class << self
        def digest(data)
          raise ::TypeError, 'no implicit conversion into String' unless data.is_a?(String)

          input = data.encoding == Encoding::ASCII_8BIT ? data : data.b
          total = input.bytesize
          return compress_chunk(input, 0, total, 0, root: true).pack('V8') if total <= CHUNK_LEN

          hash_tree(input, total)
        end

        def hexdigest(data)
          digest(data).unpack1('H*')
        end

        private

        def hash_tree(input, total)
          cv_stack = []
          chunk_counter = 0
          offset = 0

          while total - offset > CHUNK_LEN
            new_cv = compress_chunk(input, offset, CHUNK_LEN, chunk_counter, root: false)
            offset += CHUNK_LEN
            chunk_counter += 1
            total_chunks = chunk_counter
            while total_chunks.nobits?(1)
              new_cv = compress(IV, cv_stack.pop + new_cv, 0, BLOCK_LEN, PARENT)
              total_chunks >>= 1
            end
            cv_stack.push(new_cv)
          end

          cv = compress_chunk(input, offset, total - offset, chunk_counter, root: false)
          cv = compress(IV, cv_stack.pop + cv, 0, BLOCK_LEN, PARENT) while cv_stack.size > 1
          compress(IV, cv_stack.pop + cv, 0, BLOCK_LEN, PARENT | ROOT).pack('V8')
        end

        def compress_chunk(input, offset, len, counter, root:)
          if len.zero?
            flags = CHUNK_START | CHUNK_END | (root ? ROOT : 0)
            return compress(IV, ZERO_BLOCK, counter, 0, flags)
          end

          cv = IV
          blocks = (len + BLOCK_LEN - 1) / BLOCK_LEN
          blocks.times do |index|
            pos = offset + (index * BLOCK_LEN)
            remaining = len - (index * BLOCK_LEN)
            block_words, block_len = read_block(input, pos, remaining)
            flags = block_flags(index, blocks, root:)
            cv = compress(cv, block_words, counter, block_len, flags)
          end
          cv
        end

        def read_block(input, pos, remaining)
          if remaining >= BLOCK_LEN
            [input.unpack("@#{pos}V16"), BLOCK_LEN]
          else
            padded = input.byteslice(pos, remaining) << ("\0".b * (BLOCK_LEN - remaining))
            [padded.unpack('V16'), remaining]
          end
        end

        def block_flags(index, blocks, root:)
          flags = 0
          flags |= CHUNK_START if index.zero?
          if index == blocks - 1
            flags |= CHUNK_END
            flags |= ROOT if root
          end
          flags
        end

        def compress(chaining_value, block_words, counter, block_len, flags)
          state = [
            chaining_value[0], chaining_value[1], chaining_value[2], chaining_value[3],
            chaining_value[4], chaining_value[5], chaining_value[6], chaining_value[7],
            IV[0], IV[1], IV[2], IV[3],
            counter & MASK32, (counter >> 32) & MASK32, block_len, flags
          ]

          SCHEDULE.each { |order| apply_round(state, block_words, order) }
          Array.new(8) { |i| state[i] ^ state[i + 8] }
        end

        def apply_round(state, msg, order)
          quarter_round(state, 0, 4, 8, 12, msg[order[0]], msg[order[1]])
          quarter_round(state, 1, 5, 9, 13, msg[order[2]], msg[order[3]])
          quarter_round(state, 2, 6, 10, 14, msg[order[4]], msg[order[5]])
          quarter_round(state, 3, 7, 11, 15, msg[order[6]], msg[order[7]])
          quarter_round(state, 0, 5, 10, 15, msg[order[8]], msg[order[9]])
          quarter_round(state, 1, 6, 11, 12, msg[order[10]], msg[order[11]])
          quarter_round(state, 2, 7, 8, 13, msg[order[12]], msg[order[13]])
          quarter_round(state, 3, 4, 9, 14, msg[order[14]], msg[order[15]])
        end

        def quarter_round(state, a_idx, b_idx, c_idx, d_idx, msg_x, msg_y)
          a = (state[a_idx] + state[b_idx] + msg_x) & MASK32
          x = state[d_idx] ^ a
          d = ((x >> 16) | (x << 16)) & MASK32
          c = (state[c_idx] + d) & MASK32
          x = state[b_idx] ^ c
          b = ((x >> 12) | (x << 20)) & MASK32

          a = (a + b + msg_y) & MASK32
          x = d ^ a
          d = ((x >> 8) | (x << 24)) & MASK32
          c = (c + d) & MASK32
          x = b ^ c
          b = ((x >> 7) | (x << 25)) & MASK32

          state[a_idx] = a
          state[b_idx] = b
          state[c_idx] = c
          state[d_idx] = d
        end
      end
    end
  end
end
