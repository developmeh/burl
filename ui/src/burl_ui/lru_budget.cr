module Burl
  module UI
    # A least-recently-used cache under a cost budget, whose evictions
    # **hand the value back** (ticket #87, ADR-0029).
    #
    # ## Why this is not a memo
    #
    # burl has three memo shapes already -- `RaylibWidgets::BodyMemo`,
    # `ContextMemo`, and the pile of `@*_memo` fields they instantiate --
    # and every one of them is "recompute this when that key moves". They
    # can be as simple as they are because the value they drop is an
    # ordinary Crystal object: the collector takes it, and nothing has to
    # be told.
    #
    # A GPU texture is not that. Crystal's collector knows nothing about
    # the driver's allocations, so a `Texture2D` that becomes unreachable
    # is a leak with no symptom until the driver runs out. Any cache
    # holding one has to say *when* it stops holding it and hand it back
    # then. That single difference is the whole reason this class exists
    # beside the memos rather than as a fourth one of them.
    #
    # ## Why it is here and not in `texture_cache.cr`
    #
    # Nothing in this file knows what a texture is, and that is
    # load-bearing rather than tidy. `checks.burl-ui-spec` builds
    # `ui/spec/` **without raylib** on purpose (see `ui/flake-module.nix`:
    # it "covers the tree logic without a GPU"), so a policy written
    # inside the raylib half would be a policy no `crystal spec` could
    # reach -- and "which entry did it evict, and did it hand it back" is
    # invisible from outside and unphotographable by a render golden. It
    # is exactly the kind of thing that has to be a spec or be nothing.
    #
    # It is also the shape #244 (inline audio) needs unchanged: a
    # `Music` stream is a second resource with a lifetime and a different
    # cost, and the only two things it would have to say about itself are
    # `#cost` and `#release`.
    #
    # ## The policy, in three sentences
    #
    # Entries are held in a `Hash`, whose insertion order Crystal
    # guarantees, so the first key is the least recently used one; a hit
    # deletes and reinserts, which is the entire LRU bookkeeping and
    # needs no second structure and no clock. After every insertion,
    # entries are evicted from the front until the total cost is back
    # within budget -- **skipping any entry fetched in the current
    # pass**. Eviction calls `#release`, and so does `#clear`, which is
    # what a subclass overrides to give the resource back.
    #
    # ## Passes, and why the budget is not a hard ceiling (#477)
    #
    # A value this cache hands out is *held by the caller* after `#fetch`
    # returns: the body view's line builder stores each `Texture2D` in a
    # span, by value, and draws it every frame until the next rebuild.
    # So releasing an entry the current build already fetched does not
    # free something unused -- it frees something still on screen. The
    # driver then hands the freed id to the next upload and the earlier
    # span draws the later picture. That was #477: on a note needing more
    # than the budget, the thirty-third thumbnail's upload evicted the
    # first, and the first thumbnail drew the thirty-fourth image while
    # a click on it still opened the right file.
    #
    # So a caller brackets one build with `#begin_pass`, and every key
    # fetched since the last `#begin_pass` is pinned: `#evict!` walks past
    # it. That makes the budget a bound on what is kept *between* passes,
    # not on what one pass may use -- one pass's working set is whatever
    # it asks for, and the excess is trimmed at the start of the next
    # pass, when the spans that held it are about to be replaced.
    abstract class LruBudget(K, V)
      # What one value costs against the budget. Free values (a cached
      # *failure*, say) may answer 0 and will then never be the reason
      # anything is evicted -- though they are still evicted in turn,
      # since they still occupy a slot in the order.
      abstract def cost(value : V) : Int64

      # Give the resource back. Called exactly once per value that leaves
      # the cache, whether it left by eviction or by `#clear`, and never
      # for a value that is still resident.
      abstract def release(value : V) : Nil

      # The ceiling, in whatever unit `#cost` counts.
      abstract def budget : Int64

      @entries = {} of K => V

      # What the resident entries cost. A getter and not a computation,
      # because the point of the budget is that it is checked on every
      # insertion and summing the whole cache each time would make a
      # cache of N entries cost O(N) to add to.
      getter cost_held : Int64 = 0_i64

      def size : Int32
        @entries.size
      end

      def includes?(key : K) : Bool
        @entries.has_key?(key)
      end

      # Keys fetched since the last `#begin_pass`; see the header.
      @pinned = Set(K).new

      def pinned?(key : K) : Bool
        @pinned.includes?(key)
      end

      # Start a new pass: nothing is pinned any more, and whatever the
      # last pass held over budget is given back now.
      #
      # Call it where the values the previous pass handed out stop being
      # used -- in burl, at the top of the body view's rebuild, whose
      # result replaces every span the last rebuild made.
      def begin_pass : Nil
        @pinned.clear
        evict!
      end

      # The value for `key`, computing it with the block on a miss.
      #
      # The block is *not* called on a hit, which is the property the
      # caller is buying: in burl's case it reads and inflates an
      # attachment's whole blob.
      def fetch(key : K, &block : -> V) : V
        @pinned << key
        if hit = @entries.delete(key)
          @entries[key] = hit
          return hit
        end
        value = block.call
        @entries[key] = value
        @cost_held += cost(value)
        evict!
        value
      end

      # The value for `key` given back, if it is held, so the next `#fetch`
      # makes it again.
      def delete!(key : K) : Nil
        return unless @entries.has_key?(key)
        value = @entries.delete(key)
        @pinned.delete(key)
        return if value.nil?
        @cost_held -= cost(value)
        release(value)
      end

      # Everything, given back. Idempotent: a second call has nothing
      # left to release, which matters because the one caller in burl is
      # a teardown path that several routes reach.
      #
      # Pinned entries go too. A caller clearing the cache is saying the
      # values are finished with, and anything still holding one is
      # holding a released resource -- which is the caller's to prevent,
      # since this class cannot see who kept what.
      def clear : Nil
        @entries.each_value { |value| release(value) }
        @entries.clear
        @pinned.clear
        @cost_held = 0_i64
      end

      # Whether eviction must walk past `key`: a pinned one, and whatever
      # else a subclass knows is still in use.
      protected def kept?(key : K) : Bool
        @pinned.includes?(key)
      end

      # Oldest first, never a kept entry -- so this can stop over budget,
      # when everything left was fetched by the current pass.
      private def evict! : Nil
        while @cost_held > budget
          key = @entries.each_key.find { |k| !kept?(k) }
          break unless key
          value = @entries.delete(key)
          next unless value
          @cost_held -= cost(value)
          release(value)
        end
      end
    end
  end
end
