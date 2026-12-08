# frozen_string_literal: true

module Crow
  module Managed
    # Read-only discovery never infers generated ownership from filenames.
    class Inventory
      def initialize(target)
        @target = Files.root(target)
      end

      def report
        state, error = read_state
        known = state ? state.fetch('files') : {}
        { target: @target, managed: managed?, valid: !state.nil?,
          error: error, files: known, unknown_paths: paths - known.keys,
          integration_actions: state ? [] : ['Review exact ownership and integrate managed helpers before adoption'] }
      end

      private

      def managed?
        marker = File.join(@target, '.crow')
        File.exist?(marker) || File.symlink?(marker)
      end

      def read_state
        return [nil, nil] unless managed?

        [State.load(@target), nil]
      rescue ManagedProject::Error => e
        [nil, e.message]
      end

      def paths
        return [] unless File.directory?(@target)

        Dir.glob(File.join(@target, '**', '*'), File::FNM_DOTMATCH).filter_map do |path|
          relative = path.delete_prefix("#{@target}/")
          next if relative.split('/').any? { |part| Paths::RESERVED.include?(part) }
          next if File.directory?(path)

          Files.relative!(relative)
        end.sort
      end
    end
  end
end
