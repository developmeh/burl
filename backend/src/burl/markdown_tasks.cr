require "cmark"
require "todotxt"
require "./blocks"
require "./cmark_doc"

module Burl
  # GFM task-list items read out of a markdown body (ticket #273): the
  # `- [ ]` / `- [x]` lines cmark-gfm's tasklist extension recognises,
  # each addressed the way `Tasks` addresses a todotxt task — by the
  # 0-based index of its line in `Blocks.split(body)`, blanks counted.
  #
  # cmark is the parser, not a regex, and that is the point of this
  # module existing at all: a `- [ ]` inside a fenced or indented code
  # block is text, a checkbox on an item nested three lists deep is a
  # task, and the ~60-page specification deciding which is which is the
  # same one burl renders with (`ui/src/burl_ui/markdown.cr` argues this
  # at length). The regexes here — `CHECKBOX` and `SENTINEL` — run only
  # on a line cmark has *already* called a tasklist item: one locates
  # the cell to rewrite, the other locates where the cell's line stops
  # being markdown. Neither decides what is a task, and #292 does not
  # change that: `- [ ]` in a code block is still text, and a quoted
  # `> - [ ]` is still not a task, whatever todo.txt vocabulary the rest
  # of the line carries.
  #
  # ## No cmark memory outlives `.scan` — ticket #37's rule, kept
  #
  # The parse below goes at `Cmark::LibCmark` directly, exactly as the
  # UI wrapper does and for the reason its header documents: the shard's
  # `Cmark::Node` wrappers register per-node finalizers over pointers
  # they do not own, and Boehm runs finalizers unordered, so a walk that
  # constructs them can read freed memory at the next collection. No
  # wrapper is ever constructed here; every Crystal `String` is copied
  # out while the C tree is alive, and the tree is freed under an
  # `ensure` inside the one call that made it. The twenty lines of
  # parser setup this duplicates from `Cmark.parse_document` (and from
  # the UI wrapper, which duplicated them first) are the price, and
  # everything called is the shard's public API.
  module MarkdownTasks
    # One task item: the 0-based body line carrying its checkbox (for a
    # wrapped item, the first line — continuation lines have no checkbox
    # to address), whether cmark read the box as checked (`[x]` and
    # `[X]` both count), the item's own text with markup stripped, the
    # checkbox line exactly as the body holds it, and the line of the
    # tasklist item this one is nested inside.
    #
    # `parent_line` is #291's relation, and it is cmark's answer rather
    # than a measurement of leading whitespace: markdown's own rule for
    # what is nested is the marker's content column, not "more spaces",
    # so an item one space under a `- ` marker is a *sibling* and
    # reading the indent here would make the structure disagree with the
    # renderer drawing the same file. `TaskNesting` argues that seam;
    # this is the markdown side of it, carried down the walk below.
    #
    # It counts *tasklist* items only. A checkbox nested inside a plain
    # bullet has no task enclosing it, so its `parent_line` is nil and
    # it is a root — the relation is between tasks, which is what "a
    # task is a child of the nearest task enclosing it" says.
    record Item, line : Int32, checked : Bool, text : String, raw : String,
      parent_line : Int32? = nil do
      # The `- [ ] ` this line opens with — marker, checkbox cell, and
      # the whitespace cmark requires after it — and everything after
      # it, which is #292's sentinel split.
      #
      # `sentinel + after_sentinel == raw`, byte for byte, always: this
      # is a cut, not a parse. `#after_sentinel` is the string #292
      # calls a complete todo.txt line, and `Tasks::Task#sentinel_todo`
      # is what parses it. This module never does: it locates, the way
      # `CHECKBOX` locates a cell without deciding what a task is, and
      # it has no `Todotxt` dependency to parse with.
      #
      # Both raise for a line with no sentinel, which for a line `.scan`
      # produced cannot happen: cmark's tasklist extension refuses
      # `- [ ]` at end of line and refuses `- [ ]x`, so every item it
      # flags has whitespace after its cell (measured —
      # `markdown_tasks_spec.cr` pins both). Raising rather than
      # guessing is `#todo!`'s convention and `set_checked`'s: a caller
      # holding an `Item` from anywhere else should hear about it.
      def sentinel : String
        split[0]
      end

      # :ditto:
      def after_sentinel : String
        split[1]
      end

      private def split : {String, String}
        MarkdownTasks.split_sentinel(raw) ||
          raise "markdown task line has no `- [ ] ` sentinel: #{raw.inspect}"
      end
    end

    # The prefix cmark-gfm accepts in front of a tasklist item's
    # checkbox cell: an optional indent, a bullet or ordered list
    # marker, whitespace. Spelled once, as a string, because the two
    # patterns below both need it and must agree about what a marker is
    # — a drifted copy would let `.split_sentinel` refuse a line
    # `set_checked` rewrites happily, which is the one way this module
    # could write a line it cannot read back. Escaped rather than a
    # `%q()` literal because `[.)]` is an unbalanced paren to Crystal's
    # delimiter counter and a balanced one to a regex engine.
    MARKER_SOURCE = "\\s*(?:[-+*]|\\d{1,9}[.)])\\s+"

    # The checkbox cell on a tasklist item's own line: the list marker
    # (bullet or ordered — cmark accepts both), whitespace, `[`. Group 1
    # is everything through the `[`, so the state character sits at
    # exactly `match[1].size`. No block-quote prefix, because there is
    # no line it could match: cmark-gfm's tasklist extension does not
    # flag items inside a block quote (measured, not read off a spec —
    # `markdown_tasks_spec.cr` pins it), so `.scan` never addresses one
    # and a prefix here would claim support the parser does not give.
    #
    # This is a *locator*, not a parser — see the module comment. It is
    # anchored to the shapes cmark itself accepts for a tasklist item,
    # and `set_checked` returns nil rather than guessing when a line
    # does not match, so a caller can refuse loudly instead of writing
    # over the wrong characters.
    CHECKBOX = /\A(#{MARKER_SOURCE}\[)[ xX]\]/

    # `CHECKBOX` extended through the whitespace after the cell: #292's
    # sentinel, whole. The `[ \t]+` is **required**, not optional, and
    # that is measured rather than assumed — cmark reads neither `- [ ]`
    # at end of line nor `- [ ]x` as a tasklist item, so a line with no
    # gap after its cell is a line with no task on it, and answering
    # with a sentinel for one would invent a task the renderer does not
    # draw. It also keeps `sentinel + todo.to_line` a legal line for
    # anything that rebuilds one: a sentinel that did not end in
    # whitespace would splice a todo.txt line straight onto `]`.
    SENTINEL = /\A#{MARKER_SOURCE}\[[ xX]\][ \t]+/

    # Text after a box that opens no block: not a heading, quote, list,
    # rule, fence, table or HTML block.
    PLAIN_START = /\A(?:[\p{L}\[("'@]|\d+(?![\d.)])|[*_]{1,3}[\p{L}\p{N}]|\+[\p{L}\p{N}]|~~[\p{L}\p{N}]|`{1,2}[^`])/

    # A bullet item's line, with its indent: what ends the item above it.
    BULLET = /\A( *)[-+*] +\S/

    # `item` after its line came to read `raw`, above `below`: nil when
    # that cannot be told from these lines, and the note has to be read
    # again. **A wrong answer writes to the wrong task**, so every doubt is
    # nil. The caller sees to it that no other line of the note defines a
    # link or a footnote.
    #
    # The indent, marker and spaces stay as they were; the words open no
    # block, before or after; nothing under the line can continue it; and
    # the item's text is this one line's, which is what reading the line by
    # itself has to give.
    def self.replaced(item : Item, raw : String, below : String?) : Item?
      return if {item.raw, raw}.any? { |line| unsure?(line) }
      was = split_sentinel(item.raw) || return
      now = split_sentinel(raw) || return
      return unless set_checked(was[0], false) == set_checked(now[0], false)
      return unless PLAIN_START.matches?(was[1]) && PLAIN_START.matches?(now[1])
      return unless ends_above?(was[0], below)
      before = alone(item.raw) || return
      after = alone(raw) || return
      return unless before.text == item.text
      Item.new(line: item.line, checked: after.checked, text: after.text, raw: raw,
        parent_line: item.parent_line)
    end

    # Whether this line bears on how other lines of its note are read: it
    # could define a link or a footnote, or it holds a carriage return
    # before its end, where cmark counts a line and burl does not.
    def self.reaches?(line : String) : Bool
      return true if line.includes?("]:")
      at = line.index('\r')
      !at.nil? && at < line.size - 1
    end

    # A tab, a line end, what could be a definition, or a line that is not
    # UTF-8.
    private def self.unsure?(line : String) : Bool
      !line.valid_encoding? || line.includes?('\t') || line.includes?('\r') || line.includes?('\n') || line.includes?("]:")
    end

    private def self.ends_above?(sentinel : String, below : String?) : Bool
      return true if below.nil? || below.blank?
      return false unless below.valid_encoding? && (bullet = BULLET.match(below))
      bullet[1].size <= sentinel.size - sentinel.lstrip(' ').size + 4
    end

    private def self.alone(line : String) : Item?
      found = scan(line.lstrip(' '))
      found.first if found.size == 1
    end

    # Every tasklist item in `body`, in document order — nested ones
    # included, flat, which is #273's stated shape.
    def self.scan(body : String) : Array(Item)
      lines = Blocks.split(body)
      found = [] of Item
      root = CmarkDoc.parse(body)
      begin
        walk(root, lines, found)
      ensure
        Cmark::LibCmark.cmark_node_free(root)
      end
      found
    end

    # Which task each checkbox line is, as `{0-based body line =>
    # position in `.scan`}`, for the first *limit* tasks only (#522).
    #
    # ## Why the producer looks this up rather than counting
    #
    # The reading view draws a markdown checkbox from cmark's tree in
    # `App#append_list`, and the click on it has to resolve back to a
    # task -- which `App#toggle_markdown_task!` does by indexing
    # `.scan`. Those are two walks over two parses, and a number counted
    # in the first and trusted in the second is an *agreement* between
    # them. `#todotxt_lines` and `#todo_row_at` are allowed that
    # agreement because a paragraph can argue it: `BodyDisplay.strip`
    # cannot add, remove or blank a line, so two walks over non-blank
    # lines cannot diverge.
    #
    # No such paragraph is available here. So the producer asks this,
    # keyed on the source line both sides already hold -- cmark's
    # `tasklist_item_line` there, `Item#line` here -- and the ordinal a
    # drawn box carries is `.scan`'s by identity rather than by
    # arithmetic that happens to match.
    #
    # ## *limit* is the caller's bound and this module has no opinion on it
    #
    # `App::MAX_TODO_TOGGLES` is what is passed, because a box is only
    # clickable if a named action was registered for its index and that
    # table is built once at startup. A task past the bound is still
    # **drawn**; it is simply absent from this map, so nothing puts a
    # name on its span and nothing is ever looked up and missed -- the
    # same limitation `MAX_TODO_TOGGLES` already states for todo.txt,
    # reached here for the same reason.
    #
    # Deliberately not "the first *limit* lines": the bound counts
    # tasks, so a checkbox on line 900 of a note with four tasks in it
    # is the fourth task and is clickable.
    def self.ordinals(body : String, limit : Int32) : Hash(Int32, Int32)
      map = {} of Int32 => Int32
      scan(body).each_with_index do |item, i|
        break if i >= limit
        map[item.line] = i
      end
      map
    end

    # `line` with its checkbox cell set to `checked`, and **no other
    # character touched** — lowercase `x` always, whatever case the body
    # had (#273 writes `[x]`; it only ever *reads* `[X]`). Nil when the
    # line carries no checkbox cell, which for a line cmark called a
    # tasklist item should be impossible — the caller's move is to
    # refuse, not to fall back to a looser match.
    def self.set_checked(line : String, checked : Bool) : String?
      match = CHECKBOX.match(line)
      return nil unless match
      cell = match[1].size
      line[0, cell] + (checked ? 'x' : ' ') + line[cell + 1..]
    end

    # Whether `line` is a line with a task's box. One that is not UTF-8 is
    # none.
    def self.boxed?(line : String) : Bool
      line.valid_encoding? && SENTINEL.matches?(line)
    end

    # Is `line`'s checkbox cell ticked? Nil when it has none.
    def self.checked?(line : String) : Bool?
      match = CHECKBOX.match(line)
      return nil unless match
      line[match[1].size] != ' '
    end

    # ## The ticked form (#584)
    #
    # Paul, 2026-09-26: a ticked markdown task line holds
    #
    #     - [x] 2026-08-23 2026-08-22 write the ADR     completed, then created
    #
    # -- the date order burl's todo.txt lines use, WITHOUT the todo.txt
    # `x`, because the checked box is the done mark. It replaced #292's
    # `- [x] x 2026-08-23 2026-08-22 write the ADR` (a891e5d8), which put
    # the marker in both halves; a tick on the day a line was created then
    # read as one date written twice. The open form is unchanged:
    # `- [ ] 2026-08-22 write the ADR`.
    #
    # `.meaning` is the one reading and `.compose` the one writing, so every
    # reader (`Tasks::Task#sentinel_todo`, the reading view's date hiding)
    # and every writer (`MarkdownFlush`) agree on it.

    # What an adopted line's text half means, given its box: a
    # `Todotxt::TodoLine` whose `done`, completion and creation dates are
    # the line's own.
    #
    # **Either mark means done.** A ticked box does (#584), and so does a
    # todo.txt `x` in the text: lines stored in #292's form carry it, and a
    # person can type it -- both still read, and nothing rewrites them to
    # read. Only `.compose` moves the mark into the box, when something
    # writes the line anyway.
    #
    # A ticked box over an open line with ONE date is a box ticked by hand
    # in the editor: done, created on that date, completed `on` when the
    # caller has a day to give (a flush writing it), else on the creation
    # date so a pure reading still answers. A ticked box over a line with
    # no date is prose burl never adopted -- its box is read separately
    # (`Tasks::Task#done`), and the text is returned as it parses.
    #
    # The one reading this cannot make: a box ticked BY HAND over an open
    # line whose sentence itself begins with a date
    # (`- [x] 2026-09-02 2026-10-01 meeting`) reads the second date as the
    # creation date. A click never produces that line -- it knows which is
    # which and writes the completion date in front -- so only a hand edit
    # of a date-led sentence can, and the ruled form cannot tell them apart.
    def self.meaning(checked : Bool, text : String, on : String? = nil) : Todotxt::TodoLine
      todo = Todotxt.parse_line(text)
      return todo if todo.done || !checked
      boxed = Todotxt.parse_line("x #{text}")
      return boxed if boxed.completion_date && boxed.creation_date
      return todo unless created = todo.creation_date
      todo.completed(on: on || created)
    end

    # `sentinel` and `todo` written as one line: the box ticked when the
    # task is done, and an ADOPTED done task's todo.txt `x` left out,
    # because the box is the mark (#584). An unadopted line keeps its text
    # exactly as its parse spells it -- `x marks the spot` is a sentence
    # there, and moving its `x` into the box would delete a word. Nil when
    # the sentinel has no checkbox cell.
    def self.compose(sentinel : String, todo : Todotxt::TodoLine) : String?
      text = todo.to_line
      text = text.sub(/\Ax[ \t]+/, "") if todo.done && todo.creation_date
      set_checked(sentinel + text, todo.done)
    end

    # `line` cut in two at its sentinel: what markdown owns, and what
    # #292 hands to todo.txt. Nil when the line carries no sentinel,
    # which is `set_checked`'s contract and for `.scan`'s output is
    # impossible (see `Item#sentinel`).
    #
    # ## The cut is not a parse, and this is the whole of the sentinel
    #
    # `parts[0] + parts[1] == line`, so nothing is normalised, nothing
    # is stripped, and a caller can put the line back together without
    # consulting anything. The second half is a **standalone-valid
    # todo.txt line**: `Todotxt.parse_line` on it round-trips
    # byte-identically, which is what makes #292's "strip every `- [ ] `
    # prefix and the file is a valid todo.txt file" true rather than
    # aspirational.
    #
    # All of the whitespace after the cell goes to the sentinel, not to
    # the todo.txt half. Either split round-trips — `Todotxt` keeps a
    # leading run as `Layout#indent` — but a todo.txt line that begins
    # at its first real character is the one a caller can compare, sort
    # and re-emit without thinking about the markdown it came out of.
    #
    # This module deliberately does not go on to *parse* that half.
    # `Todotxt` is `Tasks`' dependency, not this module's: what is a
    # task is markdown's question (cmark answers it), and what a task
    # says is todo.txt's (`Tasks::Task#sentinel_todo` asks it). Keeping
    # the two apart is what stopped #292 needing a second parser.
    def self.split_sentinel(line : String) : {String, String}?
      match = SENTINEL.match(line)
      return nil unless match
      cut = match[0].size
      {line[0, cut], line[cut..]}
    end

    # Depth-first pre-order over the whole tree, which is document
    # order — the same order `Tasks` promises for todotxt lines and the
    # same walk the renderer makes. Recursing *through* a matched item
    # is what lists its nested items too.
    #
    # `parent` is the line of the nearest tasklist item this recursion
    # is *inside*, and it is what makes #291's relation cmark's answer
    # rather than a guess about whitespace (see `Item#parent_line`). It
    # is carried down rather than reconstructed afterwards because the
    # tree is the only place the relation exists — by the time `.scan`
    # has returned a flat array, every rule for recovering it is a
    # second parser.
    #
    # An item whose start line is not in `lines` is skipped and does
    # **not** become a parent: there is no line to name, and its
    # children belong to the nearest item that has one. `.scan`'s own
    # output cannot contain that case — cmark's line numbers index the
    # body it was handed — and a caller reading a stale `lines` gets a
    # shallower tree rather than a dangling parent.
    private def self.walk(p : Cmark::LibCmark::CmarkNode*, lines : Array(String),
                          found : Array(Item), parent : Int32? = nil) : Nil
      inner = parent
      if tasklist_item?(p)
        # cmark's source positions are 1-based; a task's address is
        # 0-based over `Blocks.split`, per `Tasks`' contract. An item's
        # start line is the line its marker — and therefore its
        # checkbox — sits on, wrapped continuation lines notwithstanding.
        line = Cmark::LibCmark.cmark_node_get_start_line(p).to_i - 1
        # A task is an item with its box on this line. cmark also marks an
        # item for a box it reads on a later one.
        if (raw = lines[line]?) && boxed?(raw)
          # From the box on the line: cmark takes a `[x]` anywhere in it, or
          # on a later one, for a tick.
          checked = checked?(raw.scrub) == true
          found << Item.new(line: line, checked: checked, text: item_text(p), raw: raw,
            parent_line: parent)
          inner = line
        end
      end
      child_p = Cmark::LibCmark.cmark_node_first_child(p)
      until child_p.null?
        walk(child_p, lines, found, inner)
        child_p = Cmark::LibCmark.cmark_node_next(child_p)
      end
    end

    # A tasklist item is an ordinary `Item` carrying the tasklist syntax
    # extension — GFM adds no node type for it. The same test, spelled
    # the same way, as the UI wrapper's snapshot.
    private def self.tasklist_item?(p : Cmark::LibCmark::CmarkNode*) : Bool
      return false unless CmarkDoc.core_type(p).item?
      extension_p = Cmark::LibCmark.cmark_node_get_syntax_extension(p)
      !extension_p.null? && String.new(extension_p.value.name) == "tasklist"
    end

    # The item's own text, markup stripped: its paragraphs and inline
    # runs, softbreaks as spaces — so a wrapped item reads as the one
    # sentence it is. A nested `List` child is skipped whole, because
    # its items are *their own* tasks and their words belong to them.
    private def self.item_text(item_p : Cmark::LibCmark::CmarkNode*) : String
      String.build do |io|
        child_p = Cmark::LibCmark.cmark_node_first_child(item_p)
        until child_p.null?
          CmarkDoc.append_text(io, child_p) unless CmarkDoc.core_type(child_p).list?
          child_p = Cmark::LibCmark.cmark_node_next(child_p)
        end
      end
    end

    # `Burl::UI::Markdown.text`'s conventions, over C nodes instead of
    # snapshots: literals for text and code, a space for a softbreak, a
    # newline for a hard break, everything else transparent.

  end
end
