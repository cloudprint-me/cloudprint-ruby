# frozen_string_literal: true

require_relative "test_helper"
require "minitest/mock"
require "tmpdir"

class ExamplesTest < SDKTest
  ROOT = File.expand_path("..", __dir__)

  def test_printing_examples_require_explicit_submission_and_use_the_expected_payload
    sandbox do
      %w[pdf zpl url].each do |command|
        _, error = capture_io { assert_raises(SystemExit) { invoke("printing", command, "source") } }
        assert_includes error, "--submit"
      end
      assert_empty @calls
      assert_includes run_example("printing", "printers"), ID
      assert_includes run_example("printing", "status", ID), "pending"
      {"pdf" => "invoice.pdf", "zpl" => "label.zpl", "url" => @env["PUBLIC_PDF_URL"]}.each do |command, source|
        @env["CLOUDPRINT_IDEMPOTENCY_KEY"] = "order-1-#{command}"
        assert_equal ID, run_example("printing", command, source, "--submit").strip
        assert_equal "order-1-#{command}", @calls.last.headers["Idempotency-Key"]
        body = JSON.parse(@calls.last.body)
        assert_equal ID, body.fetch("printer_id")
        if command == "url"
          assert_equal source, body.fetch("document_url")
        else
          assert_equal File.binread(source), body.fetch("document_base64").unpack1("m0")
          assert_equal((command == "pdf") ? "pdf" : "raw", body.fetch("document_format"))
          assert_equal "zpl", body.fetch("document_raw_language") if command == "zpl"
        end
      end
    end
  end

  def test_examples_report_errors_without_disclosing_a_response_or_retrying
    sandbox do
      @failure = response({error_code: "print.denied", message: "private-message"}, status: 403)
      _, error = capture_io { assert_raises(SystemExit) { invoke("printing", "printers") } }
      assert_includes error, "print.denied"
      refute_includes error, "private-message"
      @failure = response("bad private-message")
      _, error = capture_io { assert_raises(SystemExit) { invoke("printing", "status", ID) } }
      refute_includes error, "private-message"
      @failure = response({}, status: 429, headers: {"Retry-After" => "15", "X-Request-Id" => "req-1"})
      {"printing" => "printers", "developer" => "accounts"}.each do |script, command|
        _, error = capture_io { assert_raises(SystemExit) { invoke(script, command) } }
        assert_includes error, "req-1"
        assert_includes error, "Retry-After: 15"
      end
      assert_equal 4, @calls.size
    end
  end

  def test_application_examples_and_offline_demo
    sandbox do
      assert_includes run_example("offline"), "simulated account"
      assert_raises(SystemExit) { run_example("developer") }
      assert_empty @calls
      assert_includes run_example("developer", "printers"), ID
      assert_includes run_example("developer", "accounts"), ID
      assert_includes run_example("developer", "usage"), "100 print jobs"
      assert_equal %w[POST GET GET GET], @calls.map(&:method)
      assert @calls.first.url.end_with?("/access-tokens")
    end
  end

  def test_readme_lists_printers_with_read_only_access
    sandbox do
      assert_includes run_guide("README.md", example: 0), ID
      assert_equal GRANTS, @scopes
      assert_equal [["POST", "/oauth/token"], ["GET", "/api/v1/printers"]],
        @calls.map { |r| [r.method, URI(r.url).path] }
    end
  end

  def test_readme_submits_only_the_selected_print_with_its_own_key
    sandbox do
      @env["LABEL_PRINTER_ID"] = OTHER
      [[], ["--submit"], ["pdf"], ["url"], ["zpl"], %w[pdf url --submit]].each do |args|
        run_guide("README.md", example: 1..4, args: args)
      end
      assert_empty @calls

      %w[pdf url zpl].each do |command|
        assert_equal ID, run_guide("README.md", example: 1..4, args: [command, "--submit"]).strip
        assert_equal %w[documents:write print_jobs:write], @scopes
      end
      jobs = @calls.reject { |request| URI(request.url).path == "/oauth/token" }
      assert_equal %w[order-1 receipt-1 label-1], jobs.map { |r| r.headers.fetch("Idempotency-Key") }
      assert_equal %w[from-base64 from-url from-base64], jobs.map { |r| File.basename(r.url) }
      pdf, receipt, label = jobs.map { |r| JSON.parse(r.body) }
      assert_equal [ID, ID, OTHER], [pdf, receipt, label].map { |body| body.fetch("printer_id") }
      assert_equal File.binread("invoice.pdf"), pdf.fetch("document_base64").unpack1("m0")
      assert_equal @env.fetch("PUBLIC_PDF_URL"), receipt.fetch("document_url")
      assert_equal File.binread("label.zpl"), label.fetch("document_base64").unpack1("m0")
      assert_equal "zpl", label.fetch("document_raw_language")
      assert_equal "shipping_label", label.fetch("intent")
    end
  end

  def test_readme_status_only_reads_the_saved_job
    sandbox do
      assert_includes run_guide("README.md", example: 5), "pending"
      assert_equal %w[print_jobs:read], @scopes
      assert_equal [["POST", "/oauth/token"], ["GET", "/api/v1/print-jobs/#{ID}"]],
        @calls.map { |r| [r.method, URI(r.url).path] }
    end
  end

  def test_printing_guide_uses_a_separate_key_for_each_job
    sandbox do
      run_guide("docs/printing.md")
      jobs = @calls.select { |r| r.method == "POST" && r.url.include?("/print-jobs") }
      assert_equal 4, jobs.size
      assert_equal %w[order-1 batch-1 label-1 receipt-1], jobs.map { |r| r.headers.fetch("Idempotency-Key") }
      assert_equal ID, JSON.parse(jobs[1].body).fetch("document_id")
      assert_equal 2, @calls.count { |r| r.url.end_with?("/documents") }
      assert @calls.any? { |r| r.url.end_with?("/print-jobs/#{ID}") }
    end
  end

  def test_guides_block_writes_by_default
    sandbox do
      @env.delete("CLOUDPRINT_ALLOW_WRITES")
      %w[docs/printing.md docs/platform.md].each do |guide|
        assert_raises(RuntimeError) { run_guide(guide) }
      end
      assert_empty @calls.reject { |r| r.method == "GET" || r.url.end_with?("/access-tokens") }
    end
  end

  def test_platform_guide_and_callbacks
    sandbox do
      run_guide("docs/platform.md", <<~RUBY)
        accepted = {"setup_action" => "installed", "installation_id" => ENV.fetch("SAVED_INSTALLATION_ID"), "state" => state}
        raise unless connect_customer(app, accepted, state, permissions).account_id == account.cloudprint_account_id
        saved = ENV.fetch("SAVED_STATE")
        connected = {"result" => "ready", "agent_id" => "#{ID}", "state" => saved}
        raise if ready_printers(app, connected, saved, relationship_id, first_enrollment_id, permissions).empty?
        key = OpenSSL::PKey::RSA.new(File.binread(ENV.fetch("CLOUDPRINT_KEY_FILE")))
        raise unless remote_application { |input| key.sign("SHA256", input) }.usage.print_jobs == usage.print_jobs
      RUBY
      assert_equal %w[account-1 invite-1], @calls.filter_map { |r| r.headers["Idempotency-Key"] }
    end
  end

  def test_api_guide_uses_a_supplied_token_and_downloads_an_installer
    sandbox do
      run_guide("docs/api.md")
      assert_equal "Bearer ready", @calls.first.headers["Authorization"]
      assert @calls.any? { |r| r.url.end_with?("/api/v1/agents") }
      assert_equal "example", File.binread(@env.fetch("INSTALLER_DESTINATION"))
      assert @calls.all? { |r| r.method == "GET" }
    end
  end

  private

  def run_guide(path, checks = "", example: nil, args: [])
    snippets = File.read(File.join(ROOT, path)).scan(/^`{3}ruby\n(.*?)^`{3}/m).flatten
    refute_empty snippets
    assert_equal 6, snippets.size if path == "README.md"
    snippets = snippets.values_at(example) if example
    File.write("guide.rb", snippets.join("\n") + checks)
    output, errors = capture_io { load_script("./guide.rb", args) }
    refute_includes output + errors, "secret"
    output
  end

  def sandbox
    @calls = []
    @env = {
      "CLOUDPRINT_CLIENT_ID" => ID, "CLOUDPRINT_CLIENT_SECRET" => "secret", "CLOUDPRINT_ACCESS_TOKEN" => "ready",
      "CLOUDPRINT_APP_CLIENT_ID" => "cp_app_shop", "CLOUDPRINT_KEY_ID" => OTHER, "CLOUDPRINT_KEY_FILE" => "key.pem",
      "CLOUDPRINT_REDIRECT_URI" => CALLBACK, "CLOUDPRINT_RETURN_URI" => CALLBACK, "CLOUDPRINT_ALLOW_WRITES" => "yes",
      "CLOUDPRINT_PRINTER_ID" => ID, "CLOUDPRINT_IDEMPOTENCY_KEY" => "order-1", "LABEL_PRINTER_ID" => ID,
      "BATCH_DOCUMENT_ID" => ID, "BATCH_KEY" => "batch-1", "LABEL_KEY" => "label-1", "RECEIPT_KEY" => "receipt-1",
      "PRINT_JOB_ID" => ID,
      "SAVED_INSTALLATION_ID" => ID, "SAVED_ACCOUNT_ID" => ID, "PUBLIC_PDF_URL" => "https://shop.example/invoice.pdf",
      "CUSTOMER_ID" => ID, "CUSTOMER_NAME" => "Example", "SAVED_STATE" => "state", "NEXT_SAVED_STATE" => "state2",
      "PROVISION_KEY" => "account-1", "INVITATION_KEY" => "invite-1",
      "INSTALLER_FILENAME" => "sample", "INSTALLER_DESTINATION" => "example.pkg"
    }
    Dir.mktmpdir do |dir|
      Dir.chdir(dir) do
        File.write("key.pem", KEY.to_pem)
        %w[invoice.pdf batch.pdf label.zpl].each { |name| File.binwrite(name, "example #{name}") }
        Net::HTTP.stub(:new, ->(*) { flunk "Examples must run offline" }) do
          Transport.stub(:new, -> { method(:dispatch) }) do
            ENV.stub(:fetch, @env.method(:fetch)) { yield }
          end
        end
      end
    end
  end

  def run_example(name, *args)
    capture_io { invoke(name, *args) }.first
  end

  def invoke(name, *args)
    load_script(File.join(ROOT, "examples", "#{name}.rb"), args)
  end

  def load_script(path, args)
    previous = ARGV.dup
    ARGV.replace(args)
    load path, true
  ensure
    ARGV.replace(previous)
  end

  def dispatch(request)
    @calls << request
    return @failure if @failure

    path = URI(request.url).path
    case path
    when "/oauth/token"
      @scopes = URI.decode_www_form(request.body).to_h.fetch("scope").split
      oauth(scope: @scopes.join(" "))
    when /access-tokens$/
      @permissions = JSON.parse(request.body).fetch("permissions")
      installation_token(account_id: ID, permissions: @permissions)
    when "/api/v1/me"
      if request.headers["Authorization"] == "Bearer customer-token"
        response(sample("ApiClientContext", "authorization_mode" => "app_installation", "permissions" => @permissions))
      else
        context = sample("ApiClientContext", "installation_id" => nil, "scopes" => ["agents:read"])
        response(context.except("permissions", "application_id", "application_name"))
      end
    when "/api/v1/agents" then response(sample("AgentList", "next_cursor" => nil))
    when "/api/v1/printers" then response(sample("PrinterList", "next_cursor" => nil))
    when "/api/v1/documents"
      read_stream(request.body)
      response(sample("UploadedDocument"), status: 201)
    when %r{^/api/v1/print-jobs}
      if request.method == "GET" && path == "/api/v1/print-jobs"
        response(sample("PrintJobList", "next_cursor" => nil))
      elsif request.method == "POST"
        printer_id = JSON.parse(request.body).fetch("printer_id")
        response(sample("PrintJob", "printer_id" => printer_id), status: 201)
      else
        response(sample("PrintJob"))
      end
    when "/partner-api/v1/accounts"
      if request.method == "GET"
        account = sample("PartnerManagedAccountView", "external_customer_id" => @env.fetch("CUSTOMER_ID"))
        response({"data" => [account], "next_cursor" => nil})
      else
        response(sample("PartnerManagedAccount", "external_customer_id" => @env.fetch("CUSTOMER_ID"),
          "agent_onboarding_url" => "https://connect.example/setup#token=secret"), status: 201)
      end
    when /agent-enrollments$/
      response(sample("PartnerIssuedAgentEnrollment", "agent_onboarding_url" => "https://connect.example/setup#token=secret"), status: 201)
    when /agent-enrollments\// then response(sample("PartnerAgentEnrollment", "status" => "claimed"))
    when /agents$/ then response(sample("PartnerManagedAgentPage", "next_cursor" => nil))
    when /accounts\// then response(sample("PartnerManagedAccountView", "status" => "active"))
    when /usage$/ then response(sample("PartnerUsage"))
    when /releases$/
      installer = sample("PublicAgentInstaller", "sha256" => OpenSSL::Digest::SHA256.hexdigest("example"), "size_bytes" => 7)
      release = sample("PublicAgentRelease", "installers" => [installer])
      response(sample("PublicAgentReleaseCatalog", "releases" => [release]))
    when /installers\//
      yield "example"
      response("")
    else flunk "Unexpected example request"
    end
  end
end
