# awsm-component-validator

> [!WARNING]
> **Experimental.** It does **not** yet handle real Component Model binaries or run components end to end. It is being rebuilt against the official test corpus.

[![CI](https://github.com/awsm-cr/awsm-component-validator/actions/workflows/ci.yml/badge.svg)](https://github.com/awsm-cr/awsm-component-validator/actions/workflows/ci.yml)

Validator for components of the **WebAssembly Component Model** in pure Crystal.

```yaml
dependencies:
  awsm-component-validator:
    github: awsm-cr/awsm-component-validator
```

## Usage

```crystal
require "awsm-component-validator"

component = Awsm::Component::Binary::Parser.parse(File.read("app.wasm").to_slice)
info = Awsm::Component::Validator.validate(component) # raises Awsm::Error::ValidationError
info.type.exports.keys # => ["wasi:cli/run@0.2.0"]
```

Validation resolves every type of the component; the result is available as `ComponentInfo`. `Awsm::Component::Builder` does the same while a component is being put together, one definition at a time, and `Awsm::Component::Subtyping` tells whether something of one type can be used as another.

Built-ins of the `shared-everything-threads` proposal are recognised but always rejected.

The validator is tested against the official test suite by the conformance gate of [`awsm-component-runtime`](https://github.com/awsm-cr/awsm-component-runtime/tree/main/conformance).

## Development

```bash
crystal spec
crystal spec -Dmt
crystal tool format --check
```

## License

MIT, see [LICENSE](LICENSE).
