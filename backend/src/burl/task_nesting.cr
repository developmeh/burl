module Burl
  # Which task a task sits *under*, read off the nesting that is already
  # in the file (ticket #291).
  #
  # Both of burl's task grammars carry nesting and neither used to mean
  # anything by it. Markdown has it structurally — cmark builds the
  # tree and `MarkdownTasks.scan` walks it — and todo.txt has it as
  # whitespace, `Layout#indent` captured verbatim and written back by
  # `#to_line`, which is why an indented task has round-tripped byte for
  # byte since #255 and why the reading view has drawn it as a pixel
  # indent for just as long. This module is the meaning: **a task is a
  # child of the nearest task enclosing it**, and everything else here
  # follows from that one sentence.
  #
  # ## Nothing is written, and that is the whole design
  #
  # There is no `parent:` pair, no `id:` scheme, and no column in any
  # table. #291 states the rule this obeys and #283's `is_copy` is the
  # scar behind it: a second encoding of a fact is a fact that can
  # disagree with itself, and the indentation is already the encoding.
  # Every answer here is derived per scan from the body in hand, the
  # same standing rule `Task#line` lives by (recomputed every scan) and
  # `TaskList.tags` states for the tag vocabulary.
  #
  # A person who wants a task under another indents it — in burl's
  # editor, in vim, in anything — and every reader that preserves
  # whitespace preserves the structure without being told. A non-burl
  # todo.txt tool round-trips the file and simply does not see a
  # hierarchy, which is the right kind of extension: invisible, lossless
  # and requiring nobody's agreement.
  #
  # ## Each grammar is asked with its own authority
  #
  # The rule is one sentence in both grammars; *who answers it* is not,
  # and pretending otherwise would be the drift this module exists to
  # avoid.
  #
  #   * **markdown asks cmark.** A tasklist item's parent is the nearest
  #     tasklist item it is nested inside, straight out of the document
  #     tree (`MarkdownTasks.walk` carries it down). Markdown's own
  #     indentation rules are not "more spaces is deeper" — an item
  #     indented one space under a `- ` marker is a *sibling*, because
  #     the marker's content column is two — so measuring whitespace
  #     here would make burl's structure disagree with burl's own
  #     rendering of the same file. cmark already decided; this reads
  #     its answer.
  #   * **todo.txt asks the whitespace**, because there is nothing else
  #     to ask. `.parents_by_indent` below is the nearest-shallower-line
  #     rule, and a line's depth is measured in *columns* rather than
  #     characters so a tab and four spaces are the same indent.
  #
  # Both produce the same shape — a parent line per task — and
  # `.places` finishes the job identically for either.
  #
  # ## Tabs advance to a multiple of four
  #
  # todo.txt says nothing about indentation at all, so there is no rule
  # to inherit from the format. CommonMark's is the one already in this
  # tree (cmark parses the markdown half of this reader with it) and the
  # editor's own Tab inserts four spaces by default
  # (`Settings::DEFAULT_TAB_SIZE`), so the two agree by construction
  # rather than by coincidence. A file that mixes tabs and spaces gets a
  # defined answer rather than a good one; burl does not warn about it,
  # because a warning about somebody's whitespace is noise on every
  # other line of the file.
  module TaskNesting
    # Where a tab lands: the next column that is a multiple of this.
    TAB_STOP = 4

    # One task's place in the nesting, all four numbers derived from the
    # body it was scanned out of.
    #
    # `children` and `open_children` count **direct** children only, and
    # that is #291's roll-up ("3 of 5 subtasks done" is
    # `children - open_children` of `children`). `open_children` is also
    # the implied dependency the ticket leads with — a parent with open
    # children is not startable — and `Tasks::Task#blocked?` is the name
    # for it. Nothing here refuses anything; see that method.
    record Place,
      parent_line : Int32? = nil,
      depth : Int32 = 0,
      children : Int32 = 0,
      open_children : Int32 = 0 do
      # A task with nothing above it and nothing under it: what a task
      # built outside a scan reports until a scan says otherwise.
      def self.root : Place
        new
      end
    end

    # The column a line's text starts at, tabs advancing to `TAB_STOP`.
    #
    # Takes the indent string rather than the whole line so that the two
    # callers hand it exactly what their grammar calls the indent —
    # `Layout#indent` for todo.txt — and nothing here has to decide
    # where a line's leading whitespace stops.
    def self.column(indent : String) : Int32
      column = 0
      indent.each_char do |char|
        column = char == '\t' ? (column // TAB_STOP + 1) * TAB_STOP : column + 1
      end
      column
    end

    # todo.txt's parent rule: each task's parent is the nearest task
    # above it with a strictly smaller indent column, or nil.
    #
    # `rows` is `{line, indent}` in document order — the order
    # `Tasks.of_body` scans in, which is the order the file is written
    # in. Equal columns are siblings, which is why the stack pops on
    # `>=`.
    #
    # Blank lines are not rows and do not break anything: a blank line
    # between a parent and its child is a paragraph break in the file
    # and says nothing about structure, and treating it as a terminator
    # would make the meaning of an indent depend on something invisible.
    def self.parents_by_indent(rows : Enumerable({Int32, String})) : Hash(Int32, Int32?)
      parents = {} of Int32 => Int32?
      open = [] of {Int32, Int32}
      rows.each do |row|
        line, indent = row
        column = column(indent)
        while (last = open.last?) && last[1] >= column
          open.pop
        end
        parents[line] = open.last?.try(&.[0])
        open << {line, column}
      end
      parents
    end

    # Every task's `Place`, from `{line, parent_line, done}` in document
    # order — the one place depth and the roll-up are computed, shared
    # by both grammars because by here they have both answered the same
    # question.
    #
    # The rows must be the note's **whole** scan, filters not yet
    # applied. A `+project` filter that dropped a parent would otherwise
    # make its children roots and its roll-up zero, which is a listing
    # inventing a structure the file does not have.
    def self.places(rows : Enumerable({Int32, Int32?, Bool})) : Hash(Int32, Place)
      parent_of = {} of Int32 => Int32?
      children = Hash(Int32, Int32).new(0)
      open_children = Hash(Int32, Int32).new(0)
      rows.each do |row|
        line, parent, done = row
        parent_of[line] = parent
        next unless parent
        children[parent] += 1
        open_children[parent] += 1 unless done
      end

      places = {} of Int32 => Place
      parent_of.each_key do |line|
        places[line] = Place.new(
          parent_line: parent_of[line],
          depth: depth_of(line, parent_of),
          children: children[line],
          open_children: open_children[line])
      end
      places
    end

    # How many parents this line has above it.
    #
    # Bounded by the number of tasks rather than trusted to terminate: a
    # parent always sits on an earlier line than its child in both
    # grammars, so a cycle cannot occur, and a scan that walks forever
    # on a malformed input would hang the app rather than report
    # something odd.
    private def self.depth_of(line : Int32, parent_of : Hash(Int32, Int32?)) : Int32
      depth = 0
      current = parent_of[line]?
      while current && depth < parent_of.size
        depth += 1
        current = parent_of[current]?
      end
      depth
    end
  end
end
