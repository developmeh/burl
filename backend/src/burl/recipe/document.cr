module Burl
  module Recipe
    # What a body is being read as. A `Note` is a recipe-kind note, whose
    # first line says what it is (`Recipe:` or `Verb:`). A `Fence` is the
    # inside of a ```recipe block in another note: steps only, no header.
    enum Mode
      Note
      Fence
    end

    # A body split into the parts the linter reads. Line numbers are the
    # note's own, 1-based, so a fence's lines count from where the fence
    # sits in its note (`first`).
    class Document
      enum Head
        None
        Recipe
        Verb
      end

      getter lines : Array(String)
      getter first : Int32
      getter mode : Mode
      getter head : Head = Head::None
      # The text after `Recipe:` or `Verb:`, and the column it starts at.
      getter head_text : String = ""
      getter head_at : Int32 = 0
      # A verb note's `Doc:` line and its `<slot>: meaning` lines, or a
      # recipe's `Doc:` line, by line number; and the lines that are steps
      # or schedules.
      getter doc_lines = {} of String => Int32
      # What each of those lines says, after its `Doc:` or `<slot>:`.
      getter doc_text = {} of String => String
      getter body_lines = [] of Int32

      def initialize(@lines, @first = 1, @mode = Mode::Note)
        rest = 0
        if @mode.note? && (top = @lines[0]?)
          rest = 1
          read_head(top)
        end
        in_doc = !@head.none?
        (rest...@lines.size).each do |i|
          text = @lines[i].strip
          next if text.empty? || text.starts_with?('#')
          if in_doc && (key = doc_key(text))
            @doc_lines[key] = number(i)
            @doc_text[key] = text.partition(':')[2].strip
            next
          end
          # A recipe's meta lines, `Doc:`, `Schedule:` and `Skip if missed`,
          # come in any order before its steps (Paul, 2026-11-28: "the
          # parser is Recipe, meta amd indented steps"). A schedule line is
          # read where it stands, so it does not end them.
          in_doc = false unless @head.recipe? && Schedule.line?(Recipe.tokens(text))
          @body_lines << i
        end
      end

      # The note's line number for index `i` of `lines`.
      def number(i : Int32) : Int32
        @first + i
      end

      def text(i : Int32) : String
        @lines[i]
      end

      private def read_head(top : String)
        {"Recipe:" => Head::Recipe, "Verb:" => Head::Verb}.each do |word, head|
          at = top.index(word) || next
          next unless top[0...at].blank?
          @head = head
          rest = top[(at + word.size)..]
          @head_at = at + word.size + (rest.size - rest.lstrip.size)
          @head_text = rest.strip
        end
      end

      # `Doc` for a `Doc:` line, or, in a verb note, the slot name a
      # `<slot>: meaning` line documents, when `text` is one; nil otherwise.
      # A recipe has no slots. A `Schedule:` line is never a slot's, so a
      # verb note's is marked as a schedule out of place.
      private def doc_key(text : String) : String?
        return "Doc" if text.starts_with?("Doc:")
        return nil unless @head.verb?
        m = text.match(/\A([A-Za-z_][A-Za-z0-9_]*):\s/) || return nil
        m[1] == "Schedule" ? nil : m[1]
      end
    end

    # Every ```recipe fence in a markdown body: the fence's inside as a
    # document whose line numbers are the note's.
    #
    # Every fence is tracked, as CommonMark (the renderer's markdown) reads
    # them: one opens on three or more backticks or tildes, and closes on a
    # line of the same character at least as long, with nothing after it.
    # So a ```recipe line inside another fence (a recipe quoted as an
    # example in a ```` or ~~~ fence) is that fence's text, not a recipe
    # (plan 430 backlog (n)), and a ```python line inside a recipe fence
    # no longer closes it. A recipe fence opens only on ```recipe, as before.
    #
    # A body that does not contain RECIPE_OPENER has no recipe fence, since
    # a line that strips to exactly that contains it, so it is not scanned.
    # This is called per editing frame through `Complete.step_line?`, and
    # measured (box-perf synth 3, plan 430) the scan of a 3,000-line note
    # with no fence cost 3.3-9.2 ms each time, to find none.
    def self.fences(body : String) : Array(Document)
      return [] of Document unless body.includes?(RECIPE_OPENER)
      scan_fences(body)
    end

    # The one line a recipe fence opens on, after stripping.
    RECIPE_OPENER = "```recipe"

    # `.fences` without its shortcut: every line read. Public so that a
    # spec can hold the shortcut to it.
    def self.scan_fences(body : String) : Array(Document)
      lines = body.split('\n')
      docs = [] of Document
      open = nil # {the opening run of marks, its line, whether it is a recipe}
      lines.each_with_index do |line, i|
        stripped = line.strip
        if fence = open
          marks, start, recipe = fence
          next unless fence_closes?(stripped, marks)
          docs << Document.new(lines[(start + 1)...i], start + 2, Mode::Fence) if recipe
          open = nil
        elsif m = stripped.match(/\A(`{3,}|~{3,})/)
          open = {m[1], i, stripped == RECIPE_OPENER}
        end
      end
      if (fence = open) && fence[2]
        docs << Document.new(lines[(fence[1] + 1)..], fence[1] + 2, Mode::Fence)
      end
      docs
    end

    # Whether `stripped` closes a fence opened by `marks`: only that
    # character, at least as many of it.
    private def self.fence_closes?(stripped : String, marks : String) : Bool
      stripped.size >= marks.size && stripped.each_char.all?(marks[0])
    end
  end
end
