# frozen_string_literal: true

module CloudPrintSDK
  module Format
    module_function

    def fields(language)
      return {document_format: "pdf"} if language.nil?
      raise ArgumentError, "Unsupported RAW language" unless RAW_LANGUAGES.include?(language)

      {document_format: "raw", document_raw_language: language}
    end
  end

  # Net::HTTP copies this IO in bounded reads. Never buffer or own the caller's file.
  class Multipart
    include Redacted

    attr_reader :content_type

    def initialize(io, filename, language)
      raise ArgumentError, "Expected a readable IO" unless io.respond_to?(:read)

      @io = io
      @position = position
      boundary = SecureRandom.hex(24)
      @content_type = "multipart/form-data; boundary=#{boundary}"
      header = Format.fields(language).map do |name, value|
        "--#{boundary}\r\nContent-Disposition: form-data; name=\"#{name}\"\r\n\r\n#{value}\r\n"
      end.join
      header << "--#{boundary}\r\nContent-Disposition: form-data; name=\"file\"; filename=\"#{Validation.filename(filename)}\"\r\n"
      header << "Content-Type: #{language ? "application/octet-stream" : "application/pdf"}\r\n\r\n"
      @parts = [StringIO.new(header.b), io, StringIO.new("\r\n--#{boundary}--\r\n".b)]
      @index = 0
    end

    def read(length, buffer = +"".b)
      while (part = @parts[@index])
        chunk = part.read(length)
        return buffer.replace(chunk.b) if chunk && !chunk.empty?
        @index += 1
      end
      nil
    end

    def rewind_for_retry
      return false unless @position && @io.respond_to?(:seek)

      @io.seek(@position)
      return false unless position == @position

      @parts.first.rewind
      @parts.last.rewind
      @index = 0
      true
    rescue IOError, SystemCallError
      false
    end

    private

    def position
      @io.pos if @io.respond_to?(:pos)
    rescue IOError, SystemCallError
      nil
    end
  end

  class Documents
    include Redacted

    def initialize(api)
      @api = api
    end

    def upload(path:, language: nil)
      File.open(path, "rb") do |io|
        upload_io(io: io, filename: File.basename(path), language: language)
      end
    end

    def upload_io(io:, filename:, language: nil)
      multipart = Multipart.new(io, filename, language)
      data = @api.request("POST", "/api/v1/documents", body: multipart, content_type: multipart.content_type)
      Document.parse(data)
    end
  end
end
