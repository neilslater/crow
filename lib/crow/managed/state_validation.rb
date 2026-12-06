# frozen_string_literal: true

module Crow
  module Managed
    # Strict structural validation for portable inventory metadata.
    module StateValidation
      def validate(state)
        supported = state.is_a?(Hash) && state.values_at('schema', 'interface', 'profile') == [1, 1, State::PROFILE]
        raise ManagedProject::InvalidState, 'Unsupported management state' unless supported

        validate_identity(state)
        validate_entries(state.fetch('files'))
        validate_membership(state)
        state
      rescue KeyError, NoMethodError, TypeError => e
        raise ManagedProject::InvalidState, "Malformed management state: #{e.message}"
      end

      def identifier?(value)
        value.is_a?(String) && value.match?(/\A[A-Za-z_]\w*\z/)
      end

      def validate_identity(state)
        valid = state.fetch('project_id').match?(/\A[0-9a-f]{32}\z/) && identifier?(state.fetch('library'))
        valid &&= positive_revision?(state.fetch('revision'))
        valid &&= state.fetch('require_path') == "#{state['library']}/#{state['library']}"
        valid &&= %w[generation producer_digest].all? { |key| digest?(state.fetch(key)) }
        raise ManagedProject::InvalidState, 'Invalid management identity' unless valid
      end

      def positive_revision?(value)
        value.is_a?(Integer) && value.positive?
      end

      def digest?(value)
        value.is_a?(String) && value.match?(/\A[0-9a-f]{64}\z/)
      end

      def validate_entries(entries)
        raise ManagedProject::InvalidState, 'Invalid file inventory' unless entries.is_a?(Hash)

        Files.unique!(entries.keys)
        entries.each do |path, entry|
          Files.relative!(path)
          validate_entry(entry)
        end
      end

      def valid_producer?(entry)
        entry.fetch('source').is_a?(String) && entry.fetch('mode').is_a?(Integer) && (0..0o777).cover?(entry['mode'])
      end

      def validate_entry(entry)
        valid = %w[generated user].include?(entry.fetch('owner')) && [true, false].include?(entry.fetch('active'))
        valid &&= valid_producer?(entry) && valid_entity?(entry['entity'])
        valid &&= digest?(entry.fetch('digest')) if entry['owner'] == 'generated'
        raise ManagedProject::InvalidState, 'Invalid producer entry' unless valid
      end

      def valid_entity?(value)
        value.nil? || identifier?(value)
      end

      def validate_membership(state)
        entities = state.fetch('entities')
        valid = entities.is_a?(Array) && entities.all? { |name| identifier?(name) }
        raise ManagedProject::InvalidState, 'Invalid entities' unless valid

        Files.unique!(entities)
        active = state.fetch('files').select { |_path, entry| entry['active'] }
        validate_active(state, active, entities)
      end

      def validate_active(state, active, entities)
        valid = active.values.all? { |entry| entry['entity'].nil? || entities.include?(entry['entity']) }
        valid &&= sources(state) == state.fetch('sources') && generation(state) == state.fetch('generation')
        raise ManagedProject::InvalidState, 'Inconsistent source inventory or generation' unless valid
      end
    end
  end
end
