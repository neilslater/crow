# frozen_string_literal: true

module Crow
  module Managed
    # Durable-before-payload journal for cooperating process interruption recovery.
    class Transaction
      def initialize(plan)
        @plan = plan
        @root = plan.target
        @id = SecureRandom.hex(16)
      end

      def run
        journal = prepare
        marker = { 'id' => @id, 'digest' => Files.digest(Files.json(journal)), 'direction' => 'apply' }
        write_control('transaction.json', marker)
        @plan.changes.each { |change| apply_file(change[:path]) }
        verify_payload
        State.install(@root, @plan.state)
        Files.write(@root, '.crow/enrollment.json', nil, control: true)
        File.unlink(Files.path(@root, '.crow/transaction.json', control: true))
      rescue SystemCallError => e
        raise ManagedProject::Interrupted, "Managed write failed; inspect/recover before retrying: #{e.message}"
      end

      private

      def apply_file(path)
        unless Files.image(@root, path) == @plan.before.fetch(path)
          raise ManagedProject::Conflict, "File changed during apply; recover before retrying: #{path}"
        end

        Files.write(@root, path, @plan.payload.fetch(path))
      end

      def verify_payload
        @plan.payload.each do |path, image|
          next if Files.image(@root, path) == image

          raise ManagedProject::Interrupted, "Applied payload changed before commit: #{path}"
        end
      end

      def prepare
        reserve_journal
        journal = { 'old' => @plan.old_state, 'new' => @plan.state, 'rollback' => rollback_state,
                    'before' => encode(@plan.before), 'after' => encode(@plan.payload),
                    'changes' => @plan.changes.map { |change| change[:path] } }
        write_control("transactions/#{@id}/journal.json", journal)
        journal
      end

      def reserve_journal
        directory = Files.path(@root, ".crow/transactions/#{@id}", control: true)
        FileUtils.mkdir_p(File.dirname(directory))
        Dir.mkdir(directory)
      end

      def encode(images)
        images.transform_values do |image|
          image && { 'base64' => [image.fetch('bytes')].pack('m0'), 'mode' => image.fetch('mode') }
        end
      end

      def rollback_state
        return unless @plan.old_state

        state = Marshal.load(Marshal.dump(@plan.old_state))
        new_users.each { |path, entry| state['files'][path] = entry.merge('active' => false) }
        state['revision'] = @plan.state['revision'] + 1
        state
      end

      def new_users
        old_paths = @plan.old_state['files'].keys
        @plan.state['files'].select { |path, entry| entry['owner'] == 'user' && !old_paths.include?(path) }
      end

      def write_control(path, data)
        Files.write(@root, ".crow/#{path}", { 'bytes' => Files.json(data), 'mode' => 0o644 }, control: true)
      end
    end
  end
end
