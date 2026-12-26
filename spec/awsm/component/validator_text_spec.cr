require "../../spec_helper"

private alias Types = Awsm::Component::Types

private def validate(text : String) : Awsm::Component::ComponentInfo
  Awsm::Component::Validator.validate(Awsm::Component::Text::Parser.parse(text, "spec.wat"))
end

# Seconds of the processor that the block takes.
private def effort(& : ->) : Float64
  before = Process.times.utime
  yield
  Process.times.utime - before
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

  it "bounds the work of comparing types that are small only as text" do
    nested = "(instance)"
    40.times { nested = "(instance (type $t #{nested}) (export \"t\" (type (eq $t))))" }
    expect_raises(Awsm::Error::ValidationError, "the component takes too much work to validate") do
      validate(<<-WAT)
        (component
          (type $a #{nested})
          (component $c (type $b #{nested}) (import "t" (type (eq $b))))
          (instance (instantiate $c (with "t" (type $a)))))
        WAT
    end
  end

  it "bounds the work of all uses of a large type together" do
    text = String.build do |io|
      io << "(component (type $t0 (instance (export \"a\" (func))))"
      17.times do |i|
        io << "(type $t#{i + 1} (instance (alias outer 1 $t#{i} (type $x)) (export \"a\" (instance (type $x))) (export \"b\" (instance (type $x)))))"
      end
      io << "(import \"i\" (instance $i (type $t17))) (component $c (alias outer 1 $t17 (type $x)) (import \"i\" (instance (type $x))))"
      1000.times { io << "(instance (instantiate $c (with \"i\" (instance $i))))" }
      io << ")"
    end
    expect_raises(Awsm::Error::ValidationError, "the component takes too much work to validate") { validate(text) }
  end

  it "distinguishes shared memories from others" do
    link = ->(given : String, wanted : String) do
      validate(<<-WAT)
        (component
          (core module $m (import "m" "m" (memory #{wanted})))
          (core module $n (memory (export "m") #{given}))
          (core instance $n (instantiate $n))
          (core instance (instantiate $m (with "m" (instance $n)))))
        WAT
    end
    link.call("1 2 shared", "1 2 shared")
    link.call("1 2", "1 2")
    expect_raises(Awsm::Error::ValidationError, "incompatible memory type") { link.call("1 2 shared", "1 2") }
    expect_raises(Awsm::Error::ValidationError, "incompatible memory type") { link.call("1 2", "1 2 shared") }
  end

  it "requires a maximum of shared memories in module types" do
    expect_raises(Awsm::Error::ValidationError, "shared memory must have maximum") do
      validate(%[(component (core type (module (import "m" "m" (memory 1 shared)))))])
    end
  end

  # So a component cannot lend or give a resource that it exports to a function that it
  # imports, not even if the export comes first.
  it "only accepts imports that refer to imported resources" do
    resource = %[(type $r (resource (rep i32)))]
    {
      %[(import "f" (func (param "x" (borrow $r))))],
      %[(export $e "r" (type $r)) (import "f" (func (param "x" (borrow $e))))],
      %[(export $e "r" (type $r)) (import "f" (func (param "x" (own $e)) (result (own $e))))],
    }.each do |import|
      expect_raises(Awsm::Error::ValidationError, "func not valid to be used as import") { validate("(component #{resource} #{import})") }
    end
    expect_raises(Awsm::Error::ValidationError, "local resource type found in imports") do
      validate(%[(component #{resource} (import "s" (type $s (eq $r))) (import "f" (func (param "x" (borrow $s)))))])
    end
    validate(%[(component (import "r" (type $r (sub resource))) (import "s" (type $s (eq $r))) (import "f" (func (param "x" (borrow $s)))))])
  end

  it "takes time in proportion to the size of a component" do
    count = 20_000
    resources = String.build do |text|
      count.times { |index| text << %[(import "a#{index}" (type (sub resource)))] }
      count.times { |index| text << %[(import "b#{index}" (type (eq #{count - 1})))] }
    end
    union = String.build do |text|
      count.times { text << "(type (resource (rep i32)))" }
      count.times { |index| text << "(type (own #{index}))" }
      text << "(type (union"
      count.times { |index| text << %[ (case "c#{index}" #{count + index})] }
      text << "))"
    end
    {resources, union}.each do |definitions|
      component = Awsm::Component::Text::Parser.parse("(component #{definitions})")
      effort { Awsm::Component::Validator.validate(component) }.should be < 5
    end
  end
end
