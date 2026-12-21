# frozen_string_literal: true

module CloudPrintSDK
  Page = Data.define(:items, :next_cursor) do
    include Enumerable

    def empty?
      items.empty?
    end

    def each(&block)
      items.each(&block)
    end
  end

  class Collection
    include Enumerable
    include Redacted

    def initialize(api, path, model, key = "data")
      @api = api
      @path = path
      @model = model
      @key = key
    end

    def list(limit: nil, cursor: nil)
      page(limit, cursor)
    end

    def each(limit: nil, cursor: nil, **filters, &block)
      return enum_for(__method__, limit: limit, cursor: cursor, **filters) unless block

      each_page(limit: limit, cursor: cursor, **filters) { |result| result.each(&block) }
    end

    def each_page(limit: nil, cursor: nil, **filters)
      return enum_for(__method__, limit: limit, cursor: cursor, **filters) unless block_given?

      seen = {}
      # Kernel#loop would also swallow StopIteration from the caller's block.
      first_page = true
      while first_page || cursor
        first_page = false
        result = list(limit: limit, cursor: cursor, **filters)
        seen[cursor_key(cursor)] = true if cursor
        cursor = result.next_cursor
        raise InvalidResponse, "Repeated pagination cursor" if cursor && seen[cursor_key(cursor)]

        yield result
      end
      self
    end

    private

    def cursor_key(cursor)
      cursor
    end

    def page(limit, cursor, **filters)
      if !limit.nil? && !(limit.is_a?(Integer) && limit.between?(1, 100))
        raise ArgumentError, "Limit must be an integer from 1 to 100"
      end
      Validation.text(cursor, "cursor") unless cursor.nil?
      body = @api.get(@path, limit: limit, cursor: cursor, **filters)
      items = Record.decode([:list, @model], body[@key])
      after = Record.decode([:nullable, String], body.fetch("next_cursor") { Record.invalid })
      Record.invalid if after && (after.strip.empty? || after.match?(/[[:cntrl:]]/))
      Page.new(items, after)
    end
  end
end
