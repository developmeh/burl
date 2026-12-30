module BurlRecipe
  # The inside of one ```recipe block in a markdown note: its lines, and
  # the note line the first of them is on, so a fence's line numbers are
  # its note's (plan 430; in the library since RL3d).
  record Fence, first : Int32, lines : Array(String)

  module Fences
    # Every ```recipe fence in a markdown body: the fence's inside, whose
    # line numbers are the note's.
    #
    # Every fence is tracked, as CommonMark (the renderer's markdown) reads
    # them: one opens on three or more backticks or tildes, and closes on a
    # line of the same character at least as long, with nothing after it.
    # So a ```recipe line inside another fence (a recipe quoted as an
    # example in a ```` or ~~~ fence) is that fence's text, not a recipe
    # (plan 430 backlog (n)), and a ```python line inside a recipe fence
    # no longer closes it. A recipe fence opens only on ```recipe, with or without a review mark.
    #
    # A body that does not contain RECIPE_OPENER has no recipe fence, since
    # a line that strips to exactly that contains it, so it is not scanned.
    # This is called per editing frame through `Complete.step_line?`, and
    # measured (box-perf synth 3, plan 430) the scan of a 3,000-line note
    # with no fence cost 3.3-9.2 ms each time, to find none.
    def self.of(body : String) : Array(Fence)
      return [] of Fence unless body.includes?(RECIPE_OPENER)
      scan(body)
    end

    # What a recipe fence opens on, after stripping.
    RECIPE_OPENER = "```recipe"

    # `.of` without its shortcut: every line read. Public so that a
    # spec can hold the shortcut to it.
    def self.scan(body : String) : Array(Fence)
      lines = body.split('\n')
      docs = [] of Fence
      open = nil # {the opening run of marks, its line, whether it is a recipe}
      lines.each_with_index do |line, i|
        stripped = line.strip
        if fence = open
          marks, start, recipe = fence
          next unless fence_closes?(stripped, marks)
          docs << Fence.new(start + 2, lines[(start + 1)...i]) if recipe
          open = nil
        elsif m = stripped.match(/\A(`{3,}|~{3,})/)
          open = {m[1], i, recipe_opener?(stripped)}
        end
      end
      if (fence = open) && fence[2]
        docs << Fence.new(fence[1] + 2, lines[(fence[1] + 1)..])
      end
      docs
    end

    # Whether `stripped` opens a recipe fence: RECIPE_OPENER, alone or
    # before a `{review}` mark, which asks for a sign-off on the block.
    private def self.recipe_opener?(stripped : String) : Bool
      return false unless stripped.starts_with?(RECIPE_OPENER)
      BurlMd::Reviews.unmarked(stripped) == RECIPE_OPENER
    end

    # Whether `stripped` closes a fence opened by `marks`: only that
    # character, at least as many of it.
    private def self.fence_closes?(stripped : String, marks : String) : Bool
      stripped.size >= marks.size && stripped.each_char.all?(marks[0])
    end
  end
end
