require "json"
require "random/secure"

module Burl
  module MCP
    # The sent runs this session can still take back (note 2955, *Undo*):
    # in memory, the last few, and carried to a newer build as JSON.
    class RecipeRuns
      struct Done
        include JSON::Serializable

        getter note : Int64
        getter undo : JSON::Any

        def initialize(@note, @undo)
        end
      end

      struct Step
        include JSON::Serializable

        getter line : String
        getter verb : String?
        getter dones : Array(Done)

        def initialize(@line, @verb, @dones)
        end
      end

      struct Kept
        include JSON::Serializable

        getter id : String
        getter steps : Array(Step)
        # The notes the run itself left archived or in Deleted, which taking
        # it back may write.
        getter put_away : Array(Int64)

        def initialize(@id, @steps, @put_away)
        end
      end

      getter all : Array(Kept) = [] of Kept

      # At most `most` runs and about `bytes` of records; the oldest go.
      def initialize(@most : Int32, @bytes : Int32)
      end

      # The id to take the run back by, or nil when it is too big to keep.
      def keep(steps : Array(Step), put_away : Array(Int64)) : String?
        kept = Kept.new("r#{Random::Secure.hex(4)}", steps, put_away)
        return if kept.to_json.bytesize > @bytes
        restore(@all + [kept])
        kept.id
      end

      def find(id : String) : Kept?
        @all.find(&.id.== id)
      end

      def forget(id : String) : Nil
        @all.reject!(&.id.== id)
      end

      def restore(runs : Array(Kept)) : Nil
        @all = runs.last(@most)
        sizes = @all.map(&.to_json.bytesize)
        while sizes.sum > @bytes
          sizes.shift
          @all.shift
        end
      end
    end
  end
end
