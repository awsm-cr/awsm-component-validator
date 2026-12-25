module Awsm::Component
  # :nodoc:
  # Bounds the work of validating a component.
  #
  # Definitions refer to types, which can expand to a million nodes, by an index.
  # So a few bytes can ask for such a type to be compared or copied, and nested
  # types to be compared in both directions at every level.
  class Effort
    # Raised when nothing is left. Where the validator was then says nothing.
    class Exhausted < ::Awsm::Error::ValidationError
    end

    # Nodes of types that may be visited. Takes a few seconds.
    MAX = 20_000_000_i64

    @left : Int64

    def initialize(@left : Int64 = MAX)
    end

    # Accounts for visiting *nodes*. Raises when there were too many.
    def spend(nodes : Int) : Nil
      Work.spend(nodes)
      @left -= nodes
      raise Exhausted.new("the component takes too much work to validate") if @left < 0
    end
  end
end
