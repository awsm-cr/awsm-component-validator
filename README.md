# awsm-component-validator

> [!WARNING]
> **Experimental.** It does **not** yet handle real Component Model binaries or run components end to end. It is being rebuilt against the official test corpus.

[![CI](https://github.com/awsm-cr/awsm-component-validator/actions/workflows/ci.yml/badge.svg)](https://github.com/awsm-cr/awsm-component-validator/actions/workflows/ci.yml)

Static **WebAssembly Component Model validator** in pure Crystal. Validates decoded [`awsm-component-ast`](https://github.com/awsm-cr/awsm-component-ast) components — verifying index spaces, import/export uniqueness, canonical ABI options, alias targets, and type references — before instantiation.

## Features & Capabilities

- Validates component index spaces across core modules, core instances, core types, components, instances, types, functions, and values
- Checks duplicate import/export names and structural integrity
- Validates canonical `lift`/`lower` options and start function references
- Accumulates structured validation errors (`validator.errors`) without halting on the first issue

## Installation

Add `awsm-component-validator` to your `shard.yml`:

```yaml
dependencies:
  awsm-component-validator:
    github: awsm-cr/awsm-component-validator
```

Run `shards install`.

## Usage

```crystal
require "awsm-component-validator"
require "awsm-component-wasm"

component = Awsm::Component::Binary::Parser.new(File.read("component.wasm").to_slice).parse
validator = Awsm::Component::Validator.new(component)

if validator.validate
  puts "Component is valid!"
else
  STDERR.puts "Validation errors:"
  validator.errors.each { |err| STDERR.puts "  - #{err}" }
end
```

## Development & Testing

```bash
crystal spec
crystal tool format --check
```

## License

MIT — see [LICENSE](LICENSE).
