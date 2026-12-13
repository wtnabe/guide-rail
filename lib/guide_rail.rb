# frozen_string_literal: true

require "forwardable"
require "dry/schema"
require "dry/monads"
require_relative "guide_rail/version"
require_relative "guide_rail/factory"

Dry::Schema.load_extensions(:monads)

#
# Only the DSL, create_class!, from and from_collection are exposed to the extending class.
# Others live in GuideRail::Factory, one instance per extending class.
#
module GuideRail
  # Returned when the input schema rejects input. In monadic mode, this is
  # the payload of Failure.
  #
  # `creator` is the class that extends GuideRail. `result` is the original
  # Dry::Schema::Result, and `errors` delegates to it.
  #
  # `stage` is :validate_acceptance for input validation before computed attributes run.
  class ValidationFailure
    extend Forwardable

    # @return [Dry::Schema::Result] the original schema result
    attr_reader :result

    # @return [Symbol] `:validate_acceptance` for input validation before
    #   computed attributes run
    attr_reader :stage

    # @return [Class] the class that extends GuideRail and detected the failure
    attr_reader :creator

    # @!method errors(options = {})
    #   Return the error messages from the original schema result.
    #   @param options [Hash] options forwarded to `Dry::Schema::Result#errors`
    #   @return [Dry::Schema::MessageSet]
    def_delegator :result, :errors

    # @param result [Dry::Schema::Result] the failed schema result
    # @param stage [Symbol] the validation stage (see {#stage})
    # @param creator [Class] the class that extends GuideRail
    def initialize(result, stage:, creator:)
      @result = result
      @stage = stage
      @creator = creator
      freeze
    end
  end

  def self.extended(base)
    base.instance_variable_set(:@_guide_rail_factory, Factory.new(base))
  end

  #
  # @param [String|Symbol] klass
  #
  def class_name(klass)
    @_guide_rail_factory.class_name(klass)
  end

  #
  # @param [Dry::Schema::Params|Dry::Schema::Processor] schema
  #
  def schema(schema)
    @_guide_rail_factory.schema(schema)
  end

  #
  # @param [bool] bool
  #
  def monadic(bool)
    @_guide_rail_factory.monadic(bool)
  end

  #
  # @param [bool] bool
  #
  def renderable(bool)
    @_guide_rail_factory.renderable(bool)
  end

  #
  # @param [Proc] block
  #
  def yield_block(&block)
    @_guide_rail_factory.yield_block(&block)
  end

  #
  # Define a computed attribute derived from validated input.
  # The block receives acc ( read-only accessor of validated input ) and
  # returns the value. Same name as a schema attr overwrites it.
  #
  #   computed :display_name do |acc|
  #     "#{acc.first_name} #{acc.last_name}"
  #   end
  #
  # @param [Symbol] name
  # @param [Proc] block
  #
  def computed(name, &block)
    @_guide_rail_factory.computed(name, &block)
  end

  #
  # @return [Data]
  #
  def create_class!
    @_guide_rail_factory.create_class!
  end

  #
  # Accept an object convertible to Hash ( Hash, Struct, ActiveModel, ... ),
  # validate it with the schema and create a Data object.
  #
  # @param [untyped] data
  # @return [Data, GuideRail::ValidationFailure, Dry::Monads::Result]
  #
  def from(data)
    @_guide_rail_factory.from(data)
  end

  #
  # Apply from to each element of a collection ( Array, ... ) and return
  # the results in the same order. Each element succeeds or fails on its own.
  #
  # @param [#to_ary] collection
  # @return [Array<Data, GuideRail::ValidationFailure, Dry::Monads::Result>]
  #
  def from_collection(collection)
    @_guide_rail_factory.from_collection(collection)
  end
end
