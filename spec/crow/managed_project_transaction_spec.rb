# frozen_string_literal: true

require_relative '../managed/helpers'

RSpec.describe Crow::ManagedProject, :aggregate_failures do
  include_context 'with a managed project'

  def after_write(trigger, &)
    allow(Crow::Managed::Files).to receive(:write).and_wrap_original do |method, root, path, image, **options|
      result = method.call(root, path, image, **options)
      yield if root == target && trigger.match?(path)
      result
    end
  end

  it 'rechecks live before-images immediately before replacement' do
    create('alpha')
    plan = preview(model('beta'), operation: :update)
    after_write(%r{\A\.crow/transaction\.json\z}) { write(plan.changes.first[:path], '// concurrent edit') }
    expect { apply(plan) }.to raise_error(described_class::Conflict, /during apply/)
  end

  def corrupt_after_last_write(plan)
    after_write(/\A#{Regexp.escape(plan.changes.last[:path])}\z/) do
      write(plan.changes.first[:path], '// changed again')
    end
  end

  it 'verifies the complete applied payload before committing state' do
    create('alpha')
    plan = preview(model('beta'), operation: :update)
    corrupt_after_last_write(plan)
    expect { apply(plan) }.to raise_error(described_class::Interrupted, /before commit/)
  end

  it 'reports filesystem write failure without claiming partial success' do
    create('alpha')
    after_write(%r{/journal\.json\z}) { raise Errno::ENOSPC }
    expect { apply(preview(model('beta'), operation: :update)) }.to raise_error(described_class::Interrupted)
  end

  it 'validates projects when Crow is loaded without Bundler' do
    hide_const('Bundler')
    expect(apply(preview)[:validation].first[:exitstatus]).to eq(0)
  end

  it 'removes temporary replacement files after a failed rename' do
    allow(File).to receive(:rename).and_raise(Errno::ENOSPC)
    path = File.join(directory, 'atomic-output')
    expect { Crow::Managed::Files.atomic(path, 'new bytes') }.to raise_error(Errno::ENOSPC)
    expect(Dir.children(directory)).to be_empty
  end

  it 'does not remove another writer temporary file on a name collision' do
    allow(SecureRandom).to receive(:hex).with(8).and_return('collision')
    path = File.join(directory, 'atomic-output')
    File.write("#{path}.crow-collision", 'other writer')
    expect { Crow::Managed::Files.atomic(path, 'new bytes') }.to raise_error(Errno::EEXIST)
    expect(File.read("#{path}.crow-collision")).to eq('other writer')
  end

  def colliding_journal
    create('alpha')
    allow(SecureRandom).to receive(:hex).and_call_original
    allow(SecureRandom).to receive(:hex).with(16).and_return('a' * 32)
    apply(preview(model('beta'), operation: :update))
    read(".crow/transactions/#{'a' * 32}/journal.json")
  end

  it 'preserves retained recovery snapshots if a transaction identifier collides' do
    original = colliding_journal
    expect { apply(preview(model('alpha'), operation: :update)) }.to raise_error(described_class::Interrupted)
    expect(read(".crow/transactions/#{'a' * 32}/journal.json")).to eq(original)
  end
end
