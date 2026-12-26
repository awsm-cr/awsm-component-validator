# :nodoc:
module Awsm::Component::Validation
  # :nodoc:
  # The index spaces of a component, component type or instance type.
  class Scope
    include Types::Resolver

    # What a value is, and whether it was used already.
    class Value
      getter type : Types::ValueType
      property? used = false

      def initialize(@type : Types::ValueType)
      end
    end

    enum Kind
      Component
      ComponentType
      InstanceType
    end

    alias CoreType = ::Awsm::Types::SubType | Types::CoreModuleType

    private MODULE_PLACEHOLDER = ::Awsm::Types::FuncType.new([] of ::Awsm::Types::ValueType, [] of ::Awsm::Types::ValueType)

    # The core types of the scope. Functions without parameters and results stand
    # for module types, which other types cannot refer to.
    #
    # Resolving this checks all definitions at once.
    getter core_type_section = ::Awsm::Types::TypeSection.new
    @core_module_types = {} of Int32 => Types::CoreModuleType

    getter kind : Kind
    getter parent : Scope?
    getter core_modules = [] of Types::CoreModuleType
    getter core_instances = [] of Hash(String, Types::CoreEntity)
    getter types = [] of Types::AnyType
    getter funcs = [] of Types::FuncType
    getter values = [] of Value
    getter instances = [] of Types::InstanceType
    getter components = [] of Types::ComponentType
    getter imports = {} of String => Types::Entity
    getter exports = {} of String => Types::Entity

    # The full names of those imports and exports that have attributes.
    getter import_names = {} of String => AST::ExternName
    getter export_names = {} of String => AST::ExternName
    getter imported_resources = [] of Types::ResourceType
    # The first of them, for looking them up.
    @known_resources = Set(Types::ResourceType).new

    # Resource types introduced by export declarations.
    getter defined_resources = [] of Types::ResourceType

    # Resource types whose representation this component knows.
    getter local_resources = Set(Types::ResourceType).new

    # Shared by all scopes of a validation.
    getter effort : Effort

    # Expanded sizes of all imports and of all exports.
    @import_weight = 0_i64
    @export_weight = 0_i64

    @core_items : Hash(AST::CoreSort, Array(Types::CoreEntity))
    @known_imports = ExternNames.new("import")
    @known_exports = ExternNames.new("export")
    @importable = Visibility.new
    @exportable = Visibility.new

    def initialize(@kind : Kind, @parent : Scope? = nil)
      @effort = @parent.try(&.effort) || Effort.new
      @core_items = {AST::CoreSort::Func, AST::CoreSort::Table, AST::CoreSort::Memory, AST::CoreSort::Global, AST::CoreSort::Tag}
        .to_h { |sort| {sort, [] of Types::CoreEntity} }
    end

    def fail(message : String) : NoReturn
      raise ::Awsm::Error::ValidationError.new(message)
    end

    private def fetch(items : Array(T), index : UInt32, what : String) : T forall T
      index < items.size ? items[index] : fail("unknown #{what} #{index}: #{what} index out of bounds")
    end

    def type_at(index : UInt32) : Types::AnyType
      fetch(@types, index, "type")
    end

    def value_type_at(index : UInt32) : Types::ValueType
      type_at(index).as?(Types::ValueType) || fail("type index #{index} is not a defined type")
    end

    def resource_type_at(index : UInt32) : Types::ResourceType
      type_at(index).as?(Types::ResourceType) || fail("type index #{index} is not a resource type")
    end

    # A resource type defined by this component itself.
    def local_resource_at(index : UInt32) : Types::ResourceType
      type = resource_type_at(index)
      local_resources.includes?(type) ? type : fail("type index #{index} is not a local resource")
    end

    def func_type_at(index : UInt32) : Types::FuncType
      type_at(index).as?(Types::FuncType) || fail("type index #{index} is not a function type")
    end

    def core_type_at(index : UInt32) : CoreType
      type = @core_type_section[index]? || fail("unknown core type #{index}: core type index out of bounds")
      @core_module_types[index]? || type
    end

    def add_core_type(type : Types::CoreModuleType) : Nil
      @core_module_types[@core_type_section.size] = type
      @core_type_section << MODULE_PLACEHOLDER
    end

    def add_core_types(types : Array(::Awsm::Types::SubType)) : Nil
      types.each do |type|
        Scope.each_type_index(type) do |index|
          fail("core type index #{index} is a module type") if @core_module_types.has_key?(index)
        end
      end
      @core_type_section.add_group(types)
    end

    def alias_core_type(type : CoreType) : Nil
      return add_core_type(type) if type.is_a?(Types::CoreModuleType)
      Scope.check_alias(type)
      @core_type_section << type
    end

    # Indices mean something else in the scope of the alias.
    def self.check_alias(type : ::Awsm::Types::SubType) : Nil
      each_type_index(type) do
        raise ::Awsm::Error::ValidationError.new("aliases of core types that refer to other core types are not supported")
      end
    end

    # Yields the type indices in a definition.
    def self.each_type_index(type : ::Awsm::Types::SubType, & : UInt32 ->) : Nil
      type.super_types.each { |index| yield index }
      values = case composite = type.composite
               in ::Awsm::Types::FuncType   then composite.params.types + composite.results.types
               in ::Awsm::Types::StructType then composite.fields.map(&.unpacked)
               in ::Awsm::Types::ArrayType  then [composite.element.unpacked]
               end
      values.each { |value| value.ref_type.try(&.heap_type.type_index).try { |index| yield index } }
    end

    def core_module_type_at(index : UInt32) : Types::CoreModuleType
      core_type_at(index).as?(Types::CoreModuleType) || fail("core type index #{index} is not a module type")
    end

    def core_func_type_at(index : UInt32) : ::Awsm::Types::FuncType
      core_type_at(index).as?(::Awsm::Types::SubType).try(&.func_type?) || fail("core type index #{index} is not a function type")
    end

    def core_item_at(sort : AST::CoreSort, index : UInt32) : Types::CoreEntity
      fetch(@core_items[sort], index, sort.func? ? "function" : sort.label)
    end

    # The type of a core function.
    def core_func_at(index : UInt32) : ::Awsm::Types::FuncType
      core_item_at(:func, index).func_type.not_nil!
    end

    def memory_at(index : UInt32) : ::Awsm::Types::MemType
      core_item_at(:memory, index).type.as(::Awsm::AST::Import::MemoryImport).mem_type
    end

    def table_at(index : UInt32) : ::Awsm::Types::TableType
      core_item_at(:table, index).type.as(::Awsm::AST::Import::TableImport).table_type
    end

    def core_module_at(index : UInt32) : Types::CoreModuleType
      fetch(@core_modules, index, "module")
    end

    def core_instance_at(index : UInt32) : Hash(String, Types::CoreEntity)
      fetch(@core_instances, index, "core instance")
    end

    def func_at(index : UInt32) : Types::FuncType
      fetch(@funcs, index, "function")
    end

    def component_at(index : UInt32) : Types::ComponentType
      fetch(@components, index, "component")
    end

    def instance_at(index : UInt32) : Types::InstanceType
      fetch(@instances, index, "instance")
    end

    # The type of a value, which can be used only once.
    def use_value(index : UInt32) : Types::ValueType
      value = fetch(@values, index, "value")
      fail("value index #{index} cannot be used more than once") if value.used?
      value.used = true
      value.type
    end

    # The type of the item that something refers to.
    def entity_at(target : AST::SortIndex) : Types::Entity
      index = target.index
      case target.sort
      when AST::Sort::Func       then func_at(index)
      when AST::Sort::Value      then Types::ValueEntity.new(use_value(index))
      when AST::Sort::Type       then Types::TypeEntity.new(type_at(index))
      when AST::Sort::Component  then component_at(index)
      when AST::Sort::Instance   then instance_at(index)
      when AST::CoreSort::Module then core_module_at(index)
      else                            fail("core #{target.sort.label} is not a valid component-level item")
      end
    end

    # The size of an index space.
    def count(sort : AST::Sort) : Int32
      case sort
      in .func?      then @funcs.size
      in .value?     then @values.size
      in .type?      then @types.size
      in .component? then @components.size
      in .instance?  then @instances.size
      end
    end

    # Adds an item to its index space.
    def add(entity : Types::Entity) : Nil
      case entity
      in Types::CoreModuleType then @core_modules << entity
      in Types::FuncType       then @funcs << entity
      in Types::ValueEntity    then @values << Value.new(entity.type)
      in Types::TypeEntity     then @types << entity.type
      in Types::InstanceType   then @instances << entity
      in Types::ComponentType  then @components << entity
      end
    end

    def add_core(entity : Types::CoreEntity) : Nil
      sort = case entity.type
             in ::Awsm::AST::Import::FunctionImport then AST::CoreSort::Func
             in ::Awsm::AST::Import::TagImport      then AST::CoreSort::Tag
             in ::Awsm::AST::Import::GlobalImport   then AST::CoreSort::Global
             in ::Awsm::AST::Import::TableImport    then AST::CoreSort::Table
             in ::Awsm::AST::Import::MemoryImport   then AST::CoreSort::Memory
             end
      @core_items[sort] << entity
    end

    # Adds an import, and returns what it introduces.
    def import(name : AST::ExternName, entity : Types::Entity, fresh : Bool) : Types::Entity
      @import_weight += weigh(entity)
      Types.check_weight(@import_weight)
      # Whoever provides an import could not know a resource that the component defines.
      if @kind.component? && !fresh && entity.is_a?(Types::TypeEntity) && (type = entity.type).is_a?(Types::ResourceType) && !imported?(type)
        fail("local resource type found in imports")
      end
      entity = introduce(name.name, entity, fresh, @imported_resources)
      fail("#{describe(entity)} not valid to be used as import") unless @importable.register(entity)
      @exportable.register(entity)
      @known_imports.add(name, entity)
      @import_names[name.name] = name if name.attributes?
      @imports[name.name] = entity
      add(entity)
      entity
    end

    # Adds an export, and returns what it introduces.
    def export(name : AST::ExternName, entity : Types::Entity, fresh : Bool) : Types::Entity
      @export_weight += weigh(entity)
      Types.check_weight(@export_weight)
      entity = introduce(name.name, entity, fresh, @defined_resources)
      # Whether instance types are usable is only decided where they are used.
      unless @kind.instance_type? || @exportable.register(entity)
        fail("#{describe(entity)} not valid to be used as export")
      end
      @known_exports.add(name, entity)
      @export_names[name.name] = name if name.attributes?
      @exports[name.name] = entity
      add(entity)
      # Exporting a value uses it up, and so does nothing for the new index.
      @values.last.used = true if entity.is_a?(Types::ValueEntity)
      entity
    end

    # The expanded size of something that is about to be traversed.
    private def weigh(entity : Types::Entity) : Int32
      Types.weight(entity).tap { |weight| @effort.spend(weight) }
    end

    # Naming a type introduces a new type that is equal to it. An abstract
    # resource type is `fresh`, and so are those in the type of an instance.
    private def introduce(name : String, entity : Types::Entity, fresh : Bool, resources : Array(Types::ResourceType)) : Types::Entity
      case entity
      when Types::TypeEntity
        case type = entity.type
        when Types::ResourceType
          return entity.tap { resources << type } if fresh
          renamed = type.renamed(name)
          Types::TypeEntity.new(renamed)
        when Types::ValueType then Types::TypeEntity.new(type.renamed)
        else                       entity
        end
      when Types::InstanceType then refresh(entity, resources)
      else                          entity
      end
    end

    # Replaces the abstract resource types of an instance type by new ones.
    def refresh(type : Types::InstanceType, resources : Array(Types::ResourceType)) : Types::InstanceType
      return type if type.defined_resources.empty?
      replacements = type.defined_resources.to_h { |resource| {resource, Types::ResourceType.new(resource.name, resource.rep)} }
      resources.concat(replacements.values)
      exports = type.substitute(Types::Substitution.new(keep_aliases: true) { |resource| replacements[resource]? || resource }).exports
      Types::InstanceType.new(exports, export_names: type.export_names)
    end

    private def imported?(type : Types::ResourceType) : Bool
      while resource = @imported_resources[@known_resources.size]?
        # It is new, so the set grows.
        @known_resources << resource
      end
      @known_resources.includes?(type)
    end

    private def describe(entity : Types::Entity) : String
      case entity
      in Types::CoreModuleType then "module"
      in Types::FuncType       then "func"
      in Types::ValueEntity    then "value"
      in Types::TypeEntity     then "type"
      in Types::InstanceType   then "instance"
      in Types::ComponentType  then "component"
      end
    end
  end
end
