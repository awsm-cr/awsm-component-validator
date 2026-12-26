# awsm-component-validator

[![CI](https://github.com/awsm-cr/awsm-component-validator/actions/workflows/ci.yml/badge.svg)](https://github.com/awsm-cr/awsm-component-validator/actions/workflows/ci.yml)

Validator for components of the **WebAssembly Component Model** in pure Crystal.

```yaml
dependencies:
  awsm-component-validator:
    github: awsm-cr/awsm-component-validator
    version: ~> 0.1.0
```

## Usage

```crystal
require "awsm-component-validator"

component = Awsm::Component::Binary::Parser.parse(File.read("app.wasm").to_slice)
info = Awsm::Component::Validator.validate(component) # raises Awsm::Error::ValidationError
info.type.exports.keys # => ["wasi:cli/run@0.2.0"]
```

Validation resolves every type of the component; the result is available as `ComponentInfo`. `Awsm::Component::Builder` does the same while a component is being put together, one definition at a time, and `Awsm::Component::Subtyping` tells whether something of one type can be used as another.

Types are compared and copied at most as often as takes a few seconds, however small the component is that asks for it; more is a `ValidationError`.

Built-ins and types of the unfinished proposal [shared-everything-threads](https://github.com/WebAssembly/shared-everything-threads) are rejected unless you call `Validator.validate(component, shared_everything: true)`.

The validator is tested against the official test suite by the conformance gate of [`awsm-component-runtime`](https://github.com/awsm-cr/awsm-component-runtime/tree/main/conformance).

## Development

```bash
crystal spec
crystal spec -Dmt
crystal tool format --check
```

## License

MIT, see [LICENSE](LICENSE).
