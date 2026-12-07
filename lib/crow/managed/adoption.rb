# frozen_string_literal: true

module Crow
  module Managed
    # Checks explicit reviewed ownership and stable joins before legacy enrollment.
    class Adoption
      def initialize(target, renderer, classifications)
        @target = target
        @renderer = renderer
        @classifications = classifications
      end

      def check(actions)
        @classifications.each_key { |path| Files.relative!(path) }
        unsupported_classifications(actions)
        classifications(actions)
        integrations(actions)
        legacy_specs(actions)
      end

      private

      def unsupported_classifications(actions)
        (@classifications.keys - @renderer.files.keys).each do |path|
          actions << "Unsupported ownership claim: #{path}; reconcile it separately and omit this classification"
        end
      end

      def classifications(actions)
        @renderer.files.each do |path, entry|
          current = Files.image(@target, path)
          next unless current

          classification = @classifications[path]
          actions << "Review classification and baseline: #{path}" unless valid?(classification, entry, current)
        end
      end

      def integrations(actions)
        joins.each do |path, token|
          image = Files.image(@target, path)
          actions << "Integrate #{token} in #{path}" unless image && image['bytes'].include?(token)
        end
      end

      def valid?(classification, entry, current)
        return false unless classification.is_a?(Hash) && classification['owner'] == entry['owner']
        return false unless classification['digest'] == Files.signature(current)['digest']
        return true if entry['owner'] == 'user'

        baseline?(classification)
      end

      def baseline?(classification)
        baseline = classification['baseline']
        baseline.is_a?(Hash) && baseline['digest'] == classification['digest'] &&
          baseline['producer'].is_a?(String) && !baseline['producer'].empty?
      end

      def joins
        library = @renderer.library
        paths = { 'Rakefile' => 'tasks/crow_generated.rake', "lib/#{library}.rb" => "#{library}/generated/load",
                  "ext/#{library}/extconf.rb" => 'Build.configure!' }
        @renderer.entities.each { |name| paths["ext/#{library}/ruby/class_#{name}.h"] = 'base/all_bindings.h' }
        paths
      end

      def legacy_specs(actions)
        paths = @renderer.entities.map { |name| "spec/#{name}_spec.rb" }
        paths << "spec/#{@renderer.library}_random_spec.rb"
        paths.each do |path|
          next unless File.exist?(Files.path(@target, path))

          actions << "Preserve/move mixed legacy suite outside discovery: #{path}"
        end
      end
    end
  end
end
