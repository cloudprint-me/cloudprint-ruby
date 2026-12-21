# frozen_string_literal: true

module CloudPrintSDK
  # A caller-supplied token has no refresh policy or locally known claims.
  BearerToken = Data.define(:value) do
    include Redacted

    def fetch(_path = nil)
      self
    end
  end

  AccessToken = Data.define(:value, :expires_in, :permissions, :installation_id, :account_id) do
    include Redacted

    def self.parse(data, requested:, installation_id: nil, account_id: nil)
      token = data["access_token"]
      ttl = data["expires_in"]
      Record.invalid unless Validation.bearer_token?(token)
      Record.invalid unless ttl.is_a?(Integer) && ttl.positive? && data["token_type"] == "Bearer"

      if installation_id
        Record.invalid unless Record.decode(:uuid, data["installation_id"]) == installation_id
        actual = Record.decode(:uuid, data["account_id"])
        Record.invalid if account_id && actual != account_id
        grants = Record.decode([:list, String], data["permissions"])
        Record.invalid unless (grants - PERMISSIONS).empty?
      else
        grants = Record.decode(String, data["scope"]).split.map(&:freeze).freeze
      end
      Record.invalid if grants.empty? || grants.uniq != grants || (requested && requested.sort != grants.sort)
      new(token.freeze, ttl, grants, installation_id, actual)
    end
  end

  # Each print client owns one credential, one permission set and one refresh lock.
  class Tokens
    include Redacted

    def initialize(&issue)
      @issue = issue
      @mutex = Mutex.new
    end

    def fetch(_path = nil)
      @mutex.synchronize do
        now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        return @token if @token && now < @renew_at

        fresh = @issue.call
        @renew_at = now + fresh.expires_in - [30, fresh.expires_in * 0.1].min
        @token = fresh
      end
    end

    # A late 401 must never discard another thread's replacement token.
    def discard(rejected)
      @mutex.synchronize { @token = nil if @token.equal?(rejected) }
    end
  end

  class SigningKey
    include Redacted

    Assertion = Data.define(:value) { include Redacted }

    def initialize(client_id, key_id, private_key, audience_origin, signer: nil)
      if private_key.nil? == signer.nil?
        raise ArgumentError, "Provide exactly one of private_key or signer"
      end
      @client_id = client_id
      @audience_origin = Validation.origin(audience_origin)
      @header = encode(JSON.generate(alg: "RS256", kid: Validation.uuid(key_id)))
      @signer = signer.nil? ? local_signer(private_key) : signer
      raise ArgumentError, "Expected a callable RS256 signer" unless @signer.respond_to?(:call)
    end

    def fetch(path)
      audience = @audience_origin + (path.start_with?("#{API::PARTNER}/") ? API::PARTNER : path)
      now = Time.now.to_i
      claims = {iss: @client_id, sub: @client_id, aud: audience, iat: now, exp: now + 120, jti: SecureRandom.uuid}
      input = "#{@header}.#{encode(JSON.generate(claims))}".freeze
      signature = sign(input)
      raise SigningError, "CloudPrint assertion expired during signing" if Time.now.to_i >= claims[:exp]

      Assertion.new("#{input}.#{signature}".freeze)
    end

    private

    def local_signer(private_key)
      raise ArgumentError, "Expected a PEM string" unless private_key.is_a?(String)

      key = OpenSSL::PKey::RSA.new(private_key, "")
      raise ArgumentError, "Expected an RSA private key of at least 2048 bits" unless key.private? && key.n.num_bits >= 2048

      ->(input) { key.sign("SHA256", input) }
    rescue OpenSSL::OpenSSLError, TypeError
      raise ArgumentError, "Invalid RSA private key", cause: nil
    end

    def sign(input)
      signature = @signer.call(input)
      unless signature.is_a?(String) && signature.encoding == Encoding::BINARY && signature.bytesize >= 256
        raise SigningError
      end
      encode(signature)
    rescue
      raise SigningError, "Could not sign CloudPrint assertion", cause: nil
    end

    def encode(bytes)
      [bytes].pack("m0").tr("+/", "-_").delete("=")
    end
  end
end
