module Awsm::Component
  # Checks whether something of one type can be used where another is expected.
  #
  # Abstract resource types of the expected type are *open*: each stands for the
  # resource found where the type is introduced by name, and is replaced by it
  # from then on.
  class Subtyping
    # What the open resource types turned out to be.
    getter resources = {} of Types::ResourceType => Types::ResourceType

    # What was supplied for named value types.
    getter value_types = {} of Types::ValueType => Types::ValueType

    # What was supplied for each name of a resource type.
    @resource_names = {} of Types::ResourceType => Types::ResourceType

    # `open` are the resource types that may be replaced.
    def initialize(open : Enumerable(Types::ResourceType) = [] of Types::ResourceType, @effort : Effort = Effort.new)
      @open = Set(Types::ResourceType).new
      @open.concat(open)
      @value_types.compare_by_identity
      @resource_names.compare_by_identity
    end

    # A copy to try something with.
    def fork : Subtyping
      copy = Subtyping.new(@open, @effort)
      copy.resources.merge!(@resources)
      copy.value_types.merge!(@value_types)
      copy.resource_names.merge!(@resource_names)
      copy
    end

    protected getter resource_names

    # The replacements found so far, as a substitution. `keep_aliases` is that of
    # `Types::Substitution`.
    def substitution(*, keep_aliases : Bool = false) : Types::Substitution
      Types::Substitution.new(@value_types, ->(type : Types::ResourceType) { @resources[type]? || type },
        keep_aliases: keep_aliases, names: @resource_names)
    end

    # Raises `Awsm::Error::ValidationError` if `actual` is not usable as `expected`.
    def check(actual : Types::Entity, expected : Types::Entity) : Nil
      # The parts of an instance are checked, and counted, on their own.
      @effort.spend(expected.is_a?(Types::InstanceType) ? 1 : Types.weight(expected))
      case expected
      in Types::FuncType
        return check_func(actual, expected.substitute(substitution)) if actual.is_a?(Types::FuncType)
      in Types::ValueEntity
        return check_value(actual.type, expected.type.substitute(substitution)) if actual.is_a?(Types::ValueEntity)
      in Types::TypeEntity
        return check_type(actual.type, expected.type) if actual.is_a?(Types::TypeEntity)
      in Types::InstanceType
        return check_instance(actual, expected) if actual.is_a?(Types::InstanceType)
      in Types::ComponentType
        return check_component(actual, Types.substitute(expected, substitution).as(Types::ComponentType)) if actual.is_a?(Types::ComponentType)
      in Types::CoreModuleType
        return CoreTyping.check_module(actual, expected) if actual.is_a?(Types::CoreModuleType)
      end
      fail("expected #{describe(expected)}, found #{describe(actual)}")
    end

    private def fail(message : String) : NoReturn
      raise ::Awsm::Error::ValidationError.new(message)
    end

    private def within(context : String, & : ->) : Nil
      yield
    rescue ex : Effort::Exhausted
      raise ex
    rescue ex : ::Awsm::Error::ValidationError
      fail("#{context}: #{ex.message}")
    end

    private def describe(type : Types::Entity | Types::AnyType) : String
      case type
      in Types::CoreModuleType then "module"
      in Types::FuncType       then "func"
      in Types::ValueEntity    then "value"
      in Types::TypeEntity     then "type"
      in Types::InstanceType   then "instance"
      in Types::ComponentType  then "component"
      in Types::ResourceType   then "resource"
      in Types::ValueType      then "defined type"
      end
    end

    private def check_type(actual : Types::AnyType, expected : Types::AnyType) : Nil
      case expected
      in Types::ResourceType
        fail("expected resource, found #{describe(actual)}") unless actual.is_a?(Types::ResourceType)
        if @open.includes?(expected) && !@resources.has_key?(expected)
          @resources[expected] = actual
        elsif (@resources[expected]? || expected) != actual
          fail("resource types are not the same (#{expected} and #{actual})")
        end
        @resource_names[expected] = actual
      in Types::ValueType
        fail("expected defined type, found #{describe(actual)}") unless actual.is_a?(Types::ValueType)
        check_value(actual, expected.substitute(substitution))
        @value_types[expected] = actual
      in Types::FuncType, Types::InstanceType, Types::ComponentType
        fail("expected #{describe(expected)}, found #{describe(actual)}") unless actual.class == expected.class
        check(actual.as(Types::Entity), expected)
        @effort.spend(expected.is_a?(Types::InstanceType) ? expected.weight : 0)
        Subtyping.new(actual.is_a?(Types::InstanceType) ? actual.defined_resources : [] of Types::ResourceType, @effort)
          .check(Types.substitute(expected, substitution), actual.as(Types::Entity))
      end
    end

    private def check_instance(actual : Types::InstanceType, expected : Types::InstanceType) : Nil
      @open.concat(expected.defined_resources)
      expected.exports.each do |name, type|
        export = actual.exports[name]? || fail("missing expected export `#{name}`")
        within("type mismatch in instance export `#{name}`") { check(export, type) }
      end
    end

    # A component can stand in for another if it makes do with the imports that
    # the other declares, and exports as much as the other does.
    private def check_component(actual : Types::ComponentType, expected : Types::ComponentType) : Nil
      imports = Subtyping.new(actual.imported_resources, @effort)
      actual.imports.each do |name, type|
        supplied = expected.imports[name]? || fail("missing expected import `#{name}`")
        within("type mismatch in import `#{name}`") { imports.check(supplied, type) }
      end
      exports = Subtyping.new(expected.defined_resources, @effort)
      substitution = imports.substitution
      expected.exports.each do |name, type|
        export = actual.exports[name]? || fail("missing expected export `#{name}`")
        within("type mismatch in export `#{name}`") { exports.check(Types.substitute(export, substitution), type) }
      end
    end

    private def check_func(actual : Types::FuncType, expected : Types::FuncType) : Nil
      return if actual == expected
      fail("expected #{expected.async? ? "an async" : "a sync"} function, found #{actual.async? ? "async" : "sync"}") if actual.async? != expected.async?
      fail("expected #{expected.params.size} parameters, found #{actual.params.size}") if actual.params.size != expected.params.size
      actual.params.zip(expected.params) do |param, wanted|
        fail("expected parameter named `#{wanted.name}`, found `#{param.name}`") unless param.name == wanted.name
        within("type mismatch in function parameter `#{param.name}`") { check_value(param.type, wanted.type) }
      end
      result = actual.result
      wanted = expected.result
      fail("expected #{wanted ? "a result" : "no result"}, found #{result ? "one" : "none"}") unless result && wanted
      within("type mismatch with result type") { check_value(result, wanted) }
    end

    # Value types have no subtypes: this finds out where they differ.
    private def check_value(actual : Types::ValueType, expected : Types::ValueType) : Nil
      return if actual == expected
      case expected
      when Types::PrimitiveType
        fail("expected primitive `#{expected}` found primitive `#{actual}`") if actual.is_a?(Types::PrimitiveType)
        fail("expected primitive, found #{shape(actual)}")
      when Types::RecordType  then check_fields(actual, expected) if actual.is_a?(Types::RecordType)
      when Types::VariantType then check_cases(actual, expected) if actual.is_a?(Types::VariantType)
      when Types::FlagsType   then fail("mismatch in flags elements") if actual.is_a?(Types::FlagsType)
      when Types::EnumType    then fail("mismatch in enum elements") if actual.is_a?(Types::EnumType)
      when Types::ResultType
        if actual.is_a?(Types::ResultType)
          check_payload("ok", actual.ok, expected.ok)
          check_payload("err", actual.error, expected.error)
        end
      when Types::TupleType
        if actual.is_a?(Types::TupleType)
          fail("expected #{expected.types.size} types, found #{actual.types.size}") if actual.types.size != expected.types.size
          actual.types.each_with_index do |type, i|
            within("type mismatch in tuple field #{i}") { check_value(type, expected.types[i]) }
          end
        end
      when Types::ListType, Types::OptionType, Types::AsyncType, Types::MapType
        check_children(actual, expected) if actual.class == expected.class
      when Types::HandleType
        fail("resource types are not the same (#{expected.resource} and #{actual.resource})") if actual.class == expected.class && actual.is_a?(Types::HandleType)
      end
      fail("expected #{shape(expected)}, found #{shape(actual)}")
    end

    private def check_fields(actual, expected) : Nil
      fail("expected #{expected.fields.size} fields, found #{actual.fields.size}") if actual.fields.size != expected.fields.size
      actual.fields.zip(expected.fields) do |field, wanted|
        fail("expected field name `#{wanted.name}`, found `#{field.name}`") unless field.name == wanted.name
        within("type mismatch in record field `#{field.name}`") { check_value(field.type, wanted.type) }
      end
    end

    private def check_cases(actual, expected) : Nil
      fail("expected #{expected.cases.size} cases, found #{actual.cases.size}") if actual.cases.size != expected.cases.size
      actual.cases.zip(expected.cases) do |item, wanted|
        fail("expected case named `#{wanted.name}`, found `#{item.name}`") unless item.name == wanted.name
        type = item.type
        wanted_type = wanted.type
        fail("expected case `#{wanted.name}` to have a type, found none") if wanted_type && !type
        fail("expected case `#{wanted.name}` to have no type") if type && !wanted_type
        within("type mismatch in variant case `#{item.name}`") { check_value(type, wanted_type) } if type && wanted_type
      end
    end

    private def check_children(actual, expected) : Nil
      types = [] of Types::ValueType
      actual.each_child { |type| types << type }
      index = 0
      expected.each_child do |type|
        check_value(types[index]? || return, type)
        index += 1
      end
    end

    private def check_payload(name : String, actual : Types::ValueType?, expected : Types::ValueType?) : Nil
      fail("expected #{name} type, but found none") if expected && !actual
      fail("expected #{name} type to not be present") if actual && !expected
      within("type mismatch in #{name} variant") { check_value(actual, expected) } if actual && expected
    end

    # The name of the outermost type constructor.
    private def shape(type : Types::ValueType) : String
      case type
      when Types::PrimitiveType then type.to_s
      else                           type.class.name.split("::").last.rchop("Type").downcase
      end
    end
  end
end
