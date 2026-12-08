# frozen_string_literal: true

require_relative '../managed/helpers'

RSpec.describe Crow::ManagedProject, :aggregate_failures do
  include_context 'with a managed project'

  def build_commands
    [[RbConfig.ruby, '-S', 'bundle', 'lock', '--local'], [RbConfig.ruby, '-S', 'bundle', 'exec', 'rake']]
  end

  def compile
    successful(RbConfig.ruby, '-S', 'bundle', 'lock', '--local')
    successful(RbConfig.ruby, '-S', 'bundle', 'exec', 'rake')
  end

  def load_native
    command(RbConfig.ruby, '-Ilib', '-e', "require 'managed_lab'; p ManagedLab.constants.sort")
  end

  def replace_class
    create('alpha')
    compile
    apply(preview(model('beta'), operation: :update), build_commands)
    write('ext/managed_lab/lib/alpha.c', 'retired code is never compiled')
  end

  def break_header
    create('alpha')
    compile
    artifact = File.join(target, 'lib/managed_lab', "managed_lab.#{RbConfig::CONFIG.fetch('DLEXT')}")
    digest = Digest::SHA256.file(artifact).hexdigest
    write('ext/managed_lab/lib/alpha.h', 'invalid C header')
    [artifact, digest]
  end

  it 'validates real generated specs, publishes source only, then builds and loads without Crow' do
    result = apply(preview, build_commands)
    expect(result[:validation].last[:stdout]).to include('0 failures')
    expect(load_native.last.success?).to be(false)
    expect(compile).to include('0 failures')
    expect(load_native.first).to include('Alpha')
  end

  it 'rebuilds added/removed classes while preserving user code and ignoring retired sources' do
    replace_class

    expect(load_native.last.success?).to be(false)
    expect(compile).to include('0 failures')
    expect(load_native.first).to include('Beta')
    expect(load_native.first).not_to include('Alpha')
  end

  it 'refuses a stale header-only build and retains the prior binary on compiler failure' do
    artifact, digest = break_header

    expect(load_native.last.success?).to be(false)
    expect(command(RbConfig.ruby, '-S', 'rake', 'compile').last.success?).to be(false)
    expect(Digest::SHA256.file(artifact).hexdigest).to eq(digest)
  end

  it 'builds and loads source distributions with no local Crow state' do
    create('alpha')
    FileUtils.mv(File.join(target, '.crow'), File.join(directory, 'management-backup'))
    expect(compile).to include('0 failures')
    expect(load_native.last.success?).to be(true)
  end

  it 'compiles and tests managed Numo-backed model output' do
    definition = Crow::LibDef.new('managed_lab', structs: [
                                    { name: 'table', attributes: [{ name: 'data', ctype: :NARRAY_DOUBLE,
                                                                    init: { rank_expr: '2', shape_exprs: %w[2 3] } }] }
                                  ])
    expect(apply(preview(definition), build_commands)[:validation].last[:stdout]).to include('0 failures')
  end
end
