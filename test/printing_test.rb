# frozen_string_literal: true

require_relative "test_helper"
require "minitest/mock"

class PrintingTest < SDKTest
  def test_job_identifiers_must_match_the_lookup_and_submission
    valid = sample("PrintJob")
    http = sequence(oauth, response(valid), response(valid.merge("printer_id" => OTHER), status: 201),
      response(valid.merge("document_id" => OTHER), status: 201), response(valid))
    jobs = client(http).print_jobs
    assert_raises(InvalidResponse) { jobs.get(OTHER) }
    2.times do |index|
      assert_raises(InvalidResponse) { jobs.create(printer_id: ID, document_id: ID, idempotency_key: "job-#{index}") }
    end
    assert_equal ID, jobs.get(ID.upcase).print_job_id
    assert_equal 5, @requests.size
  end

  def test_each_and_each_page_propagate_consumer_stop_iteration
    page = response({"agents" => [sample("Agent")], "next_cursor" => "more"})
    agents = client(sequence(oauth, page, page, page)).agents
    failure = StopIteration.new("consumer failed")
    assert_same failure, assert_raises(StopIteration) { agents.each { raise failure } }
    assert_same failure, assert_raises(StopIteration) { agents.each_page { raise failure } }
    assert_equal :done, agents.each_page { break :done }
    assert_equal 4, @requests.size
  end

  def test_a_stream_that_cannot_restore_the_original_offset_is_not_replayed
    io = StringIO.new("prefix%PDF-data")
    io.pos = 6
    attempts = 0
    http = lambda do |request|
      next oauth if request.url.end_with?("/oauth/token")

      attempts += 1
      read_stream(request.body)
      response({}, status: 401)
    end
    io.stub(:seek, false) do
      assert_raises(AuthenticationError) { client(http).documents.upload_io(io: io, filename: "file.pdf") }
    end
    assert_equal 1, attempts
    refute io.closed?
  end

  def test_job_settings_and_statuses
    options = {copies: 2, intent: "shipping_label", color_mode: "monochrome", duplex_mode: "simplex",
               media_width_mm: 58.5, media_height_mm: 40, dpi: 203, scale_mode: "fit", orientation: "landscape",
               offset_x_mm: -1.2, offset_y_mm: 1, margin_top_mm: 2, margin_bottom_mm: 3, margin_left_mm: 4, margin_right_mm: 5}
    statuses = SCHEMAS.dig("PrintJob", "properties", "status", "enum")
    replies = statuses.map do |status|
      response(sample("PrintJob", "document_id" => OTHER, "status" => status, "completed_at" => nil, "document_raw_language" => nil,
        "failure_reason" => nil, "dpi" => nil, "media_width_mm" => nil, "media_height_mm" => nil))
    end
    jobs = client(sequence(oauth, *replies)).print_jobs
    statuses.each do |status|
      job = jobs.create(printer_id: ID.upcase, document_id: OTHER, idempotency_key: status, **options)
      assert_equal options.merge(printer_id: ID, document_id: OTHER).transform_keys(&:to_s), JSON.parse(@requests.last.body)
      assert_equal %w[printed failed cancelled].include?(status), job.terminal?
      assert_nil job.dpi
      assert_nil job.completed_at
      assert_nil job.document_raw_language
    end
  end

  def test_file_is_one_request_and_raw_languages_are_explicit
    languages = SCHEMAS.dig("PrintJob", "properties", "document_raw_language", "enum")
    jobs = client(sequence(oauth, *Array.new(5) { response(sample("PrintJob"), status: 201) })).print_jobs
    Tempfile.create(["receipt", ".pdf"]) do |file|
      file.binmode
      file.write("%PDF-\x00\xFF")
      file.flush
      jobs.from_file(path: file.path, printer_id: ID, idempotency_key: "receipt")
      payload = JSON.parse(@requests.last.body)
      assert_equal File.basename(file.path), payload["document_filename"]
      assert_equal "pdf", payload["document_format"]
      assert_equal File.binread(file.path), payload.fetch("document_base64").unpack1("m0")
      refute payload.key?("document_raw_language")
      assert_equal 2, @requests.size
    end
    languages.each do |language|
      jobs.from_url(printer_id: ID, url: "https://shop.example/label", language: language, idempotency_key: language)
      payload = JSON.parse(@requests.last.body)
      assert_equal "raw", payload["document_format"]
      assert_equal language, payload["document_raw_language"]
    end
  end

  def test_invalid_settings_and_keys_are_rejected_before_authorization
    jobs = client(sequence).print_jobs
    args = {printer_id: ID, document_id: OTHER, idempotency_key: "key"}
    [{dpi: 71}, {copies: 1.5}, {copies: 100}, {offset_x_mm: Float::NAN}, {media_width_mm: 50},
      {margin_top_mm: -1}, {scale_mode: "nonee"}, {printer_id: "../"}, {typo: 1},
      {idempotency_key: ""}, {idempotency_key: "a" * 129}, {idempotency_key: "a\r\nb"}].each do |bad|
      assert_raises(ArgumentError) { jobs.create(**args.merge(bad)) }
    end
    assert_raises(ArgumentError) { jobs.create(printer_id: ID, document_id: OTHER) }
    assert_raises(ArgumentError) { jobs.from_url(printer_id: ID, url: "http://host", idempotency_key: "k") }
    assert_raises(ArgumentError) { jobs.from_base64(printer_id: ID, base64: "?", idempotency_key: "k") }
    assert_empty @requests
  end

  def test_multipart_is_binary_and_replays_from_the_original_position
    io = StringIO.new("prefix" + "\xFF\x00".b * 5000)
    io.pos = 6
    bodies = []
    http = lambda do |request|
      next oauth if request.url.end_with?("/oauth/token")

      target = StringIO.new(+"".b)
      IO.copy_stream(request.body, target)
      bodies << target.string
      if bodies.size == 1
        response({}, status: 401)
      else
        response(sample("UploadedDocument"), status: 201)
      end
    end
    client(http).documents.upload_io(io: io, filename: "label.zpl", language: "zpl")
    assert_equal 2, bodies.size
    assert_equal bodies.first, bodies.last
    assert_includes bodies.first, "\xFF\x00".b * 5000
    assert_includes bodies.first, "name=\"document_raw_language\"\r\n\r\nzpl"
    refute_includes bodies.first, "prefix"
    refute io.closed?
  end

  def test_document_url_port_is_checked_before_authorization
    jobs = client(sequence).print_jobs
    assert_raises(ArgumentError) do
      jobs.from_url(printer_id: ID, url: "https://shop.example:8443/doc.pdf", idempotency_key: "invoice-1")
    end
    assert_empty @requests
  end

  def test_non_seekable_upload_is_not_replayed
    reader, writer = IO.pipe
    writer.write("stream")
    writer.close
    attempts = 0
    http = lambda do |request|
      next oauth unless request.body.respond_to?(:read)

      attempts += 1
      assert_includes read_stream(request.body), "stream"
      response({}, status: 401)
    end
    assert_raises(AuthenticationError) { client(http).documents.upload_io(io: reader, filename: "page.pdf") }
    assert_equal 1, attempts
    refute reader.closed?
    assert_raises(ArgumentError) { client(http).documents.upload_io(io: reader, filename: "x\r\ny") }
  ensure
    reader.close
  end

  def test_failed_rewind_does_not_resend_upload_but_invalidates_token
    io = StringIO.new("page")
    issued = 0
    uploads = 0
    http = lambda do |request|
      if request.url.end_with?("/oauth/token")
        issued += 1
        next oauth("token-#{issued}")
      end

      uploads += 1
      assert_includes read_stream(request.body), "page"
      io.close
      response({}, status: 401)
    end
    account = client(http)

    assert_raises(AuthenticationError) { account.documents.upload_io(io: io, filename: "file.pdf") }
    assert_equal 1, uploads
    assert_equal 1, issued
    assert_equal "token-2", account.access_token.value
  end

  def test_enumerator_fetches_only_needed_pages_and_escapes_opaque_cursors
    first = response({"agents" => [sample("Agent", "name" => "A")], "next_cursor" => "+/= &"})
    second = response({"agents" => [sample("Agent", "name" => "B")], "next_cursor" => nil})
    agents = client(sequence(oauth, first, second)).agents
    enum = agents.each(limit: 1)
    assert_instance_of Enumerator, enum
    assert_empty @requests
    assert_equal "A", enum.next.name
    assert_equal 2, @requests.size
    assert_equal "B", enum.next.name
    assert_raises(StopIteration) { enum.next }
    assert_equal({"limit" => "1", "cursor" => "+/= &"}, URI.decode_www_form(URI(@requests.last.url).query).to_h)
    assert_raises(InvalidResponse) { client(sequence(oauth, first, first)).agents.to_a }
    assert_raises(ArgumentError) { agents.list(limit: 101) }
  end

  def test_required_nullable_fields_types_and_unknown_additions
    valid = sample("Printer", "agent_name" => nil, "future_field" => "new")
    valid["status_evidence"].delete("queued_jobs")
    valid["endpoint"]["default_media_profile"] = nil
    page = ->(item) { response({"printers" => [item], "next_cursor" => nil}) }
    items = [valid, valid.except("agent_name"), valid.merge("last_seen_at" => "bad"),
      valid.merge("capabilities" => valid["capabilities"].merge("supports_copies" => 1))]
    printers = client(sequence(oauth, *items.map(&page))).printers
    printer = printers.list.first
    assert_nil printer.agent_name
    assert_nil printer.endpoint.default_media_profile
    assert_nil printer.status_evidence.queued_jobs
    assert printer.frozen?
    assert printer.name.frozen?
    assert printer.capabilities.supported_dpi.frozen?
    3.times { assert_raises(InvalidResponse) { printers.list } }
  end

  def test_pages_are_lazy_and_can_stop_before_the_next_request
    page = response({"printers" => [sample("Printer")], "next_cursor" => "more"})
    printers = client(sequence(oauth, page, page, page)).printers
    pages = printers.each_page(limit: 3, cursor: "start")
    assert_instance_of Enumerator, pages
    assert_empty @requests
    assert_equal "more", pages.first.next_cursor
    assert_equal({"limit" => "3", "cursor" => "start"}, URI.decode_www_form(URI(@requests.last.url).query).to_h)
    assert_equal :done, printers.each { break :done }
    assert_equal ID, printers.lazy.take(1).first.printer_id
    assert_equal 4, @requests.size
  end

  def test_pagination_crosses_empty_pages_and_stops_before_yielding_a_cycle
    pages = [["a", []], ["b", [sample("Agent")]], ["a", [sample("Agent")]]].map do |cursor, agents|
      response({"agents" => agents, "next_cursor" => cursor})
    end
    agents = client(sequence(oauth, *pages)).agents
    ids = []
    assert_raises(InvalidResponse) { agents.each { |agent| ids << agent.agent_id } }
    assert_equal [ID], ids
    assert_equal 4, @requests.size
  end
end
