# frozen_string_literal: true

module Crow
  module Managed
    # Portable payload paths and legacy write boundaries.
    module Paths
      RESERVED = %w[.crow .git .hg .svn .ssh .aws .bundle .env].freeze

      def relative!(path, control: false)
        raise ManagedProject::InvalidState, 'Paths must be strings' unless path.is_a?(String)

        parts = path.split('/', -1)
        invalid = parts.empty? || parts.any? { |part| !safe_part?(part) }
        invalid ||= reserved?(parts, control)
        raise ManagedProject::InvalidState, "Unsafe relative path: #{path.inspect}" if invalid

        path
      end

      def reserved?(parts, control)
        !control && parts.any? { |part| RESERVED.include?(part) }
      end

      def safe_part?(part)
        part.match?(/\A[\w.-]+\z/) && part != '.' && part != '..'
      end

      def root(path)
        expanded = File.expand_path(path)
        existing = ancestors(expanded).find { |ancestor| File.exist?(ancestor) || File.symlink?(ancestor) }
        canonical = File.realpath(existing) + expanded.delete_prefix(existing)
        check_components(canonical)
        canonical
      rescue Errno::ENOENT, Errno::ENOTDIR => e
        raise ManagedProject::InvalidState, e.message
      end

      def check_components(path)
        parent = File.dirname(path)
        check_components(parent) unless parent == path
        return unless File.exist?(path) || File.symlink?(path)

        stat = File.lstat(path)
        raise ManagedProject::InvalidState, "Unsafe filesystem path: #{path}" unless stat.file? || stat.directory?
      end

      def path(root, relative, control: false)
        relative!(relative, control: control)
        full = relative.split('/').inject(root) do |parent, part|
          check_alias(parent, part)
          File.join(parent, part)
        end
        check_components(full)
        full
      end

      def check_alias(parent, part)
        if File.exist?(parent) && !File.directory?(parent)
          raise ManagedProject::InvalidState, "Expected directory: #{parent}"
        end
        return unless File.directory?(parent)
        return unless Dir.children(parent).any? { |name| name != part && name.downcase == part.downcase }

        raise ManagedProject::InvalidState, "Case-aliased path: #{part}"
      end

      def ancestors(path)
        result = []
        loop do
          result << path
          parent = File.dirname(path)
          break if parent == path

          path = parent
        end
        result
      end

      def legacy_ancestors(path)
        lexical = ancestors(File.expand_path(path))
        existing = lexical.find { |ancestor| File.exist?(ancestor) }
        (lexical + ancestors(File.realpath(existing))).uniq
      end

      def guard_legacy(paths)
        paths.each do |path|
          legacy_ancestors(path).each do |ancestor|
            marker = File.join(ancestor, '.crow')
            next unless File.exist?(marker) || File.symlink?(marker)

            raise ManagedProject::Conflict,
                  "Managed project at #{ancestor}; use Crow::ManagedProject or reviewed adoption"
          end
        end
      end

      def unique!(paths)
        lowered = paths.map(&:downcase)
        return if lowered.uniq.size == lowered.size

        raise ManagedProject::InvalidState, 'Duplicate or case-colliding paths'
      end
    end
  end
end
