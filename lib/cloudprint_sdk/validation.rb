# frozen_string_literal: true

module CloudPrintSDK
  module Validation
    UUID = /\A[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}\z/i

    module_function

    def bearer_token?(value)
      value.is_a?(String) && value.ascii_only? && %r{\A[A-Za-z0-9._~+/-]+=*\z}.match?(value)
    end

    def request_id?(value)
      value.is_a?(String) && value.ascii_only? && value.match?(/\A[\w.:-]{1,128}\z/)
    end

    def header?(name, value)
      name.is_a?(String) && name.ascii_only? && name.match?(/\A[\w!#$%&'*+.^`|~-]+\z/) &&
        value.is_a?(String) && !value.b.match?(/[\x00-\x08\x0a-\x1f\x7f]/)
    end

    def uuid(value)
      raise ArgumentError, "Expected a UUID" unless value.is_a?(String) && UUID.match?(value)

      value.downcase.freeze
    end

    def text(value, field, max: nil)
      if !value.is_a?(String) || !value.valid_encoding? || value.strip.empty? ||
          value.match?(/[[:cntrl:]]/) || (max && value.size > max)
        raise ArgumentError, "Invalid #{field}"
      end

      value.dup.freeze
    end

    def grants(list)
      unless list.is_a?(Array) && !list.empty? && list.uniq == list && (list - PERMISSIONS).empty?
        raise ArgumentError, "Expected a non-empty list of distinct CloudPrint permissions"
      end

      list.map { |value| value.dup.freeze }.freeze
    end

    def key(value, max: 128)
      unless value.is_a?(String) && value.bytesize <= max && value.match?(/\A[!-~]+\z/)
        raise ArgumentError, "Idempotency key must be 1–#{max} visible ASCII characters"
      end

      value.dup.freeze
    end

    def uri(value, loopback: false)
      url = URI.parse(text(value, "URL"))
      https = url.is_a?(URI::HTTPS)
      local = loopback && url.is_a?(URI::HTTP) && %w[localhost 127.0.0.1 ::1].include?(url.hostname&.downcase)
      if !(https || local) || !url.host || url.userinfo || url.fragment || !(1..65535).cover?(url.port)
        raise ArgumentError, "Invalid CloudPrint URL"
      end

      url
    rescue URI::Error
      raise ArgumentError, "Invalid CloudPrint URL", cause: nil
    end

    def origin(value)
      url = uri(value)
      raise ArgumentError, "Expected an HTTPS origin" unless ["", "/"].include?(url.path) && !url.query

      value.delete_suffix("/").freeze
    end

    def redirect(value, onboarding: false)
      url = uri(value, loopback: !onboarding)
      reserved = onboarding ? %w[result state agent_id] : %w[setup_action state installation_id]
      names = URI.decode_www_form(url.query.to_s).map { |key, _| key.partition("[").first.lstrip.tr(". ", "__") }
      if value.include?("*") || value.bytesize > 2048 || !(names & reserved).empty?
        raise ArgumentError, "Invalid callback URL or reserved query parameter"
      end

      value
    end

    def state(value, max: 1024)
      text(value, "callback state")
      raise ArgumentError, "Invalid callback state" if value.bytesize > max || value.strip != value

      value
    end

    def filename(value)
      text(value, "filename")
      raise ArgumentError, "Invalid filename" if value.match?(/[\\\/"]/) || %w[. ..].include?(value)

      value
    end
  end
end
