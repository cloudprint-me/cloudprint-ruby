# frozen_string_literal: true

module CloudPrintSDK
  # The same representation is used by inspect, interpolation and PP.
  module Redacted
    def inspect
      "#<#{self.class}>"
    end

    alias_method :to_s, :inspect

    def pretty_print(printer)
      printer.text(inspect)
    end
  end

  class Error < StandardError; end

  class TransportError < Error; end

  class SigningError < Error; end

  class InvalidResponse < Error; end

  class APIError < Error
    attr_reader :status, :error, :error_code, :request_id, :retry_after

    def initialize(response)
      @status = response.status
      id = response.header("X-Request-Id")
      @request_id = id if Validation.request_id?(id)
      @retry_after = retry_header(response.header("Retry-After"))
      payload = error_payload(response.body)
      @error = code(payload["error"])
      @error_code = code(payload["error_code"])
      super("CloudPrint request failed (HTTP #{@status})")
    end

    private

    def retry_header(value)
      return unless value.is_a?(String) && value.ascii_only?
      return value if value.match?(/\A[0-9]+\z/)

      Time.httpdate(value)
      value
    rescue ArgumentError
      nil
    end

    def code(value)
      value if value.is_a?(String) && value.ascii_only? && value.match?(/\A[\w.:-]{1,160}\z/)
    end

    def error_payload(body)
      data = JSON.parse(body.to_s)
      data.is_a?(Hash) ? data : {}
    rescue JSON::ParserError
      {}
    end
  end

  class AuthenticationError < APIError; end

  class ForbiddenError < APIError; end

  class NotFoundError < APIError; end

  class ConflictError < APIError; end

  class ValidationError < APIError; end

  class RateLimitError < APIError; end

  class ServerError < APIError; end
end
