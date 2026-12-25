# :nodoc:
module Awsm::Component::Validation
  # :nodoc:
  # Validates one component, definition by definition.
  class ComponentValidator
    getter scope : Scope

    @canon : CanonTyping

    @notes = [] of ComponentInfo::Note

    def initialize(parent : Scope? = nil, @types : TypeBuilder = TypeBuilder.new)
      @scope = Scope.new(:component, parent)
      @canon = CanonTyping.new(@scope, @types.core)
    end

    private def fail(message : String) : NoReturn
      raise ::Awsm::Error::ValidationError.new(message)
    end

    def validate(component : AST::Component) : ComponentInfo
      component.definitions.each { |definition| add(definition) }
      finish(component)
    end

    # Validates the next definition.
    def add(definition : AST::Definition) : ComponentInfo::Note
      define(definition).tap { |note| @notes << note }
    end

    # Checks what depends on the component as a whole. `component` must consist
    # of the definitions added before.
    def finish(component : AST::Component) : ComponentInfo
      @types.core.finish(@scope)
      @scope.values.each_with_index do |value, i|
        fail("value index #{i} was not used as part of an instantiation, start function, or export") unless value.used?
      end
      ComponentInfo.new(component, component_type, @notes)
    end

    # Every instance gets new resource types for those exported but not imported.
    private def component_type : Types::ComponentType
      exported = Set(Types::ResourceType).new
      each_resource(@scope.exports) { |type| exported << type }
      Types::ComponentType.new(@scope.imports, @scope.exports, @scope.imported_resources, (exported - @scope.imported_resources).to_a,
        @scope.import_names, @scope.export_names)
    end

    private def each_resource(exports : Hash(String, Types::Entity), &block : Types::ResourceType ->) : Nil
      exports.each_value do |entity|
        case entity
        when Types::InstanceType then each_resource(entity.exports, &block)
        when Types::TypeEntity   then entity.type.as?(Types::ResourceType).try { |type| block.call(type) }
        end
      end
    end

    private def define(definition : AST::Definition) : ComponentInfo::Note
      case definition
      in AST::CustomSection then nil
      in AST::CoreTypeDef   then @types.core.define(@scope, definition.type)
      in AST::CoreModule
        core_types = ::Awsm::Validation::Validator.validate(definition.module, @types.core.registry, shared_everything: @types.core.shared_everything?)
        @scope.core_modules << CoreTyping.module_type(definition.module, core_types)
        nil
      in AST::CoreInstantiate    then instantiate_core(definition)
      in AST::CoreInlineInstance then inline_core_instance(definition)
      in AST::TypeDef            then @types.define(@scope, definition.type)
      in AST::Alias              then @types.define_alias(@scope, definition)
      in AST::Component
        info = ComponentValidator.new(@scope, @types).validate(definition)
        @scope.components << info.type
        info
      in AST::Instantiate    then instantiate(definition)
      in AST::InlineInstance then inline_instance(definition)
      in AST::CanonLift
        type = @canon.lift(definition)
        @scope.funcs << type
        type
      in AST::CoreFuncCanon
        core_type, note = @canon.define(definition)
        @scope.add_core(core_type.is_a?(Types::CoreEntity) ? core_type : @types.core.function(core_type))
        note
      in AST::Import then @scope.import(definition.name, @types.extern_type(@scope, definition.type), @types.fresh?(definition.type))
      in AST::Export then export(definition)
      in AST::Start  then start(definition)
      in AST::ValueDef
        type = @scope.resolve(definition.type)
        Binary::ValueDecoder.decode(definition.encoded, type)
        @scope.values << Scope::Value.new(type)
        type
      end
    end

    private def instantiate_core(definition : AST::CoreInstantiate) : Nil
      type = @scope.core_module_at(definition.module_index)
      args = {} of String => Hash(String, Types::CoreEntity)
      definition.args.each do |arg|
        fail("duplicate module instantiation argument named `#{arg.name}`") if args.has_key?(arg.name)
        args[arg.name] = @scope.core_instance_at(arg.instance)
      end
      @scope.effort.spend(type.imports.size)
      type.imports.each do |module_name, name, expected|
        instance = args[module_name]? || fail("missing module instantiation argument named `#{module_name}`")
        actual = instance[name]? || fail("module instantiation argument `#{module_name}` does not export an item named `#{name}`")
        CoreTyping.check(actual, expected, "module instantiation argument `#{module_name}` exports an item named `#{name}` but it is not of the expected type")
      end
      @scope.core_instances << type.exports
    end

    private def inline_core_instance(definition : AST::CoreInlineInstance) : Nil
      exports = {} of String => Types::CoreEntity
      definition.exports.each do |export|
        sort = export.target.sort
        fail("core instances cannot export a #{sort.label}") unless sort.func? || sort.table? || sort.memory? || sort.global? || sort.tag?
        fail("export name `#{export.name}` already defined") if exports.has_key?(export.name)
        exports[export.name] = @scope.core_item_at(sort, export.target.index)
      end
      @scope.core_instances << exports
    end

    private def instantiate(definition : AST::Instantiate) : Types::InstanceType
      type = @scope.component_at(definition.component)
      args = {} of String => Types::Entity
      definition.args.each do |arg|
        fail("instantiation argument `#{arg.name}` conflicts with previous argument `#{arg.name}`") if args.has_key?(arg.name)
        args[arg.name] = @scope.entity_at(arg.target)
      end
      subtyping = Subtyping.new(type.imported_resources, @scope.effort)
      type.imports.each do |name, expected|
        actual = args[name]? || fail("missing import named `#{name}`")
        begin
          subtyping.check(actual, expected)
        rescue ex : Effort::Exhausted
          raise ex
        rescue ex : ::Awsm::Error::ValidationError
          fail("type mismatch for import `#{name}`: #{ex.message}")
        end
      end
      type.defined_resources.each { |resource| subtyping.resources[resource] = Types::ResourceType.new(resource.name, resource.rep) }
      @scope.effort.spend(type.weight)
      substitution = subtyping.substitution(keep_aliases: true)
      instance = Types::InstanceType.new(type.exports.transform_values { |entity| Types.substitute(entity, substitution) }, export_names: type.export_names)
      @scope.instances << instance
      instance
    end

    private def inline_instance(definition : AST::InlineInstance) : Types::InstanceType
      names = ExternNames.new("export", introduces: false)
      exports = {} of String => Types::Entity
      full_names = {} of String => AST::ExternName
      definition.exports.each do |export|
        entity = @scope.entity_at(export.target)
        names.add(export.name, entity)
        exports[export.name.name] = entity
        full_names[export.name.name] = export.name if export.name.attributes?
      end
      instance = Types::InstanceType.new(exports, export_names: full_names)
      @scope.instances << instance
      instance
    end

    private def export(definition : AST::Export) : Types::Entity
      entity = @scope.entity_at(definition.target)
      ascribed = definition.type
      return @scope.export(definition.name, entity, false) unless ascribed
      type = @types.extern_type(@scope, ascribed)
      begin
        opened = type.is_a?(Types::TypeEntity) && @types.fresh?(ascribed) ? [type.type.as(Types::ResourceType)] : [] of Types::ResourceType
        Subtyping.new(opened, @scope.effort).check(entity, type)
      rescue ex : Effort::Exhausted
        raise ex
      rescue ex : ::Awsm::Error::ValidationError
        fail("ascribed type of export is not compatible with item's type: #{ex.message}")
      end
      @scope.export(definition.name, type, @types.fresh?(ascribed))
    end

    private def start(definition : AST::Start) : Types::FuncType
      type = @scope.func_at(definition.func)
      fail("component start function requires #{type.params.size} arguments but was given #{definition.args.size}") if definition.args.size != type.params.size
      definition.args.zip(type.params) do |index, param|
        Subtyping.new(effort: @scope.effort).check(Types::ValueEntity.new(@scope.use_value(index)), Types::ValueEntity.new(param.type))
      end
      results = [type.result].compact
      fail("component start function has a result count of #{definition.results} but the function type has a result count of #{results.size}") if definition.results != results.size
      results.each { |result| @scope.values << Scope::Value.new(result) }
      type
    end
  end
end
