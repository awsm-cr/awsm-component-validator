module Awsm::Component
  # Checks that components are valid, and computes their types.
  #
  # ```
  # component = Awsm::Component::Binary::Parser.parse(bytes)
  # info = Awsm::Component::Validator.validate(component)
  # info.type.exports.keys # => ["wasi:cli/run@0.2.0"]
  # ```
  module Validator
    # Validates a component, including the core modules and components in it.
    # Raises `Awsm::Error::ValidationError` if it is invalid.
    #
    # It may only use the shared-everything-threads proposal, which is not
    # finished, if *shared_everything* is set.
    def self.validate(component : AST::Component, *, shared_everything : Bool = false) : ComponentInfo
      Validation::ComponentValidator.new(types: Validation::TypeBuilder.new(shared_everything)).validate(component)
    end
  end
end
