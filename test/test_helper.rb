# frozen_string_literal: true

if ENV["COVERAGE"] == "true"
  require "simplecov-cobertura"

  SimpleCov.start do
    cover "lib/**/*.rb"
    coverage :line, minimum: 85
    coverage_path "coverage"
    merging false
    formatter SimpleCov::Formatter::CoberturaFormatter
  end
end

require "minitest/autorun"
require "cloudprint_sdk"
require "tempfile"
require "timeout"

class SDKTest < Minitest::Test
  include CloudPrintSDK

  ID = "0198b5c4-5ca1-7000-8000-000000000001"
  OTHER = "0198b5c4-5ca1-7000-8000-000000000002"
  CALLBACK = "https://shop.example/callback?shop=42"
  GRANTS = ["printers:read"].freeze
  KEY = OpenSSL::PKey::RSA.generate(2048)
  SNAPSHOT = File.expand_path("fixtures/openapi.json", __dir__)
  SPEC = JSON.parse(File.read(ENV.fetch("CLOUDPRINT_OPENAPI", SNAPSHOT)), freeze: true)
  SCHEMAS = SPEC.dig("components", "schemas")

  def response(payload = {}, status: 200, headers: {})
    Response.new(status, headers, payload.is_a?(String) ? payload : JSON.generate(payload))
  end

  def oauth(value = "secret-token", **extra)
    response({access_token: value, token_type: "Bearer", expires_in: 3600, scope: "printers:read"}.merge(extra))
  end

  def installation_token(**extra)
    response({access_token: "customer-token", token_type: "Bearer", expires_in: 600, installation_id: ID,
              account_id: OTHER, permissions: GRANTS}.merge(extra))
  end

  def client(transport, **options)
    CloudPrintSDK.account(client_id: "shop", client_secret: "test&+=secret", transport: transport, **options)
  end

  def application(transport, **options)
    Application.new(client_id: "cp_app_shop", key_id: OTHER, private_key: KEY.to_pem, transport: transport, **options)
  end

  def sequence(*responses)
    @requests = []
    lambda do |request|
      @requests << request
      responses.shift || flunk("Unexpected request")
    end
  end

  def read_stream(io)
    bytes = +"".b
    while (chunk = io.read(1024))
      bytes << chunk
    end
    bytes
  end

  def schema_for(schema)
    return schema unless schema.key?("$ref")

    SCHEMAS.fetch(schema.fetch("$ref").split("/").last)
  end

  # Build nested fixtures from every declared field, including optional fields.
  def example(schema)
    schema = schema_for(schema)
    if schema["allOf"]
      return schema["allOf"].map { |part| example(part) }.reduce(:merge)
    end
    return ID if schema["format"] == "uuid"
    return "2026-03-15T12:00:00Z" if schema["format"] == "date-time"
    return schema["enum"].first if schema["enum"]

    case Array(schema["type"]).first
    when "object"
      schema.fetch("properties").transform_values { |field| example(field) }
    when "array" then [example(schema.fetch("items"))]
    when "boolean" then false
    when "integer" then 100
    when "number" then 2.5
    when "string" then "sample"
    else flunk("Unsupported schema")
    end
  end

  def sample(name, overrides = {})
    example(SCHEMAS.fetch(name)).merge(overrides)
  end

  def assertion(request)
    raw = request.headers.fetch("Authorization").delete_prefix("Bearer ")
    segments = raw.split(".")
    assert_equal 3, segments.size
    decoded = segments.map { |s| (s.tr("-_", "+/") + "=" * (-s.length % 4)).unpack1("m0") }
    assert KEY.public_key.verify("SHA256", decoded.last, segments.first(2).join("."))
    assert_equal({"alg" => "RS256", "kid" => OTHER}, JSON.parse(decoded.first))
    claims = JSON.parse(decoded[1])
    assert_equal "cp_app_shop", claims["iss"]
    assert_equal claims["iss"], claims["sub"]
    assert_in_delta Time.now.to_i, claims["iat"], 5
    assert_includes 1..300, claims["exp"] - claims["iat"]
    assert_match Validation::UUID, claims["jti"]
    claims
  end
end
