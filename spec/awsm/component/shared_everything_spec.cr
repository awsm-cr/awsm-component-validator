require "../../spec_helper"

private def validate(text : String, shared_everything = true) : Awsm::Component::ComponentInfo
  Awsm::Component::Validator.validate(Awsm::Component::Text::Parser.parse("(component #{text})", "spec.wat"), shared_everything: shared_everything)
end

private def reject(text : String, message : String, shared_everything = true) : Nil
  expect_raises(Awsm::Error::ValidationError, message) { validate(text, shared_everything) }
end

private START = "(core type $start (shared (func (param i32))))"
private TABLE = <<-WAT
  (core module $m (table (export "t") shared 1 (ref null (shared func))))
  (core instance $i (instantiate $m))
  WAT

# A module that imports a function of the given type, instantiated with `$f`.
private def user(type : String, before = "") : String
  <<-WAT
    (core module $user #{before} (type $f #{type}) (import "" "f" (func (type $f))))
    (core instance (instantiate $user (with "" (instance (export "f" (func $f))))))
    WAT
end

describe "the shared-everything-threads proposal in components" do
  it "gives the built-ins their types" do
    start = "(type $start (shared (func (param i32))))"
    {"" => "%s", " shared" => "(shared %s)"}.each do |shared, type|
      validate("#{START} (core func $f (canon thread.spawn-ref#{shared} $start))" +
               user(type % "(func (param (ref null $start) i32) (result i32))", start))
      validate("#{START} #{TABLE} (core func $f (canon thread.spawn-indirect#{shared} $start (core table $i \"t\")))" +
               user(type % "(func (param i32 i32) (result i32))"))
      validate("(core func $f (canon thread.available-parallelism#{shared}))" + user(type % "(func (result i32))"))
    end
    reject("(core func $f (canon thread.available-parallelism))" + user("(shared (func (result i32)))"), "mismatch in the shared flag for functions")
    reject("(core func $f (canon thread.available-parallelism shared))" + user("(func (result i32))"), "mismatch in the shared flag for functions")
  end

  it "finds the start function's type in a group" do
    group = "(rec (type $start (shared (func (param i32)))) (type (shared (struct (field (ref $start))))))"
    definition = "(core #{group.lchop('(')} (core func $f (canon thread.spawn-ref $start))"
    validate(definition + user("(func (param (ref null $start) i32) (result i32))", group))
    reject(definition + user("(func (param (ref null $start) i32) (result i32))", "(type $start (shared (func (param i32))))"), "not of the expected type")
  end

  it "accepts 64-bit arguments and tables" do
    validate <<-WAT + user("(func (param i64 i64) (result i32))")
      (core type $start (shared (func (param i64))))
      (core module $m (table (export "t") shared i64 1 (ref null (shared func))))
      (core instance $i (instantiate $m))
      (core func $f (canon thread.spawn-indirect $start (core table $i "t")))
      WAT
  end

  it "rejects other start functions and tables" do
    reject("(core type $s (func (param i32))) (core func (canon thread.spawn-ref $s))", "spawn type must be shared")
    reject("(core type $s (shared (func (param f32)))) (core func (canon thread.spawn-ref $s))", "must take a single `i32` or `i64` argument")
    reject("(core type $s (shared (func (param i32 i32)))) (core func (canon thread.spawn-ref $s))", "must take a single `i32` or `i64` argument")
    reject("(core type $s (shared (func (param i32) (result i32)))) (core func (canon thread.spawn-ref $s))", "must not return any values")
    reject("(core type $s (shared (struct))) (core func (canon thread.spawn-ref $s))", "not a function type")
    reject("(core func (canon thread.spawn-ref 0))", "unknown core type 0")
    reject("#{START} (core func (canon thread.spawn-indirect $start (core table 0)))", "unknown table 0")
    reject(<<-WAT, "`(ref null (shared func))`")
      #{START}
      (core module $m (table (export "t") shared 1 (ref null (shared any))))
      (core instance $i (instantiate $m))
      (core func (canon thread.spawn-indirect $start (core table $i "t")))
      WAT
    reject(<<-WAT, "mismatch in the shared flag for tables")
      #{START}
      (core module $m (table (export "t") 1 funcref))
      (core instance $i (instantiate $m))
      (core func (canon thread.spawn-indirect $start (core table $i "t")))
      WAT
  end

  it "rejects types that cannot be shared" do
    reject(%[(core type (module (import "" "" (table shared 1 funcref))))], "something shared must have a shared type")
    reject(%[(core type (module (export "" (global (shared mut externref)))))], "something shared must have a shared type")
    validate(%[(core type (module (import "" "t" (table shared 1 (ref null (shared func)))) (export "g" (global (shared mut i64)))))])
  end

  it "is off by default" do
    requires = "the shared-everything-threads proposal"
    {
      "(core func (canon thread.spawn-ref 0))",
      "(core func (canon thread.spawn-indirect 0 (core table 0)))",
      "(core func (canon thread.available-parallelism))",
      START,
      "(core type (func (param (ref null (shared any)))))",
      "(core type (struct (field (ref null (shared any)))))",
      "(core type (array (ref null (shared any))))",
      "(core type (module (type (shared (func)))))",
      %[(core type (module (import "" "" (table shared 1 (ref null (shared func))))))],
      %[(core type (module (import "" "" (global (shared i32)))))],
      "(core module (global (shared i32) (i32.const 0)))",
      "(component (core module (global (shared i32) (i32.const 0))))",
    }.each do |text|
      reject(text, requires, shared_everything: false)
    end
  end

  it "passes no values in shared memory" do
    {false, true}.each do |enabled|
      reject(<<-WAT, "mismatch in the shared flag for memories", enabled)
        (import "x" (func $x (param "x" string)))
        (core module $m (memory (export "m") 1 2 shared))
        (core instance $i (instantiate $m))
        (core func (canon lower (func $x) (memory (core memory $i "m"))))
        WAT
      reject(<<-WAT, "mismatch in the shared flag for memories", enabled)
        (core module $m (memory (export "m") 1 2 shared))
        (core instance $i (instantiate $m))
        (core func (canon waitable-set.wait (memory (core memory $i "m"))))
        WAT
    end
  end

  it "can be used by built components" do
    type = Awsm::Types::SubType.new(Awsm::Types::FuncType.new([Awsm::Types::ValueType::I32], [] of Awsm::Types::ValueType), shared: true)
    definition = Awsm::Component::AST::CoreTypeDef.new(Awsm::Component::AST::CoreRecGroup.new([type]))
    builder = Awsm::Component::Builder.new(shared_everything: true)
    builder << definition << Awsm::Component::AST::CanonThreadSpawnRef.new(true, builder.last_core_type)
    builder.finish.component.definitions.size.should eq 2
    expect_raises(Awsm::Error::ValidationError, "require the shared") { Awsm::Component::Builder.new << definition }
  end
end
