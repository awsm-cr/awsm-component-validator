# :nodoc:
module Awsm::Component::Validation
  # :nodoc:
  # Validates and resolves definitions that can occur in components as well as in
  # component and instance types.
  class TypeBuilder
    getter core : CoreTypeBuilder

    # Finds the size of every type, in the worst case.
    @layouts = Abi::Layout::Compiler.new(wide: true)

    def initialize(shared_everything : Bool = false)
      @core = CoreTypeBuilder.new(shared_everything)
    end

    private def fail(message : String) : NoReturn
      raise ::Awsm::Error::ValidationError.new(message)
    end

    def define(scope : Scope, definition : AST::TypeDefinition) : Types::AnyType
      type = case definition
             in AST::DefinedValType  then value_type(scope, definition)
             in AST::FuncTypeDef     then func_type(scope, definition)
             in AST::ResourceTypeDef then resource_type(scope, definition)
             in AST::ScopeTypeDef    then scope_type(scope, definition)
             end
      scope.types << type
      type
    end

    private def value_type(scope : Scope, definition : AST::DefinedValType) : Types::ValueType
      case definition
      when AST::RecordDef  then check_labels(definition.fields.map(&.name), "record field", "field")
      when AST::VariantDef then check_labels(definition.cases.map(&.name), "variant case", "case")
      when AST::FlagsDef   then check_labels(definition.labels, "flag", "flag")
      when AST::EnumDef    then check_labels(definition.labels, "enum tag", "tag")
      when AST::UnionDef   then check_labels(definition.cases.map(&.name), "union case", "case")
      when AST::ListDef    then fail("fixed-length lists cannot be empty") if definition.length == 0
      end
      type = scope.resolve(definition)
      case type
      when Types::MapType then check_map(type)
      when Types::AsyncType
        fail("#{type} cannot contain a `borrow` type") if type.traits.borrow?
        fail("`stream<char>` is not valid at this time") if type.is_a?(Types::StreamType) && type.element == Types::CHAR
      when Types::UnionType then check_union(type)
      end
      @layouts.compile(type)
      type
    end

    private def check_labels(names : Array(String), what : String, short : String) : Nil
      seen = {} of String => String
      names.each do |name|
        fail("#{what} name cannot be empty") if name.empty?
        fail("#{what} name `#{name}` is not in kebab case") unless Names.label?(name)
        canonical = name.delete('-').downcase
        if previous = seen[canonical]?
          fail("#{what} name `#{name}` conflicts with previous #{short} name `#{previous}`")
        end
        seen[canonical] = name
      end
    end

    private def check_map(type : Types::MapType) : Nil
      kind = type.key.as?(Types::PrimitiveType).try(&.kind)
      fail("invalid map key type") if kind.nil? || kind.f32? || kind.f64? || kind.error_context?
      traits = type.value.traits
      fail("map value type cannot contain a handle") if traits.own? || traits.borrow? || traits.async? || traits.error_context?
    end

    # The case of a union is told from the value alone.
    private def check_union(type : Types::UnionType) : Nil
      seen = Kinds::None
      resources = Set(Types::ResourceType).new
      type.cases.each_with_index do |item, i|
        case case_type = item.type
        when Types::UnionType, Types::OptionType, Types::ResultType
          fail("union case `#{item.name}` cannot have type #{case_type}")
        when Types::HandleType
          next if resources.add?(case_type.resource)
        else
          kinds = kinds(case_type)
          next seen |= kinds if (seen & kinds).none?
        end
        other = type.cases.first(i).find! { |earlier| !distinguishable?(earlier.type, item.type) }
        fail("union cases `#{other.name}` and `#{item.name}` are not distinguishable")
      end
    end

    # What dynamically typed languages can represent a value by.
    @[Flags]
    private enum Kinds
      Numeric
      String
      Object
      List
    end

    private def distinguishable?(left : Types::ValueType, right : Types::ValueType) : Bool
      return left.resource != right.resource if left.is_a?(Types::HandleType) && right.is_a?(Types::HandleType)
      (kinds(left) & kinds(right)).none?
    end

    # Handles have a kind of their own, for each resource.
    private def kinds(type : Types::ValueType) : Kinds
      case type
      when Types::PrimitiveType
        case type.kind
        when .string?        then Kinds::String
        when .char?          then Kinds::Numeric | Kinds::String
        when .error_context? then Kinds::Object
        else                      Kinds::Numeric
        end
      when Types::EnumType                   then Kinds::Numeric | Kinds::String
      when Types::FlagsType                  then Kinds::Numeric | Kinds::Object
      when Types::ListType, Types::TupleType then Kinds::List
      when Types::HandleType                 then Kinds::None
      else                                        Kinds::Object
      end
    end

    private def func_type(scope : Scope, definition : AST::FuncTypeDef) : Types::FuncType
      check_labels(definition.params.map(&.name), "function parameter", "parameter")
      type = scope.resolve(definition)
      fail("function result cannot contain a `borrow` type") if type.result.try(&.traits.borrow?)
      type.weight
      type
    end

    private def resource_type(scope : Scope, definition : AST::ResourceTypeDef) : Types::ResourceType
      fail("resources can only be defined within a concrete component") unless scope.kind.component?
      rep = definition.rep
      fail("resources can only be represented by `i32` or `i64`") unless rep.i32? || rep.i64?
      definition.destructor.try do |index|
        expected = ::Awsm::Types::FuncType.new([rep], [] of ::Awsm::Types::ValueType)
        fail("core function #{index} has wrong signature for a destructor") unless scope.core_func_at(index) == expected
      end
      type = Types::ResourceType.new("resource#{scope.types.size}", rep)
      scope.local_resources << type
      type
    end

    private def scope_type(parent : Scope, definition : AST::ScopeTypeDef) : Types::InstanceType | Types::ComponentType
      scope = Scope.new(definition.kind.component? ? Scope::Kind::ComponentType : Scope::Kind::InstanceType, parent)
      definition.declarations.each { |declaration| declare(scope, declaration) }
      @core.finish(scope)
      if definition.kind.component?
        Types::ComponentType.new(scope.imports, scope.exports, scope.imported_resources, scope.defined_resources, scope.import_names, scope.export_names)
      else
        Types::InstanceType.new(scope.exports, scope.defined_resources, scope.export_names)
      end
    end

    private def declare(scope : Scope, declaration : AST::Declaration) : Nil
      case declaration
      in AST::CoreTypeDef then @core.define(scope, declaration.type)
      in AST::TypeDef     then define(scope, declaration.type)
      in AST::Alias
        fail("aliases in component or instance types may only refer to types or instances") unless declarable?(declaration)
        define_alias(scope, declaration)
      in AST::ImportDecl
        scope.import(declaration.name, extern_type(scope, declaration.type), fresh?(declaration.type))
      in AST::ExportDecl
        scope.export(declaration.name, extern_type(scope, declaration.type), fresh?(declaration.type))
      end
    end

    private def declarable?(definition : AST::Alias) : Bool
      case definition
      in AST::ExportAlias     then definition.sort == AST::Sort::Instance || definition.sort == AST::Sort::Type
      in AST::OuterAlias      then definition.sort == AST::CoreSort::Type || definition.sort == AST::Sort::Type
      in AST::CoreExportAlias then false
      end
    end

    # Whether the type introduces a resource type rather than naming one.
    def fresh?(type : AST::ExternType) : Bool
      type.is_a?(AST::TypeExtern) && type.bound.index.nil?
    end

    # Resolves the type of an import or export.
    def extern_type(scope : Scope, type : AST::ExternType) : Types::Entity
      case type
      in AST::CoreModuleExtern then scope.core_module_type_at(type.type_index)
      in AST::FuncExtern       then scope.func_type_at(type.type_index)
      in AST::ValueExtern
        if index = type.bound.equal_to
          fail("unknown value #{index}: value index out of bounds") if index >= scope.values.size
          Types::ValueEntity.new(scope.values[index].type, index)
        else
          Types::ValueEntity.new(scope.resolve(type.bound.type) || fail("value import has no type"))
        end
      in AST::TypeExtern
        index = type.bound.index
        Types::TypeEntity.new(index ? scope.type_at(index) : Types::ResourceType.new)
      in AST::ComponentExtern
        scope.type_at(type.type_index).as?(Types::ComponentType) || fail("type index #{type.type_index} is not a component type")
      in AST::InstanceExtern
        scope.type_at(type.type_index).as?(Types::InstanceType) || fail("type index #{type.type_index} is not an instance type")
      end
    end

    # Validates an alias and adds what it refers to.
    def define_alias(scope : Scope, definition : AST::Alias) : Nil
      case definition
      in AST::ExportAlias
        export = scope.instance_at(definition.instance).exports[definition.name]? ||
                 fail("instance #{definition.instance} has no export named `#{definition.name}`")
        fail("export `#{definition.name}` for instance #{definition.instance} is not a #{definition.sort.label}") unless sort_of(export) == definition.sort
        scope.add(export)
      in AST::CoreExportAlias
        export = scope.core_instance_at(definition.instance)[definition.name]? ||
                 fail("core instance #{definition.instance} has no export named `#{definition.name}`")
        fail("export `#{definition.name}` for core instance #{definition.instance} is not a #{definition.sort.label}") unless export.label == definition.sort.label
        scope.add_core(export)
      in AST::OuterAlias then outer_alias(scope, definition)
      end
    end

    private def sort_of(entity : Types::Entity) : AST::Sort | AST::CoreSort
      case entity
      in Types::CoreModuleType then AST::CoreSort::Module
      in Types::FuncType       then AST::Sort::Func
      in Types::ValueEntity    then AST::Sort::Value
      in Types::TypeEntity     then AST::Sort::Type
      in Types::ComponentType  then AST::Sort::Component
      in Types::InstanceType   then AST::Sort::Instance
      end
    end

    private def outer_alias(scope : Scope, definition : AST::OuterAlias) : Nil
      target = scope
      closed = false
      definition.count.times do
        # Only instance types see the resource types around them.
        closed ||= !target.kind.instance_type?
        target = target.parent || fail("invalid outer alias count of #{definition.count}")
      end
      index = definition.index
      case definition.sort
      when AST::Sort::Type
        type = target.type_at(index)
        fail("cannot alias outer type which transitively refers to resources not defined in the current component") if closed && !Types.free_resources(type).empty?
        scope.types << type
      when AST::Sort::Component  then scope.components << target.component_at(index)
      when AST::CoreSort::Type   then scope.alias_core_type(target.core_type_at(index))
      when AST::CoreSort::Module then scope.core_modules << target.core_module_at(index)
      else                            fail("invalid sort #{definition.sort.label} for an outer alias")
      end
    end
  end
end
