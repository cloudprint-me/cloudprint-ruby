# frozen_string_literal: true

require "cloudprint_sdk"

client_id = "0198b5c4-5ca1-7000-8000-000000000002"
transport = lambda do |request|
  data = case URI(request.url).path
  when "/oauth/token"
    {token_type: "Bearer", access_token: "offline", expires_in: 300, scope: "printers:read"}
  when "/api/v1/me"
    raise "Missing token" unless request.headers["Authorization"] == "Bearer offline"
    {account_id: "0198b5c4-5ca1-7000-8000-000000000001", account_name: "Example shop",
     authorization_mode: "client_credentials", client_app_id: client_id,
     client_app_name: "Point of sale", installation_id: nil, scopes: ["printers:read"]}
  else
    raise "Unexpected operation"
  end
  CloudPrintSDK::Response.new(status: 200, headers: {}, body: JSON.generate(data))
end

client = CloudPrintSDK.account(client_id: client_id, client_secret: "offline", transport: transport)
raise "Unexpected result" unless client.me.account_name == "Example shop"
puts "CloudPrint SDK #{CloudPrintSDK::VERSION} connected to the simulated account."
