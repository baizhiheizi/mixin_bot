# frozen_string_literal: true

require 'test_helper'

module MixinBot::Utils
  class TestBlake3 < Minitest::Test
    OFFICIAL_VECTORS = {
      0 => 'af1349b9f5f9a1a6a0404dea36dcc9499bcb25c9adc112b7cc9a93cae41f3262',
      1 => '2d3adedff11b61f14c886e35afa036736dcd87a74d27b5c1510225d0f592e213',
      2 => '7b7015bb92cf0b318037702a6cdd81dee41224f734684c2c122cd6359cb1ee63',
      3 => 'e1be4d7a8ab5560aa4199eea339849ba8e293d55ca0a81006726d184519e647f',
      4 => 'f30f5ab28fe047904037f77b6da4fea1e27241c5d132638d8bedce9d40494f32',
      7 => '3f8770f387faad08faa9d8414e9f449ac68e6ff0417f673f602a646a891419fe',
      63 => 'e9bc37a594daad83be9470df7f7b3798297c3d834ce80ba85d6e207627b7db7b',
      64 => '4eed7141ea4a5cd4b788606bd23f46e212af9cacebacdc7d1f4c6dc7f2511b98',
      65 => 'de1e5fa0be70df6d2be8fffd0e99ceaa8eb6e8c93a63f2d8d1c30ecb6b263dee',
      127 => 'd81293fda863f008c09e92fc382a81f5a0b4a1251cba1634016a0f86a6bd640d',
      128 => 'f17e570564b26578c33bb7f44643f539624b05df1a76c81f30acd548c44b45ef',
      129 => '683aaae9f3c5ba37eaaf072aed0f9e30bac0865137bae68b1fde4ca2aebdcb12',
      1023 => '10108970eeda3eb932baac1428c7a2163b0e924c9a9e25b35bba72b28f70bd11',
      1024 => '42214739f095a406f3fc83deb889744ac00df831c10daa55189b5d121c855af7',
      1025 => 'd00278ae47eb27b34faecf67b4fe263f82d5412916c1ffd97c8cb7fb814b8444',
      2048 => 'e776b6028c7cd22a4d0ba182a8bf62205d2ef576467e838ed6f2529b85fba24a',
      2049 => '5f4d72f40d7a5f82b15ca2b2e44b1de3c2ef86c426c95c1af0b6879522563030',
      3072 => 'b98cb0ff3623be03326b373de6b9095218513e64f1ee2edd2525c7ad1e5cffd2',
      3073 => '7124b49501012f81cc7f11ca069ec9226cecb8a2c850cfe644e327d22d3e1cd3',
      4096 => '015094013f57a5277b59d8475c0501042c0b642e531b0a1c8f58d2163229e969',
      4097 => '9b4052b38f1c5fc8b1f9ff7ac7b27cd242487b3d890d15c96a1c25b8aa0fb995',
      5120 => '9cadc15fed8b5d854562b26a9536d9707cadeda9b143978f319ab34230535833',
      6144 => '3e2e5b74e048f3add6d21faab3f83aa44d3b2278afb83b80b3c35164ebeca205',
      7168 => '61da957ec2499a95d6b8023e2b0e604ec7f6b50e80a9678b89d2628e99ada77a',
      8192 => 'aae792484c8efe4f19e2ca7d371d8c467ffb10748d8a5a1ae579948f718a2a63',
      16384 => 'f875d6646de28985646f34ee13be9a576fd515f76b5b0a26bb324735041ddde4',
      31744 => '62b6960e1a44bcc1eb1a611a8d6235b6b4b78f32e7abc4fb4c6cdcce94895c47',
      102400 => 'bc3e3d41a1146b069abffad3c0d44860cf664390afce4d9661f7902e7943e085'
    }.freeze

    def test_official_vectors
      OFFICIAL_VECTORS.each do |length, expected|
        input = Array.new(length) { |i| i % 251 }.pack('C*')
        digest = MixinBot::Crypto::Blake3.digest(input)

        assert_equal 32, digest.bytesize, "digest size mismatch for length #{length}"
        assert_equal Encoding::ASCII_8BIT, digest.encoding, "digest encoding mismatch for length #{length}"
        assert_equal expected, MixinBot::Crypto::Blake3.hexdigest(input), "hexdigest mismatch for length #{length}"
        assert_equal [expected].pack('H*'), digest, "digest mismatch for length #{length}"
      end
    end

    def test_utils_helpers_and_encoding
      text = 'Mixin 网络 🚀'
      expected = MixinBot::Crypto::Blake3.hexdigest(text.b)

      assert_equal expected, MixinBot::Crypto::Blake3.hexdigest(text)
      assert_equal expected, MixinBot.utils.blake3_hex(text)
      assert_equal [expected].pack('H*'), MixinBot.utils.blake3(text)
      assert_equal Encoding::ASCII_8BIT, MixinBot.utils.blake3(text).encoding
    end

    def test_rejects_non_string_input
      assert_raises(::TypeError) { MixinBot::Crypto::Blake3.digest(nil) }
      assert_raises(::TypeError) { MixinBot::Crypto::Blake3.digest(123) }
      assert_raises(::TypeError) { MixinBot::Crypto::Blake3.hexdigest(:abc) }
    end
  end
end
