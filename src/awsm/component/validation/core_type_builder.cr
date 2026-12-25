# :nodoc:
module Awsm::Component::Validation
  # :nodoc:
  # Validates and resolves core type definitions.
  class CoreTypeBuilder
    MAX_MEMORY_32 = 1_u64 << 16
    MAX_MEMORY_64 = 1_u64 << 48

    # Gives equal types everywhere in the validated component one identity.
    getter registry = ::Awsm::Types::TypeRegistry.new

    private def fail(message : String) : NoReturn
      raise ::Awsm::Error::ValidationError.new(message)
    end

    # Adds a type definition of a component or component type to its scope.
    def define(scope : Scope, type : AST::CoreRecGroup | AST::CoreModuleType) : Nil
      case type
      in AST::CoreModuleType then scope.add_core_type(module_type(scope, type))
      in AST::CoreRecGroup   then scope.add_core_types(type.types)
      end
    end

    # Checks the type definitions of a scope after the last one was added.
    def finish(scope : Scope) : Nil
      @registry.resolve(scope.core_type_section)
    end

    # A core function of the given type.
    def function(type : ::Awsm::Types::FuncType) : Types::CoreEntity
      section = ::Awsm::Types::TypeSection.new
      section << type
      Types::CoreEntity.new(::Awsm::AST::Import::FunctionImport.new(0_u32), @registry.resolve(section))
    end

    private def module_type(scope : Scope, definition : AST::CoreModuleType) : Types::CoreModuleType
      section = ::Awsm::Types::TypeSection.new
      definition.declarations.each do |declaration|
        case declaration
        in AST::CoreRecGroup                        then section.add_group(declaration.types)
        in AST::CoreTypeAlias                       then section << aliased_type(scope, declaration, section)
        in AST::CoreImportDecl, AST::CoreExportDecl then check(declaration.type, section)
        end
      end
      types = @registry.resolve(section)

      imports = [] of {String, String, Types::CoreEntity}
      exports = {} of String => Types::CoreEntity
      definition.declarations.each do |declaration|
        case declaration
        when AST::CoreImportDecl
          imports << {declaration.module_name, declaration.name, Types::CoreEntity.new(declaration.type, types)}
        when AST::CoreExportDecl
          fail("export name `#{declaration.name}` already defined") if exports.has_key?(declaration.name)
          exports[declaration.name] = Types::CoreEntity.new(declaration.type, types)
        end
      end
      CoreTyping.new_module_type(imports, exports, types)
    end

    private def aliased_type(scope : Scope, definition : AST::CoreTypeAlias, section : ::Awsm::Types::TypeSection) : ::Awsm::Types::SubType
      if definition.count == 0
        type = section[definition.index]? || fail("unknown core type #{definition.index}: type index out of bounds")
      else
        target = scope
        (definition.count - 1).times { target = target.parent || fail("invalid outer alias count of #{definition.count}") }
        type = target.core_type_at(definition.index).as?(::Awsm::Types::SubType) || fail("module types cannot alias other module types")
      end
      Scope.check_alias(type)
      type
    end

    # Checks a type against the definitions before it.
    private def check(type : AST::CoreExternType, section : ::Awsm::Types::TypeSection) : Nil
      case type
      in ::Awsm::AST::Import::FunctionImport then section.func_type(type.type_idx)
      in ::Awsm::AST::Import::TagImport
        fail("tag types cannot have results") unless section.func_type(type.tag_type.type_idx).results.empty?
      in ::Awsm::AST::Import::TableImport
        type.table_type.elem_type.ref_type!
        check(type.table_type.elem_type, section)
        check(type.table_type.limits, type.table_type.memory64? ? UInt64::MAX : UInt32::MAX.to_u64, "table")
      in ::Awsm::AST::Import::MemoryImport
        check(type.mem_type.limits, type.mem_type.memory64? ? MAX_MEMORY_64 : MAX_MEMORY_32, "memory")
        fail("shared memory must have maximum") if type.mem_type.shared? && type.mem_type.limits.max.nil?
      in ::Awsm::AST::Import::GlobalImport then check(type.global_type.value_type, section)
      end
    end

    private def check(type : ::Awsm::Types::ValueType, section : ::Awsm::Types::TypeSection) : Nil
      index = type.ref_type.try(&.heap_type.type_index)
      fail("unknown core type #{index}: type index out of bounds") if index && index >= section.size
    end

    private def check(limits : ::Awsm::Types::Limits, most : UInt64, what : String) : Nil
      max = limits.max
      fail("size minimum must not be greater than maximum") if max && limits.min > max
      fail("#{what} size must be at most #{most}") if limits.min > most || (max && max > most)
    end
  end
end
