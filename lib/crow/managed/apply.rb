# frozen_string_literal: true

module Crow
  module Managed
    # Validates complete scratch candidates before touching live payload.
    class Apply
      def initialize(plan, validation)
        @plan = plan
        @validation = validation
        @results = []
        valid = validation.is_a?(Array) && !validation.empty? && validation.all? { |command| valid_command?(command) }
        raise ArgumentError, 'Validation requires nonempty executable/argument arrays' unless valid
      end

      def run
        @plan.ready!
        @plan.recheck!
        @plan.operation == :create ? create : update
        { changes: @plan.changes, validation: @results, generation: @plan.state['generation'],
          inactive_user_paths: @plan.preview[:inactive_user_paths], rebuild_required: !@plan.changes.empty? }
      end

      private

      def valid_command?(command)
        command.is_a?(Array) && !command.empty? && command.all? { |arg| arg.is_a?(String) && !arg.include?("\0") }
      end

      def populate(root)
        @plan.inputs.each { |path, image| Files.write(root, path, image) }
        @plan.payload.each { |path, image| Files.write(root, path, image) }
        State.install(root, @plan.state)
      end

      def validate
        Dir.mktmpdir('crow-validation-') do |temporary|
          candidate = File.realpath(temporary)
          populate(candidate)
          @validation.each { |command| validate_command(candidate, command) }
          verify_candidate(candidate)
        end
        @plan.recheck!
      end

      def verify_candidate(candidate)
        @plan.inputs.merge(@plan.payload).each do |path, image|
          next if Files.image(candidate, path) == image

          raise ManagedProject::ValidationFailed, "Validation changed candidate input: #{path}"
        end
        return if State.load(candidate) == @plan.state

        raise ManagedProject::ValidationFailed, 'Validation changed candidate management state'
      end

      def validate_command(candidate, command)
        stdout, stderr, status = capture(candidate, command)
        @results << { command: command, stdout: stdout, stderr: stderr, exitstatus: status.exitstatus }
        unless status.success?
          raise ManagedProject::ValidationFailed,
                "Candidate validation failed: #{command.inspect}\n#{stdout}#{stderr}"
        end
      rescue Errno::ENOENT => e
        raise ManagedProject::ValidationFailed, e.message
      end

      def capture(candidate, command)
        arguments = [[command.first, command.first], *command.drop(1)]
        return Open3.capture3(*arguments, chdir: candidate) unless defined?(Bundler)

        Bundler.with_unbundled_env { Open3.capture3(*arguments, chdir: candidate) }
      end

      def create
        parent = File.dirname(@plan.target)
        name = ".crow-create-#{Files.digest(File.basename(@plan.target).downcase)}.lock"
        Files.lock(parent, name) do
          @plan.recheck!
          validate
          Dir.mktmpdir('.crow-create-', parent) { |stage| publish(stage) }
        end
      end

      def publish(stage)
        populate(stage)
        @plan.recheck!
        File.rename(stage, @plan.target)
      ensure
        # Dir.mktmpdir owns cleanup; retain an empty staging directory after publication.
        FileUtils.mkdir_p(stage)
      end

      def update
        Files.lock(@plan.target, '.crow/lock') do
          @plan.recheck!
          validate
          return if @plan.changes.empty? && @plan.old_state == @plan.state

          Transaction.new(@plan).run
        end
      end
    end
  end
end
