# frozen_string_literal: true

module CloudPrintSDK
  module PrintOptions
    module_function

    def validate(options)
      if options[:media_width_mm].nil? != options[:media_height_mm].nil?
        raise ArgumentError, "Provide both media dimensions"
      end
      options.each do |name, value|
        next if value.nil? && NULLABLE.include?(name)
        next if CHOICES[name]&.include?(value)
        next if RANGES.key?(name) && valid_number?(name, value)

        raise ArgumentError, "Unknown or invalid print option: #{name}"
      end
      options.compact
    end

    def valid_number?(name, value)
      return false if INTEGERS.include?(name) && !value.is_a?(Integer)

      (value.is_a?(Integer) || value.is_a?(Float)) && RANGES[name].cover?(value)
    end
  end

  class PrintJobs < Collection
    def initialize(api)
      super(api, "/api/v1/print-jobs", PrintJob, "print_jobs")
    end

    def get(print_job_id)
      id = Validation.uuid(print_job_id)
      job = PrintJob.parse(@api.get("#{@path}/#{id}"))
      Record.invalid unless job.print_job_id == id
      job
    end

    def create(printer_id:, document_id:, idempotency_key:, **options)
      submit(@path, printer_id, idempotency_key, {document_id: Validation.uuid(document_id)}, options)
    end

    def from_base64(printer_id:, base64:, idempotency_key:, filename: nil, language: nil, **options)
      unless base64.is_a?(String) && !base64.empty? && base64.bytesize % 4 == 0 && base64.match?(/\A[A-Za-z0-9+\/]+={0,2}\z/)
        raise ArgumentError, "Expected a Base64-encoded document without whitespace"
      end
      source = document(filename, language).merge(document_base64: base64)
      submit("#{@path}/from-base64", printer_id, idempotency_key, source, options)
    end

    def from_url(printer_id:, url:, idempotency_key:, filename: nil, language: nil, **options)
      raise ArgumentError, "Document URL must use HTTPS port 443" unless Validation.uri(url).port == 443
      source = document(filename, language).merge(document_url: url)
      submit("#{@path}/from-url", printer_id, idempotency_key, source, options)
    end

    def from_file(printer_id:, path:, idempotency_key:, language: nil, **options)
      PrintOptions.validate(options)
      from_base64(printer_id: printer_id, base64: [File.binread(path)].pack("m0"),
        filename: File.basename(path), language: language, idempotency_key: idempotency_key, **options)
    end

    private

    def document(filename, language)
      fields = Format.fields(language)
      fields[:document_filename] = Validation.filename(filename) unless filename.nil?
      fields
    end

    def submit(path, printer_id, key, source, options)
      body = source.merge(printer_id: Validation.uuid(printer_id)).merge(PrintOptions.validate(options))
      job = PrintJob.parse(@api.post(path, body, key: Validation.key(key)))
      Record.invalid unless job.printer_id == body[:printer_id]
      Record.invalid if body[:document_id] && job.document_id != body[:document_id]
      job
    end
  end
end
