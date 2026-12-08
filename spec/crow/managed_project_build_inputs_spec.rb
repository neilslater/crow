# frozen_string_literal: true

require_relative '../managed/helpers'

RSpec.describe Crow::ManagedProject, :aggregate_failures do
  include_context 'with a managed project'

  def driver
    File.join(target, 'tasks/crow/managed_lab/build.rb')
  end

  def compile
    successful(RbConfig.ruby, '-e',
               "require #{driver.inspect}; CrowGenerated::ManagedLab::Driver.compile(root: #{target.inspect})")
  end

  def load_status
    command(RbConfig.ruby, '-Ilib', '-e', "require 'managed_lab'").last
  end

  def configure_custom_inputs
    create('alpha')
    write('ext/managed_lab/custom/extra.c',
          "#include \"nested/value.h\"\nint extra_value(void) { return EXTRA_VALUE; }\n")
    write('ext/managed_lab/custom/nested/value.h', '#define EXTRA_VALUE 27')
    write('ext/managed_lab/custom/config.json', '{}')
    options = "user_sources: ['custom/extra.c'], user_headers: ['custom/nested/value.h'], " \
              "include_dirs: ['custom'], config_inputs: ['custom/config.json']"
    write('ext/managed_lab/extconf.rb',
          read('ext/managed_lab/extconf.rb').sub('Build.configure!', "Build.configure!(#{options})"))
  end

  def inventory(options)
    script = "require_relative 'ext/managed_lab/base/build_config'; p CrowGenerated::ManagedLab::Build.inventory(#{options})"
    command(RbConfig.ruby, '-e', script)
  end

  it 'registers independent sources, nested headers and configuration inputs' do
    configure_custom_inputs
    expect(compile).to include('extra.c')
    stamp = JSON.parse(read('.crow/builds/managed_lab.json'))
    expect(stamp['inputs'].keys).to include('ext/managed_lab/custom/nested/value.h',
                                            'ext/managed_lab/custom/config.json')
  end

  it 'invalidates a build when a declared custom configuration changes' do
    configure_custom_inputs
    compile
    write('ext/managed_lab/custom/config.json', '{"changed":true}')
    expect(load_status.success?).to be(false)
  end

  it 'rejects missing registered sources before configuration' do
    create('alpha')
    expect(inventory("user_sources: ['missing.c']").last.success?).to be(false)
  end

  it 'rejects source object basename collisions' do
    create('alpha')
    write('ext/managed_lab/custom/alpha.c', '// duplicate basename')
    expect(inventory("user_sources: ['custom/alpha.c']")[1]).to include('Duplicate object basename')
  end

  it 'rejects registration paths outside the extension root' do
    create('alpha')
    expect(inventory("user_sources: ['../escape.c']").last.success?).to be(false)
  end

  def configuration_drift
    configure_custom_inputs
    compile
    extconf = read('ext/managed_lab/extconf.rb')
    extconf += "\nFile.open(File.join(__dir__, 'custom/config.json'), 'a') { |file| file.write(' ') }\n"
    write('ext/managed_lab/extconf.rb', extconf)
  end

  it 'refuses configuration drift between discovery and final configuration' do
    configuration_drift
    script = "require #{driver.inspect}; CrowGenerated::ManagedLab::Driver.compile(root: #{target.inspect})"
    expect(command(RbConfig.ruby, '-e', script)[1]).to include('Build inputs changed')
  end

  it 'refuses calling configure twice' do
    create('alpha')
    script = "require 'mkmf'; require_relative 'ext/managed_lab/base/build_config'; " \
             '2.times { CrowGenerated::ManagedLab::Build.configure! }'
    expect(command(RbConfig.ruby, '-e', script)[1]).to include('called twice')
  end

  def interrupt_publication
    fixture = File.expand_path('../fixtures/managed/interrupt_publication.rb', __dir__)
    command(RbConfig.ruby, fixture, driver, target).last.exitstatus
  end

  it 'refuses loading a native artifact published without its matching stamp' do
    create('alpha')
    expect(interrupt_publication).to eq(73)
    expect(load_status.success?).to be(false)
    compile
    expect(load_status.success?).to be(true)
  end

  it 'builds from a working directory outside the project' do
    create('alpha')
    script = "Dir.chdir(#{directory.inspect}); require #{driver.inspect}; " \
             "CrowGenerated::ManagedLab::Driver.compile(root: #{target.inspect})"
    expect(successful(RbConfig.ruby, '-e', script)).to include('linking shared-object')
  end
end
