# frozen_string_literal: true

module Crow
  module Managed
    # Deeply frozen rendered request; no references to a caller's mutable model.
    class Plan
      attr_reader :target, :operation, :state, :old_state, :payload, :before, :inputs,
                  :controls, :changes, :conflicts, :integration_actions, :input_digest, :preview

      def initialize(data)
        Marshal.load(Marshal.dump(data)).each { |key, value| instance_variable_set("@#{key}", value) }
        @input_digest = digest_inputs
        @preview = describe
        instance_variables.each { |name| Files.freeze_tree(instance_variable_get(name)) }
        freeze
      end

      def recheck!
        raise ManagedProject::Conflict, 'Project root moved since preview' unless Files.root(target) == target
        return check_absence if operation == :create

        current = old_state && State.load(target)
        raise ManagedProject::Conflict, 'Management state changed since preview' unless current == old_state

        check_controls
        check_inputs
      end

      def ready!
        raise ManagedProject::Conflict, conflicts.join("\n") unless conflicts.empty?
        raise ManagedProject::IntegrationRequired, integration_actions.join("\n") unless integration_actions.empty?
      end

      private

      def digest_inputs
        images = [before, inputs, payload, controls].map do |group|
          group.transform_values { |image| Files.signature(image) }
        end
        Files.digest(JSON.generate([operation, state, images]))
      end

      def describe
        { operation: operation, target: target, changes: changes, conflicts: conflicts,
          integration_actions: integration_actions, input_digest: input_digest, inactive_user_paths: inactive_users }
      end

      def inactive_users
        state['files'].select { |_path, entry| entry['owner'] == 'user' && !entry['active'] }.keys
      end

      def check_absence
        raise ManagedProject::Conflict, 'Creation target already exists' if File.exist?(target)
      end

      def check_controls
        controls.each do |path, image|
          next if Files.image(target, path, control: true) == image

          raise ManagedProject::Conflict, "Enrollment changed since preview: #{path}"
        end
      end

      def check_inputs
        before.merge(inputs).each do |path, image|
          next if Files.image(target, path) == image

          raise ManagedProject::Conflict, "Input changed since preview: #{path}"
        end
      end
    end
  end
end
