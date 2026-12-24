module BurlRecipe
  # The one reader of recipe text (ADR-0064, ruling 12). A recipe note is
  # read whole; a ```recipe fence in a markdown note is read as steps
  # alone. Either way the result is a `NoteModule`: its blocks, each with
  # its lines, and every problem found, with the reason a person sees.
  #
  # It reads half-typed text, since the editor asks for marks on every
  # frame: a line it cannot place is still read as a step, and the
  # problem says why it is out of place, so one bad line never hides the
  # lines after it.
  module Parser
    HEADERS = {
      "Recipe:"     => BlockKind::Recipe,
      "Verb:"       => BlockKind::Verb,
      "Background:" => BlockKind::Background,
      "Example:"    => BlockKind::Example,
    }

    # A recipe-format note's body.
    def self.note(text : String) : NoteModule
      Reader.new(text.split('\n'), 1, fence: false).run
    end

    # The lines between a ```recipe fence's markers; `first` is the note
    # line of the first of them.
    def self.fence(lines : Array(String), first : Int32) : NoteModule
      Reader.new(lines, first, fence: true).run
    end

    # The header word a stripped line starts with, if it is one: the word
    # alone, or the word and a space.
    def self.header_of(stripped : String) : String?
      HEADERS.each_key do |word|
        next unless stripped.starts_with?(word)
        rest = stripped[word.size..]
        return word if rest.empty? || rest[0].whitespace?
      end
      nil
    end

    # Walks the lines once, top to bottom. `@open` is the block being
    # filled; its lines are collected in `@lines` and frozen into a
    # `Block` when the next header, or the end, arrives.
    class Reader
      @blocks = [] of Block
      @problems = [] of Problem
      @open : {BlockKind, Int32, String, Int32}? = nil
      @lines = [] of Line
      @base : Int32? = nil
      @in_meta = true

      # The note line a meta line found after a step moves up under: the
      # block's last meta line before its first step, or its header.
      getter meta_end = 0

      # Whether the line that set the block's depth is tab-indented, so no
      # line is indented to match it (`Fix`).
      @tab_base = false

      # The indentation marks of the open block, each with its line, to
      # get their fix when the block closes and its depth is known.
      @pending = [] of {Int32, Int32}

      def initialize(@text : Array(String), @first : Int32, @fence : Bool)
        open(BlockKind::Fence, @first, "", 0) if @fence
      end

      def run : NoteModule
        i = 0
        while i < @text.size
          i = line_at(i)
        end
        close
        @problems.concat(EmptyClause.problems(@blocks, @text, @first)) unless @fence
        NoteModule.new(@blocks, Fix.settle_marks(@problems))
      end

      def problem(line : Int32, start : Int32, stop : Int32, message : String, fix : Edit? = nil) : Nil
        @problems << Problem.new(line, start, stop, message, fix: fix)
      end

      # The text of note line `n`.
      def line_text(n : Int32) : String
        @text[n - @first]
      end

      def number(i : Int32) : Int32
        @first + i
      end

      def text(i : Int32) : String
        @text[i]
      end

      def size : Int32
        @text.size
      end

      def kind : BlockKind?
        @open.try(&.[0])
      end

      # Reads the line at `i` and returns the index of the next line to
      # read: past a table or text block a step took, or the next line.
      private def line_at(i : Int32) : Int32
        raw = @text[i]
        stripped = raw.strip
        return i + 1 if stripped.empty? || stripped.starts_with?('#')
        indent = raw.size - raw.lstrip.size
        if !@fence && (word = Parser.header_of(stripped))
          header(i, indent, word, raw)
          return i + 1
        end
        unknown_header(i, indent, stripped) unless @fence
        open(BlockKind::Headless, number(i), "", 0) unless @open
        body(i, indent, stripped)
      end

      private def header(i : Int32, indent : Int32, word : String, raw : String) : Nil
        n = number(i)
        if indent > 0
          fix = Fix.tab?(raw) ? nil : Edit.new(n, [raw.lstrip])
          problem(n, 0, indent, "Remove the space before #{word}, since a header starts at the start of its line", fix)
        end
        block_kind = HEADERS[word]
        if block_kind.recipe? && (!@blocks.empty? || @open)
          problem(n, indent, indent + word.size, "A note holds one recipe, its first block. Make this block a Verb:, or move it to a note of its own")
        end
        rest = raw[(indent + word.size)..]
        head_at = indent + word.size + (rest.size - rest.lstrip.size)
        head = rest.strip
        keyword_head(n, head, head_at) if block_kind.verb?
        open(block_kind, n, head, head_at)
      end

      # A verb whose pattern starts with Given, When, Then or And cannot be
      # called by that word: a step reads past it (ADR-0064, section 3).
      private def keyword_head(n : Int32, head : String, head_at : Int32) : Nil
        word = head.split(limit: 2).first? || return
        return unless Steps::KEYWORDS.includes?(word)
        problem(n, head_at, head_at + word.size,
          "Remove #{word} from the start of this pattern: a step reads past a leading #{word}, so no step could call this verb")
      end

      # A line at the start of the note's text that reads like a header but
      # is none of the four, such as `Scenario:`. `Doc:`, `Schedule:` and
      # `Trigger:`
      # are meta lines, so an unindented one is only misindented.
      private def unknown_header(i : Int32, indent : Int32, stripped : String) : Nil
        return unless indent == 0
        m = stripped.match(/\A([A-Z][A-Za-z]*):(\s|\z)/) || return
        return if Steps::RECIPE_META.includes?(m[1])
        problem(number(i), 0, m[1].size + 1,
          "#{m[1]}: is not a header. Use Recipe:, Verb:, Background: or Example:, or indent this line as a step")
      end

      private def body(i : Int32, indent : Int32, stripped : String) : Int32
        placed(i, indent)
        line, takes = Steps.read(self, i, stripped, @in_meta)
        if line.is_a?(Meta)
          @meta_end = number(i) if @in_meta
        else
          @in_meta = false
        end
        attached, next_i = takes ? Attach.read(self, i, indent) : {nil, i + 1}
        @lines << Steps.attach(line, attached)
        next_i
      end

      # Checks the line's indentation against its block's: steps and meta
      # lines sit indented under their header, all at one depth.
      private def placed(i : Int32, indent : Int32) : Nil
        return if @fence || kind.try(&.headless?)
        n = number(i)
        if indent == 0
          problem(n, 0, 1, "Indent this line under its header, like the other lines of its block")
          @pending << {@problems.size - 1, i}
          return
        end
        base = @base ||= begin
          @tab_base = Fix.tab?(@text[i])
          indent
        end
        return if indent == base
        message = indent > base ? "Indent this line to match the lines above it. Only a table or a \"\"\" text block goes deeper, under a step ending in :" : "Indent this line to match the lines above it in its block"
        problem(n, 0, indent, message)
        # A table row or text block line deeper than its block belongs to a
        # step with no `:`: adding one, or not, is the writer's choice.
        stripped = @text[i].lstrip
        @pending << {@problems.size - 1, i} unless stripped.starts_with?('|') || stripped.starts_with?(Attach::QUOTES) || Attach.fence(stripped)
      end

      # Gives each indentation mark of the closing block its fix: the
      # block's depth, or two spaces when no line in it is indented.
      private def indent_fixes : Nil
        depth = @base || 2
        @pending.each do |(k, i)|
          raw = @text[i]
          next if @tab_base || Fix.tab?(raw)
          @problems[k] = @problems[k].copy_with(fix: Edit.new(number(i), [" " * depth + raw.lstrip]))
        end
        @pending.clear
      end

      private def open(block_kind : BlockKind, line : Int32, head : String, head_at : Int32) : Nil
        close
        @open = {block_kind, line, head, head_at}
        @base = nil
        @tab_base = false
        @in_meta = true
        @meta_end = block_kind.fence? ? line - 1 : line
      end

      private def close : Nil
        indent_fixes
        if o = @open
          @blocks << Block.new(o[0], o[1], o[2], o[3], @lines)
        end
        @open = nil
        @lines = [] of Line
      end
    end
  end
end
