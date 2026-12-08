# frozen_string_literal: true

module Crow
  module Managed
    # Stable native and Ruby integration for initial user scaffolds.
    module Joins
      private

      def native_joins
        put("ext/#{library}/base/all_bindings.h", render('all_bindings.h'))
        replace_in("ext/#{library}/base/ruby_module_#{library}.h", %r{#include "(?:base/ruby_class_|ruby/class_).*\n},
                   '')
        prepend_hooks
        entities.each do |name|
          path = "ext/#{library}/ruby/class_#{name}.h"
          replace_in(path, %r{#include "(?:base/ruby_class_|ruby/class_).*\n}, '')
          replace_in(path, '#include "base/shared_vars.h"',
                     "#include \"base/shared_vars.h\"\n#include \"base/all_bindings.h\"")
        end
      end

      def prepend_hooks
        path = "ext/#{library}/base/ruby_module_#{library}.c"
        includes = entities.map { |name| "#include \"ruby/class_#{name}.h\"\n" }.join
        files.fetch(path)['bytes'] = "#include \"base/all_bindings.h\"\n#{includes}#{files.fetch(path)['bytes']}"
      end

      def ruby_joins
        root = "lib/#{library}.rb"
        replace_in(root, "require 'numo/narray/alt'", "require '#{library}/generated/load'")
        replace_in(root, "require '#{library}/#{library}'\n", '')
        files.each do |path, entry|
          next unless path.start_with?('spec/generated/')

          entry['bytes'] = entry['bytes'].sub("require 'helpers'", "require_relative 'support'")
        end
        replace_in('Rakefile', %r{require 'rspec/core/rake_task'.*?(?=desc 'Import CSV')}m, render('root_tasks.rb'))
      end
    end
  end
end
