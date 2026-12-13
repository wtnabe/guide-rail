# frozen_string_literal: true

class GuideRail::Factory
  include Dry::Monads[:result]

  def initialize(creator)
    @creator = creator
  end

  #
  # @param [String|Symbol] klass
  #
  def class_name(klass)
    @_class_name = klass
  end

  #
  # @param [Dry::Schema::Params|Dry::Schema::Processor] schema
  #
  def schema(schema)
    @_schema = schema
  end

  def output(*members, schema: nil)
    raise ArgumentError, "output already declared or class already created" if @_output_members || @_acc_class

    if schema.is_a?(Dry::Schema::Processor) && members.empty?
      @_output_schema = schema
      members = schema.key_map.map { |key| key.name.to_sym }
    elsif !schema.nil? || members.empty? || !members.all?(Symbol) || members.uniq != members
      raise ArgumentError, "use output :member, ... or output schema: processor"
    end
    @_output_members = members.freeze
  end

  #
  # @param [bool] bool
  #
  def monadic(bool)
    @_monadic = bool
  end

  #
  # @param [bool] bool
  #
  def renderable(bool)
    @_renderable = bool
  end

  #
  # @param [Proc] block
  #
  def yield_block(&block)
    @_block = block
  end

  #
  # @param [Symbol] name
  # @param [Proc] block
  #
  def computed(name, &block)
    raise ArgumentError, "computed :#{name} requires a block" unless block
    raise ArgumentError, "computed not in output: #{name}" if @_output_class && !@_output_members.include?(name.to_sym)

    (@_computeds ||= {})[name.to_sym] = block
  end

  #
  # Prepare the input readers for this creator even when a different creator
  # already registered the output class. A reused class is not modified.
  # @return [Data]
  #
  def create_class!
    return @_output_class if @_output_class

    @_schema_attrs ||= @_schema.key_map.to_a.map { |k| k.name.to_sym }
    @_acc_class ||= Data.define(*@_schema_attrs)
    if @_output_members
      computed_names = (@_computeds || {}).keys
      missing = @_output_members - @_schema_attrs - computed_names
      unused = computed_names - @_output_members
      raise ArgumentError, "no source for output: #{missing.join(", ")}" unless missing.empty?
      raise ArgumentError, "computed not in output: #{unused.join(", ")}" unless unused.empty?
    end
    members = all_member_names
    klass = if Object.const_defined?(@_class_name)
      existing = Object.const_get(@_class_name)
      if @_output_members && !(existing.is_a?(Class) && existing < Data && existing.members == members)
        raise ArgumentError, "#{@_class_name} must be a Data class with members #{members.inspect} in order"
      end
      existing
    else
      Object.const_set(@_class_name, Data.define(*members, &@_block))
    end
    @_output_class = klass if @_output_members
    klass
  end

  #
  # @param [untyped] data
  # @return [Data|GuideRail::ValidationFailure|Dry::Monads::Result]
  #
  def from(data)
    raise ArgumentError, "from accepts a single input. Use from_collection for a collection" if data.respond_to?(:to_ary)

    acceptance = accept(data)
    klass = create_class!
    result = @_schema.call(acceptance)
    return validation_failure(result, :validate_acceptance) unless result.success?

    inputs = schema_values(result)
    computed = compute(inputs)
    if @_output_schema
      # Do not convert an absent input key to a present nil before validation.
      values = result.to_h.merge(computed).slice(*@_output_members)
      if @_renderable
        defaults = renderable_default(@_output_schema.key_map.dump).slice(*values.keys)
        values = to_renderable(values, defaults)
      end
      checked = @_output_schema.call(values)
      return validation_failure(checked, :validate_candidate) unless checked.success?
      values = checked.to_h
    else
      values = inputs.merge(computed)
      values = to_renderable(values, computed_shallow_renderable_default.merge(renderable_default)) if @_renderable
    end
    new_value = klass.new(*values.values_at(*all_member_names).map(&:freeze))
    @_monadic ? Success(new_value) : new_value
  end

  #
  # @param [#to_ary] collection
  # @return [Array<Data|GuideRail::ValidationFailure|Dry::Monads::Result>]
  #
  def from_collection(collection)
    raise ArgumentError, "from_collection accepts a collection ( #to_ary ). Use from for a single input" unless collection.respond_to?(:to_ary)

    collection.to_ary.map { |data| from(data) }
  end

  #
  # @return [Array<Symbol>]
  #
  def all_member_names
    @_output_members || (@_schema_attrs + (@_computeds || {}).keys).uniq
  end

  #
  # Values come from the schema result, so they are coerced by dry-schema
  # ( e.g. "20" -> 20 with Params ). Keys are aligned to the schema attrs
  # ( missing optional keys become nil ) and values are frozen.
  #
  # @param [Dry::Schema::Result] result
  # @return [Hash]
  #
  def schema_values(result)
    values = result.to_h
    @_schema_attrs.to_h { |k| [k, values[k].freeze] }
  end

  #
  # Evaluate each computed block with acc made of validated input and
  # return the results by name.
  #
  # @param [Hash] values
  # @return [Hash]
  #
  def compute(values)
    return {} unless @_computeds

    acc = @_acc_class.new(**values)
    @_computeds.transform_values { |block| block.call(acc).freeze }
  end

  #
  # Computed attrs have no shape, so the default is "". For a computed attr
  # overwriting a schema attr, the default of the schema shape takes precedence.
  #
  # @return [Hash]
  #
  def computed_shallow_renderable_default
    (@_computeds || {}).keys.to_h { |k| [k, ""] }
  end

  #
  # @param [untyped] data
  # @return [Hash]
  #
  def accept(data)
    if data.respond_to? :attributes
      # ActiveModel
      data.attributes.transform_keys(&:to_sym)
    elsif data.respond_to? :to_h
      # Struct, OpenStruct, Hashie, etc...
      data.to_h
    elsif data.is_a? Hash
      data
    elsif data.respond_to? :to_hash
      # Hash convertible
      data.to_hash
    end
  end

  #
  # @param [Hash] original
  # @param [Hash] default
  # @return [Hash]
  #
  def to_renderable(original, default = renderable_default)
    default.merge(original) { |key, d_val, o_val|
      o_val.nil? ? d_val : o_val
    }
  end

  #
  # @param [Array] key_map
  # @return [Hash]
  #
  def renderable_default(key_map = @_schema.key_map.dump)
    Hash[*key_map.map { |e|
      case e
      when Hash
        [e.keys.first.to_sym, renderable_default(e.values.first)]
      when String, Symbol
        [e.to_sym, ""]
      end
    }.flatten]
  end

  private

  def validation_failure(result, stage)
    failure = GuideRail::ValidationFailure.new(result, stage: stage, creator: @creator)
    @_monadic ? Failure(failure) : failure
  end
end
