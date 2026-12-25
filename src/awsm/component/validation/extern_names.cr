# :nodoc:
module Awsm::Component::Validation
  # :nodoc:
  # The names of a scope's imports or exports, and the rules they follow.
  class ExternNames
    @names = {} of String => String
    @resources = {} of Types::ResourceType => String
    @resource_names = Set(String).new
    # Types of the properties that have a getter, by the name of that getter.
    @properties = {} of String => Types::ValueType

    # `noun` is "import" or "export". `introduces` tells whether these names
    # introduce the types they are given to, so that methods can belong to them.
    def initialize(@noun : String, @introduces : Bool = true)
      @resources.compare_by_identity
    end

    private def fail(message : String) : NoReturn
      raise ::Awsm::Error::ValidationError.new(message)
    end

    # Adds a name for something of a type.
    def add(extern : AST::ExternName, entity : Types::Entity) : Nil
      name = Names.parse(extern.name) || fail("#{@noun} name `#{extern.name}` is not a valid extern name")
      check_attributes(extern, name, entity)
      canonical = name.canonical
      if previous = @names[canonical]?
        fail("#{@noun} name `#{extern.name}` conflicts with previous name `#{previous}`")
      end
      check_annotations(name, entity) if name.is_a?(Names::PlainName)
      @names[canonical] = extern.name
      if @introduces && entity.is_a?(Types::TypeEntity) && (type = entity.type).is_a?(Types::ResourceType)
        @resources[type] = extern.name
        @resource_names << extern.name
      end
    end

    private def check_attributes(extern : AST::ExternName, name : Names::Name, entity : Types::Entity) : Nil
      interface = name.as?(Names::InterfaceName)
      if implements = extern.implements
        fail("only instances can have an `implements`") unless entity.is_a?(Types::InstanceType)
        fail("name `#{extern.name}` is not valid with `implements`") if interface || name.as(Names::PlainName).annotated?
        interface = Names.parse(implements).as?(Names::InterfaceName) || fail("`implements` name `#{implements}` must be an interface")
      end
      suffix = extern.version_suffix
      if suffix
        fail("version suffix cannot be empty") if suffix.empty?
        fail("only instances can have a `version-suffix`") unless entity.is_a?(Types::InstanceType)
        fail("`version-suffix` requires an interface name or `implements`") unless interface
      end
      check_version(interface, suffix) if interface
    end

    private def check_version(interface : Names::InterfaceName, suffix : String?) : Nil
      version = interface.version
      fail("a version suffix requires the name to have a version") if suffix && !version
      return unless version
      full = "#{version}#{suffix}"
      fail("invalid interface version: `#{full}` is not valid") unless Semver.valid?(full)
      fail("`#{version}` is not the canonical version of `#{full}`") if suffix && Semver.split(full)[0] != version
    end

    private def check_annotations(name : Names::PlainName, entity : Types::Entity) : Nil
      return unless name.annotated?
      type = entity.as?(Types::FuncType) || fail("item `#{name.text}` is not a func")
      case name.kind
      in .function?
      in .constructor? then check_constructor(name, type)
      in .method?      then check_method(name, type)
      in .static?      then fail("static resource name is not known in this context") unless @resource_names.includes?(name.resource)
      end
      check_accessor(name, type) unless name.accessor.none?
    end

    private def check_resource(handle : Types::HandleType, name : Names::PlainName) : Nil
      actual = @resources[handle.resource]? || fail("resource used in function does not have a name in this context")
      fail("function does not match expected resource name `#{actual}`") unless actual == name.resource
    end

    private def check_constructor(name : Names::PlainName, type : Types::FuncType) : Nil
      result = type.result || fail("function should return one value")
      result = result.ok if result.is_a?(Types::ResultType)
      fail("function should return `(own $T)` or `(result (own $T))`") unless result.is_a?(Types::OwnType)
      check_resource(result, name)
    end

    private def check_method(name : Names::PlainName, type : Types::FuncType) : Nil
      receiver = type.params.first? || fail("function should have at least one argument")
      fail("function should have a first argument called `self`") unless receiver.name == "self"
      handle = receiver.type.as?(Types::BorrowType) || fail("function should take a first argument of `(borrow $T)`")
      check_resource(handle, name)
    end

    private def check_accessor(name : Names::PlainName, type : Types::FuncType) : Nil
      fail("`#{name.text}` cannot be async") if type.async?
      params = name.kind.method? ? type.params[1..] : type.params
      result = type.result
      if name.accessor.get?
        fail("getter `#{name.text}` cannot have parameters") unless params.empty?
        property = result.is_a?(Types::ResultType) ? result.ok : result
        @properties[name.text] = property || fail("getter `#{name.text}` should return a value")
      else
        fail("setter `#{name.text}` should have one parameter") unless params.size == 1
        fail("setter `#{name.text}` cannot return a value") unless result.nil? || (result.is_a?(Types::ResultType) && result.ok.nil?)
        property = @properties[name.text.sub("[set]", "[get]")]? || fail("setter `#{name.text}` has no preceding getter")
        fail("setter `#{name.text}` does not match the type of its getter") unless property == params[0].type
      end
    end
  end
end
