# frozen_string_literal: true

require 'open3'
require 'tmpdir'

module Crow
  # Opt-in generation with explicit file ownership, validation and recovery.
  # Plans never write to the target. Apply requires caller-selected validation.
  class ManagedProject
    # Base class for refused managed operations.
    class Error < StandardError; end
    # A live file, input or lock disagrees with the planned operation.
    class Conflict < Error; end
    # Metadata or filesystem paths cannot safely describe a managed project.
    class InvalidState < Error; end
    # Reviewed integration is incomplete.
    class IntegrationRequired < Error; end
    # Candidate validation failed; live payload has not changed.
    class ValidationFailed < Error; end
    # An interrupted transaction requires explicit recovery.
    class Interrupted < Error; end
    # Recovery found unexpected bytes or invalid recovery data.
    class RecoveryConflict < Error; end

    # Reports tracked and unknown paths without executing or modifying anything.
    # @param target [String] project directory
    # @return [Hash] inventory, state validity and required integration
    def self.inventory(target:)
      Managed::Inventory.new(target).report
    end

    # Renders and freezes a complete create/update request.
    # @param libdef [LibDef] model to render
    # @param target [String] project directory
    # @param operation [Symbol] :create or :update
    # @param validation_inputs [Array<String>] additional files required by validation
    # @param scaffold_creations [Array<String>] explicit absent reserved scaffolds to create
    # @return [Managed::Plan] immutable preview and application inputs
    def self.plan(libdef, target:, operation:, validation_inputs: [], scaffold_creations: [])
      Managed::Planner.new(libdef, target, operation).plan(validation_inputs, scaffold_creations)
    end

    # Plans enrollment after manual integration and exact-path ownership review.
    # @param libdef [LibDef] model to render
    # @param target [String] existing project directory
    # @param classifications [Hash] path to owner, digest and generated baseline provenance
    # @param validation_inputs [Array<String>] additional files required by validation
    # @return [Managed::Plan] immutable adoption preview
    def self.plan_adoption(libdef, target:, classifications:, validation_inputs: [])
      Managed::Planner.new(libdef, target, :adopt, classifications).plan(validation_inputs, [])
    end

    # Validates a staged candidate, then publishes the frozen generation.
    # @param plan [Managed::Plan] reviewed immutable plan
    # @param validation [Array<Array<String>>] nonempty executable/argument arrays
    # @return [Hash] changes, validation output, generation and rebuild requirement
    def self.apply(plan, validation:)
      Managed::Apply.new(plan, validation).run
    end

    # Resumes rollback or finalizes a committed transaction under the project lock.
    # @param target [String] project directory
    # @return [Hash] recovery outcome and preserved scaffold reservations
    def self.recover(target:)
      Managed::Recovery.new(target).run
    end
  end
end

require_relative 'managed/files'
require_relative 'managed/state'
require_relative 'managed/renderer'
require_relative 'managed/plan'
require_relative 'managed/planner'
require_relative 'managed/inventory'
require_relative 'managed/apply'
require_relative 'managed/transaction'
require_relative 'managed/recovery'
