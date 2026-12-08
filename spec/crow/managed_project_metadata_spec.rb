# frozen_string_literal: true

require_relative '../managed/helpers'

RSpec.describe Crow::ManagedProject, :aggregate_failures do
  include_context 'with a managed project'

  def corrupt_state
    value = state
    yield value
    write('.crow/state.json', JSON.generate(value))
  end

  { 'schema' => 99, 'interface' => 99, 'project_id' => 'invalid', 'library' => '../bad',
    'revision' => -1, 'files' => [], 'entities' => 'not an array', 'sources' => [],
    'generation' => 'invalid', 'producer_digest' => 'invalid' }.each do |key, value|
    it "rejects malformed #{key}" do
      create('alpha')
      corrupt_state { |metadata| metadata[key] = value }
      expect { preview(operation: :update) }.to raise_error(described_class::InvalidState)
    end
  end

  it 'rejects invalid producer modes' do
    create('alpha')
    corrupt_state { |metadata| metadata['files'].values.first['mode'] = -1 }
    expect { preview(operation: :update) }.to raise_error(described_class::InvalidState)
  end

  it 'rejects missing required fields' do
    create('alpha')
    corrupt_state { |metadata| metadata.delete('entities') }
    expect { preview(operation: :update) }.to raise_error(described_class::InvalidState)
  end

  it 'rejects mismatched project markers' do
    create('alpha')
    write('.crow/project.json', '{}')
    expect { preview(operation: :update) }.to raise_error(described_class::InvalidState, /identity/)
  end

  it 'rejects non-directory transaction storage' do
    create('alpha')
    write('.crow/transactions', 'not a directory')
    expect { preview(operation: :update) }.to raise_error(described_class::InvalidState, /directory/)
  end

  it 'refuses a plan after a different generation commits' do
    create('alpha')
    stale = preview(operation: :update)
    apply(preview(model('beta'), operation: :update))
    expect { apply(stale) }.to raise_error(described_class::Conflict, /state changed/)
  end

  it 'refuses a creation plan after another creator publishes' do
    stale = preview
    create('alpha')
    expect { apply(stale) }.to raise_error(described_class::Conflict, /already exists/)
  end

  it 'refuses non-string validation paths' do
    create('alpha')
    expect { preview(operation: :update, validation_inputs: [nil]) }.to raise_error(described_class::InvalidState)
  end

  it 'refuses non-directory parents of validation files' do
    create('alpha')
    expect { preview(operation: :update, validation_inputs: ['README.md/child']) }
      .to raise_error(described_class::InvalidState, /directory/)
  end

  it 'reserves the generated helper namespace' do
    definition = Crow::LibDef.new('example', module_name: 'CrowGenerated')
    expect { preview(definition) }.to raise_error(described_class::Conflict, /reserved namespace/)
  end

  it 'rejects duplicate JSON keys rather than selecting an arbitrary value' do
    create('alpha')
    write('.crow/state.json', '{"schema":1,"schema":1}')
    expect { preview(operation: :update) }.to raise_error(described_class::InvalidState, /duplicate.*key/i)
  end

  it 'refuses colliding skeleton and class producers' do
    expect { preview(model('managed_lab_random')) }.to raise_error(described_class::Conflict, /Duplicate producer/)
  end
end
