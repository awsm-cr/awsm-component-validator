require "awsm-component-ast"
require "awsm-component-wasm"
require "awsm-validator"
require "./awsm/component/validation/component_info"
require "./awsm/component/validation/core_typing"
require "./awsm/component/validation/effort"
require "./awsm/component/validation/subtyping"
require "./awsm/component/validation/extern_names"
require "./awsm/component/validation/visibility"
require "./awsm/component/validation/scope"
require "./awsm/component/validation/core_type_builder"
require "./awsm/component/validation/type_builder"
require "./awsm/component/validation/spawn_typing"
require "./awsm/component/validation/canon_typing"
require "./awsm/component/validation/component_validator"
require "./awsm/component/validator"
require "./awsm/component/builder"

# WebAssembly in pure Crystal, made of the shards at https://github.com/awsm-cr.
module Awsm
  # The WebAssembly Component Model.
  module Component
  end
end
