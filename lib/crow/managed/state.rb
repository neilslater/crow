# frozen_string_literal: true

require_relative 'state_validation'

module Crow
  module Managed
    # Portable ownership metadata; payload hashes never authorize arbitrary writes.
    module State
      PROFILE = 'managed-kaggle-v1'
      extend StateValidation

      module_function

      def marker(state)
        state.slice('project_id', 'profile', 'library', 'interface')
      end

      def load(root)
        controls(root)
        if File.exist?(Files.path(root, '.crow/transaction.json', control: true))
          raise ManagedProject::Interrupted, 'Recover the interrupted Crow transaction first'
        end

        state = validate(Files.read_json(root, '.crow/state.json'))
        unless marker(state) == Files.read_json(root, '.crow/project.json')
          raise ManagedProject::InvalidState, 'Project identity mismatch'
        end

        state
      end

      def controls(root)
        %w[state.json project.json .gitignore transaction.json lock enrollment.json].each do |name|
          Files.image(root, ".crow/#{name}", control: true)
        end
        %w[transactions builds].each do |name|
          path = Files.path(root, ".crow/#{name}", control: true)
          if File.exist?(path) && !File.directory?(path)
            raise ManagedProject::InvalidState,
                  "Expected directory: #{path}"
          end
        end
      end

      def generation(state)
        generated = state.fetch('files').select { |_path, entry| entry['owner'] == 'generated' }
        Files.digest(JSON.generate([state.fetch('library'), state.fetch('entities'), generated]))
      end

      def create(renderer, entries, old = nil)
        content = { 'generator_version' => Crow::VERSION, 'producer_digest' => producer_digest,
                    'entities' => renderer.entities, 'files' => entries }
        state = identity(renderer, old).merge(content)
        state['sources'] = sources(state)
        state['generation'] = generation(state)
        old && old.except('revision') == state.except('revision') ? old : state
      end

      def identity(renderer, old)
        { 'schema' => 1, 'interface' => 1, 'profile' => PROFILE, 'library' => renderer.library,
          'require_path' => "#{renderer.library}/#{renderer.library}",
          'project_id' => old ? old.fetch('project_id') : SecureRandom.hex(16),
          'revision' => old ? old.fetch('revision') + 1 : 1 }
      end

      def sources(state)
        active = state.fetch('files').select { |_path, entry| entry['active'] }
        active.keys.grep(%r{\Aext/#{state.fetch('library')}/.*\.c\z})
      end

      def producer_digest
        root = File.expand_path('../..', __dir__)
        paths = Dir.glob(File.join(root, '**', '*')).select { |path| File.file?(path) }.sort
        Files.digest(paths.map { |path| [path.delete_prefix(root), Files.digest(File.binread(path))] }.to_json)
      end

      def install(root, state)
        { 'state.json' => Files.json(state), 'project.json' => Files.json(marker(state)),
          '.gitignore' => "*\n!.gitignore\n!state.json\n!project.json\n" }.each do |name, bytes|
          Files.write(root, ".crow/#{name}", { 'bytes' => bytes, 'mode' => 0o644 }, control: true)
        end
      end
    end
  end
end
