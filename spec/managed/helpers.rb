# frozen_string_literal: true

require 'spec_helper'
require 'open3'

module ManagedExamples
  def model(*names)
    Crow::LibDef.new('managed_lab', structs: names.map do |name|
      { name: name, attributes: [{ name: 'value', ctype: :int, ruby_write: true }] }
    end)
  end

  def preview(definition = model('alpha'), operation: :create, **)
    Crow::ManagedProject.plan(definition, target: target, operation: operation, **)
  end

  def apply(plan, commands = [[RbConfig.ruby, '-e', 'exit 0']])
    Crow::ManagedProject.apply(plan, validation: commands)
  end

  def create(*names)
    apply(preview(model(*names)))
  end

  def write(path, bytes)
    absolute = File.join(target, path)
    FileUtils.mkdir_p(File.dirname(absolute))
    File.binwrite(absolute, bytes)
  end

  def read(path)
    File.binread(File.join(target, path))
  end

  def state
    JSON.parse(read('.crow/state.json'))
  end

  def snapshot
    Dir.glob(File.join(target, '**', '*'), File::FNM_DOTMATCH).select { |path| File.file?(path) }.to_h do |path|
      [path.delete_prefix("#{target}/"), [File.binread(path), File.stat(path).mode & 0o777]]
    end
  end

  def command(*arguments)
    Bundler.with_unbundled_env { Open3.capture3(*arguments, chdir: target) }
  end

  def successful(*)
    stdout, stderr, status = command(*)
    expect(status.success?).to be(true), stdout + stderr
    stdout
  end
end

RSpec.shared_context 'with a managed project' do
  include ManagedExamples

  let(:directory) { File.realpath(Dir.mktmpdir('crow-managed-spec-')) }
  let(:target) { File.join(directory, 'project') }

  after { FileUtils.remove_entry(directory) }
end
