# frozen_string_literal: true

require_relative '../managed/helpers'

RSpec.describe Crow::ManagedProject, :aggregate_failures do
  include_context 'with a managed project'

  def mixed_plan
    create('alpha')
    plan = Crow::OutputPlan.new
    untouched = File.join(directory, 'untouched')
    plan.add(untouched, 'must not be written')
    plan.add(File.join(target, 'ext/managed_lab/base/new.c'), 'must refuse')
    [plan, untouched]
  end

  it 'checks every legacy destination before its first write' do
    plan, untouched = mixed_plan
    expect { plan.write }.to raise_error(described_class::Conflict)
    expect(File.exist?(untouched)).to be(false)
  end

  it 'guards individual struct and template writer entry points' do
    create('alpha')
    struct = model('alpha').structs.first
    expect { struct.write(File.join(target, 'ext/managed_lab')) }.to raise_error(described_class::Conflict)
    expect { struct.write_user(File.join(target, 'ext/managed_lab')) }.to raise_error(described_class::Conflict)
    expect { struct.write_specs(File.join(target, 'spec')) }.to raise_error(described_class::Conflict)
  end

  it 'refuses nested managed roots' do
    create('alpha')
    nested = File.join(target, 'child')
    expect { described_class.plan(model, target: nested, operation: :create) }.to raise_error(described_class::Conflict)
  end

  it 'refuses a containing unmanaged root with a managed descendant' do
    write('child/.crow/state.json', '{}')
    expect { described_class.plan_adoption(model, target: target, classifications: {}) }
      .to raise_error(described_class::InvalidState, /Nested/)
  end

  ['../escape', '/absolute', '.git/config', '.aws/credentials', 'bad name', 'empty//part'].each do |path|
    it "refuses unsafe validation input #{path}" do
      create('alpha')
      expect { preview(operation: :update, validation_inputs: [path]) }.to raise_error(described_class::InvalidState)
    end
  end

  it 'refuses symlinked output directories' do
    create('alpha')
    FileUtils.mv(File.join(target, 'ext'), File.join(directory, 'ext'))
    File.symlink(File.join(directory, 'ext'), File.join(target, 'ext'))
    expect { preview(operation: :update) }.to raise_error(described_class::InvalidState, /Unsafe/)
  end

  it 'refuses directory targets where a file is required' do
    create('alpha')
    File.unlink(File.join(target, 'README.md'))
    Dir.mkdir(File.join(target, 'README.md'))
    expect { preview(operation: :update) }.to raise_error(described_class::InvalidState, /regular file/)
  end

  it 'refuses case-colliding producer destinations' do
    definition = Crow::LibDef.new('managed_lab', structs: [{ name: 'alpha' }, { name: 'Alpha', struct_name: 'Other' }])
    expect { preview(definition) }.to raise_error(described_class::InvalidState, /colliding/)
  end

  it 'refuses case aliases already on disk' do
    create('alpha')
    File.rename(File.join(target, 'README.md'), File.join(target, 'Readme.md'))
    expect { preview(operation: :update) }.to raise_error(described_class::InvalidState, /Case-aliased/)
  end

  it 'refuses missing state instead of treating the tree as unmanaged' do
    create('alpha')
    File.unlink(File.join(target, '.crow/state.json'))
    expect { preview(operation: :update) }.to raise_error(described_class::InvalidState)
  end

  def with_project_lock
    create('alpha')
    lock = File.join(target, '.crow/lock')
    File.open(lock, 'w') do |file|
      file.flock(File::LOCK_EX)
      yield lock, file
    end
  end

  it 'honors a competing updater lock and preserves its inode' do
    with_project_lock do |lock, file|
      expect { apply(preview(operation: :update)) }.to raise_error(described_class::Conflict, /Lock busy/)
      expect(File.stat(lock).ino).to eq(file.stat.ino)
    end
  end

  it 'rehashes live inputs after candidate validation' do
    create('alpha')
    script = "File.write(#{File.join(target, 'README.md').inspect}, 'changed during validation')"
    expect { apply(preview(operation: :update), [[RbConfig.ruby, '-e', script]]) }
      .to raise_error(described_class::Conflict, /Input changed/)
  end
end
