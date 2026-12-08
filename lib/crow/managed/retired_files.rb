# frozen_string_literal: true

module Crow
  module Managed
    # Removal preserves user reservations and retires only verified generated output.
    module RetiredFiles
      private

      def preserve_retired
        return unless @old

        (@old['files'].keys - @entries.keys).each do |path|
          entry = @old['files'].fetch(path)
          current = Files.image(@target, path)
          @before[path] = current
          retire(path, entry, current)
        end
      end

      def retire(path, entry, current)
        if entry['owner'] == 'generated'
          check_baseline(path, current, entry)
          @payload[path] = nil
        else
          @entries[path] = entry.merge('active' => false)
          @inputs[path] = current if current
          @conflicts << "Missing reserved user file: #{path}" unless current || !entry['active']
        end
      end

      def preserve_enrollment
        return unless @reservations

        (@reservations.keys - @entries.keys).each do |path|
          entry = @reservations.fetch(path).merge('active' => false)
          current = Files.image(@target, path)
          @before[path] = current
          retire(path, entry, current)
        end
      end
    end
  end
end
