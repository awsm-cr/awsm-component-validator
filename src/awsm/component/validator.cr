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
    def self.validate(component : AST::Component) : ComponentInfo
      Validation::ComponentValidator.new.validate(component)
    end
  end
end
