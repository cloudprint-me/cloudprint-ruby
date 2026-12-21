# frozen_string_literal: true

module CloudPrintSDK
  class Downloads
    include Redacted

    def initialize(api_url: API::DEFAULT_URL, transport: Transport.new, request_id: nil)
      @api = API.new(api_url: api_url, transport: transport, request_id: request_id)
    end

    def releases
      ReleaseCatalog.parse(@api.get("/agent-download-api/v1/releases"))
    end

    def download(filename, &block)
      raise ArgumentError, "Provide a block to consume the download" unless block
      Validation.filename(filename)
      raise ArgumentError, "Invalid installer filename" if filename.include?("%")

      path = "/agent-download-api/v1/installers/#{URI.encode_www_form_component(filename).gsub("+", "%20")}"
      @api.request("GET", path, stream: block)
    end
  end
end
