# frozen_string_literal: true

module Crow
  module Managed
    # Rejects ambiguous duplicate metadata keys instead of silently choosing a value.
    class JsonData
      def self.parse(bytes)
        # Older JSON versions detect duplicates through object_class assignment.
        convert(JSON.parse(bytes, object_class: self, allow_duplicate_key: false))
      end

      def self.convert(value)
        case value
        when JsonData then value.to_h.transform_values { |item| convert(item) }
        when Array then value.map { |item| convert(item) }
        else value
        end
      end

      def initialize
        @values = {}
      end

      def to_h
        @values
      end

      def []=(key, value)
        raise ManagedProject::InvalidState, "Duplicate JSON key: #{key}" if @values.key?(key)

        @values[key] = value
      end
    end
  end
end
