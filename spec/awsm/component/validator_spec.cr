require "../../spec_helper"

describe "Awsm::Component::Validator" do
  describe "#validate" do
    it "validates empty component" do
      component = Awsm::Component::ComponentAST::Component.new
      validator = Awsm::Component::Validator.new(component)

      validator.validate.should be_true
      validator.errors.should be_empty
    end

    it "validates component with valid exports" do
      component = Awsm::Component::ComponentAST::Component.new

      # Add a type
      func_type = Awsm::Component::ComponentAST::FunctionType.new(
        [] of Awsm::Component::ComponentAST::FunctionParam,
        [] of Awsm::Component::Binary::ComponentType
      )
      component.types << Awsm::Component::ComponentAST::Type.new(func_type)

      # Add a canonical function
      lift = Awsm::Component::ComponentAST::CanonicalLift.new(
        0_u32,
        [] of Awsm::Component::ComponentAST::CanonicalOption,
        0_u32
      )
      component.canonicals << Awsm::Component::ComponentAST::Canonical.new(lift)

      # Add export
      export_desc = Awsm::Component::ComponentAST::ExportFunc.new(0_u32)
      component.exports << Awsm::Component::ComponentAST::Export.new("test", export_desc)

      validator = Awsm::Component::Validator.new(component)
      validator.validate.should be_true
    end

    it "detects duplicate export names" do
      component = Awsm::Component::ComponentAST::Component.new

      # Add a canonical function
      lift = Awsm::Component::ComponentAST::CanonicalLift.new(
        0_u32,
        [] of Awsm::Component::ComponentAST::CanonicalOption,
        0_u32
      )
      component.canonicals << Awsm::Component::ComponentAST::Canonical.new(lift)

      # Add duplicate exports
      export_desc1 = Awsm::Component::ComponentAST::ExportFunc.new(0_u32)
      export_desc2 = Awsm::Component::ComponentAST::ExportFunc.new(0_u32)
      component.exports << Awsm::Component::ComponentAST::Export.new("duplicate", export_desc1)
      component.exports << Awsm::Component::ComponentAST::Export.new("duplicate", export_desc2)

      validator = Awsm::Component::Validator.new(component)
      validator.validate.should be_false
      validator.errors.should contain("Duplicate export name 'duplicate'")
    end

    it "detects invalid type index in export" do
      component = Awsm::Component::ComponentAST::Component.new

      # Add export referencing non-existent type
      export_desc = Awsm::Component::ComponentAST::ExportType.new(0_u32)
      component.exports << Awsm::Component::ComponentAST::Export.new("test", export_desc)

      validator = Awsm::Component::Validator.new(component)
      validator.validate.should be_false
      validator.errors.should contain("Export 'test': Invalid type index 0")
    end

    it "detects invalid canonical index in export" do
      component = Awsm::Component::ComponentAST::Component.new

      # Add export referencing non-existent canonical function
      export_desc = Awsm::Component::ComponentAST::ExportFunc.new(0_u32)
      component.exports << Awsm::Component::ComponentAST::Export.new("test", export_desc)

      validator = Awsm::Component::Validator.new(component)
      validator.validate.should be_false
      validator.errors.should contain("Export 'test': Invalid canonical function index 0")
    end

    it "detects duplicate parameter names in function type" do
      component = Awsm::Component::ComponentAST::Component.new

      # Add function type with duplicate parameter names
      params = [
        Awsm::Component::ComponentAST::FunctionParam.new("x", Awsm::Component::Binary::PrimitiveType::S32),
        Awsm::Component::ComponentAST::FunctionParam.new("x", Awsm::Component::Binary::PrimitiveType::S32),
      ]
      func_type = Awsm::Component::ComponentAST::FunctionType.new(
        params,
        [] of Awsm::Component::Binary::ComponentType
      )
      component.types << Awsm::Component::ComponentAST::Type.new(func_type)

      validator = Awsm::Component::Validator.new(component)
      validator.validate.should be_false
      validator.errors.should contain("Type 0: Duplicate parameter name 'x'")
    end

    it "validates component instantiation with valid indices" do
      component = Awsm::Component::ComponentAST::Component.new

      # Add a nested component
      nested = Awsm::Component::ComponentAST::Component.new
      component.components << nested

      # Add instance referencing the component
      comp_inst = Awsm::Component::ComponentAST::ComponentInstantiation.new(
        0_u32,
        [] of Awsm::Component::ComponentAST::InstantiationArg
      )
      instance = Awsm::Component::ComponentAST::Instance.new(comp_inst)
      component.instances << instance

      validator = Awsm::Component::Validator.new(component)
      validator.validate.should be_true
    end

    it "detects invalid component index in instantiation" do
      component = Awsm::Component::ComponentAST::Component.new

      # Add instance referencing non-existent component
      comp_inst = Awsm::Component::ComponentAST::ComponentInstantiation.new(
        0_u32,
        [] of Awsm::Component::ComponentAST::InstantiationArg
      )
      instance = Awsm::Component::ComponentAST::Instance.new(comp_inst)
      component.instances << instance

      validator = Awsm::Component::Validator.new(component)
      validator.validate.should be_false
      validator.errors.should contain("Instance 0: Invalid component index 0")
    end

    it "detects duplicate argument names in instantiation" do
      component = Awsm::Component::ComponentAST::Component.new

      # Add a nested component
      nested = Awsm::Component::ComponentAST::Component.new
      component.components << nested

      # Add instance with duplicate argument names
      args = [
        Awsm::Component::ComponentAST::InstantiationArg.new("arg", 0_u8, 0_u32),
        Awsm::Component::ComponentAST::InstantiationArg.new("arg", 0_u8, 1_u32),
      ]
      comp_inst = Awsm::Component::ComponentAST::ComponentInstantiation.new(0_u32, args)
      instance = Awsm::Component::ComponentAST::Instance.new(comp_inst)
      component.instances << instance

      validator = Awsm::Component::Validator.new(component)
      validator.validate.should be_false
      validator.errors.should contain("Instance 0: Duplicate argument name 'arg'")
    end

    it "detects invalid instance index in alias" do
      component = Awsm::Component::ComponentAST::Component.new

      # Add alias referencing non-existent instance
      inst_alias = Awsm::Component::ComponentAST::InstanceExportAlias.new(
        0_u32,
        Awsm::Component::ComponentAST::AliasKind::Func,
        "test"
      )
      alias_entry = Awsm::Component::ComponentAST::Alias.new(inst_alias)
      component.aliases << alias_entry

      validator = Awsm::Component::Validator.new(component)
      validator.validate.should be_false
      validator.errors.should contain("Alias 0: Invalid instance index 0")
    end

    it "detects invalid outer count in outer alias" do
      component = Awsm::Component::ComponentAST::Component.new

      # Add outer alias with outer count of 0
      outer_alias = Awsm::Component::ComponentAST::OuterAlias.new(
        0_u32,
        Awsm::Component::ComponentAST::AliasKind::Type,
        0_u32
      )
      alias_entry = Awsm::Component::ComponentAST::Alias.new(outer_alias)
      component.aliases << alias_entry

      validator = Awsm::Component::Validator.new(component)
      validator.validate.should be_false
      validator.errors.should contain("Alias 0: Outer count must be at least 1")
    end

    it "validates resource type with valid destructor" do
      component = Awsm::Component::ComponentAST::Component.new

      # Add a canonical function (destructor)
      lower = Awsm::Component::ComponentAST::CanonicalLower.new(
        0_u32,
        [] of Awsm::Component::ComponentAST::CanonicalOption
      )
      component.canonicals << Awsm::Component::ComponentAST::Canonical.new(lower)

      # Add resource type with destructor
      resource_type = Awsm::Component::ComponentAST::ResourceType.new(
        nil,
        0_u32
      )
      component.types << Awsm::Component::ComponentAST::Type.new(resource_type)

      validator = Awsm::Component::Validator.new(component)
      validator.validate.should be_true
    end

    it "detects invalid destructor index in resource type" do
      component = Awsm::Component::ComponentAST::Component.new

      # Add resource type with invalid destructor index
      resource_type = Awsm::Component::ComponentAST::ResourceType.new(
        nil,
        0_u32
      )
      component.types << Awsm::Component::ComponentAST::Type.new(resource_type)

      validator = Awsm::Component::Validator.new(component)
      validator.validate.should be_false
      validator.errors.should contain("Type 0: Invalid destructor index 0")
    end

    it "validates start section with valid function index" do
      component = Awsm::Component::ComponentAST::Component.new

      # Add a type for the canonical function
      func_type = Awsm::Component::ComponentAST::FunctionType.new(
        [] of Awsm::Component::ComponentAST::FunctionParam,
        [] of Awsm::Component::Binary::ComponentType
      )
      component.types << Awsm::Component::ComponentAST::Type.new(func_type)

      # Add a canonical function
      lift = Awsm::Component::ComponentAST::CanonicalLift.new(
        0_u32,
        [] of Awsm::Component::ComponentAST::CanonicalOption,
        0_u32
      )
      component.canonicals << Awsm::Component::ComponentAST::Canonical.new(lift)

      # Add start section
      start = Awsm::Component::ComponentAST::Start.new(0_u32, [] of UInt32)
      component.start = start

      validator = Awsm::Component::Validator.new(component)
      validator.validate.should be_true
    end

    it "detects invalid function index in start section" do
      component = Awsm::Component::ComponentAST::Component.new

      # Add start section with invalid function index
      start = Awsm::Component::ComponentAST::Start.new(0_u32, [] of UInt32)
      component.start = start

      validator = Awsm::Component::Validator.new(component)
      validator.validate.should be_false
      validator.errors.should contain("Start section: Invalid canonical function index 0")
    end

    it "validates canonical resource operations with valid resource types" do
      component = Awsm::Component::ComponentAST::Component.new

      # Add a resource type
      resource_type = Awsm::Component::ComponentAST::ResourceType.new
      component.types << Awsm::Component::ComponentAST::Type.new(resource_type)

      # Add canonical resource.new
      resource_new = Awsm::Component::ComponentAST::CanonicalResourceNew.new(0_u32)
      component.canonicals << Awsm::Component::ComponentAST::Canonical.new(resource_new)

      validator = Awsm::Component::Validator.new(component)
      validator.validate.should be_true
    end

    it "detects invalid resource index in canonical resource operations" do
      component = Awsm::Component::ComponentAST::Component.new

      # Add canonical resource.new with invalid index
      resource_new = Awsm::Component::ComponentAST::CanonicalResourceNew.new(0_u32)
      component.canonicals << Awsm::Component::ComponentAST::Canonical.new(resource_new)

      validator = Awsm::Component::Validator.new(component)
      validator.validate.should be_false
      validator.errors.should contain("Canonical 0: Invalid resource type index 0")
    end

    it "detects non-resource type used in resource operations" do
      component = Awsm::Component::ComponentAST::Component.new

      # Add a non-resource type
      func_type = Awsm::Component::ComponentAST::FunctionType.new(
        [] of Awsm::Component::ComponentAST::FunctionParam,
        [] of Awsm::Component::Binary::ComponentType
      )
      component.types << Awsm::Component::ComponentAST::Type.new(func_type)

      # Add canonical resource.new referencing the function type
      resource_new = Awsm::Component::ComponentAST::CanonicalResourceNew.new(0_u32)
      component.canonicals << Awsm::Component::ComponentAST::Canonical.new(resource_new)

      validator = Awsm::Component::Validator.new(component)
      validator.validate.should be_false
      validator.errors.should contain("Canonical 0: Type 0 is not a resource type")
    end
  end
end
