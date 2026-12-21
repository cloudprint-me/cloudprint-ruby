# frozen_string_literal: true

module CloudPrintSDK
  # Data supplies explicit, immutable readers. Only declared keys cross the wire boundary.
  module Record
    module_function

    def define(**fields, &behavior)
      Data.define(*fields.keys, &behavior).tap do |model|
        model.include(Redacted)

        model.define_singleton_method(:parse) do |body|
          raise InvalidResponse, "Expected a CloudPrint object" unless body.is_a?(Hash)

          values = fields.to_h do |name, type|
            key = name.to_s
            [name, Record.decode(type, body[key], body.key?(key))]
          end
          new(**values)
        end
      end
    end

    def decode(type, value, present = true)
      invalid if value.is_a?(String) && !value.valid_encoding?

      case type
      when Array
        return nil if type.first == :optional && !present
        return nil if type.first == :nullable && present && value.nil?
        if type.first == :list
          invalid unless value.is_a?(Array)
          return value.map { |item| decode(type.last, item) }.freeze
        end
        decode(type.last, value, present)
      when :uuid
        Validation.uuid(value)
      when :time
        invalid unless value.is_a?(String)
        # Managed account health can contain a PostgreSQL timestamp with a whole-hour offset.
        DateTime.rfc3339(value.sub(/([+-]\d\d)\z/, '\1:00')).to_time.freeze
      when :number
        invalid unless value.is_a?(Integer) || value.is_a?(Float)
        invalid unless value.finite?
        value
      when :boolean
        invalid unless value == true || value == false
        value
      else
        return type.parse(value) if type.respond_to?(:parse)

        invalid unless value.is_a?(type)
        value.freeze
      end
    rescue ArgumentError
      invalid
    end

    def invalid
      raise InvalidResponse, "Malformed CloudPrint response", cause: nil
    end
  end
end
