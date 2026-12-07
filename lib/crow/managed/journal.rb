# frozen_string_literal: true

module Crow
  module Managed
    # Recovery journal validation completes before any payload mutation.
    module Journal
      private

      def load_journal
        @marker = Files.read_json(@root, '.crow/transaction.json')
        validate_marker
        @journal = Files.read_json(@root, ".crow/transactions/#{@marker['id']}/journal.json")
        unless Files.digest(Files.json(@journal)) == @marker['digest']
          raise ManagedProject::RecoveryConflict, 'Corrupt transaction journal'
        end

        validate_states
        @before = decode(@journal.fetch('before'))
        @after = decode(@journal.fetch('after'))
        validate_operations
      end

      def validate_marker
        valid = @marker.fetch('id').match?(/\A[0-9a-f]{32}\z/)
        valid &&= %w[apply rollback].include?(@marker.fetch('direction'))
        raise ManagedProject::RecoveryConflict, 'Invalid transaction marker' unless valid
      end

      def validate_states
        states = %w[old new rollback].filter_map { |key| @journal.fetch(key) }
        states.each { |state| State.validate(state) }
        validate_revisions
        identities = states.map { |state| State.marker(state) }
        raise ManagedProject::RecoveryConflict, 'Journal identity mismatch' unless identities.uniq.size == 1
      end

      def validate_revisions
        old, current, rollback = @journal.values_at('old', 'new', 'rollback')
        valid = if old
                  rollback && current['revision'] == old['revision'] + 1 &&
                    rollback['revision'] == current['revision'] + 1 && rollback['generation'] == old['generation']
                else
                  current['revision'] == 1 && rollback.nil?
                end
        raise ManagedProject::RecoveryConflict, 'Inconsistent journal revisions or rollback generation' unless valid
      end

      def decode(images)
        images.to_h do |path, image|
          Files.relative!(path)
          value = image && decode_image(image)
          [path, value]
        end
      end

      def decode_image(image)
        mode = image.fetch('mode')
        unless mode.is_a?(Integer) && (0..0o777).cover?(mode)
          raise ManagedProject::RecoveryConflict,
                'Invalid journal mode'
        end

        { 'bytes' => image.fetch('base64').unpack1('m0'), 'mode' => mode }
      end

      def validate_operations
        [@before.keys, @after.keys, @journal.fetch('changes')].each { |paths| Files.unique!(paths) }
        validate_paths(known_entries)
        validate_completeness
        @after.each { |path, image| check_recorded_image(path, image, @journal['new']) }
        return unless @journal['old']

        @before.each { |path, image| check_recorded_image(path, image, @journal['old']) }
      end

      def known_entries
        @journal.fetch('new').fetch('files').merge(@journal.dig('old', 'files') || {})
      end

      def validate_paths(known)
        valid = @journal['changes'].all? { |path| @before.key?(path) && @after.key?(path) && known.key?(path) }
        valid &&= @after.keys.all? { |path| known.key?(path) }
        raise ManagedProject::RecoveryConflict, 'Invalid journal operations' unless valid
      end

      def validate_completeness
        generated = recorded_generated_paths
        valid = (generated - @before.keys).empty? && (generated - @after.keys).empty?
        valid &&= changed_paths.sort == @journal['changes'].sort
        raise ManagedProject::RecoveryConflict, 'Incomplete journal payload' unless valid

        validate_user_writes
      end

      def recorded_generated_paths
        known_entries.select { |_path, entry| entry['owner'] == 'generated' }.keys
      end

      def changed_paths
        @after.keys.reject { |path| @after[path] == @before[path] }
      end

      def validate_user_writes
        @after.each_key do |path|
          next unless known_entries[path]['owner'] == 'user' && @before[path]

          raise ManagedProject::RecoveryConflict, 'Journal attempts to overwrite user content'
        end
      end

      def check_recorded_image(path, image, state)
        entry = state['files'][path]
        return if entry && entry['owner'] == 'user'
        return if entry.nil? && image.nil?
        return if entry && Files.signature(image) == entry.slice('digest', 'mode')

        raise ManagedProject::RecoveryConflict, "Journal image disagrees with inventory: #{path}"
      end
    end
  end
end
