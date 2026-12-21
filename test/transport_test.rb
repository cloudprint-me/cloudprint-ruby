# frozen_string_literal: true

require_relative "test_helper"
require "minitest/mock"

class TransportTest < SDKTest
  def test_a_lazy_adapter_read_failure_does_not_expose_provider_details_or_resubmit
    lazy_response = Struct.new(:status, :headers) do
      def body
        raise IOError, "https://provider.example/download?key=private-document-url"
      end
    end
    account = client(sequence(oauth, lazy_response.new(201, {})))
    error = assert_raises(TransportError) do
      account.print_jobs.create(printer_id: ID, document_id: OTHER, idempotency_key: "invoice-1")
    end
    assert_nil error.cause
    refute_includes error.full_message, "private-document-url"
    assert_equal 2, @requests.size
  end

  def test_invalid_headers_do_not_authorize_retries_or_escape_as_ruby_errors
    invalid = [{nil => "private-header"}, {"Invalid Name" => "value"}, {"X-Id" => "first\nsecond"}]
    [401, 403].each do |status|
      invalid.each do |headers|
        bad = response({}, status: status, headers: headers)
        http = sequence(oauth, bad, oauth("replacement"), bad)
        error = assert_raises(InvalidResponse) do
          client(http).print_jobs.create(printer_id: ID, document_id: OTHER, idempotency_key: "job")
        end
        assert_equal 2, @requests.size
        refute_includes error.full_message, "private-header"
      end
    end
  end

  def test_invalid_text_in_error_metadata_preserves_the_http_failure
    bad = "secret-marker\xFF"
    headers = {"X-Request-Id" => bad, "Retry-After" => bad}
    failure = response(%({"error_code":"#{bad}"}).b, status: 429, headers: headers)
    error = assert_raises(RateLimitError) { client(sequence(failure)).me }
    assert_equal 429, error.status
    assert_nil error.request_id
    assert_nil error.retry_after
    assert_nil error.error_code
    refute_includes error.full_message, "secret-marker"
  end

  def test_invalid_text_in_a_successful_response_is_a_protocol_error
    invalid_token = oauth.body.sub("printers:read", "secret-marker\xFF".b)
    account = client(sequence(response(invalid_token), oauth))
    assert_raises(InvalidResponse) { account.access_token }
    assert_equal GRANTS, account.access_token.permissions

    bad_cursor = response(%({"printers":[],"next_cursor":"secret-marker\xFF"}).b)
    page = JSON.generate(printers: [sample("Printer", "name" => "broken")], next_cursor: nil)
    bad_name = response(page.sub("broken", "secret-marker\\udc00"))
    printers = client(sequence(oauth, bad_cursor, bad_name)).printers
    2.times do
      error = assert_raises(InvalidResponse) { printers.each.first }
      assert_nil error.cause
      refute_includes error.full_message, "secret-marker"
    end
    assert_equal 3, @requests.size
  end

  def test_injected_transport_can_return_an_equivalent_response_object
    result = Struct.new(:status, :headers, :body).new(200, {}, '{"agents":[],"next_cursor":null}')
    account = CloudPrintSDK.bearer(access_token: "ready", transport: sequence(result))
    assert_empty account.agents.list
  end

  def test_invalid_transport_responses_cannot_trigger_a_second_print
    [response({}, status: 401.0), nil, response({}, status: "401"), Response.new(401, nil, nil),
      Response.new(401, {}, {}), response("not json", status: 201)].each do |bad|
      requests = []
      account = client(lambda do |request|
        requests << request
        request.url.end_with?("/oauth/token") ? oauth : bad
      end)
      assert_raises(InvalidResponse) do
        account.print_jobs.create(printer_id: ID, document_id: OTHER, idempotency_key: "invoice-1")
      end
      assert_equal 2, requests.size
    end
  end

  def test_invalid_error_metadata_does_not_expose_invitation_links
    link = "https://connect.example/setup#token=private"
    failure = response({"error_code" => link}, status: 429, headers: {"X-Request-Id" => link, "Retry-After" => link})
    error = assert_raises(RateLimitError) { client(sequence(failure)).me }
    assert_nil error.request_id
    assert_nil error.retry_after
    assert_nil error.error_code

    date = "Wed, 21 Oct 2026 07:28:00 GMT"
    limited = response({}, status: 429, headers: {"Retry-After" => date})
    assert_equal date, assert_raises(RateLimitError) { client(sequence(limited)).me }.retry_after
  end

  def test_api_errors_preserve_machine_fields_without_leaking_provider_messages
    {302 => APIError, 400 => APIError, 403 => ForbiddenError, 404 => NotFoundError,
     409 => ConflictError, 422 => ValidationError, 429 => RateLimitError, 503 => ServerError}.each do |status, klass|
      headers = {"x-request-id" => "req-42", "rEtRy-AfTeR" => "10", "Location" => "https://other.example"}
      payload = {"error" => "invalid", "error_code" => "partner.invalid", "message" => "https://x/#token=hidden"}
      account = client(sequence(oauth, response(payload, status: status, headers: headers)))
      error = assert_raises(klass) { account.print_jobs.create(printer_id: ID, document_id: OTHER, idempotency_key: "k") }
      assert_equal status, error.status
      assert_equal "invalid", error.error
      assert_equal "partner.invalid", error.error_code
      assert_equal "req-42", error.request_id
      assert_equal "10", error.retry_after
      refute_includes error.full_message, "hidden"
      assert_equal 2, @requests.size
    end
  end

  def test_unknown_print_outcome_is_not_retried_and_transport_cause_is_sanitized
    writes = []
    http = lambda do |request|
      next oauth if request.url.end_with?("/oauth/token")

      writes << request
      raise Net::ReadTimeout, "secret from transport"
    end
    account = client(http)
    error = assert_raises(TransportError) do
      account.print_jobs.from_url(printer_id: ID, url: "https://shop.example/?secret=42", idempotency_key: "invoice-1")
    end
    assert_equal 1, writes.size
    assert_nil error.cause
    [account, account.access_token, account.print_jobs, writes.first, error].each do |object|
      refute_match(/secret|invoice-1|Bearer/, object.inspect + object.to_s)
    end
    refute_includes error.full_message, "secret"
  end

  def test_invalid_response_omits_raw_json_and_cause
    error = assert_raises(InvalidResponse) { client(sequence(response("{bad secret"))).access_token }
    assert_nil error.cause
    refute_includes error.full_message, "secret"
    assert_raises(InvalidResponse) { client(sequence(response("null"))).access_token }
  end

  def test_download_is_public_streamed_and_propagates_consumer_errors
    requests = []
    http = lambda do |request, &write|
      requests << request
      write.call("foo")
      write.call("bar")
      response("")
    end
    downloads = Downloads.new(transport: http)
    output = StringIO.new
    downloads.download("CloudPrint arm64.pkg") { |chunk| output << chunk }
    assert_equal "foobar", output.string
    refute output.closed?
    refute requests.first.headers.key?("Authorization")
    assert requests.first.url.end_with?("/CloudPrint%20arm64.pkg")
    assert_raises(IOError) { downloads.download("x") { raise IOError, "disk full" } }
    ["..", "%2F", "../file", "a\\b"].each do |filename|
      assert_raises(ArgumentError) { downloads.download(filename) { flunk } }
    end
    assert_equal 2, requests.size
  end

  def test_configuration_rejects_unsafe_origins_headers_and_timeouts
    %w[http://server https://secret@server https://host/base https://host?a=1 https://host/#bad].each do |url|
      assert_raises(ArgumentError) { client(sequence, api_url: url) }
    end
    assert_raises(ArgumentError) { client(sequence, request_id: "bad\nheader") }
    assert_raises(ArgumentError) { Transport.new(read_timeout: -1) }
  end

  def test_default_transport_checks_download_size_and_disables_automatic_retries
    reply = Net::HTTPOK.new("1.1", "200", "OK")
    downloads = Downloads.new(api_url: "https://api.example")
    chunks = []
    with_http_responses(reply, reply) do |http|
      reply.stub(:read_body, nil, "data") do
        reply["Content-Length"] = "4"
        downloads.download("installer") { |chunk| chunks << chunk }
        assert http.use_ssl?
        assert_equal OpenSSL::SSL::VERIFY_PEER, http.verify_mode
        assert_equal 0, http.max_retries

        reply["Content-Length"] = "10"
        assert_raises(TransportError) { downloads.download("installer") { |chunk| chunks << chunk } }
      end
    end
    assert_equal ["data", "data"], chunks
  end

  def test_default_transport_does_not_stream_a_redirect_as_an_installer
    reply = Net::HTTPTemporaryRedirect.new("1.1", "307", "Temporary Redirect")
    reply["Location"] = "https://other.example/installer"
    with_http_responses(reply) do
      reply.stub(:body, "redirect") do
        error = assert_raises(APIError) do
          Downloads.new(api_url: "https://api.example").download("installer") { flunk }
        end
        assert_equal 307, error.status
      end
    end
  end

  private

  def with_http_responses(*replies)
    http = Net::HTTP.new("api.example", 443, nil)
    request = ->(_message, &receive) { receive.call(replies.shift || flunk("Unexpected HTTP request")) }
    Net::HTTP.stub(:new, http) do
      http.stub(:start, nil, http) do
        http.stub(:request, request) { yield http }
      end
    end
  end
end
