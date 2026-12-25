module Awsm::Component
  # The types of core modules, and their compatibility.
  module CoreTyping
    extend self

    # The type of a valid core module. `types` are its resolved types, as
    # returned by its validation.
    def module_type(mod : ::Awsm::AST::Module, types : ::Awsm::Types::ResolvedTypes) : Types::CoreModuleType
      items = ::Awsm::Types::ExternalKind.values.to_h { |kind| {kind, [] of AST::CoreExternType} }
      imports = mod.imports.map do |import|
        items[import.kind] << import.descriptor
        {import.module_name, import.name, Types::CoreEntity.new(import.descriptor, types)}
      end
      mod.functions.each { |function| items[::Awsm::Types::ExternalKind::Function] << ::Awsm::AST::Import::FunctionImport.new(function.type_idx) }
      mod.tables.each { |table| items[::Awsm::Types::ExternalKind::Table] << ::Awsm::AST::Import::TableImport.new(table.table_type) }
      mod.memories.each { |memory| items[::Awsm::Types::ExternalKind::Memory] << ::Awsm::AST::Import::MemoryImport.new(memory) }
      mod.globals.each { |global| items[::Awsm::Types::ExternalKind::Global] << ::Awsm::AST::Import::GlobalImport.new(global.global_type) }
      mod.tags.each { |tag| items[::Awsm::Types::ExternalKind::Tag] << ::Awsm::AST::Import::TagImport.new(tag) }
      exports = mod.exports.to_h do |export|
        {export.name, Types::CoreEntity.new(items[export.kind][export.index], types)}
      end
      new_module_type(imports, exports, types)
    end

    # Builds a module type. Within components, each import has a distinct name.
    def new_module_type(imports, exports, types : ::Awsm::Types::ResolvedTypes) : Types::CoreModuleType
      seen = Set({String, String}).new
      imports.each do |module_name, name, _|
        fail("duplicate import name `#{module_name}:#{name}`") unless seen.add?({module_name, name})
      end
      Types::CoreModuleType.new(imports, exports, types)
    end

    # Checks that a module can be used where another type is expected.
    def check_module(actual : Types::CoreModuleType, expected : Types::CoreModuleType) : Nil
      # The two may come from components that were validated separately.
      registry = ::Awsm::Types::TypeRegistry.new
      actual_types = registry.resolve(actual.types.section)
      expected_types = registry.resolve(expected.types.section)
      provided = expected.imports.to_h { |module_name, name, type| { {module_name, name}, type.with_types(expected_types) } }
      actual.imports.each do |module_name, name, type|
        supplied = provided[{module_name, name}]? || fail("missing expected import `#{module_name}::#{name}`")
        check(supplied, type.with_types(actual_types), "type mismatch in import `#{module_name}::#{name}`")
      end
      expected.exports.each do |name, type|
        export = actual.exports[name]? || fail("missing expected export `#{name}`")
        check(export.with_types(actual_types), type.with_types(expected_types), "type mismatch in export `#{name}`")
      end
    end

    # Checks that a core item can be used where another type is expected. The
    # types of both must have been resolved by the same registry.
    def check(actual : Types::CoreEntity, expected : Types::CoreEntity, context : String) : Nil
      return if actual.matches?(expected)
      fail("#{context}: expected #{expected.label}, found #{actual.label}") unless actual.label == expected.label
      reason = ": mismatch in the shared flag for #{PLURALS[expected.label]}" if actual.shared? != expected.shared?
      fail("#{context}: incompatible #{expected.label} type#{reason}")
    end

    private PLURALS = {"func" => "functions", "tag" => "tags", "global" => "globals", "table" => "tables", "memory" => "memories"}

    private def fail(message : String) : NoReturn
      raise ::Awsm::Error::ValidationError.new(message)
    end
  end
end
