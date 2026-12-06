# frozen_string_literal: true

require_relative 'paths'
require_relative 'json_data'

require 'digest'
require 'json'
require 'securerandom'

module Crow
  module Managed
    # Checked local filesystem access shared by planning and recovery.
    module Files
      extend Paths

      module_function

      def digest(bytes)
        Digest::SHA256.hexdigest(bytes)
      end

      def json(value)
        "#{JSON.pretty_generate(value)}\n"
      end

      def freeze_tree(value)
        case value
        when Hash then value.each do |key, item|
          freeze_tree(key)
          freeze_tree(item)
        end
        when Array then value.each { |item| freeze_tree(item) }
        end
        value.freeze
      end

      def image(root, relative, control: false)
        full = path(root, relative, control: control)
        return unless File.exist?(full)
        raise ManagedProject::InvalidState, "Expected regular file: #{relative}" unless File.file?(full)

        { 'bytes' => File.binread(full), 'mode' => File.stat(full).mode & 0o777 }
      end

      def signature(image)
        return unless image

        { 'digest' => digest(image.fetch('bytes')), 'mode' => image.fetch('mode') }
      end

      def write(root, relative, image, control: false)
        full = path(root, relative, control: control)
        return File.unlink(full) if image.nil? && File.exist?(full)
        return unless image

        FileUtils.mkdir_p(File.dirname(full))
        atomic(full, image.fetch('bytes'), image.fetch('mode'))
      end

      def atomic(full, bytes, mode = 0o644)
        temporary = "#{full}.crow-#{SecureRandom.hex(8)}"
        created = false
        File.open(temporary, File::WRONLY | File::CREAT | File::EXCL, mode) do |file|
          created = true
          write_temporary(file, bytes, mode)
          File.rename(temporary, full)
        end
      ensure
        File.unlink(temporary) if created && File.exist?(temporary)
      end

      def write_temporary(file, bytes, mode)
        file.binmode
        file.write(bytes)
        file.flush
        file.fsync
        file.chmod(mode)
      end

      def read_json(root, relative)
        JsonData.parse(image(root, relative, control: true).fetch('bytes'))
      rescue JSON::ParserError, NoMethodError, KeyError => e
        raise ManagedProject::InvalidState, "Invalid #{relative}: #{e.message}"
      end

      def lock(root, relative)
        full = path(root, relative, control: true)
        FileUtils.mkdir_p(File.dirname(full))
        File.open(full, File::RDWR | File::CREAT, 0o600) do |file|
          raise ManagedProject::Conflict, "Lock busy: #{relative}" unless file.flock(File::LOCK_EX | File::LOCK_NB)

          yield
        ensure
          file.flock(File::LOCK_UN)
        end
      end
    end
  end
end
