require "../../spec_helper"

private alias AST = Awsm::Component::AST
private alias T = Awsm::Component::Types
private alias Builder = Awsm::Component::Builder
private alias ValidationError = Awsm::Error::ValidationError

private def name(text)
  AST::ExternName.new(text)
end

private def define(builder, type) : UInt32
  builder.add(AST::TypeDef.new(type))
  builder.last(:type)
end

private def scope_type(kind : AST::ScopeTypeDef::Kind, *declarations)
  list = [] of AST::Declaration
  declarations.each { |declaration| list << declaration }
  AST::ScopeTypeDef.new(kind, list)
end

# An interface with a resource and a function returning it.
private def files : AST::ScopeTypeDef
  scope_type(:instance,
    AST::ExportDecl.new(name("file"), AST::TypeExtern.new(AST::TypeBound.new(nil))),
    AST::TypeDef.new(AST::OwnDef.new(0_u32)),
    AST::TypeDef.new(AST::FuncTypeDef.new([] of AST::Field, 1_u32)),
    AST::ExportDecl.new(name("open"), AST::FuncExtern.new(2_u32)))
end

private def import_files(builder, text = "a:b/files") : T::InstanceType
  builder.add(AST::Import.new(name(text), AST::InstanceExtern.new(define(builder, files)))).as(T::InstanceType)
end

describe Awsm::Component::Builder do
  it "computes the type of a component" do
    builder = Builder.new
    type = import_files(builder)
    builder << AST::ExportAlias.new(AST::Sort::Func, 0_u32, "open")
    builder << AST::Export.new(name("open"), AST::SortIndex.new(AST::Sort::Func, builder.last(:func)), nil)
    info = builder.finish
    info.type.imports.should eq({"a:b/files" => type})
    info.type.exports["open"].to_s.should eq "func() -> own<resource>"
    info.type.exports["open"].as(T::FuncType).result.should eq T::OwnType.new(type.exports["file"].as(T::TypeEntity).type.as(T::ResourceType))
    Awsm::Component::Validator.validate(info.component).type.exports.keys.should eq ["open"]
  end

  it "gives each import its own resource types" do
    builder = Builder.new
    first, second = import_files(builder), import_files(builder, "a:b/more-files")
    first.exports["open"].should_not eq second.exports["open"]
  end

  it "gives each instance its own resource types" do
    child = Builder.new
    resource = define(child, AST::ResourceTypeDef.new(Awsm::Types::ValueType::I32, nil))
    child << AST::Export.new(name("r"), AST::SortIndex.new(AST::Sort::Type, resource), nil)
    builder = Builder.new
    builder << child.finish.component
    types = Array.new(2) do
      instance = builder.add(AST::Instantiate.new(0_u32, [] of AST::InstantiateArg)).as(T::InstanceType)
      instance.exports["r"].as(T::TypeEntity).type.as(T::ResourceType)
    end
    types[0].should_not eq types[1]
  end

  it "requires arguments of the right type" do
    child = Builder.new
    import_files(child)
    builder = Builder.new
    builder << child.finish.component
    import_files(builder)
    builder << AST::Instantiate.new(0_u32, [AST::InstantiateArg.new("a:b/files", AST::SortIndex.new(AST::Sort::Instance, 0_u32))])
    expect_raises(ValidationError, "missing import named `a:b/files`") { builder << AST::Instantiate.new(0_u32, [] of AST::InstantiateArg) }
    builder << AST::InlineInstance.new([] of AST::InlineExport)
    expect_raises(ValidationError, "missing expected export `file`") do
      builder << AST::Instantiate.new(0_u32, [AST::InstantiateArg.new("a:b/files", AST::SortIndex.new(AST::Sort::Instance, builder.last(:instance)))])
    end
  end

  {
    "indices out of bounds"      => ->(b : Builder) { define(b, AST::OptionDef.new(3_u32)) },
    "duplicate labels"           => ->(b : Builder) { define(b, AST::EnumDef.new(["a", "A"])) },
    "empty records"              => ->(b : Builder) { define(b, AST::RecordDef.new([] of AST::Field)) },
    "streams of borrows"         => ->(b : Builder) { define(b, AST::StreamDef.new(define(b, AST::BorrowDef.new(define(b, AST::ResourceTypeDef.new(Awsm::Types::ValueType::I32, nil)))))) },
    "resources in types"         => ->(b : Builder) { define(b, scope_type(:component, AST::TypeDef.new(AST::ResourceTypeDef.new(Awsm::Types::ValueType::I32, nil)))) },
    "malformed names"            => ->(b : Builder) { b << AST::Import.new(name("a_b"), AST::InstanceExtern.new(define(b, files))); 0_u32 },
    "unnamed types in an export" => ->(b : Builder) do
      type = define(b, AST::FuncTypeDef.new([AST::Field.new("a", define(b, AST::EnumDef.new(["a"])))], nil))
      b << AST::Import.new(name("f"), AST::FuncExtern.new(type))
      0_u32
    end,
    "missing memory" => ->(b : Builder) do
      b << AST::Import.new(name("f"), AST::FuncExtern.new(define(b, AST::FuncTypeDef.new([AST::Field.new("a", AST::Primitive::String)], nil))))
      b << AST::CanonLower.new(0_u32, AST::CanonOptions.new)
      0_u32
    end,
  }.each do |description, definition|
    it "rejects #{description}" do
      expect_raises(ValidationError) { definition.call(Builder.new) }
    end
  end

  it "requires values to be used" do
    builder = Builder.new
    builder << AST::ValueDef.new(AST::Primitive::U8, Bytes[1])
    expect_raises(ValidationError, "was not used") { builder.finish }
  end

  it "keeps the attributes of names" do
    builder = Builder.new
    type = define(builder, files)
    builder << AST::Import.new(AST::ExternName.new("disk", implements: "a:b/files"), AST::InstanceExtern.new(type))
    builder << AST::Export.new(AST::ExternName.new("other", external_id: "x"), AST::SortIndex.new(AST::Sort::Instance, 0_u32), nil)
    info = builder.finish
    info.type.import_names["disk"].implements.should eq("a:b/files")
    info.type.export_names["other"].external_id.should eq("x")
  end

  it "requires union cases to be distinguishable" do
    union = ->(left : AST::Primitive, right : AST::Primitive) do
      define(Builder.new, AST::UnionDef.new([AST::Field.new("a", left), AST::Field.new("b", right)]))
    end
    union.call(AST::Primitive::Bool, AST::Primitive::String)
    union.call(AST::Primitive::ErrorContext, AST::Primitive::Char)
    expect_raises(ValidationError, "not distinguishable") { union.call(AST::Primitive::Bool, AST::Primitive::U8) }
    expect_raises(ValidationError, "not distinguishable") { union.call(AST::Primitive::Char, AST::Primitive::F32) }
  end
end
