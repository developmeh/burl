module BurlRecipe
  class Run
    # How many calls may be open one inside another, for a verb that calls
    # itself on the rest of its list before its last step: each open call
    # takes stack, and running out of stack closes burl. A call on the rest
    # that is the last step takes none (`#compile_clause`, `#run_frame`), so
    # it has no limit. This is the build's to say and no rule of the
    # language: a spec's build, whose calls take the most stack, overflowed
    # 8 MB about 357 deep (2026-12-22; perf/listdepth.cr has a release's).
    LIST_ITEMS = {{ flag?(:release) ? 1000 : 100 }}

    # The calls that many items open, with those a verb may nest besides.
    LIST_DEPTH = LIST_ITEMS + MAX_DEPTH + 1

    # A verb nested past `LIST_DEPTH`, on its way out to the list call that
    # started it, which says it (`#compile_call`).
    class TooDeep < Exception
      def initialize(title : String)
        super("\"#{title}\" calls itself before its last step, so it can go through #{LIST_ITEMS.format} items at most. Make that call its last step.")
      end
    end

    # The calls being run, one inside another.
    @running = 0
  end
end
