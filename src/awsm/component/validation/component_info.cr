module Awsm::Component
  # A validated component with the types that validation computed for it.
  class ComponentInfo
    # What validation found out about a definition, depending on its kind.
    alias Note = ComponentInfo | Types::Entity | Types::CoreEntity | Types::AnyType | ::Awsm::Types::FuncType | Nil

    getter component : AST::Component
    getter type : Types::ComponentType

    # For each definition of the component:
    #
    # - the `ComponentInfo` of a nested component;
    # - the type of an instance, type definition, value, lifted or lowered
    #   function, or of the function called by a start definition;
    # - the entity introduced by an import or export;
    # - the component type a canonical built-in works on, or the core function
    #   type for `thread.new-indirect`;
    # - otherwise nil.
    getter notes : Array(Note)

    # :nodoc:
    def initialize(@component : AST::Component, @type : Types::ComponentType, @notes : Array(Note))
    end
  end
end
