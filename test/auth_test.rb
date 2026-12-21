# frozen_string_literal: true

require_relative "test_helper"
require "minitest/mock"

class AuthTest < SDKTest
  def test_invalid_issued_bearers_and_undeclared_installation_grants_are_never_sent
    account = client(sequence(oauth("token=secret?")))
    assert_raises(InvalidResponse) { account.printers.list }
    assert_equal 1, @requests.size

    [installation_token(access_token: "bad:secret"), installation_token(permissions: ["admin:write"])].each do |bad|
      customer = application(sequence(bad)).installation(ID)
      assert_raises(InvalidResponse) { customer.printers.list }
      assert_equal 1, @requests.size
    end
  end

  def test_external_signer_only_receives_the_immutable_signing_input
    inputs = []
    signer = lambda do |input|
      inputs << input
      KEY.sign("SHA256", input)
    end
    app = application(sequence(response(sample("PartnerUsage")), installation_token, response(sample("PartnerUsage"))),
      private_key: nil, signer: signer)
    app.usage
    app.installation(ID).access_token
    app.usage
    assert_equal 3, inputs.size
    assert inputs.all?(&:frozen?)
    assert_equal @requests.map { |r| r.headers.fetch("Authorization").delete_prefix("Bearer ").rpartition(".").first }, inputs
    claims = @requests.map { |request| assertion(request) }
    assert_equal 3, claims.map { |c| c["jti"] }.uniq.size
    assert claims.all? { |c| c["exp"] - c["iat"] == 120 }
    assert_equal "https://public-api.cloudprint.me/partner-api/v1", claims.first["aud"]
    assert_equal @requests[1].url, claims[1]["aud"]
  end

  def test_signing_requires_one_key_source_and_never_sends_or_discloses_failed_assertions
    args = {client_id: "cp_app_shop", key_id: OTHER, transport: sequence}
    assert_raises(ArgumentError) { Application.new(**args) }
    assert_raises(ArgumentError) { Application.new(**args, signer: "private-value") }
    assert_raises(ArgumentError) { Application.new(**args, private_key: KEY.to_pem, signer: ->(_) { flunk }) }
    [->(_) {}, ->(_) { "short".b }, ->(_) { "encoded-" * 50 }, ->(input) { raise "private-value #{input}" }].each do |signer|
      app = Application.new(**args, signer: signer)
      error = assert_raises(SigningError) { app.usage }
      assert_nil error.cause
      refute_match(/private-value|eyJ/, error.full_message + app.inspect)
    end
    assert_empty @requests
  end

  def test_signing_deadline_is_checked_before_sending_the_assertion
    clock = Time.now
    signer = lambda do |input|
      clock += 120
      KEY.sign("SHA256", input)
    end
    app = application(sequence, private_key: nil, signer: signer)
    Time.stub(:now, -> { clock }) do
      assert_raises(SigningError) { app.installation(ID).access_token }
    end
    assert_empty @requests
  end

  def test_raw_signature_bytes_are_encoded_without_assuming_a_character_distribution
    bytes = ("\x00" * 256).b
    app = application(sequence(response({}, status: 401)), private_key: nil, signer: ->(_) { bytes })
    assert_raises(AuthenticationError) { app.usage }
    assert_equal bytes, @requests.first.headers.fetch("Authorization").split(".").last.unpack1("m")
    assert_equal 1, @requests.size
  end

  def test_bearer_clients_keep_only_the_supplied_token_and_never_refresh_a_rejected_write
    token = +"supplied-secret._~+/-=="
    empty_page = response({"printers" => [], "next_cursor" => nil})
    http = sequence(empty_page, response({}, status: 401), empty_page)
    first = CloudPrintSDK.bearer(access_token: token, transport: http, request_id: "print-1")
    token.replace("other")
    second = CloudPrintSDK.bearer(access_token: token, transport: http)
    supplied = first.access_token
    assert_empty second.printers.list
    error = assert_raises(AuthenticationError) do
      first.print_jobs.create(printer_id: ID, document_id: OTHER, idempotency_key: "print-1")
    end
    assert_equal ["/api/v1/printers", "/api/v1/print-jobs"], @requests.map { |r| URI(r.url).path }
    assert_equal ["Bearer other", "Bearer supplied-secret._~+/-=="], @requests.map { |r| r.headers.fetch("Authorization") }
    assert_equal "print-1", @requests.last.headers["X-Request-Id"]
    assert_equal "print-1", @requests.last.headers["Idempotency-Key"]
    assert_equal [:value], supplied.members
    assert supplied.value.frozen?
    refute_includes first.inspect + supplied.inspect + error.full_message, "supplied-secret"
    assert_equal 2, @requests.size
    assert_empty first.printers.list
    assert_equal 3, @requests.size
    assert_equal "Bearer supplied-secret._~+/-==", @requests.last.headers["Authorization"]
  end

  def test_bearer_me_validates_both_context_shapes_without_guessing_claims
    oauth = sample("ApiClientContext", "installation_id" => nil, "scopes" => GRANTS).except("permissions")
    installation = sample("ApiClientContext", "authorization_mode" => "app_installation", "permissions" => GRANTS).except("scopes")
    [oauth, installation].each do |context|
      http = sequence(response(context), response(context.except("scopes", "permissions")),
        response(context.merge("authorization_mode" => "unknown")),
        response(context.merge("installation_id" => context["installation_id"] ? nil : ID)))
      account = CloudPrintSDK.bearer(access_token: "ready", transport: http)
      assert_equal ID, account.me.account_id
      3.times { assert_raises(InvalidResponse) { account.me } }
      assert_equal 4, @requests.size
    end
  end

  def test_invalid_bearer_values_never_reach_the_transport
    http = sequence
    [nil, 12, "", "secret value", "secret\r\nX-Header: 1", "secret=value", "\xff".b].each do |value|
      error = assert_raises(ArgumentError) { CloudPrintSDK.bearer(access_token: value, transport: http) }
      refute_includes error.full_message, "secret"
    end
    assert_empty @requests
  end

  def test_custom_api_url_routes_requests_without_changing_developer_audiences
    canonical = "https://public-api.cloudprint.me"
    gateway = "https://gateway.example.test:8443"
    path = "/developer-api/v1/app-installations/#{ID}/access-tokens"
    external = {private_key: nil, signer: ->(input) { KEY.sign("SHA256", input) }}
    [{}, external].each do |options|
      http = sequence(response({"data" => [], "next_cursor" => nil}), installation_token)
      app = application(http, api_url: "#{gateway}/", **options)
      app.managed_accounts.list(limit: 5)
      app.installation(ID.upcase).access_token
      assert_equal ["#{gateway}/partner-api/v1/accounts?limit=5", "#{gateway}#{path}"], @requests.map(&:url)
      assert_equal ["#{canonical}/partner-api/v1", "#{canonical}#{path}"], @requests.map { |r| assertion(r)["aud"] }
    end
  end

  def test_explicit_audience_origin_only_changes_the_recipient_of_signed_requests
    gateway = "https://gateway.example.test:8443"
    audience = "https://recipient.example.test:9443"
    path = "/developer-api/v1/app-installations/#{ID}/access-tokens"
    http = sequence(response({"data" => [], "next_cursor" => nil}), installation_token)
    app = application(http, api_url: gateway, audience_origin: "#{audience}/", account_url: "https://account.example.test",
      private_key: nil, signer: ->(input) { KEY.sign("SHA256", input) })
    app.managed_accounts.list
    app.installation(ID.upcase).access_token
    assert_equal ["#{gateway}/partner-api/v1/accounts", "#{gateway}#{path}"], @requests.map(&:url)
    assert_equal ["#{audience}/partner-api/v1", "#{audience}#{path}"], @requests.map { |r| assertion(r)["aud"] }
    consent = app.authorization_url(redirect_uri: CALLBACK, state: "pending", permissions: GRANTS)
    assert_equal "https://account.example.test/app/installations/new", consent.partition("?").first
  end

  def test_installation_token_caches_are_isolated_across_audiences
    http = sequence(installation_token(access_token: "first"), installation_token(access_token: "second"))
    first = application(http).installation(ID)
    second = application(http, audience_origin: "https://recipient.example.test").installation(ID)
    2.times do
      assert_equal "first", first.access_token.value
      assert_equal "second", second.access_token.value
    end
    path = "/developer-api/v1/app-installations/#{ID}/access-tokens"
    assert_equal ["https://public-api.cloudprint.me#{path}"] * 2, @requests.map(&:url)
    assert_equal ["https://public-api.cloudprint.me#{path}", "https://recipient.example.test#{path}"],
      @requests.map { |r| assertion(r)["aud"] }
  end

  def test_application_rejects_invalid_api_and_audience_origins_before_signing
    %w[http://host https://host/path https://user@host https://host?bad https://host/#bad https://host:65536].each do |origin|
      assert_raises(ArgumentError) { application(sequence, api_url: origin) }
      assert_empty @requests
      assert_raises(ArgumentError) { application(sequence, audience_origin: origin) }
      assert_empty @requests
    end
  end

  def test_oauth_form_is_cached_per_client_and_isolated_from_mutable_input
    scope = +"printers:read"
    scopes = [scope]
    http = sequence(oauth("first"), oauth("second"), oauth("third", scope: "agents:read"))
    first = client(http, scopes: scopes)
    scope.replace("agents:read")
    second = CloudPrintSDK.account(client_id: "another", client_secret: "another-secret", transport: http)
    assert_equal "first", first.access_token.value
    assert_equal "second", second.access_token.value
    assert_equal "third", client(http, scopes: scopes).access_token.value
    assert_equal "first", first.access_token.value
    assert_equal 3, @requests.size
    form = URI.decode_www_form(@requests.first.body).to_h
    assert_equal({"grant_type" => "client_credentials", "client_id" => "shop",
                  "client_secret" => "test&+=secret", "scope" => "printers:read"}, form)
    refute_includes @requests[1].body, "scope="
    assert_raises(ArgumentError) { client(http, scopes: []) }
    assert_raises(ArgumentError) { client(http, scopes: ["printers:read agents:read"]) }
  end

  def test_installations_and_grants_never_share_credentials
    app = application(sequence(installation_token, installation_token(installation_id: OTHER, access_token: "second"),
      installation_token(permissions: ["agents:read"], access_token: "third")), api_url: "https://api.example/")
    first = app.installation(ID.upcase, expected_account_id: OTHER)
    assert_equal "customer-token", first.access_token.value
    assert_equal "second", app.installation(OTHER, permissions: GRANTS).access_token.value
    assert_equal "third", app.installation(ID, permissions: ["agents:read"]).access_token.value
    assert_equal ID, first.access_token.installation_id
    assert_equal 3, @requests.size
    assert_equal "{}", @requests.first.body
    assert_equal({"permissions" => GRANTS}, JSON.parse(@requests[1].body))
    assert_equal "https://api.example/developer-api/v1/app-installations/#{ID}/access-tokens", @requests.first.url
    assert_equal "https://public-api.cloudprint.me/developer-api/v1/app-installations/#{ID}/access-tokens",
      assertion(@requests.first)["aud"]
    assert_raises(ArgumentError) { app.installation(ID, permissions: []) }
    assert_raises(ArgumentError) { app.installation(ID, permissions: GRANTS * 2) }
    assert_raises(ArgumentError) { app.installation(ID.sub("7000", "0000")) }
  end

  def test_rejects_mismatched_identity_permissions_and_expiry_before_resource_call
    [{account_id: ID}, {installation_id: OTHER}, {permissions: GRANTS + ["agents:read"]},
      {permissions: []}, {expires_in: "600"}, {expires_in: 0}, {token_type: "Basic"}, {access_token: "bad\r\ntoken"}].each do |bad|
      app = application(sequence(installation_token(**bad)))
      assert_raises(InvalidResponse) { app.installation(ID, expected_account_id: OTHER, permissions: GRANTS).me }
      assert_equal 1, @requests.size
    end
    app = application(sequence(installation_token, response({}, status: 401), installation_token(account_id: ID)))
    assert_raises(InvalidResponse) { app.installation(ID).printers.list }
    assert_equal 3, @requests.size
    assert_raises(InvalidResponse) { client(sequence(oauth(scope: "agents:read")), scopes: GRANTS).me }
  end

  def test_installation_bearer_is_used_for_print_requests
    app = application(sequence(installation_token, response({"printers" => [], "next_cursor" => nil})))
    assert_empty app.installation(ID).printers.list
    assert_equal "Bearer customer-token", @requests.last.headers["Authorization"]
  end

  def test_me_rejects_an_identity_that_does_not_match_the_installation_token
    context = sample("ApiClientContext", "authorization_mode" => "app_installation",
      "account_id" => OTHER, "installation_id" => ID, "permissions" => GRANTS)
    [{"account_id" => ID}, {"installation_id" => OTHER}, {"permissions" => ["agents:read"]},
      {"authorization_mode" => "client_credentials", "installation_id" => nil, "scopes" => GRANTS}].each do |change|
      app = application(sequence(installation_token, response(context.merge(change))))
      assert_raises(InvalidResponse) { app.installation(ID, expected_account_id: OTHER).me }
    end
    assert_raises(InvalidResponse) { client(sequence(oauth, response(context))).me }
  end

  def test_me_validates_permissions_against_the_token_used_after_refresh
    context = sample("ApiClientContext", "authorization_mode" => "app_installation",
      "account_id" => OTHER, "installation_id" => ID, "permissions" => ["agents:read"])
    app = application(sequence(installation_token, response({}, status: 401),
      installation_token(permissions: ["agents:read"]), response(context)))
    assert_equal OTHER, app.installation(ID).me.account_id
    assert_equal 4, @requests.size
  end

  def test_me_rejects_another_oauth_client_even_with_the_same_scopes
    context = sample("ApiClientContext", "installation_id" => nil, "client_app_id" => OTHER, "scopes" => GRANTS)
    http = sequence(oauth, response(context), response(context.merge("client_app_id" => ID)))
    account = client(http, client_id: ID.upcase)
    assert_raises(InvalidResponse) { account.me }
    assert_equal ID, account.me.client_app_id
  end

  def test_late_unauthorized_responses_share_one_token_renewal
    waiting = Queue.new
    gate = Queue.new
    issued = Queue.new
    http = lambda do |request|
      if request.url.end_with?("/oauth/token")
        issued << true
        oauth("token-#{issued.size}")
      elsif request.headers["Authorization"] == "Bearer token-1"
        waiting << true
        gate.pop
        response({}, status: 401)
      else
        response({"printers" => [], "next_cursor" => nil})
      end
    end
    account = client(http)
    threads = Array.new(8) { Thread.new { account.printers.list.items } }
    Timeout.timeout(5) do
      threads.size.times { waiting.pop }
      threads.size.times { gate << true }
      threads.each { |thread| assert_empty thread.value }
    end
    assert_equal 2, issued.size
  ensure
    gate.close
    threads&.each(&:join)
  end

  def test_401_retry_is_bounded_and_preserves_job_identity
    http = sequence(oauth, response({}, status: 401), oauth("replacement"), response({}, status: 401))
    jobs = client(http).print_jobs
    assert_raises(AuthenticationError) do
      jobs.create(printer_id: ID, document_id: OTHER, idempotency_key: "invoice-42")
    end
    assert_equal 4, @requests.size
    first, retry_request = @requests.values_at(1, 3)
    assert_equal "Bearer replacement", retry_request.headers["Authorization"]
    assert_equal first.body, retry_request.body
    assert_equal "invoice-42", first.headers["Idempotency-Key"]
    assert_equal first.headers["Idempotency-Key"], retry_request.headers["Idempotency-Key"]
  end

  def test_assertions_and_oauth_do_not_retry
    app = application(sequence(response({}, status: 401)))
    assert_raises(AuthenticationError) { app.usage }
    assert_equal 1, @requests.size
    account = client(sequence(response({"error" => "invalid_client"}, status: 401)))
    error = assert_raises(AuthenticationError) { account.me }
    assert_equal "invalid_client", error.error
    assert_equal 1, @requests.size
  end

  def test_private_key_required
    [KEY.public_key.to_pem, "private-secret", OpenSSL::PKey::RSA.generate(1024).to_pem].each do |key|
      error = assert_raises(ArgumentError) { application(sequence, private_key: key) }
      refute_includes error.full_message, key
    end
  end
end
