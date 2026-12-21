# frozen_string_literal: true

require "cloudprint_sdk"

unless %w[printers accounts usage].include?(ARGV.first) && ARGV.size == 1
  abort "Usage: ruby examples/developer.rb printers | accounts | usage"
end

begin
  app = CloudPrintSDK::Application.new(
    client_id: ENV.fetch("CLOUDPRINT_APP_CLIENT_ID"),
    key_id: ENV.fetch("CLOUDPRINT_KEY_ID"),
    private_key: File.binread(ENV.fetch("CLOUDPRINT_KEY_FILE"))
  )

  case ARGV.first
  when "printers"
    customer = app.installation(ENV.fetch("SAVED_INSTALLATION_ID"),
      expected_account_id: ENV.fetch("SAVED_ACCOUNT_ID"), permissions: %w[printers:read])
    customer.printers.each { |printer| puts [printer.printer_id, printer.name, printer.status].join(" ") }
  when "accounts"
    app.managed_accounts.each do |account|
      puts [account.relationship_id, account.status, account.health.online_printer_count].join(" ")
    end
  when "usage"
    usage = app.usage
    puts "#{usage.period}: #{usage.print_jobs} print jobs across #{usage.managed_accounts} managed accounts"
  end
rescue CloudPrintSDK::APIError => error
  warn "Retry-After: #{error.retry_after}" if error.retry_after
  abort [error.status, error.error_code || error.error, error.request_id].compact.join(" ")
rescue CloudPrintSDK::SigningError
  abort "Could not sign the request. Check the application key."
rescue CloudPrintSDK::TransportError, CloudPrintSDK::InvalidResponse
  abort "Could not read the requested CloudPrint data."
end
