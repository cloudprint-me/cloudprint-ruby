# frozen_string_literal: true

module CloudPrintSDK
  class API
    include Redacted

    ERRORS = {401 => AuthenticationError, 403 => ForbiddenError, 404 => NotFoundError,
              409 => ConflictError, 422 => ValidationError, 429 => RateLimitError}.freeze
    DEFAULT_URL = "https://public-api.cloudprint.me"
    PARTNER = "/partner-api/v1"

    def initialize(api_url: DEFAULT_URL, transport: Transport.new, request_id: nil, auth: nil)
      @origin = Validation.origin(api_url)
      @transport = transport
      @auth = auth
      @headers = {"User-Agent" => "cloudprint_sdk/#{VERSION}", "Accept-Encoding" => "identity"}
      unless request_id.nil?
        raise ArgumentError, "Invalid request ID" unless Validation.request_id?(request_id)
        @headers["X-Request-Id"] = request_id.dup.freeze
      end
    end

    def get(path, **query, &block)
      params = URI.encode_www_form(query.compact)
      request("GET", params.empty? ? path : "#{path}?#{params}", &block)
    end

    def post(path, payload = nil, key: nil)
      request("POST", path, body: payload && JSON.generate(payload).freeze, key: key)
    end

    def delete(path)
      request("DELETE", path)
    end

    def request(method, path, body: nil, content_type: "application/json", key: nil, stream: nil)
      headers = @headers.merge("Accept" => stream ? "application/octet-stream" : "application/json")
      headers["Content-Type"] = content_type if body
      headers["Idempotency-Key"] = key if key
      url = (@origin + path).freeze
      token = @auth&.fetch(path)
      response = send_request(method, url, headers, body, token, &stream)
      if response.status == 401 && @auth.is_a?(Tokens)
        @auth.discard(token)
        if !body.respond_to?(:read) || body.rewind_for_retry
          token = @auth.fetch(path)
          response = send_request(method, url, headers, body, token, &stream)
          @auth.discard(token) if response.status == 401
        end
      end

      check_status(response)
      if stream || method == "DELETE"
        Record.invalid unless response.status == (stream ? 200 : 204)
        return
      end

      data = parse_json(response.body)
      block_given? ? yield(data, token) : data
    end

    private

    def parse_json(body)
      data = JSON.parse(body.to_s, freeze: true)
      Record.invalid unless data.is_a?(Hash)
      data
    rescue JSON::ParserError
      raise InvalidResponse, "Expected a JSON response from CloudPrint", cause: nil
    end

    def check_status(response)
      status = response.status
      return if (200..299).cover?(status)

      error = ERRORS.fetch(status, (status >= 500) ? ServerError : APIError)
      raise error.new(response)
    end

    def send_request(method, url, headers, body, token, &stream)
      headers = headers.merge("Authorization" => "Bearer #{token.value}") if token
      request = Request.new(method, url, headers.freeze, body)
      response = transmit(request, &stream)
      # Only a well-formed HTTP response can authorize a retry.
      Record.invalid unless response.is_a?(Response) && response.headers.is_a?(Hash)
      Record.invalid unless response.headers.all? { |name, value| Validation.header?(name, value) }
      Record.invalid unless response.status.is_a?(Integer) && response.status.between?(100, 599)
      Record.invalid unless response.body.nil? || response.body.is_a?(String)
      response
    end

    def transmit(request)
      yielding = false
      response = if block_given?
        @transport.call(request) do |chunk|
          yielding = true
          yield chunk
          yielding = false
        end
      else
        @transport.call(request)
      end
      return response if response.is_a?(Response)
      return unless response.respond_to?(:status) && response.respond_to?(:headers) && response.respond_to?(:body)

      # Some adapters defer network I/O until a response reader is called.
      Response.new(response.status, response.headers, response.body)
    rescue
      raise if yielding

      raise TransportError, "CloudPrint transport failed. The outcome may be unknown.", cause: nil
    end
  end
end
