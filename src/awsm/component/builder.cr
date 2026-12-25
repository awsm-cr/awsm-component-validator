module Awsm::Component
  # Builds a component definition by definition, validating each as it is added.
  #
  # ```
  # builder = Awsm::Component::Builder.new
  # builder << nested
  # instance = builder.add(AST::Instantiate.new(0_u32, args)).as(Types::InstanceType)
  # builder << AST::ExportAlias.new(:func, builder.last(:instance), "run")
  # info = builder.finish
  # ```
  class Builder
    @component = AST::Component.new
    @validator : Validation::ComponentValidator

    # Definitions may only use the shared-everything-threads proposal, which is not
    # finished, if *shared_everything* is set.
    def initialize(*, shared_everything : Bool = false)
      @validator = Validation::ComponentValidator.new(types: Validation::TypeBuilder.new(shared_everything))
    end

    # Adds a definition and returns what validation found out about it; see
    # `ComponentInfo#notes`. Raises `Awsm::Error::ValidationError` if the
    # definition is invalid, after which the builder must not be used.
    def add(definition : AST::Definition) : ComponentInfo::Note
      note = @validator.add(definition)
      @component << definition
      note
    end

    # :ditto:
    def <<(definition : AST::Definition) : self
      add(definition)
      self
    end

    # The index of the item of this sort that was added last.
    def last(sort : AST::Sort) : UInt32
      (@validator.scope.count(sort) - 1).to_u32
    end

    # The index of the core type that was added last.
    def last_core_type : UInt32
      (@validator.scope.core_type_section.size - 1).to_u32
    end

    # The index of the core module that was added last.
    def last_core_module : UInt32
      (@validator.scope.core_modules.size - 1).to_u32
    end

    # Completes the component.
    def finish : ComponentInfo
      @validator.finish(@component)
    end
  end
end
