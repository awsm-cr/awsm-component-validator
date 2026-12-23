# awsm-component-validator

[![CI](https://github.com/awsm-cr/awsm-component-validator/actions/workflows/ci.yml/badge.svg)](https://github.com/awsm-cr/awsm-component-validator/actions/workflows/ci.yml)

Static WebAssembly Component Model validator for Crystal.

Part of the [`awsm-cr`](https://github.com/awsm-cr) ecosystem.

## Installation

```yaml
dependencies:
  awsm-component-validator:
    github: awsm-cr/awsm-component-validator
```

## Usage

```crystal
require "awsm-component-validator"
require "awsm-component-wasm"

component = Awsm::Component::Binary::Parser.new(File.read("component.wasm").to_slice).parse
validator = Awsm::Component::Validator.new(component)
raise validator.errors.join(", ") unless validator.validate
```

## License

MIT — see [LICENSE](LICENSE).
