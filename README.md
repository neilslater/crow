# Crow

C Ruby Object Writer. Utilities for speeding up drudge work parts of writing C extensions.

## What is it?

A set of templates to generate some of the C code for Ruby extensions. I found myself writing a
lot of boiler-plate C for other projects, and the gem includes templates for that C.

Although packaged as a gem, there is no intent to release this onto rubygems. Also, there is an
existing gem `crow` for API mocking, so it would need a name change at the very least.

Feel free to fork this code and adapt it to your code generating needs.

## Generated object contracts

Generation validates declarations and renders the complete requested file set
before writing. Unsupported shapes, pointer/NArray writers, readable `char*`
fields and conflicting names raise `ArgumentError` without changing the target.
Successful generation retains the existing overwrite/skip rules; filesystem
write failures are not transactional updates.

NArray shapes use `shape_exprs` with a fixed rank of 1–62 (inferred from the
list when omitted; the target Numo build may impose a smaller platform limit). The minimal NArray declaration means one dimension of length one.
Pointer fields require `size_expr` and `store: false`. Allocation expressions
support integer literals, integral `$parameter`/`%attribute` references and
checked arithmetic; the pointer `.name` shorthand refers to a constructor
parameter. Storage-control attributes cannot have generated writers.

Generated wrappers support `allocate` followed by one initialization, normal
`dup`/`clone`, and shallow Ruby freezing. Uninitialized access, repeated
initialization and direct copying into an initialized destination raise.
C-owned buffers copy independently; ordinary Ruby VALUE references stay shallow.
Generated helper names remain stable, but private storage bookkeeping changes
native layouts: rebuild all affected native sources after regeneration.

`to_h` snapshots stored fields using C field-name symbol keys. `from_h` preserves
subclasses, validates inputs, reconstructs supported residual storage and copies
NArray logical contents into independent packed storage. Non-stored pointer
contents reset to their initializer; they are not serialized. Models needing
unrecoverable constructor inputs or opaque restoration expressions reject
`from_h` with an explanation. Custom native bindings must honor wrapper freezing,
keep Ruby owners reachable and transfer each raw allocation to only one owner.

Generated specs use exposed Ruby names and shared constructor fixtures. Where a
custom C expression cannot yield a safe automatic expectation, the generated
example is explicitly pending and asks for a user-authored fixture/expectation.

## Development

Crow requires Ruby 3.3 or newer. The maintained CI matrix covers Ruby 3.3, 3.4, 4.0, and 4.1.

After checking out the repo, run `bin/setup` to install dependencies. Then, run `bin/console` for an interactive prompt that will allow you to experiment.

Run the complete validation gate with `bundle exec rake`. RuboCop inherits the
shared base, Rake, RSpec, and native-extension profiles from
`ncs_rubocop_conf` v0.2.0. Refactor lint offenses by default and consult the
operator before adding, retaining, or widening an exception. Every approved
local exception must have an immediately preceding `# RuboCop rationale:`
comment. Run `bundle exec ncs-rubocop-conf-audit` after lint changes and report
the final local exception inventory.

To install Crow locally, run `bundle exec rake install`. Crow is intentionally
unpublished because its name conflicts with an existing gem. Do not run publishing
or release tasks.

## Managed projects

Start with the [managed projects guide](README_MANAGED_PROJECTS.md) for a complete
first-project example, where to put custom code, and how to update, rebuild,
recover, and migrate projects.

`Crow::ManagedProject` offers opt-in generation with explicit ownership. Existing
`create_project` calls keep their legacy layout: Ruby library files, custom struct
C files and `.gitignore` are preserved; other skeleton and generated files are replaced. All legacy
writers refuse targets beneath a `.crow` management marker.

```ruby
model = Crow::LibDef.new('example', structs: [{ name: 'item' }])
plan = Crow::ManagedProject.plan(model, target: '/absolute/new-project', operation: :create)
puts plan.preview
Crow::ManagedProject.apply(plan, validation: [
  ['bundle', 'lock', '--local'],
  ['bundle', 'exec', 'rake']
])
```

Install the output project's dependencies explicitly beforehand. Validation commands
are executable/argument arrays run in a scratch candidate; Crow does not install
dependencies or publish packages. Add `validation_inputs:` for additional user
files needed by validation. Run the project's `rake` after applying to build the
live native artifact: validated scratch binaries are never copied into the target.

For later generations use `operation: :update`. Review `changes`, `conflicts`,
`integration_actions` and `input_digest`; plans are immutable and do not modify the
project. Crow refuses changed generated files, unknown destinations, missing user
scaffolds and changed validation inputs. User edits remain intact. Removing classes
preserves their custom files as inactive reservations. No-op updates preserve source,
state and valid build stamps.

If a process interrupts an update, call `Crow::ManagedProject.recover(target: path)`.
Recovery restores the previous generated files or finalizes an already committed
generation, preserving new user files and edits. Missing reserved scaffolds require
explicit `scaffold_creations:` when retrying an update. Unexpected generated bytes
or corrupt recovery data require manual reconciliation. This guarantee covers
cooperating processes on local macOS/Linux filesystems; it does not cover power
loss, network filesystems, editors, direct make or already-running native code.

Existing projects require manual integration before `plan_adoption`. Use `inventory`
to inspect known/unknown paths. Preserve a full snapshot, integrate the generated
build/load/header joins and separate mixed legacy specs. Classifications map exact
paths to string keys `owner` and `digest`; generated claims additionally require
`baseline: { 'producer' => revision, 'digest' => original_digest }` (string keys).
An edited generated file cannot be claimed from its original baseline. Preserve it
outside source/test discovery and free its path instead. Unknown files remain
user-owned; they are not copied for validation unless declared. Aborted enrollment
recovery preserves reservation metadata; manually restore missing reserved scaffolds
and review classifications before retrying adoption.

Keep generated source, `.crow/state.json`, `.crow/project.json` and `.crow/.gitignore`
in Git. Exclude the entire `.crow/` directory from source packages and retain the
shipped `tasks/crow` helpers. Packages build and load without local management state
or the Crow gem. Preserve helper license notices. Generated reference documents
under `docs/generated/<library>/` explain custom sources, includes and build inputs.
