# frozen_string_literal: true

require_relative "test_helper"

class ContractTest < SDKTest
  def test_all_operations_and_actions
    @seen = []
    @jtis = []
    transport = method(:dispatch)
    account = client(transport, client_id: ID, scopes: PERMISSIONS, request_id: "order-42")
    app = application(transport)
    assert_equal ID, account.me.account_id
    assert_equal GRANTS, app.installation(ID, permissions: GRANTS).access_token.permissions
    assert_instance_of Agent, account.agents.list(limit: 3).first
    printer = account.printers.list(cursor: "c+1").first
    assert_instance_of MediaProfile, printer.endpoint.default_media_profile
    assert_instance_of LanguageProfile, printer.capabilities.language_profiles.first
    assert_equal false, printer.status_evidence.accepting_jobs
    assert_equal [100], printer.capabilities.supported_dpi
    assert_instance_of Time, printer.last_seen_at
    doc = account.documents.upload_io(io: StringIO.new("data"), filename: "label.zpl", language: "zpl")
    assert_equal ID, doc.document_id
    jobs = account.print_jobs
    assert_instance_of PrintJob, jobs.list.first
    assert_equal ID, jobs.get(ID).print_job_id
    jobs.create(printer_id: ID, document_id: ID, copies: 2, idempotency_key: "batch")
    jobs.from_base64(printer_id: ID, base64: "YQ==", filename: "label", language: "tspl", dpi: 300, idempotency_key: "label")
    jobs.from_url(printer_id: ID, url: "https://shop.example/invoice.pdf", idempotency_key: "invoice")

    managed = app.managed_accounts
    managed.create(return_uri: CALLBACK, state: "pending", idempotency_key: "shop",
      external_customer_id: "order 42", name: "Shop", permissions: GRANTS)
    assert_equal 100, managed.list(external_customer_id: "order 42").first.health.agent_count
    assert_instance_of ManagedAccount, managed.get(ID)
    managed.suspend(ID)
    managed.resume(ID)
    managed.close(ID)
    invites = managed.invitations(ID)
    invites.create(return_uri: CALLBACK, state: "next", idempotency_key: "desk",
      name: "Front desk", replaces_enrollment_id: OTHER)
    assert_instance_of Invitation, invites.list.first
    assert_instance_of Invitation, invites.get(ID)
    assert_nil invites.revoke(ID)
    agents = managed.agents(ID)
    assert_instance_of ManagedAgent, agents.list.first
    assert_nil agents.revoke(ID)
    assert_equal 100, app.usage(period: "2026-03").print_jobs
    downloads = Downloads.new(transport: transport)
    assert_instance_of Installer, downloads.releases.releases.first.installers.first
    data = +""
    downloads.download("cloudprint.pkg") { |chunk| data << chunk }
    assert_equal "binary", data

    expected = SPEC.fetch("paths").values.flat_map(&:values).map { |o| o.fetch("operationId") }
    assert_equal 24, expected.size
    assert_equal expected.sort, @seen.uniq.sort
    assert_equal @jtis.uniq, @jtis
    assert_equal %w[close resume suspend], @actions.sort
  end

  private

  def dispatch(request)
    uri = URI(request.url)
    assert_equal "public-api.cloudprint.me", uri.host
    template = SPEC.fetch("paths").keys.sort_by { |path| path.count("{") }.find do |path|
      path.gsub(/\{\w+\}/, "[^/]+").then { |pattern| %r{\A#{pattern}\z}.match?(uri.path) }
    end
    refute_nil template, uri.path
    operation = SPEC.fetch("paths").fetch(template).fetch(request.method.downcase)
    @seen << operation.fetch("operationId")
    validate_parameters(request, uri, template, operation)
    validate_auth(request, uri, operation)
    validate_body(request, operation)

    code, success = operation.fetch("responses").find { |key, _| key.start_with?("2") }
    return response("", status: 204) if code == "204"
    if success.fetch("content").key?("application/octet-stream")
      yield "binary"
      return response("")
    end
    data = example(success.dig("content", "application/json", "schema"))
    data["next_cursor"] = nil if data.key?("next_cursor")
    if uri.path == "/oauth/token"
      data["scope"] = @scopes.join(" ")
      data["token_type"] = "Bearer"
    end
    if uri.path == "/api/v1/me"
      data["installation_id"] = nil
      data["scopes"] = @scopes
    end
    if uri.path == "/partner-api/v1/accounts"
      if request.method == "POST"
        assert_equal "order 42", JSON.parse(request.body).fetch("external_customer_id")
        data["external_customer_id"] = "order 42"
      else
        assert_equal "order 42", URI.decode_www_form(uri.query).to_h.fetch("external_customer_id")
        data.fetch("data").first["external_customer_id"] = "order 42"
      end
    end
    data["permissions"] = GRANTS if uri.path.end_with?("/access-tokens")
    response(data, status: code.to_i)
  end

  def validate_auth(request, uri, operation)
    case operation.dig("security", 0)&.keys&.first
    when "BearerAuth"
      assert_equal "Bearer sample", request.headers["Authorization"]
      assert_equal "order-42", request.headers["X-Request-Id"]
      assert_empty operation.fetch("x-required-scopes", []) - @scopes
    when "developerApplicationAssertion"
      claims = assertion(request)
      path = uri.path.start_with?("/partner-api") ? "/partner-api/v1" : uri.path
      assert_equal "https://public-api.cloudprint.me#{path}", claims["aud"]
      @jtis << claims["jti"]
    else
      refute request.headers.key?("Authorization")
    end
  end

  def validate_parameters(request, uri, template, operation)
    query = URI.decode_www_form(uri.query.to_s).to_h
    parameters = operation.fetch("parameters").reject { |param| param["$ref"] }
    assert_empty query.keys - parameters.map { |param| param["name"] }
    parameters.each do |param|
      case param["name"]
      when "action"
        (@actions ||= []) << uri.path.split("/").last
        assert_includes param.dig("schema", "enum"), @actions.last
      when "Idempotency-Key"
        key = request.headers.fetch(param["name"])
        refute_empty key
        @keys ||= []
        refute_includes @keys, key
        @keys << key
      else
        next unless param["in"] == "path"

        index = template.split("/").index("{#{param["name"]}}")
        assert_equal (param["name"] == "filename") ? "cloudprint.pkg" : ID, uri.path.split("/")[index]
      end
    end
  end

  def validate_body(request, operation)
    return assert_nil(request.body) unless operation["requestBody"]

    type = request.headers.fetch("Content-Type").split(";").first
    schema = operation.dig("requestBody", "content", type, "schema")
    refute_nil schema
    payload = case type
    when "application/json" then JSON.parse(request.body)
    when "application/x-www-form-urlencoded"
      form = URI.decode_www_form(request.body).to_h
      @scopes = form.fetch("scope").split
      form
    when "multipart/form-data"
      bytes = read_stream(request.body)
      assert_includes bytes, "data"
      bytes.scan(/; name="([^"]+)"[^\r]*\r\n(?:Content-Type: [^\r]+\r\n)?\r\n([^\r]+)/).to_h
    end
    validate_fields(payload, schema_for(schema))
  end

  def validate_fields(payload, schema)
    assert_empty schema.fetch("required", []) - payload.keys
    assert_empty payload.keys - schema.fetch("properties").keys
    payload.each do |name, value|
      property = schema_for(schema.fetch("properties").fetch(name))
      assert_includes property["enum"], value if property["enum"]
      validate_fields(value, property) if value.is_a?(Hash)
    end
  end
end
