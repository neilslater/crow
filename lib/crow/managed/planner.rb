# frozen_string_literal: true

require_relative 'enrollment'
require_relative 'retired_files'

module Crow
  module Managed
    # Builds complete requests from producer entries and checked live before-images.
    class Planner
      include Enrollment
      include RetiredFiles

      def initialize(model, target, operation, classifications = {})
        @target = Files.root(target)
        @operation = operation
        @classifications = classifications
        @renderer = Renderer.new(model)
        @conflicts = []
        @actions = []
        @before, @inputs, @payload, @entries = Array.new(4) { {} }
        check_root
      end

      def plan(validation_inputs, scaffold_creations)
        @scaffold_creations = scaffold_creations.map { |path| Files.relative!(path) }
        read_old
        @renderer.files.each { |path, entry| plan_file(path, entry) }
        complete_inventory(validation_inputs)
        build_plan
      end

      private

      def complete_inventory(validation_inputs)
        preserve_retired
        preserve_enrollment
        validation_inputs.each { |path| read_input(path) }
        Files.unique!(@entries.keys + (@inputs.keys - @entries.keys))
      end

      def build_plan
        state = State.create(@renderer, @entries, @old)
        Plan.new(target: @target, operation: @operation, old_state: @old, state: state,
                 payload: @payload, before: @before, inputs: @inputs, controls: controls, changes: changes,
                 conflicts: @conflicts, integration_actions: @actions)
      end

      def plan_file(path, entry)
        current = @operation == :create ? nil : Files.image(@target, path)
        @before[path] = current
        old_entry = old_entry(path)
        @entries[path] = entry.slice('owner', 'entity', 'source', 'mode', 'active')
        if entry['owner'] == 'generated'
          @entries[path]['digest'] = Files.digest(entry['bytes'])
          generated(path, entry, current, old_entry)
        else
          user(path, entry, current, old_entry)
        end
      end

      def old_entry(path)
        return @old['files'][path] if @old

        @reservations && @reservations[path]
      end

      def generated(path, entry, current, old_entry)
        if old_entry
          check_baseline(path, current, old_entry)
        elsif current && @operation != :adopt
          @conflicts << "Unowned destination: #{path}"
        end
        @payload[path] = entry.slice('bytes', 'mode')
      end

      def user(path, entry, current, old_entry)
        if current
          @inputs[path] = current
          user_ownership(path, old_entry)
        elsif old_entry && (old_entry['active'] || !@scaffold_creations.include?(path))
          @conflicts << "Missing reserved user file: #{path}; explicitly authorize scaffold creation"
        else
          @payload[path] = entry.slice('bytes', 'mode')
        end
      end

      def user_ownership(path, old_entry)
        @conflicts << "Unowned user destination: #{path}" if !old_entry && @operation != :adopt
        @conflicts << "Ownership cannot change: #{path}" if old_entry && old_entry['owner'] != 'user'
      end

      def check_baseline(path, current, entry)
        expected = entry.slice('digest', 'mode')
        return if entry['owner'] == 'generated' && Files.signature(current) == expected

        @conflicts << "Modified, missing or incorrectly owned generated file: #{path}"
      end

      def read_input(path)
        Files.relative!(path)
        image = Files.image(@target, path)
        raise ManagedProject::Conflict, "Missing validation input: #{path}" unless image

        @inputs[path] = image
      end

      def changes
        @payload.filter_map do |path, image|
          next if image == @before[path]

          { path: path, action: if image
                                  @before[path] ? :replace : :create
                                else
                                  :delete
                                end }
        end
      end
    end
  end
end

require_relative 'adoption'
