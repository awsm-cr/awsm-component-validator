require "../../spec_helper"

private alias T = Awsm::Component::Types
private alias Subtyping = Awsm::Component::Subtyping

private def instance(resource)
  T::InstanceType.new({
    "r"    => T::TypeEntity.new(resource).as(T::Entity),
    "open" => T::FuncType.build(result: T::OwnType.new(resource)).as(T::Entity),
  })
end

describe Awsm::Component::Subtyping do
  it "finds out what open resource types stand for" do
    open, actual = T::ResourceType.new("open"), T::ResourceType.new("actual")
    subtyping = Subtyping.new([open])
    fork = subtyping.fork
    subtyping.check(instance(actual), instance(open))
    subtyping.resources.should eq({open => actual})
    T::OwnType.new(open).substitute(subtyping.substitution).should eq T::OwnType.new(actual)
    fork.resources.should be_empty
    expect_raises(Awsm::Error::ValidationError, "resource types are not the same") { Subtyping.new.check(instance(actual), instance(open)) }
  end

  it "accepts instances that export more than expected" do
    full = T::InstanceType.new({"f" => T::FuncType.build.as(T::Entity), "g" => T::FuncType.build.as(T::Entity)})
    part = T::InstanceType.new({"f" => T::FuncType.build.as(T::Entity)})
    Subtyping.new.check(full, part)
    expect_raises(Awsm::Error::ValidationError, "missing expected export `g`") { Subtyping.new.check(part, full) }
  end

  it "says where function types differ" do
    {
      "expected 1 parameters, found 0"                  => T::FuncType.build,
      "expected parameter named `a`, found `b`"         => T::FuncType.build({"b" => T::U8}),
      "function parameter `a`: expected primitive `u8`" => T::FuncType.build({"a" => T::U16}),
      "expected a sync function, found async"           => T::FuncType.build({"a" => T::U8}, async: true),
      "expected no result, found one"                   => T::FuncType.build({"a" => T::U8}, T::U8),
    }.each do |message, actual|
      expect_raises(Awsm::Error::ValidationError, message) { Subtyping.new.check(actual, T::FuncType.build({"a" => T::U8})) }
    end
  end
end
