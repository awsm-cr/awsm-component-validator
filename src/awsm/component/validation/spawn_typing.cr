# :nodoc:
module Awsm::Component::Validation
  # :nodoc:
  # Validates the built-ins that belong to the shared-everything-threads proposal.
  class SpawnTyping
    alias Definition = AST::CanonThreadSpawnRef | AST::CanonThreadSpawnIndirect | AST::CanonThreadParallelism

    private alias Core = ::Awsm::Types::ValueType

    def initialize(@scope : Scope, @core : CoreTypeBuilder)
    end

    private def fail(message : String) : NoReturn
      raise ::Awsm::Error::ValidationError.new(message)
    end

    # The core function that a definition defines. The types that it refers to have
    # the same indices as in the scope.
    def define(definition : Definition) : Types::CoreEntity
      case definition
      in AST::CanonThreadSpawnRef
        @core.require_proposal("`thread.spawn-ref` requires")
        argument = argument(definition.type_index)
        start = Core.ref(definition.type_index, nullable: true)
        function([start, argument], definition.shared)
      in AST::CanonThreadSpawnIndirect
        @core.require_proposal("`thread.spawn-indirect` requires")
        argument = argument(definition.type_index)
        table = @scope.table_at(definition.table)
        fail("mismatch in the shared flag for tables: threads start with a function in a shared table") unless table.shared?
        fail("threads start with a function in a table of `(ref null (shared func))`") unless table.elem_type == SHARED_FUNCREF
        function([table.index_type, argument], definition.shared)
      in AST::CanonThreadParallelism
        @core.require_proposal("`thread.available-parallelism` requires")
        function([] of Core, definition.shared)
      end
    end

    private SHARED_FUNCREF = Core.ref(::Awsm::Types::RefType.new(::Awsm::Types::AbstractHeapType::Func, sharedness: ::Awsm::Types::Sharedness::Shared))

    # The type of the only parameter that functions of this type have, which new
    # threads can start with.
    private def argument(index : UInt32) : Core
      type = @scope.core_func_type_at(index)
      fail("spawn type must be shared") unless @scope.core_type_section[index].shared?
      argument = type.params.first?
      unless argument && type.params.size == 1 && (argument.i32? || argument.i64?)
        fail("spawn function must take a single `i32` or `i64` argument")
      end
      fail("spawn function must not return any values") unless type.results.empty?
      argument
    end

    private def function(params : Array(Core), shared : Bool) : Types::CoreEntity
      types = @scope.core_type_section
      @scope.effort.spend(types.size)
      section = ::Awsm::Types::TypeSection.new
      types.groups.each { |group| section.add_group(group.map { |index| types[index] }) }
      section << ::Awsm::Types::SubType.new(::Awsm::Types::FuncType.new(params, [Core::I32]), shared: shared)
      Types::CoreEntity.new(::Awsm::AST::Import::FunctionImport.new(types.size.to_u32), @core.registry.resolve(section))
    end
  end
end
