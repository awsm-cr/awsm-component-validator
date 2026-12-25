require "../../spec_helper"

private alias Types = Awsm::Component::Types

private def validate(text : String) : Awsm::Component::ComponentInfo
  Awsm::Component::Validator.validate(Awsm::Component::Text::Parser.parse(text, "spec.wat"))
end

describe Awsm::Component::Validator do
  it "keeps the names of resources through instantiation" do
    exports = validate(<<-WAT).type.exports["i"].as(Types::InstanceType).exports
      (component
        (import "r" (type $r (sub resource)))
        (import "s" (type $s (eq $r)))
        (component $c
          (import "x" (type $x (sub resource)))
          (import "y" (type $y (eq $x)))
          (export "t" (type $x))
          (export "u" (type $y)))
        (instance $i (instantiate $c (with "x" (type $r)) (with "y" (type $s))))
        (export "i" (instance $i)))
      WAT
    names = ->(name : String) do
      type = exports[name].as(Types::TypeEntity).type.as?(Types::ResourceType)
      result = [] of String
      while type
        result << type.name
        type = type.alias_of
      end
      result
    end
    names.call("t").last.should eq names.call("u").last
    names.call("t").should_not contain "s"
    names.call("u").should contain "s"
  end

  it "passes representations to functions of the component that defines the resource" do
    lift = ->(param : String) do
      validate(<<-WAT)
        (component
          (type $r (resource (rep i64)))
          (core module $m (func (export "f") (param #{param})))
          (core instance $i (instantiate $m))
          (func (param "self" (borrow $r)) (canon lift (core func $i "f"))))
        WAT
    end
    lift.call("i64")
    expect_raises(Awsm::Error::ValidationError, "do not match") { lift.call("i32") }
  end
end
