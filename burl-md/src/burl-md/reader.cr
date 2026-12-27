module BurlMd
  # Reads questions out of cmark's tree. What is a heading, a list and a
  # checkbox is the parser's answer; this decides only what they mean
  # together, and reads raw lines for what the tree cannot say (whether
  # the marker was escaped, and an item's text as written).
  module Reader
    # The marker at the end of a heading's text, after whitespace or
    # alone. Lowercase exactly: `{Single}` is a heading's own words.
    #
    # ` stale` after the kind closes the question as stale (plan 1303): one
    # space, lowercase, and nothing else between the braces.
    MARKER = /(?:\A|\s)\{(single|multi)( stale)?\}\z/

    # The checkbox on an item's line: list marker, whitespace, the cell,
    # then whitespace (cmark reads `- [ ]` at the end of a line as text,
    # measured 2026-10-05, so there is always some). Group 1 runs through the
    # `[`, so the state character sits at `match[1].size`. cmark-gfm does
    # not flag a checkbox inside a block quote as a tasklist item, so no
    # `>` prefix is needed: no item this is asked about can carry one.
    CHECKBOX = /\A([ \t]*(?:[-+*]|\d{1,9}[.)])[ \t]+\[)[ xX]\]([ \t]+)/

    # An open field: three or more underscores ending the item's text.
    FIELD = /_{3,}\z/

    # The todo.txt stamp burl's box toggle writes when it adopts a line
    # (`MarkdownFlush.toggle` / `.restamp`): an optional `x `, then one
    # or two dates. A burl that predates plan 308's slice 2 stamps an
    # answer this way, and Paul's first answers in note 308 carry it.
    # Cut from `Item#text` and never from `raw` (coordinator ruling D1,
    # 2026-10-05): the answer is the words, and the line is still the
    # line. Accepted cost, pinned in the specs: an option whose own words
    # begin with a date in that position loses it from `text`.
    #
    # Either shape is cut **whatever the box** (burl-ff's break 1, ruled
    # 2026-10-05). The stamp says what the box was when burl stamped it,
    # and an answer write flips only the box, so a two-date line that
    # `Answer.choose` unticks is a two-date line under `[ ]`. Keyed on the
    # box, that line read as "2026-10-05 Other: ..." and R2 missed it.
    STAMP = /\A(?:x )?\d{4}-\d{2}-\d{2} (?:\d{4}-\d{2}-\d{2} )?/

    # An ATX heading's opening run of `#`, and its optional closing one.
    ATX_OPEN  = /\A {0,3}\#{1,6}(?:[ \t]+|\z)/
    ATX_CLOSE = /(?:\A|[ \t]+)#+\z/

    def self.questions(body : String) : Array(Question)
      lines = body.split('\n')
      found = [] of Question
      # Read with the lines the body's tasks are read with (`Doc.spaced_returns`).
      Doc.with_tree(Doc.spaced_returns(body)) { |root| walk(root, lines, found) }
      found
    end

    # Pre-order, so questions come back in document order. A heading
    # inside a block quote or a list item is looked at too; its siblings
    # are the blocks of that container.
    private def self.walk(p : Doc::NodeP, lines : Array(String), found : Array(Question)) : Nil
      if Doc.type(p).heading? && (q = question(p, lines))
        found << q
      end
      Doc.children(p) { |c| walk(c, lines, found) }
    end

    private def self.question(heading : Doc::NodeP, lines : Array(String)) : Question?
      kind, title, stale, marker_line = marker(heading, lines) || return nil
      level = Doc::Lib.cmark_node_get_heading_level(heading).to_i
      list = list_after(heading, level, lines)
      line = Doc.line(heading)
      return Question.new(line, level, title, kind, [] of Item, :invalid, "no checkbox list under the heading", stale, marker_line) unless list
      items = items_of(list, lines)
      state, problem = state_of(kind, items, stale)
      Question.new(line, level, title, kind, items, state, problem, stale, marker_line)
    end

    # The heading's kind, its title, whether its marker says stale and
    # the line the marker is on, or nil when it is not marked.
    #
    # Two readings have to agree. cmark's text is what decides the
    # marker is at the *end* of the heading and is not code (`` `{single}` ``
    # is a code span, a different node). The raw line is what decides it
    # was not escaped: cmark reads `\{single\}` as the text `{single}`,
    # and a person who escaped the braces meant them as words.
    private def self.marker(heading : Doc::NodeP, lines : Array(String)) : {Kind, String, Bool, Int32}?
      last = Doc::Lib.cmark_node_last_child(heading)
      return nil if last.null? || !Doc.type(last).text?
      text = text_of(heading)
      # Text that is not UTF-8 is no question.
      return nil unless text.valid_encoding?
      m = MARKER.match(text) || return nil
      breaks = 0
      Doc.children(heading) { |c| breaks += 1 if Doc.type(c).softbreak? || Doc.type(c).linebreak? }
      first = Doc.line(heading)
      written_lines = (first..first + breaks).map { |i| lines[i]? || return nil }
      return nil unless written_lines.all?(&.valid_encoding?)
      raw = written_lines.last.rstrip.sub(ATX_CLOSE, "").rstrip
      written = "{#{m[1]}#{m[2]?}}"
      return nil if raw.ends_with?("\\#{written}") || !raw.ends_with?(written)
      title = written_title(heading, written_lines, written) || text[0, m.begin(0)].rstrip
      {m[1] == "single" ? Kind::Single : Kind::Multi, title, !m[2]?.nil?, first + breaks}
    end

    # A heading's title as written, markup kept, as an item's text is: an
    # agent asking "Use `burl-md`?" reads back its backticks, where
    # cmark's text drops them. The ATX opener and closing sequence are
    # cut, and the marker; a setext heading's lines are joined with
    # spaces, as cmark joins them. Nil for a heading inside a block quote
    # or a list item, whose raw line carries that container's prefix:
    # cutting it here would be a second markdown grammar, so such a
    # heading keeps cmark's text.
    private def self.written_title(heading : Doc::NodeP, written_lines : Array(String), marker : String) : String?
      return nil unless Doc.type(Doc::Lib.cmark_node_parent(heading)).document?
      head = written_lines.first
      text = if open = ATX_OPEN.match(head)
               head[open[0].size..].rstrip.sub(ATX_CLOSE, "")
             else
               written_lines.join(' ', &.strip)
             end
      text.rstrip.rchop(marker).rstrip
    end

    # The question's list: the first list among the heading's following
    # siblings. The search stops at a heading of the same or a higher
    # level (plan 308: "a question ends at the next heading of the same
    # or higher level"), and at any marked heading, whatever its level,
    # because a list one question reached past another's heading for
    # would be claimed by both. Prose between the heading and its list is
    # allowed: an agent asking a question may need to say why.
    private def self.list_after(heading : Doc::NodeP, level : Int32, lines : Array(String)) : Doc::NodeP?
      p = Doc::Lib.cmark_node_next(heading)
      until p.null?
        case Doc.type(p)
        when .list?
          return p
        when .heading?
          return nil if Doc::Lib.cmark_node_get_heading_level(p).to_i <= level
          return nil if marker(p, lines)
        end
        p = Doc::Lib.cmark_node_next(p)
      end
      nil
    end

    # The list's own checkbox items. A plain bullet in the list is not an
    # option and is passed over. A nested list is part of the item it
    # sits in, so its checkboxes are not options either: a question has
    # one level of answers.
    #
    # **A checkbox after a blank line is a task, not an option** (REVIEW
    # 1604 Q23, Paul's ruling): CommonMark joins it to the question's
    # list as one more item of a loose list, and the question would
    # swallow a task. The options end at the first item with a blank
    # line directly above it. The exception is a list spaced out on
    # purpose, where every item after the first has one: that reads as
    # options all the way down, as it did before the rule. A line of
    # prose between them already ended the list.
    private def self.items_of(list : Doc::NodeP, lines : Array(String)) : Array(Item)
      items = [] of Item?
      spaced = [] of Bool
      Doc.children(list) do |p|
        next unless Doc.tasklist_item?(p)
        line = Doc.line(p)
        raw = lines[line]? || next
        blank_above = line > 0 && (lines[line - 1]? || "").scrub.strip.empty?
        # Not an option, as it is no task. It
        # keeps its place, so where the list ends does not change.
        unless raw.valid_encoding?
          items << nil
          spaced << blank_above
          next
        end
        cell = CHECKBOX.match(raw) || next
        checked = Doc.checked?(raw)
        text = raw[cell[0].size..].rstrip.sub(STAMP, "")
        label = (f = FIELD.match(text)) ? text[0, f.begin(0)] : nil
        items << Item.new(line, raw, text, checked, label, last_line: last_line(p, lines))
        spaced << blank_above
      end
      unless spaced.skip(1).all?
        cut = spaced.index(true, 1)
        items = items[0, cut] if cut
      end
      items.compact.map { |i| filled(i, items.size) }
    end

    # The last line of the list item *p*, blank lines after it left out.
    private def self.last_line(p : Doc::NodeP, lines : Array(String)) : Int32
      last = Math.min(Doc::Lib.cmark_node_get_end_line(p).to_i, lines.size) - 1
      while last > Doc.line(p) && lines[last].blank?
        last -= 1
      end
      Math.max(last, Doc.line(p))
    end

    # The label R2 recognises a filled field by (`Item#filled_label`).
    OTHER = "Other: "

    # *item* with `filled_label` set when R2 or R1 reads it as a filled
    # field: R2 first, so a lone `Other: Juniper` keeps its label.
    #
    # **An R1 field keeps its text as written, stamp and all** (burl-ff's
    # N1, ruled 2026-10-05). What sits there was typed, and the natural
    # answer to "when?" starts with a date: `2026-10-12 morning` read back
    # as `morning`. A choice and an R2 line still lose the stamp, because
    # their label is what says where the words begin. Accepted cost,
    # pinned in the specs: a short answer given in burl 1.59.0 shows the
    # dates that burl stamped on it.
    private def self.filled(item : Item, count : Int32) : Item
      return item if item.field?
      if item.text.starts_with?(OTHER)
        return Item.new(item.line, item.raw, item.text, item.checked?, nil, OTHER, item.last_line)
      end
      return item unless count == 1
      cell = CHECKBOX.match(item.raw)
      written = cell ? item.raw[cell[0].size..].rstrip : item.text
      Item.new(item.line, item.raw, written, item.checked?, nil, "", item.last_line)
    end

    # Invalid first, then a tick, then the stale word. A stale heading with
    # two ticks under `{single}` or a ticked empty field is still Invalid,
    # and a ticked one is Answered (`State::Stale` says why).
    private def self.state_of(kind : Kind, items : Array(Item), stale : Bool) : {State, String?}
      return {State::Invalid, "no checkbox items under the heading"} if items.empty?
      if items.any? { |i| i.checked? && i.field? }
        return {State::Invalid, "a ticked field with no answer in it"}
      end
      ticked = items.count(&.checked?)
      return {stale ? State::Stale : State::Unanswered, nil} if ticked == 0
      if kind.single? && ticked > 1
        return {State::Invalid, "#{ticked} options ticked under {single}"}
      end
      {State::Answered, nil}
    end

    # A heading's text, markup stripped: literals in document order, a
    # wrapped heading's softbreaks as spaces.
    private def self.text_of(p : Doc::NodeP) : String
      String.build { |io| append_text(io, p) }
    end

    private def self.append_text(io : IO, p : Doc::NodeP) : Nil
      t = Doc.type(p)
      if t.softbreak? || t.linebreak?
        io << ' '
      elsif lit = Doc.literal(p)
        io << lit
      end
      Doc.children(p) { |c| append_text(io, c) }
    end
  end
end
