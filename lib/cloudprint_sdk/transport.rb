# frozen_string_literal: true

module CloudPrintSDK
  Request = Data.define(:method, :url, :headers, :body) do
    include Redacted
  end

  Response = Data.define(:status, :headers, :body) do
    include Redacted

    def header(name)
      headers.find { |key, _| key.casecmp?(name) }&.last
    end
  end

  class Transport
    def initialize(open_timeout: 5, read_timeout: 60, write_timeout: 60)
      [open_timeout, read_timeout, write_timeout].each do |timeout|
        unless timeout.is_a?(Numeric) && timeout.real? && timeout.finite? && timeout.positive?
          raise ArgumentError, "Timeouts must be positive seconds"
        end
      end
      @open_timeout = open_timeout
      @read_timeout = read_timeout
      @write_timeout = write_timeout
    end

    # Only a successful binary download is yielded. Redirects are returned as errors.
    def call(request, &block)
      uri = URI(request.url)
      http = Net::HTTP.new(uri.hostname, uri.port, nil)
      http.use_ssl = true
      http.verify_mode = OpenSSL::SSL::VERIFY_PEER
      http.open_timeout = @open_timeout
      http.read_timeout = @read_timeout
      http.write_timeout = @write_timeout
      http.max_retries = 0
      http.ignore_eof = false if http.respond_to?(:ignore_eof=)

      http.start do |session|
        session.request(build_request(request, uri)) do |response|
          status = response.code.to_i
          body = if block && status == 200
            bytes = 0
            response.read_body do |chunk|
              bytes += chunk.bytesize
              block.call(chunk)
            end
            raise EOFError if response.content_length && bytes != response.content_length
            nil
          else
            response.body
          end
          return Response.new(status, response.each_header.to_h, body)
        end
      end
    end

    private

    def build_request(request, uri)
      klass = {"POST" => Net::HTTP::Post, "GET" => Net::HTTP::Get, "DELETE" => Net::HTTP::Delete}.fetch(request.method)
      message = klass.new(uri, request.headers)
      if request.body.respond_to?(:read)
        message.body_stream = request.body
        message["Transfer-Encoding"] = "chunked"
      elsif request.body
        message.body = request.body
      end
      message
    end
  end
end
