# frozen_string_literal: true

require 'digest'
require 'json'
require 'securerandom'
require 'uri'

require_relative 'conversation_stub_state'
require_relative 'app_billing_stub_state'
require_relative 'stubs/users_and_apps'
require_relative 'stubs/conversations_and_messages'
require_relative 'stubs/safe_and_transactions'
require_relative 'stubs/assets_and_network'

##
# Default WebMock responses for +https://api.mixin.one+ so default +rake test+ runs
# fully offline. Set +ENV['LIVE']=1+ to use a real +config.yml+ and disable stubs.
#
module MixinApiStubs
  module_function

  RAW_TX_HEX = '777700021700941284a95f31b25ec8c546008f208f88eee4419ccdcdbe6e3195e60128ca0001d8d911945795539e8ac26721de6c6ab86be4e2ccc423b4d41f60728087cc20d0000000000000000000010000000405f5e1000003f899a7fb9f7913d71ab49b005afd3a46a0d9eaf2eae5771cadd3a7962875a428a76f042f00942220d82ad39757d4b46d812b5df942fb7dcb88cf1b357bd02b598cd6eccfe1a8d5af4416b470e47e999c84a2c6f4e59226a781f7e8677b66503b698c04d7a973e292c951132f8338aae47da934f7b9d0f8dec5ccddfadf2e9a780003fffe02000000264e464f000020a0955c3a0c85fa43e9601963a77a3c44fa13bb250800899d379cab8dff786b57ffffff01fb785885a09bf6b5afa8b4fa3fca044785ab325580c25490244aec038a9e2befdcc27c9c234c7bd797c87f4fcbddebc977520f7560ab7a627ce85e2a05720f0a00000101'

  HANDLERS = [
    Stubs::UsersAndApps,
    Stubs::ConversationsAndMessages,
    Stubs::SafeAndTransactions,
    Stubs::AssetsAndNetwork
  ].freeze

  def register!
    WebMock.enable!

    WebMock.stub_request(:put, 'https://offline-upload.test/put').to_return(status: 204, body: '')
    WebMock.stub_request(:any, /api\.mixin\.one/).to_return do |request|
      body = route(request)
      { status: 200, headers: { 'Content-Type' => 'application/json', 'X-Request-Id' => 'test', 'X-Server-Time' => '0' },
        body: JSON.generate(body) }
    end
  end

  def parse_json_body(request)
    b = request.body
    return nil if MixinBot::Support.blank?(b)

    JSON.parse(b)
  rescue JSON::ParserError
    nil
  end

  def raw_transaction_hash(raw)
    hex = raw.to_s
    return nil if hex.empty?

    MixinBot::Transaction.new(hex:).decode.hash
  rescue StandardError
    nil
  end

  def raw_input_count(raw)
    decoded = MixinBot.utils.decode_raw_transaction(raw)
    inputs = decoded[:inputs] || decoded['inputs']
    size = inputs.is_a?(Array) ? inputs.size : 1
    size.positive? ? size : 1
  rescue StandardError
    1
  end

  def stub_session_public_key
    @stub_session_public_key ||= begin
      seed = Digest::SHA256.digest('mixin_bot:stub:sessions')[0, 32]
      kp = MixinBot.utils.ed25519_keypair(seed)
      MixinBot::Support::Base64.urlsafe_encode64(MixinBot.utils.ed25519_pk_to_curve25519(kp[0]), padding: false)
    end
  end

  def route(request)
    uri = URI(request.uri)
    json_body = parse_json_body(request)
    ctx = {
      method: request.method.downcase.to_sym,
      path: uri.path,
      query: MixinBot::Support.present?(uri.query) ? URI.decode_www_form(uri.query).to_h : {},
      body: json_body.is_a?(Hash) ? json_body : {},
      array: json_body.is_a?(Array) ? json_body : nil,
      stub_pk: stub_session_public_key
    }

    HANDLERS.each do |handler|
      response = handler.call(ctx)
      return response unless response.nil?
    end

    { 'data' => {}, 'error' => nil }
  end
end
