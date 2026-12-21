# frozen_string_literal: true

require "cloudprint_sdk"

begin
  case ARGV
  in ["printers"]
    scopes = %w[printers:read]
  in ["status", String]
    scopes = %w[print_jobs:read]
  in ["pdf" | "zpl" | "url", String, "--submit"]
    scopes = %w[documents:write print_jobs:write]
  in ["pdf" | "zpl" | "url", String]
    abort "No job sent. Check the source and printer, then add --submit to print."
  else
    abort "Usage: ruby examples/printing.rb printers | status JOB_ID | (pdf|zpl|url) SOURCE --submit"
  end

  client = CloudPrintSDK.account(
    client_id: ENV.fetch("CLOUDPRINT_CLIENT_ID"),
    client_secret: ENV.fetch("CLOUDPRINT_CLIENT_SECRET"),
    scopes: scopes
  )
  command, source = ARGV
  case command
  when "printers"
    client.printers.each { |printer| puts [printer.printer_id, printer.name, printer.status].join(" ") }
  when "status"
    job = client.print_jobs.get(source)
    puts [job.print_job_id, job.status].join(" ")
  else
    options = {
      printer_id: ENV.fetch("CLOUDPRINT_PRINTER_ID"),
      idempotency_key: ENV.fetch("CLOUDPRINT_IDEMPOTENCY_KEY")
    }
    job = case command
    when "pdf" then client.print_jobs.from_file(path: source, **options)
    when "zpl" then client.print_jobs.from_file(path: source, language: "zpl", **options)
    when "url" then client.print_jobs.from_url(url: source, **options)
    end
    puts job.print_job_id
  end
rescue CloudPrintSDK::APIError => error
  warn "Retry-After: #{error.retry_after}" if error.retry_after
  abort [error.status, error.error_code || error.error, error.request_id].compact.join(" ")
rescue CloudPrintSDK::TransportError, CloudPrintSDK::InvalidResponse
  abort "Could not confirm the result. Check the original job before retrying with the same key and payload."
end
