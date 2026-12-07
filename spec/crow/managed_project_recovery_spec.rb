# frozen_string_literal: true

require_relative '../managed/helpers'

RSpec.describe Crow::ManagedProject, :aggregate_failures do
  include_context 'with a managed project'

  def interruption_hook(pattern)
    expected_root = target
    Module.new do
      define_method(:write) do |root, path, image, **options|
        super(root, path, image, **options)
        Process.exit!(73) if root == expected_root && pattern.match?(path)
      end
    end
  end

  def interrupted(plan, pattern)
    hook = interruption_hook(pattern)
    child = fork do
      Crow::Managed::Files.singleton_class.prepend(hook)
      apply(plan)
      Process.exit!(0)
    end
    _pid, status = Process.wait2(child)
    expect(status.exitstatus).to eq(73)
  end

  def interrupted_change(pattern)
    create('alpha')
    generation = state['generation']
    interrupted(changed_plan, pattern)
    generation
  end

  def reserved_users
    state['files'].select { |_path, entry| entry['owner'] == 'user' && !entry['active'] }.keys
  end

  def changed_plan
    preview(model('beta'), operation: :update)
  end

  it 'treats a project without an outstanding transaction as clean' do
    expect(described_class.recover(target: target)).to eq(status: :clean)
  end

  it 'keeps the old generation when interrupted before marker publication' do
    create('alpha')
    old = state
    interrupted(changed_plan, %r{/journal\.json\z})
    expect([described_class.recover(target: target)[:status], state]).to eq([:clean, old])
  end

  [%r{\A\.crow/transaction\.json\z}, %r{base/ruby_module_managed_lab\.c\z},
   %r{base/struct_beta\.c\z}, %r{lib/beta\.c\z}, %r{base/struct_alpha\.c\z}].each do |boundary|
    it "rolls back interruption at #{boundary} and reserves new user files" do
      old_generation = interrupted_change(boundary)
      result = described_class.recover(target: target)
      expect([result[:status], state['generation'], state['files']['ext/managed_lab/lib/beta.c']['active']])
        .to eq([:rolled_back, old_generation, false])
    end
  end

  it 'preserves edits to newly created scaffolds during rollback' do
    create('alpha')
    interrupted(changed_plan, %r{lib/beta\.c\z})
    write('ext/managed_lab/lib/beta.c', '// edited after interruption')
    described_class.recover(target: target)
    expect(read('ext/managed_lab/lib/beta.c')).to eq('// edited after interruption')
  end

  it 'requires explicit recreation of absent rollback reservations' do
    interrupted_change(%r{\A\.crow/transaction\.json\z})
    described_class.recover(target: target)
    expect(changed_plan.conflicts.join).to include('Missing reserved user file')
    reserved = reserved_users
    expect(preview(model('beta'), operation: :update, scaffold_creations: reserved).conflicts).to be_empty
  end

  it 'finalizes a committed generation after interruption at state commit' do
    create('alpha')
    plan = changed_plan
    interrupted(plan, %r{\A\.crow/state\.json\z})
    expect([described_class.recover(target: target)[:status], state['generation']])
      .to eq([:finalized, plan.state['generation']])
  end

  it 'refuses third-value generated edits without further payload changes' do
    interrupted_change(%r{\A\.crow/transaction\.json\z})
    write('ext/managed_lab/base/struct_alpha.c', '// third value')
    before = snapshot
    expect { described_class.recover(target: target) }.to raise_error(described_class::RecoveryConflict)
    expect(snapshot).to eq(before)
  end

  it 'refuses corrupt journals' do
    interrupted_change(%r{\A\.crow/transaction\.json\z})
    marker = JSON.parse(read('.crow/transaction.json'))
    write(".crow/transactions/#{marker['id']}/journal.json", '{}')
    expect { described_class.recover(target: target) }.to raise_error(described_class::RecoveryConflict, /Corrupt/)
  end

  it 'blocks updates while recovery is pending' do
    interrupted_change(%r{\A\.crow/transaction\.json\z})
    expect { changed_plan }.to raise_error(described_class::Interrupted)
  end

  def interrupted_recovery(pattern)
    hook = interruption_hook(pattern)
    child = fork do
      Crow::Managed::Files.singleton_class.prepend(hook)
      described_class.recover(target: target)
      Process.exit!(0)
    end
    _pid, status = Process.wait2(child)
    expect(status.exitstatus).to eq(73)
  end

  it 'resumes interrupted rollback in the same direction' do
    create('alpha')
    interrupted(changed_plan, %r{base/struct_alpha\.c\z})
    interrupted_recovery(%r{base/ruby_module_managed_lab\.c\z})
    expect(described_class.recover(target: target)[:status]).to eq(:rolled_back)
  end

  it 'refuses unexpected committed state during recovery' do
    interrupted_change(%r{\A\.crow/transaction\.json\z})
    write('.crow/state.json', '{}')
    expect { described_class.recover(target: target) }.to raise_error(described_class::RecoveryConflict)
  end

  it 'refuses malformed recovery markers' do
    create('alpha')
    write('.crow/transaction.json', JSON.generate('id' => '../escape', 'direction' => 'apply'))
    expect { described_class.recover(target: target) }.to raise_error(described_class::RecoveryConflict)
  end

  it 'refuses unreadable recovery JSON' do
    create('alpha')
    write('.crow/transaction.json', '{')
    expect { described_class.recover(target: target) }.to raise_error(described_class::RecoveryConflict)
  end

  def legacy_adoption
    plan = preview
    plan.payload.each { |path, image| write(path, image.fetch('bytes')) }
    classifications = plan.state['files'].to_h do |path, entry|
      digest = Digest::SHA256.hexdigest(read(path))
      [path, { 'owner' => entry['owner'], 'digest' => digest,
               'baseline' => { 'producer' => 'reviewed legacy fixture', 'digest' => digest } }]
    end
    described_class.plan_adoption(model('alpha'), target: target, classifications: classifications)
  end

  it 'recovers interrupted initial adoption without erasing user files' do
    interrupted(legacy_adoption, %r{\A\.crow/transaction\.json\z})
    expect(described_class.recover(target: target)[:status]).to eq(:rolled_back)
    expect(File.exist?(File.join(target, '.crow/enrollment.json'))).to be(true)
    expect(read('Rakefile')).to include('tasks/crow_generated.rake')
  end

  def edit_journal
    marker = JSON.parse(read('.crow/transaction.json'))
    path = ".crow/transactions/#{marker['id']}/journal.json"
    journal = JSON.parse(read(path))
    yield journal
    bytes = Crow::Managed::Files.json(journal)
    write(path, bytes)
    marker['digest'] = Digest::SHA256.hexdigest(bytes)
    write('.crow/transaction.json', JSON.generate(marker))
  end

  it 'refuses recovery journals with mismatched project identities' do
    interrupted_change(%r{\A\.crow/transaction\.json\z})
    edit_journal { |journal| journal['new']['project_id'] = 'f' * 32 }
    expect { described_class.recover(target: target) }.to raise_error(described_class::RecoveryConflict, /identity/)
  end

  it 'refuses recovery journals with incomplete image sets' do
    interrupted_change(%r{\A\.crow/transaction\.json\z})
    edit_journal { |journal| journal['after'].delete('ext/managed_lab/util/mt.c') }
    expect { described_class.recover(target: target) }.to raise_error(described_class::RecoveryConflict, /Incomplete/)
  end

  it 'checks generated journal images against their recorded baseline' do
    interrupted_change(%r{\A\.crow/transaction\.json\z})
    edit_journal do |journal|
      journal['before']['ext/managed_lab/base/ruby_module_managed_lab.c']['base64'] = ['wrong bytes'].pack('m0')
    end
    expect { described_class.recover(target: target) }.to raise_error(described_class::RecoveryConflict, /inventory/)
  end

  it 'refuses malformed blob modes' do
    interrupted_change(%r{\A\.crow/transaction\.json\z})
    edit_journal { |journal| journal['after'].values.compact.first['mode'] = -1 }
    expect { described_class.recover(target: target) }.to raise_error(described_class::RecoveryConflict, /mode/)
  end

  it 'refuses journal operations that target user-owned files' do
    interrupted_change(%r{\A\.crow/transaction\.json\z})
    edit_journal { |journal| journal['after']['README.md'] = journal['before']['README.md'] }
    expect { described_class.recover(target: target) }.to raise_error(described_class::RecoveryConflict, /user content/)
  end

  it 'refuses invalid operation paths even in an otherwise readable journal' do
    interrupted_change(%r{\A\.crow/transaction\.json\z})
    edit_journal { |journal| journal['changes'] << 'unknown.c' }
    expect { described_class.recover(target: target) }.to raise_error(described_class::RecoveryConflict, /operations/)
  end

  it 'refuses recovery with a changed project marker' do
    interrupted_change(%r{\A\.crow/transaction\.json\z})
    write('.crow/project.json', '{}')
    expect { described_class.recover(target: target) }.to raise_error(described_class::RecoveryConflict, /identity/)
  end

  def retry_adoption(plan)
    classifications = plan.state['files'].to_h do |path, entry|
      digest = Digest::SHA256.hexdigest(read(path))
      [path, { 'owner' => entry['owner'], 'digest' => digest,
               'baseline' => { 'producer' => 'reviewed restored baseline', 'digest' => digest } }]
    end
    described_class.plan_adoption(model('alpha'), target: target, classifications: classifications)
  end

  it 'allows reviewed adoption to resume after enrollment rollback' do
    plan = legacy_adoption
    interrupted(plan, %r{\A\.crow/transaction\.json\z})
    described_class.recover(target: target)
    apply(retry_adoption(plan))
    expect(state['entities']).to eq(['alpha'])
  end

  def update_paths
    create('alpha')
    paths = changed_plan.changes.map { |change| change[:path] }
    FileUtils.remove_entry(target)
    paths
  end

  def recover_after_path(path)
    generation = interrupted_change(/\A#{Regexp.escape(path)}\z/)
    expect(described_class.recover(target: target)[:status]).to eq(:rolled_back)
    expect(state['generation']).to eq(generation)
    FileUtils.remove_entry(target)
  end

  it 'recovers interruption after every generated replacement, deletion and scaffold creation' do
    paths = update_paths
    expect(paths).not_to be_empty
    paths.each { |path| recover_after_path(path) }
  end

  it 'refuses inconsistent journal revision sequences' do
    interrupted_change(%r{\A\.crow/transaction\.json\z})
    edit_journal { |journal| journal['new']['revision'] += 1 }
    expect { described_class.recover(target: target) }.to raise_error(described_class::RecoveryConflict, /revisions/)
  end
end
