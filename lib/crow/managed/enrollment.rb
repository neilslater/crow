# frozen_string_literal: true

module Crow
  module Managed
    # Root and identity preconditions for managed enrollment.
    module Enrollment
      private

      def check_root
        raise ArgumentError, 'Operation must be :create or :update' unless %i[create update adopt].include?(@operation)

        Files.guard_legacy([File.dirname(@target)])
        if @operation == :create
          raise ManagedProject::Conflict, 'Creation requires an absent root' if File.exist?(@target)
        elsif !File.directory?(@target)
          raise ManagedProject::InvalidState, 'Existing project root required'
        end
        reject_nested
      end

      def reject_nested
        return unless File.directory?(@target)

        nested = Dir.glob(File.join(@target, '**', '.crow'), File::FNM_DOTMATCH).reject { |path| path == File.join(@target, '.crow') }
        raise ManagedProject::InvalidState, 'Nested managed roots are unsupported' unless nested.empty?
      end

      def controls
        %w[state.json project.json transaction.json enrollment.json].to_h do |name|
          path = ".crow/#{name}"
          [path, Files.image(@target, path, control: true)]
        end
      end

      def adoption_root
        enrollment = Files.path(@target, '.crow/enrollment.json', control: true)
        return Files.guard_legacy([@target]) unless File.exist?(enrollment)

        State.controls(@target)
        if controls.values_at('.crow/state.json', '.crow/project.json', '.crow/transaction.json').any?
          raise ManagedProject::InvalidState, 'Enrollment recovery or reconciliation is incomplete'
        end

        read_reservations
      end

      def read_reservations
        @reservations = Files.read_json(@target, '.crow/enrollment.json')
        State.validate_entries(@reservations)
        return if @reservations.values.all? { |entry| entry['owner'] == 'user' }

        raise ManagedProject::InvalidState, 'Invalid enrollment reservations'
      end

      def read_old
        @old = State.load(@target) if @operation == :update
        if @old && @old['library'] != @renderer.library
          raise ManagedProject::IntegrationRequired, 'Library identity changes require separate migration'
        end
        return unless @operation == :adopt

        adoption_root
        Adoption.new(@target, @renderer, @classifications).check(@actions)
      end
    end
  end
end
