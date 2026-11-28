module Burl
  module UI
    # Which picture textures to let go of (plan 1857 STAMPS S1d step 7,
    # ADR-0062). A picture's texture stays loaded after its sticker scrolls
    # away, so scrolling back does not decode it again, until the textures
    # held add up to more than the budget. Then the ones no sticker on
    # screen is using are released, least recently used first, until the
    # total is back under. A texture a sticker on screen uses is never
    # released, even over the budget: the budget bounds what is cached, not
    # what is shown. A file change releases everything, as a database swap
    # releases every compiled shader (`App#release_unreferenced_shaders!`).
    #
    # Pure bookkeeping, keyed by the picture's content hash: the caller
    # unloads the textures this names. So the rule is specced on the host.
    class PictureBudget
      BUDGET = 64_i64 * 1024 * 1024

      record Entry, bytes : Int64, used : Int64

      getter budget : Int64

      def initialize(@budget : Int64 = BUDGET)
        @entries = {} of String => Entry
        @tick = 0_i64
      end

      # Records that the texture for `hash`, costing `bytes`, was drawn now.
      def use(hash : String, bytes : Int64) : Nil
        @tick += 1
        @entries[hash] = Entry.new(bytes, @tick)
      end

      def held?(hash : String) : Bool
        @entries.has_key?(hash)
      end

      def total : Int64
        @entries.each_value.sum(0_i64, &.bytes)
      end

      # The hashes to unload, now forgotten here: none while the total is
      # within the budget; otherwise the least recently used of those not in
      # `on_screen`, until the total is within it again or only on-screen
      # textures are left.
      def release(on_screen : Set(String)) : Array(String)
        over = total - @budget
        return [] of String if over <= 0
        released = [] of String
        @entries.reject { |hash, _| on_screen.includes?(hash) }
          .to_a.sort_by! { |(_, entry)| entry.used }
          .each do |(hash, entry)|
            break if over <= 0
            released << hash
            over -= entry.bytes
          end
        released.each { |hash| @entries.delete(hash) }
        released
      end

      # Every hash held, now forgotten: the file changed.
      def release_all : Array(String)
        hashes = @entries.keys
        @entries.clear
        hashes
      end
    end
  end
end
