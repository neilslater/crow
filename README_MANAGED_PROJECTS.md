# Managed projects with Crow

Crow generates the repetitive C and Ruby code needed to expose C structs as Ruby
classes. You describe the classes in Ruby, then add your own algorithms, methods,
and tests to the project it creates.

A **managed project** remembers which files Crow generated and which files belong
to you. This lets you change your class definitions and generate the project
again without replacing your custom code. Before changing the project, Crow
prepares a proposed update and runs your chosen checks in a temporary directory.
It refuses an update if a generated file has been edited unexpectedly.

This guide takes you through creating and maintaining a project using
`Crow::ManagedProject`. It assumes familiarity with Ruby and native extensions,
but no previous experience with Crow.

## How the workflow fits together

There are two pieces of Ruby code to keep distinct:

- Your **generator script** uses the Crow gem to describe the library and request
  generation. Keep this script so you can repeat and change the generation later.
- Your **generated project** contains the extension, its Ruby library, tests, and
  build helpers. It does not need the Crow gem to build or run.

The usual cycle is:

1. Edit the class definitions in your generator script.
2. Create a plan and review the files it would create, replace, or remove.
3. Apply the plan. Crow first compiles and tests a temporary copy using the
   commands you supply, then writes the approved source changes to the project.
4. Build and test in the project directory, and commit the changes to Git.

Editing your own Ruby or C implementation usually needs only the last step.
Regeneration is needed when you change the definitions supplied to Crow.

The managed API is opt-in. Calling `model.create_project(...)` uses the older
workflow, with different overwrite rules. Use `Crow::ManagedProject` throughout
this guide; the older writers deliberately refuse managed project directories.

## Before you start

You need Ruby 3.3 or newer, Bundler, a working C compiler, `make`, and the Ruby
development headers for your Ruby installation. The generated project also uses
Numo NArray, Rake, RSpec, and the other gems listed below. Even a simple project
without array fields currently uses the Numo dependency.

Crow is intentionally not published to RubyGems under this name. The public
RubyGems gem named `crow` is a different project. Use a checkout of this
repository, and refer to that checkout from your generator's Gemfile.

For the example, create a directory such as `~/crow-example-tools` for the
generator. Save the following as its `Gemfile`, changing the Crow path to your
checkout:

```ruby
source 'https://rubygems.org'

gem 'crow', path: '/absolute/path/to/crow'

# Install the generated project's dependencies before its first validation.
gem 'bundler', '>= 1.3'
gem 'csv'
gem 'numo-narray-alt', '>= 0.9.9', '< 0.11'
gem 'rake', '>= 1.9.1'
gem 'rake-compiler', '>= 0.8.3'
gem 'rspec', '>= 2.13.0'
gem 'yard', '>= 0.8.7.2'
```

From that directory, run:

```sh
bundle install
```

The extra entries match the generated project's initial Gemfile. Installing them
now allows the first validation to resolve that Gemfile locally. Crow does not
install dependencies for you.

These examples assume gems are installed in the normal location for your selected
Ruby. If you use a project-specific Bundler install path, arrange for the generated
project and temporary validation directory to find those gems too. Validation
runs outside the generator's Bundler environment and does not automatically copy
its `.bundle/config`.

## Create your first project

Save this as `generate.rb` alongside the generator's Gemfile:

```ruby
require 'crow'
require 'pp'

model = Crow::LibDef.new(
  'example',
  structs: [
    {
      name: 'counter',
      attributes: [
        { name: 'value', ctype: :int, ruby_write: true, init: { expr: '.' } }
      ],
      init_params: [{ name: 'value', ctype: :int }]
    }
  ]
)

target = File.expand_path('~/crow-example')
plan = Crow::ManagedProject.plan(model, target: target, operation: :create)

pp plan.preview
abort 'Resolve the reported conflicts first' unless plan.conflicts.empty?
abort 'Complete the reported integration steps first' unless plan.integration_actions.empty?

# By default, show the proposal without writing the project.
exit unless ARGV.include?('--apply')

result = Crow::ManagedProject.apply(
  plan,
  validation: [
    ['bundle', 'lock', '--local'],
    ['bundle', 'exec', 'rake']
  ]
)

result[:validation].each do |check|
  puts check[:stdout]
  warn check[:stderr] unless check[:stderr].empty?
end
puts "Applied generation #{result[:generation]}"
```

This defines the Ruby class `Example::Counter`, backed by a C struct with an integer
field. `init_params` declares the argument to `Counter.new`; `init: { expr: '.' }`
initializes the field from the constructor argument with the same name. The field
is readable by default, and `ruby_write: true` adds a Ruby setter.

Choose a target directory that **does not yet exist**, even as an empty directory.
Its parent directory must already exist. Keep the generator outside that target
for the first creation.

Preview the project from the generator directory:

```sh
bundle exec ruby generate.rb
```

The preview is a Ruby hash. Its `changes` list contains a `path` and an `action`
(`:create`, `:replace`, or `:delete`) for each proposed file change. `conflicts`
lists files that cannot safely be changed; `integration_actions` lists required
manual setup. Both must be empty before applying. `input_digest` identifies the
contents used for this proposal; it is useful when recording what you reviewed.

Planning does not write to the target. When the preview looks right, run:

```sh
bundle exec ruby generate.rb --apply
```

This invocation makes and prints a fresh plan before applying it. Within that
invocation, Crow freezes the planned contents and checks that the relevant files
have not changed before writing them. If you change the model or project after
making a plan, make and review a new plan.

### What validation does

The commands in `validation:` run in order, with a temporary project as their
working directory. Each command is an array containing an executable and its
arguments, rather than a shell command string. A failed command prevents the
source update from being applied.

Here, `bundle lock --local` resolves the temporary project's dependencies using
installed gems, and `bundle exec rake` compiles its extension and runs its tests.
Validation may create build products, but must not rewrite the source files or
other inputs that Crow is checking. Avoid formatters or auto-correction commands
in this list.

Only the planned source changes are written to your project. The temporary
directory's compiled extension and newly created lockfile are not copied back.

### Build and try the result

In a shell using the same Ruby, switch to the new project:

```sh
cd ~/crow-example
bundle lock --local
bundle exec rake
bundle exec ruby -Ilib -e 'require "example"; counter = Example::Counter.new(3); counter.value += 2; puts counter.value'
```

The last command should print `5`.

The default Rake task compiles and tests. You can also use:

| Command | Purpose |
| --- | --- |
| `bundle exec rake compile` | Build the extension in this project. |
| `bundle exec rake test` | Build, then run both generated and custom specs. |
| `bundle exec rake crow:example:check` | Run the generated build-and-test task directly. |

The generated project currently starts from a data-processing example, so it
also contains CSV, solver, and submission code and tasks. These are starting
files you can adapt to your application; you do not need to run the data pipeline
to use `Example::Counter`. The message `Cannot load data, need to run first-time
import.` comes from this starter code when no dataset is present; it does not
prevent the counter example or its tests from running.

## Where to put your own code

Crow records two kinds of files: generated files it may replace, and files you
own. For files you own, Crow supplies an initial version and preserves subsequent
edits. You can also add new files of your own.

For the example project:

| Location | Who edits it? | What belongs there? |
| --- | --- | --- |
| `ext/example/base/`, `ext/example/util/` | Crow | Generated structs, Ruby bindings, and native support code. |
| `ext/example/lib/counter.c` and `.h` | You | Custom C operations on the counter. |
| `ext/example/ruby/class_counter.c` and `.h` | You | Custom methods exposed to Ruby and their registration. |
| `ext/example/extconf.rb` | You | Additional build configuration and custom source registration. |
| `lib/example.rb`, ordinary files in `lib/example/` | You | Library loading and application-specific Ruby code. |
| `lib/example/generated/` | Crow | Native extension loading checks. |
| `spec/generated/example/` | Crow | Tests of the generated behavior. |
| Other spec files, such as `spec/counter_behavior_spec.rb` | You | Tests of your own behavior. |
| `tasks/crow_generated.rake`, `tasks/crow/` | Crow | Build and test helpers. |
| `Rakefile`, `Gemfile`, `README.md`, license and ignore files | You | Project setup and documentation. |
| `docs/generated/example/` | Crow | Reference notes specific to the generated project. |

Do not customize generated files directly: an update will report those edits as
conflicts. Change your generator's definitions or put the behavior in your own
files instead. Root files such as the Rakefile are yours, but their calls into the
generated helpers must remain in place for managed builds to work.

Custom native headers should include `base/all_structs.h` for generated struct
declarations and `base/all_bindings.h` for generated Ruby binding declarations
where needed. Include other custom headers explicitly when calling your own C
functions. The initial custom files provide examples and initialization hooks.

Generated tests check the behavior Crow knows about. They do not replace tests
for your algorithms. Some definitions with custom C expressions produce pending
examples that require you to supply a meaningful fixture and expectation in your
own tests.

### Register additional C files and build inputs

The initial custom C files are already part of the build. If you add more files,
register them in your `ext/example/extconf.rb`. For example, after creating
`custom/extra.c`, `custom/extra.h`, and `custom/settings.json` beneath
`ext/example/`, its configuration could be:

```ruby
require 'mkmf'
require_relative 'base/build_config'

inventory = CrowGenerated::Example::Build.configure!(
  user_sources: ['custom/extra.c'],
  user_headers: ['custom/extra.h'],
  include_dirs: ['custom'],
  config_inputs: ['custom/settings.json']
)
create_makefile(inventory.fetch(:require_path))
```

These paths are relative to `ext/example/`. Register headers and files consulted
by configuration as well as C sources, so changing them makes the old build
outdated. Source basenames must be unique: two directories containing `extra.c`
would both produce the same object filename. Paths must stay within the extension
directory and must not use symlinks.

Call `Build.configure!` once per execution of `extconf.rb`. The build helpers run
configuration in separate Ruby processes to discover inputs and build the
extension, so your configuration must work repeatedly without modifying its own
inputs.

Registering files for compilation does not automatically include them in Crow's
temporary validation copy. Include these new files in `validation_inputs:` as
described next.

## Update a project

Keep the library name (`'example'`) and target directory unchanged. Edit the model
in `generate.rb`, for example by adding another attribute or struct. Change the
planning call to use `operation: :update`:

```ruby
plan = Crow::ManagedProject.plan(
  model,
  target: target,
  operation: :update,
  validation_inputs: ['Gemfile.lock']
)
```

Keep the preview, conflict checks, and apply code from the first example. Run
without `--apply` to inspect the update, then with `--apply` to validate and write
it. Afterwards, run `bundle exec rake` in the generated project again.

`validation_inputs:` lists additional existing files needed in the temporary
copy. Crow includes the files it tracks, including your edited starting files,
automatically. It does **not** copy every file in the directory. New Ruby files,
custom specs, fixtures, extra native sources, and your lockfile need to be listed
if validation uses them.

For example, after adding the files described above and a custom spec:

```ruby
validation_inputs = [
  'Gemfile.lock',
  'spec/counter_behavior_spec.rb',
  'ext/example/custom/extra.c',
  'ext/example/custom/extra.h',
  'ext/example/custom/settings.json'
]

plan = Crow::ManagedProject.plan(
  model,
  target: target,
  operation: :update,
  validation_inputs: validation_inputs
)
```

Unlike the build configuration paths, these paths are relative to the **project
root**. List individual files, not directories or wildcard patterns. Missing
inputs cause planning to fail. Declaring a file as a validation input does not
give Crow permission to overwrite it.

The example's `bundle lock --local` command can remain in the validation list
when an existing lockfile resolves without changes. If it would rewrite a
declared lockfile, validation will refuse the update. Resolve and install changed
dependencies in the live project first, then make a fresh plan; with a current
lockfile you can use just `[['bundle', 'exec', 'rake']]` for validation.

User files that were not declared are left alone, but their absence from the
temporary copy can cause checks to fail or omit tests. Keep the input list and
validation commands representative of the checks you need.

### Removing and restoring classes

Removing a struct from the model removes its unchanged generated bindings and
generated specs. Crow keeps your corresponding custom C files on disk, but
excludes them from the generated build. The preview lists these retained files
under `inactive_user_paths`.

These paths remain recorded as yours. Adding the struct back reuses the retained
custom files, which must pass validation against the new generated code.

If you deliberately deleted an inactive custom file and later want Crow to
recreate its initial version, name that exact path in `scaffold_creations:`:

```ruby
plan = Crow::ManagedProject.plan(
  model,
  target: target,
  operation: :update,
  validation_inputs: ['Gemfile.lock'],
  scaffold_creations: ['ext/example/lib/counter.c']
)
```

Here the model must include `counter` again, and that path must be absent and
recorded as inactive. This option does not recover deleted custom code and does
not overwrite an existing file. Restore an accidentally deleted active file from
version control instead.

## Builds after generation

A successful validation proves that the temporary project passed your commands.
It does not leave a compiled extension in the real project. Always build there
after applying changes.

Managed builds compile the declared native files afresh and record which source
contents, Ruby runtime, and generated version the resulting extension belongs to.
Loading the library checks this record and refuses a missing or outdated build.
Run `bundle exec rake compile`, or `bundle exec rake` to include tests, if loading
reports a stale build or a missing build record.

Use the generated Rake tasks instead of invoking `make` directly. Direct builds
do not maintain the record used by the loader. Restart Ruby processes after
rebuilding; an already loaded native extension is not replaced in a running
process. An update that changes nothing preserves an existing valid build.

## Conflicts and interrupted updates

Crow stops rather than guessing how to reconcile unexpected changes. Common
cases are:

| Report | What to do |
| --- | --- |
| A generated file is modified, missing, or has changed permissions | Preserve any useful edits, move custom behavior to your own files, and restore the last generated file and permissions from Git before replanning. |
| An unowned destination already exists | Inspect and preserve the file, then move it out of the proposed generated location or revise the model. Crow will not overwrite it just because its name matches. |
| A reserved user file is missing | Restore it from Git. For an intentionally removed, inactive file, use the explicit recreation option described above. |
| An input changed since preview | Review the edit and create a new plan. |
| Candidate validation failed | Read the command output in the exception; fix dependencies, source, or the validation input list, then replan. The proposed source changes have not been applied. |
| A lock is busy | Let the other generation, build, or load operation finish, then retry. |
| An incomplete transaction is reported | Recover the interrupted update before generating, building, or loading. |

To recover, run this from Ruby with Crow available, using your project path:

```ruby
require 'crow'
require 'pp'

pp Crow::ManagedProject.recover(target: File.expand_path('~/crow-example'))
```

The returned `status` is `:clean` if no recovery is needed, `:rolled_back` if the
previous generated files were restored, or `:finalized` if the update had already
committed and recovery completed its cleanup. Recovery preserves user files,
including new custom starting files created before an interruption. Review the
project, make a fresh plan if needed, and rebuild before using it.

If recovery reports unexpected generated contents or invalid recovery data,
preserve the project and reconcile it with your known-good snapshot. Do not delete
`.crow` to bypass the error: it contains the information used to decide what can
be restored safely.

Recovery handles process interruption on local macOS/Linux filesystems when
generation and builds use the cooperating Crow helpers. It is not a backup, and
does not promise recovery from power loss or coordinate with editors, direct
`make` commands, network filesystems, or already running native code.

## Bring an existing project under management

Creating a new managed project is the easiest starting point. An existing project,
including one generated with `create_project`, needs a separate migration because
Crow cannot determine which parts of old files you have customized.

Start with a complete snapshot, including untracked files, and perform the
migration in a separate working copy. Inspect it without changing anything:

```ruby
pp Crow::ManagedProject.inventory(target: target)
```

The report includes whether a `.crow` marker exists (`managed`), whether valid
management records were read (`valid`), tracked `files`, `unknown_paths`, and any
error or required integration steps. An unmanaged project has no tracked files;
the inventory does not infer ownership from filenames.

Before adoption:

1. Generate a separate managed example using your model as a reference for the
   layout and the calls into generated helpers.
2. Adapt your Rakefile to load `tasks/crow_generated.rake` and call its compile
   and test tasks. Preserve your own application tasks.
3. Adapt `ext/<library>/extconf.rb` to require `base/build_config`, call
   `CrowGenerated::<Module>::Build.configure!` once, and pass its returned
   `require_path` to `create_makefile`. Register custom native inputs explicitly.
4. Have `lib/<library>.rb` require `<library>/generated/load` before your
   application code. Update custom native headers to include the generated
   declarations, including `base/all_bindings.h` in custom class headers.
   Preserve your initialization hooks and random-number initialization order.
5. Preserve old specs that mix generated and custom assertions outside the
   recursively discovered spec tree. Move your behavioral assertions into new
   user specs; let Crow create its separate generated specs.
6. Review each existing file at a destination Crow plans to use. Record its
   ownership and current SHA-256 digest. For generated files, also record the
   original generator revision and original generated digest.

The ownership records passed to the API use exact project-relative paths and
**string keys** inside each record. Their shape is:

```ruby
classifications = {
  'Rakefile' => {
    'owner' => 'user',
    'digest' => reviewed_rakefile_digest
  },
  'ext/example/base/struct_counter.c' => {
    'owner' => 'generated',
    'digest' => reviewed_current_digest,
    'baseline' => {
      'producer' => original_generator_revision,
      'digest' => original_generated_digest
    }
  }
}
```

This illustrates the record format, not a complete classification list. A current
digest can be calculated with `Digest::SHA256.file(path).hexdigest` after
`require 'digest'`, but a checksum alone does not establish that a file is safe to
replace. Review every existing destination; its ownership must agree with the
managed layout.

A generated claim requires the current digest to equal the original generated
digest. Do not use today's model output as evidence of what an older generator
wrote. If an old generated file contains custom edits, preserve it outside native
source and test discovery, move the custom behavior into your own files, and free
the destination so Crow can generate a fresh file. Crow does not extract those
edits automatically.

Then prepare the adoption plan:

```ruby
plan = Crow::ManagedProject.plan_adoption(
  model,
  target: target,
  classifications: classifications,
  validation_inputs: ['Gemfile.lock', 'spec/counter_behavior_spec.rb']
)
pp plan.preview
```

Use your actual extra input paths. Resolve every conflict and integration action,
then apply with the same explicit build-and-test validation used for updates.
Unrecognized files remain yours; do not add unsupported ownership claims for
them. Include them as validation inputs where needed.

If adoption is interrupted, use `recover` first. A rolled-back adoption retains
records of user files it created. Restore any missing reserved user files manually
and review the classifications before trying adoption again.

## Version control and distribution

Commit your generator script and its dependencies, your custom code, the generated
source and helpers, and these management files:

- `.crow/project.json`
- `.crow/state.json`
- `.crow/.gitignore`

Keep them consistent in the same project snapshot. Do not ignore the entire
`.crow` directory in Git: its identity and ownership records are necessary for
future updates. Its generated ignore file excludes temporary management data.
Keep locks, update journals, build records, compiled extensions, object files,
and other build products out of version control.

For a source archive or package, exclude the **entire** `.crow/` directory.
Include the generated C sources, Ruby files, and shipped `tasks/crow` helpers,
along with your own code and build configuration. The build and load helpers work
without management records in a source distribution, and the recipient does not
need Crow. Keep the helper files' license notices. Build and test an unpacked
distribution to check that all required inputs were included.

Crow does not publish your project or generate a release task. Packaging and
distribution remain part of your project's own setup.

For the declarations and generated object behavior beyond this introduction, see
the [main README](README.md#generated-object-contracts). After generation, also
read `docs/generated/<library>/ownership.md`, `integration.md`, and
`dependencies.md` for reference notes using your library's paths.
