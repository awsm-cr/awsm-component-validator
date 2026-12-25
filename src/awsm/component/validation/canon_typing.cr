# :nodoc:
module Awsm::Component::Validation
  # :nodoc:
  # Validates canonical definitions.
  class CanonTyping
    alias Core = ::Awsm::Types::ValueType

    I32  = [Core::I32]
    NONE = [] of Core

    @spawning : SpawnTyping

    def initialize(@scope : Scope, core : CoreTypeBuilder)
      @spawning = SpawnTyping.new(@scope, core)
      @layouts = {false => Abi::Layout::Compiler.new(false), true => Abi::Layout::Compiler.new(true)}
      # Functions of this component get representations of its own resources.
      implementer = ->(resource : Types::ResourceType) { @scope.local_resources.includes?(resource) }
      @own_params = {false => Abi::Layout::Compiler.new(false, implementer), true => Abi::Layout::Compiler.new(true, implementer)}
    end

    private def fail(message : String) : NoReturn
      raise ::Awsm::Error::ValidationError.new(message)
    end

    # The type of a lifted function.
    def lift(definition : AST::CanonLift) : Types::FuncType
      type = @scope.func_type_at(definition.type_index)
      options = Options.new(@scope, definition.options)
      fail("canonical option `async` cannot be specified with `post-return`") if options.async? && options.post_return
      fail("canonical option `callback` requires `async`") if options.callback && !options.async?
      fail("the `async` canonical option requires an async function type") if options.async? && !type.async?
      signature = signature(type, :lift, options)
      check_signature(@scope.core_func_at(definition.core_func), signature.core_type)
      options.require_realloc if signature.spill_params? || pointers?(type.param_types)
      result_limit = options.async? ? Abi::MAX_FLAT_PARAMS : Abi::MAX_FLAT_RESULTS
      options.require_memory if pointers?([type.result]) || (signature.result.try(&.flat_count) || 0) > result_limit
      options.post_return.try do |post_return|
        fail("canonical option `post-return` uses a core function with an incorrect signature") unless post_return == ::Awsm::Types::FuncType.new(signature.core_type.results.types, NONE)
      end
      options.callback.try do |callback|
        fail("canonical option `callback` uses a core function with an incorrect signature") unless callback == ::Awsm::Types::FuncType.new([Core::I32, Core::I32, Core::I32], I32)
      end
      type
    end

    private def signature(type : Types::FuncType, side : Abi::Signature::Side, options : Options) : Abi::Signature
      layouts = @layouts[options.wide?]
      params = side.lift? ? @own_params[options.wide?] : layouts
      Abi::Signature.new(type, side, options.async?, !options.callback.nil?, options.wide?, params, layouts)
    end

    private def check_signature(actual : ::Awsm::Types::FuncType, expected : ::Awsm::Types::FuncType) : Nil
      fail("lowered parameter types `#{expected.params}` do not match parameter types `#{actual.params}`") unless actual.params == expected.params
      fail("lowered result types `#{expected.results}` do not match result types `#{actual.results}`") unless actual.results == expected.results
    end

    private def pointers?(types : Array(Types::ValueType?) | Array(Types::ValueType)) : Bool
      types.any? { |type| type && type.traits.pointer? }
    end

    # The core type of a definition that defines a core function, and the note to
    # leave for the runtime.
    def define(definition : AST::CoreFuncCanon) : {::Awsm::Types::FuncType | Types::CoreEntity, ComponentInfo::Note}
      case definition
      in AST::CanonLower             then lower(definition)
      in AST::CanonTaskReturn        then task_return(definition)
      in AST::CanonTyped             then typed(definition)
      in AST::CanonCopy              then copy(definition)
      in AST::CanonSimple            then {simple(definition.builtin), nil}
      in AST::CanonErrorContext      then {error_context(definition), nil}
      in AST::CanonThread            then {definition.builtin.yield? || definition.builtin.suspend? ? func(NONE, I32) : func(I32, I32), nil}
      in AST::CanonSubtaskCancel     then {func(I32, I32), nil}
      in AST::CanonThreadNewIndirect then thread_new_indirect(definition)
      in AST::CanonCancel
        type = async_type(definition.type_index, definition.builtin.stream_cancel_read? || definition.builtin.stream_cancel_write?, definition.builtin)
        {func(I32, I32), type}
      in AST::CanonWaitableSet
        pointer = CanonTyping.check_memory(@scope.memory_at(definition.memory)).index_type
        {func([Core::I32, pointer], I32), nil}
      in AST::CanonContext
        type = definition.type
        fail("context values must be `i32` or `i64`") unless type.i32? || type.i64?
        fail("context slot #{definition.slot} is out of range") if definition.slot > 1
        {definition.set ? func([type], NONE) : func(NONE, [type]), nil}
      in AST::CanonThreadSpawnRef, AST::CanonThreadSpawnIndirect, AST::CanonThreadParallelism
        entity = @spawning.define(definition)
        {entity, entity}
      end
    end

    private def func(params : Array(Core), results : Array(Core)) : ::Awsm::Types::FuncType
      ::Awsm::Types::FuncType.new(params, results)
    end

    private def lower(definition : AST::CanonLower)
      type = @scope.func_at(definition.func)
      options = Options.new(@scope, definition.options)
      options.forbid_lift_options("lowerings")
      fail("the `async` canonical option requires an async function type") if options.async? && !type.async?
      signature = signature(type, :lower, options)
      options.require_memory if signature.spill_params? || signature.spill_result? || pointers?(type.param_types)
      options.require_realloc if pointers?([type.result])
      {signature.core_type, type}
    end

    private def task_return(definition : AST::CanonTaskReturn)
      type = @scope.resolve(definition.result)
      fail("`task.return` result cannot contain a `borrow` type") if type.try(&.traits.borrow?)
      options = Options.new(@scope, definition.options)
      options.forbid_lift_options("`task.return`")
      fail("canonical option `async` cannot be specified for `task.return`") if options.async?
      fail("canonical option `realloc` cannot be specified for `task.return`") if options.realloc?
      layout = type.try { |t| @layouts[options.wide?].compile(t) }
      flat = layout.try(&.flat)
      spilled = !layout.nil? && layout.flat_count > Abi::MAX_FLAT_PARAMS
      options.require_memory if spilled || pointers?([type])
      {func(spilled ? [options.pointer] : flat || NONE, NONE), type}
    end

    private def simple(builtin : AST::SimpleBuiltin) : ::Awsm::Types::FuncType
      case builtin
      in .task_cancel?, .backpressure_inc?, .backpressure_dec? then func(NONE, NONE)
      in .subtask_drop?, .error_context_drop?, .waitable_set_drop?, .thread_resume_later?
        func(I32, NONE)
      in .waitable_set_new?, .thread_index? then func(NONE, I32)
      in .waitable_join?                    then func([Core::I32, Core::I32], NONE)
      end
    end

    private def typed(definition : AST::CanonTyped)
      index = definition.type_index
      case builtin = definition.builtin
      in .resource_drop? then {func(I32, NONE), @scope.resource_type_at(index)}
      in .resource_new?
        type = @scope.local_resource_at(index)
        {func([type.rep], I32), type}
      in .resource_rep?
        type = @scope.local_resource_at(index)
        {func(I32, [type.rep]), type}
      in .stream_new?, .future_new?
        {func(NONE, [Core::I64]), async_type(index, builtin.stream_new?, builtin)}
      in .stream_drop_readable?, .stream_drop_writable?, .future_drop_readable?, .future_drop_writable?
        {func(I32, NONE), async_type(index, builtin.stream_drop_readable? || builtin.stream_drop_writable?, builtin)}
      in .stream_forward?, .future_forward?
        {func([Core::I32, Core::I32], NONE), async_type(index, builtin.stream_forward?, builtin)}
      end
    end

    private def async_type(index : UInt32, stream : Bool, builtin) : Types::AsyncType
      type = @scope.type_at(index).as?(Types::AsyncType)
      return type if type && stream == type.is_a?(Types::StreamType)
      fail("`#{builtin.to_s.underscore.sub('_', '.').tr("_", "-")}` requires a #{stream ? "stream" : "future"} type")
    end

    private def copy(definition : AST::CanonCopy)
      builtin = definition.builtin
      stream = builtin.stream_read? || builtin.stream_write?
      type = async_type(definition.type_index, stream, builtin)
      options = Options.new(@scope, definition.options)
      options.forbid_lift_options("stream and future built-ins")
      if element = type.element
        options.require_memory
        options.require_realloc if element.traits.pointer? && (builtin.stream_read? || builtin.future_read?)
      end
      pointer = options.pointer
      {stream ? func([Core::I32, pointer, pointer], [pointer]) : func([Core::I32, pointer], I32), type}
    end

    private def error_context(definition : AST::CanonErrorContext) : ::Awsm::Types::FuncType
      options = Options.new(@scope, definition.options)
      options.forbid_lift_options("`error-context` built-ins")
      fail("canonical option `async` cannot be specified for `error-context` built-ins") if options.async?
      options.require_memory
      return func([options.pointer, options.pointer], I32) if definition.builtin.new?
      options.require_realloc
      func([Core::I32, options.pointer], NONE)
    end

    private def thread_new_indirect(definition : AST::CanonThreadNewIndirect)
      type = @scope.core_func_type_at(definition.type_index)
      argument = type.params.first?
      unless type.params.size == 1 && type.results.empty? && argument && (argument.i32? || argument.i64?)
        fail("start function must take a single `i32` or `i64` argument and return nothing")
      end
      table = @scope.table_at(definition.table)
      fail("`thread.new-indirect` requires a table of `funcref`") unless table.elem_type == Core::FuncRef
      {func([table.index_type, argument], I32), type}
    end

    # Checks the type of a memory that built-ins read or write.
    def self.check_memory(type : ::Awsm::Types::MemType) : ::Awsm::Types::MemType
      raise ::Awsm::Error::ValidationError.new("mismatch in the shared flag for memories: values cannot be passed in shared memory") if type.shared?
      type
    end

    # The options of a canonical definition.
    private class Options
      getter memory : ::Awsm::Types::MemType?
      getter post_return : ::Awsm::Types::FuncType?
      getter callback : ::Awsm::Types::FuncType?
      getter? async : Bool
      getter? realloc : Bool

      def initialize(scope : Scope, definition : AST::CanonOptions)
        @async = definition.async
        @memory = definition.memory.try { |index| CanonTyping.check_memory(scope.memory_at(index)) }
        @post_return = definition.post_return.try { |index| scope.core_func_at(index) }
        @callback = definition.callback.try { |index| scope.core_func_at(index) }
        @realloc = !definition.realloc.nil?
        definition.realloc.try do |index|
          fail("canonical option `realloc` requires `memory` to also be specified") unless @memory
          expected = ::Awsm::Types::FuncType.new([pointer, pointer, pointer, pointer], [pointer])
          fail("canonical option `realloc` uses a core function with an incorrect signature") unless scope.core_func_at(index) == expected
        end
      end

      private def fail(message : String) : NoReturn
        raise ::Awsm::Error::ValidationError.new(message)
      end

      # Whether pointers take 64 bits.
      def wide? : Bool
        !!@memory.try(&.memory64?)
      end

      def pointer : Core
        wide? ? Core::I64 : Core::I32
      end

      def require_memory : Nil
        fail("canonical option `memory` is required") unless @memory
      end

      def require_realloc : Nil
        require_memory
        fail("canonical option `realloc` is required") unless @realloc
      end

      def forbid_lift_options(what : String) : Nil
        fail("canonical option `post-return` cannot be specified for #{what}") if @post_return
        fail("canonical option `callback` cannot be specified for #{what}") if @callback
      end
    end
  end
end
