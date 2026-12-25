# :nodoc:
module Awsm::Component::Validation
  # :nodoc:
  # The types that have a name outside of a component, because they have been
  # imported or exported.
  #
  # Types are told apart by identity here: exporting a type introduces a copy
  # that has a name, while the original still has none.
  class Visibility
    def initialize(@parent : Visibility? = nil)
      @value_types = Set(Types::ValueType).new.compare_by_identity
      @resources = Set(Types::ResourceType).new.compare_by_identity
    end

    # Whether everything the entity refers to has a name. Gives a name to the
    # types that the entity introduces.
    def register(entity : Types::Entity) : Bool
      case entity
      in Types::CoreModuleType, Types::ComponentType then true
      in Types::FuncType                             then named?(entity)
      in Types::ValueEntity                          then named?(entity.type)
      in Types::InstanceType                         then entity.exports.each_value.all? { |export| register(export) }
      in Types::TypeEntity
        case type = entity.type
        in Types::ResourceType
          @resources << type
          true
        in Types::ValueType
          type.each_child { |child| return false unless named?(child) }
          return false if type.is_a?(Types::HandleType) && !named?(type.resource)
          @value_types << type
          true
        in Types::FuncType                           then named?(type)
        in Types::InstanceType, Types::ComponentType then Visibility.new(self).register(type)
        end
      end
    end

    private def named?(type : Types::FuncType) : Bool
      type.params.all? { |param| named?(param.type) } && (type.result.try { |result| named?(result) } != false)
    end

    protected def named?(type : Types::ResourceType) : Bool
      @resources.includes?(type) || !!@parent.try(&.named?(type))
    end

    protected def named?(type : Types::ValueType) : Bool
      return true if type.is_a?(Types::PrimitiveType) || known?(type)
      return false if type.is_a?(Types::Nominal)
      return named?(type.resource) if type.is_a?(Types::HandleType)
      type.each_child { |child| return false unless named?(child) }
      # Remembering this keeps the check linear for types shared many times.
      @value_types << type
      true
    end

    protected def known?(type : Types::ValueType) : Bool
      @value_types.includes?(type) || !!@parent.try(&.known?(type))
    end
  end
end
