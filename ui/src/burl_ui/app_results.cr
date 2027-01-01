require "raylib-cr"
require "./app"
require "./search_results"

module Burl
  module UI
    # The results document, drawn (#498).
    #
    # `results.cr` decides **which rows exist, in what order, and what
    # the gutter says**; this turns them into `StyledLine`s and owns
    # every pixel. The split is `task_list.cr`/`app_tasks.cr`'s and
    # exists for the same reason, with one of its own: the failure a
    # numbered document is most likely to have is an off-by-one, and a
    # golden of this pane and a golden of the same pane with every
    # line number one too small are the same photograph. So the
    # arithmetic is specced next door and only the ink is here.
    #
    # ## Its own file rather than an arm of `app_tasks.cr`
    #
    # Assigned so by burl-41. `app_tasks.cr` draws the task list and
    # is the other lane's this wave; the results document is a
    # different producer over a different model, and the `app_*.cr`
    # family is what this codebase does with a producer that has its
    # own file's worth of reasons. The dispatch that chooses between
    # them stays in `#virtual_lines` -- one place decides what the
    # pane draws, and a second dispatcher here would be a fork of that
    # decision.
    #
    # ## Matches are coloured, not boxed
    #
    # Note 81 §2 says "matches boxed inline", describing Sublime. Two
    # things make a coloured run the burl-native rendering of that
    # intent rather than a shortcut. A `StyledSpan` with a `box` draws
    # a **filled rectangle instead of** its text
    # (`#draw_structured`'s third branch), so a box behind a match is
    # not a thing this view can express without new span machinery in
    # a shared file. And burl already made this call once: the chip
    # rows draw "a filled band for the lit one rather than an outlined
    # box for each, for the reason HANDOFF records about
    # `draw_rectangle_lines`". Raised as a visible difference from the
    # reference rather than absorbed.
    @[Part("window")]
    class App
      # The gap between the gutter column and the text column.
      RESULTS_GUTTER_GAP = 8

      # Themed rather than raw `Raylib::` constants, unlike
      # `app_tasks.cr`'s greys next door -- that file says its own
      # colours stay raw until #173 and this one has no such history
      # to keep. Every colour below is a `Palette` role, so
      # `Palette.generation` in the memo key is what invalidates these
      # lines when a theme changes.
      #
      # `strong` for a matched run is the same role `**bold**` uses:
      # the run the person asked about is the emphasised part of the
      # line. `link` for a widening is literal -- it is a row you
      # click to run a different search.
      private def results_color(kind : SearchResults::Kind) : Raylib::Color
        case kind
        in SearchResults::Kind::Header, SearchResults::Kind::Skipped,
           SearchResults::Kind::Notice, SearchResults::Kind::Blank
          Palette.muted
        in SearchResults::Kind::Dropped
          # Louder than the other sentences on purpose: it is the one
          # that reports something the person had and no longer has.
          Palette.strong
        in SearchResults::Kind::Section
          Palette.heading
        in SearchResults::Kind::Hit
          Palette.text
        in SearchResults::Kind::Context
          Palette.muted
        in SearchResults::Kind::Widening
          Palette.link
        in SearchResults::Kind::ArchivedBand
          # `muted`, with the other sentences *about* the results, and
          # deliberately **not** `heading` (#538). `heading` is what a
          # note's title uses, and a band painted like one would read
          # as a note called "Archived" -- which is precisely the
          # confusion a band exists to prevent, since the rows beneath
          # it are real notes with real titles.
          Palette.muted
        end
      end

      # The document as drawable lines.
      #
      # Takes a `Burl::Search::Document` rather than a
      # `VirtualNote::Reference`, which is not an oversight: the
      # renderer needs a document and nothing else, and typing it that
      # way is what let this be written and compiled before #496's
      # `Reference#document` existed. The one-line reference wrapper
      # lands with the rebase onto it.
      #
      # **A numbered row clips and an unnumbered one wraps** --
      # `#append_results_line` argues it. Horizontal scrolling for the
      # numbered ones is a real question and is nobody's ticket yet.
      private def results_lines(document : Burl::Search::Document,
                                tasks : Array(Burl::Tasks::Task)) : Array(StyledLine)
        rows = SearchResults.rows(document, results_dropped(document), tasks, results_asked(document))
        size = @settings.font_size
        # Measured, never counted. `SearchResults.gutters` returns the
        # strings for exactly this reason -- a character count is only
        # a width if the digits are tabular, and DejaVuSans makes no
        # such promise.
        gutter_w = SearchResults.gutters(rows).max_of? { |g| measure_text(g, size) } || 0
        text_x = gutter_w.zero? ? 0 : gutter_w + RESULTS_GUTTER_GAP
        # Plan 2052 S6: a document with conflict or question hits leaves a
        # gutter's width at the left for their marks; every other one is
        # drawn as it was.
        indent = rows.any? { |r| r.conflict || r.asked? } ? BODY_GUTTER_W : 0
        arm_results_conflicts!
        lines = [] of StyledLine
        # One entry per **drawn line**, not per row, because an
        # unnumbered row can wrap onto several. `#results_row_at`
        # divides a pixel by `ROW_HEIGHT` and indexes this, so the two
        # have to be the same list or a click lands on the wrong row
        # the moment anything wraps. A wrapped row owns every line it
        # took, which is `#virtual_list_lines`' rule next door and the
        # reason a click on the second line of a long task is a click
        # on that task.
        drawn = [] of SearchResults::Row
        rows.each do |row|
          before = lines.size
          append_results_line(lines, row, size, gutter_w, text_x, indent)
          (lines.size - before).times { drawn << row }
          if row.conflict && (address = row.address)
            results_conflict_row!(lines, drawn, before, address)
          elsif row.asked? && (address = row.address)
            results_question_row!(lines, drawn, before, address)
          end
        end
        @results_rows = drawn
        lines
      end

      # ## A numbered row clips; an unnumbered one wraps
      #
      # Found by looking at the recorded frame rather than by
      # reasoning, which is why the recipe says to. `search-results-none`
      # drew its widening as `search titles, bodies, task` and stopped
      # at the pane's edge -- an **offer the person cannot read**, in a
      # state whose entire job (§11 item 7) is to name the widenings.
      #
      # The no-wrap argument is real and it is narrower than I first
      # applied it. It is about the **gutter correspondence**: a
      # wrapped body line would need its number repeated or blanked on
      # the continuation row, and both break the tie between a number
      # in the gutter and a line in the note. A header sentence, a
      # notice, a widening and a section title have no gutter and no
      # line number, so wrapping them breaks nothing and clipping them
      # loses words.
      #
      # So the rule is the one the model already draws: rows with a
      # gutter clip, rows without wrap. That is `Row#gutter` deciding
      # its own layout rather than a second list of kinds to keep in
      # step.
      private def append_results_line(lines : Array(StyledLine),
                                      row : SearchResults::Row, size : Int32,
                                      gutter_w : Int32, text_x : Int32, indent : Int32 = 0) : Nil
        if row.kind.blank?
          lines << StyledLine.new([] of StyledSpan, indent)
          return
        end
        if row.gutter.empty?
          append_wrapped(lines, results_runs(row, results_color(row.kind), MENU_FONT_SIZE), indent)
          return
        end
        line = results_line(row, size, gutter_w, text_x)
        lines << (indent.zero? ? line : StyledLine.new(line.spans, indent))
      end

      private def results_line(row : SearchResults::Row, size : Int32,
                               gutter_w : Int32, text_x : Int32) : StyledLine
        spans = [] of StyledSpan
        unless row.gutter.empty?
          # Right-aligned inside the column, so the digits line up
          # against the text rather than against the pane. A pinned
          # `x` is relative to the line's left edge -- #84's model.
          spans << StyledSpan.new(row.gutter, Palette.muted, size,
            x: gutter_w - measure_text(row.gutter, size))
        end

        # Only numbered rows reach here, so the run size is the body's
        # and the first run is always pinned past the gutter column.
        runs = results_runs(row, row.stale ? Palette.muted : results_color(row.kind), size)
        runs = runs.map_with_index do |span, i|
          i.zero? && text_x > 0 ? span.copy_with(x: text_x) : span
        end
        spans.concat(runs)
        append_results_tag(spans, row, size, text_x, runs)
        StyledLine.new(spans, 0)
      end

      # A question row's tag after its title (plan 369, frame Q2-r2), in
      # the reading view's muted small type and at its gap
      # (`#append_tagged_heading`), so the two read as one thing.
      private def append_results_tag(spans : Array(StyledSpan), row : SearchResults::Row,
                                     size : Int32, text_x : Int32, runs : Array(StyledSpan)) : Nil
        return unless row.asked?
        tag_size = {size - 6, 10}.max
        x = text_x + runs.sum { |s| span_width(s) } + QUESTION_TAG_GAP
        spans << StyledSpan.new(row.tag, Palette.muted, tag_size, x: x, dy: size - tag_size - 1)
      end

      # How many hits went away **with their notes** since the last
      # document this pane drew — section 11 item 7's "a hit in a
      # deleted note drops with a header line".
      #
      # ## The *before* is the document that was last drawn
      #
      # The engine cannot produce this: it re-runs and hands back a
      # new document, which has no idea what the old one held. The
      # holder could, by capturing around `Reference#refresh!`, and
      # that is where I first went — but it means editing the refresh
      # loop, and it defines "before" as *the last time the source
      # ran*, which is not the same thing as what the person was
      # looking at. Two refreshes between two draws would report the
      # second diff and silently swallow the first.
      #
      # Drawing is where "what they had" is actually defined, so the
      # comparison lives here and needs nothing outside this file.
      #
      # ## Unchanged documents keep the notice
      #
      # `results_lines` runs on every relayout, not only on a new
      # document — a font-size change or a theme swap invalidates the
      # memo too. Recomputing then would find nothing vanished and
      # would clear a notice the person has not dealt with, so an
      # equal document short-circuits and keeps the last answer.
      # Full struct equality rather than a cheap proxy: it is O(rows),
      # the same order as the rows we are about to build, so it is not
      # a new cost class, and every cheap proxy I tried was a rule I
      # could not prove.
      #
      # `SearchResults.vanished` hands back *candidates* — a note
      # leaves a document either because it was deleted or because it
      # stopped matching, and only the first is a drop. The existence
      # check is this method's half of that split.
      private def results_dropped(document : Burl::Search::Document) : SearchResults::Dropped?
        before = @results_last
        return @results_dropped if before && before == document
        @results_last = document
        return @results_dropped = nil unless before
        gone = SearchResults.vanished(before, document)
          .select { |section| @notes.find(section.note_id).nil? }
        @results_dropped = if gone.empty?
                             nil
                           else
                             SearchResults::Dropped.new(
                               hits: gone.sum(&.hit_count), notes: gone.size)
                           end
      end

      # One row's text, split so the matched runs can be coloured.
      #
      # The spans arrive disjoint and ascending -- `Search`'s `#merge`
      # guarantees it -- so this is one pass with no sorting and no
      # overlap test, which is the property that makes carrying them
      # on the model worth anything.
      #
      # Character offsets, not bytes, and `String#[]` is char-indexed
      # in Crystal, so the two agree without a conversion. A span past
      # the end of the text is clamped rather than raising: the only
      # way to get one is a document drawn against a note that changed
      # under it, which is a stale view rather than a bug, and it is
      # already reported as one.
      # One row's text, split at the union of its **match** spans and
      # its **token** spans, so a matched run gets its colour and a
      # tag token gets a clickable identity — and a token crossed by a
      # match gets both.
      #
      # ## The token identity rides in `action`, and is never
      # ## registered
      #
      # **This is the part that looks like a bug and is not.** A span
      # carrying `action: "tag:+burl"` has no entry in
      # `#build_actions`, and that is deliberate:
      # `trigger_body_action_at?` is `return false unless action =
      # @actions[name]?`, so an unregistered name fires nothing and
      # falls through to the results click arm, which reads the string
      # itself.
      #
      # It is **a span-carried identity for a click path to
      # interpret, not a verb**, and the reason it is not a verb is
      # `app_tasks.cr:83`: *"There is still no named action per tag,
      # for `build_actions`' reason (an open set that grows as people
      # type)."* Registering one per tag is the thing that comment
      # exists to prevent. Do not "fix" this by adding them.
      #
      # One consequence worth having: `structured_hit_at` already
      # looks for `span.link || span.action`, so the hit test needed
      # no change and the hand cursor turns on over a tag for free.
      #
      # **A second one was claimed here and was false.** This comment
      # said `app_manifest.cr` emits span actions, so a `.rules` could
      # assert `action tag:+burl` on a row and reach the gesture
      # without a pixel coordinate. It does not. The manifest's
      # `action` fields belong to the **shader offer buttons**
      # (`@drawn_shader_offer_buttons`, `@drawn_settings_shader_button`),
      # and `rules.cr` reads no per-span action at all. burl-ca went
      # looking for the field on the strength of this paragraph and
      # correctly could not find it.
      #
      # **#364 built the missing half**, so the claim is true now and
      # was not when it was made. `@body_actions` is recorded in
      # `#draw_structured` beside `@body_drawn` and on its contract --
      # the whole view, not the virtualised rows -- emitted as
      # `body_actions` next to `body_links`, and read by a
      # `body_actions` directive in `rules.cr`.
      #
      # The correction stays rather than being replaced by the good
      # news, because **the same false claim is in a merged commit
      # message where it cannot be fixed.** A reader who finds that
      # message needs somewhere to land: the manifest never emitted
      # span actions until #364, and this is where it started to.
      #
      # What the field asserts is that a token is **there and
      # clickable**, never that clicking it did anything -- the second
      # still needs a click, and the two are different claims. Only
      # the first survives the drawing moving.
      #
      # ## Why the union rather than either alone
      #
      # Splitting on matches alone is what the bug was: the only
      # spans on a results row were the match spans, so the gesture
      # reached exactly the tokens the query had highlighted and
      # `+burl` behaved differently from `@desk,` on one line because
      # of what had been searched for. Splitting on tokens alone
      # would lose the match colouring inside a token. Splitting on
      # both and asking each segment two independent questions is the
      # only version where neither decides the other.
      #
      # A token split in half by a match yields two spans carrying the
      # **same** action, so a click on either half resolves the same
      # token — which is why the identity is on the span rather than
      # inferred from its text, since `+bu` and `rl` are not tokens.
      private def results_runs(row : SearchResults::Row, color : Raylib::Color,
                               size : Int32) : Array(StyledSpan)
        text = row.text
        return [StyledSpan.new(text, color, size)] if row.spans.empty? && row.tokens.empty?

        cuts = [0, text.size]
        row.spans.each { |s| cuts << s.start.clamp(0, text.size) << s.finish.clamp(0, text.size) }
        row.tokens.each { |t| cuts << t.span.start.clamp(0, text.size) << t.span.finish.clamp(0, text.size) }
        cuts.sort!.uniq!

        runs = [] of StyledSpan
        cuts.each_cons_pair do |from, to|
          next if to <= from
          matched = row.spans.any? { |s| s.start <= from && to <= s.finish }
          token = row.tokens.find { |t| t.span.start <= from && to <= t.span.finish }
          runs << StyledSpan.new(text[from...to],
            matched ? Palette.strong : color, size,
            face: matched ? Fonts::Face::Bold : Fonts::Face::Regular,
            action: token.try { |t| "tag:#{t.label}" })
        end
        runs
      end

      # The row a click landed on, or nil.
      #
      # Against `@results_rows`, which `#results_lines` writes on
      # every layout, and on the same `ROW_HEIGHT` grid
      # `#place_structured` places against -- one row of the model is
      # one row of the grid here, because nothing wraps.
      def results_row_at(px : Int32, py : Int32) : SearchResults::Row?
        return nil if py < body_text_top || py >= content_h
        return nil if px < @body_pane_x || px >= @body_pane_x + @body_pane_width
        index = @body_scroll.offset + (py - body_text_top) // ROW_HEIGHT
        @results_rows[index]?
      end

      # Follow a row: open the note it names, at the line it names
      # *now*.
      #
      # Section 11 item 7's click-time re-resolution, and the reason
      # `Search.reresolve` exists. The address carries the text the
      # row was drawn with, so a line that moved since the document
      # ran is found by that text, an ambiguous one falls back to the
      # note's top, and a note that is gone is not navigated to at
      # all.
      #
      # The footer sentence the design asks for is only said when the
      # line actually moved, which is why the answer is compared
      # against the address rather than assumed: re-resolving to the
      # same line is the ordinary case and saying so every time would
      # make the notice meaningless.
      def open_results_row!(row : SearchResults::Row) : Nil
        return unless address = row.address
        line = Burl::Search.reresolve(@notes, address.note_id, address.line, address.text)
        unless line
          @virtual_notice = RESULTS_NOTE_GONE
          return
        end
        @virtual_notice = line == address.line ? nil : RESULTS_LINE_MOVED
        hide_reference!
        navigate_to!(address.note_id)
        # `navigate_to!` returns early when the pane already shows this
        # note, so the sync is unconditional -- `#open_selected_task!`
        # explains why a script needs it.
        sync_body_to_selection!
        return unless @tree.selected_row
        target = line.clamp(0, {@body_editor.line_count - 1, 0}.max)
        return open_results_question!(target) if row.asked?
        @mode = Mode::EditBody
        @body_editor.move_to(RaylibWidgets::TextEditor::Pos.new(target, 0))
        # Plan 2052 S6: a conflict hit opens its line with the card
        # unfolded, the question already in front of the person.
        open_line_conflict_at!(target) if row.conflict
      end

      # A note from the results opened in the editor, as `#open_results_row!`
      # opens one, for a merge started from a results card (TAKEBOTH,
      # app_take_both.cr). False when no note could be selected.
      def open_note_in_editor!(note_id : Int64) : Bool
        @virtual_notice = nil
        hide_reference!
        navigate_to!(note_id)
        sync_body_to_selection!
        return false unless @tree.selected_row
        @mode = Mode::EditBody
        true
      end

      # The questions behind `document`'s question hits, read from each
      # note as it stands now: its body for the title and state, its
      # line ids for when it was asked. Only notes that have a question
      # hit are read.
      private def results_asked(document : Burl::Search::Document) : Hash({Int64, Int32}, SearchResults::Asked)
        found = {} of {Int64, Int32} => SearchResults::Asked
        document.sections.each do |section|
          next unless section.lines.any?(&.reasons.includes?(Burl::Search::Kind::Questions))
          next unless note = @notes.find(section.note_id)
          ids = @notes.blocks.of(note.id).map(&.stable_id)
          found.merge!(SearchResults.asked_of(note.id, note.body, ids))
        end
        found
      end

      # A question result opens in the READING view, scrolled to the
      # question, its heading tinted (plan 369, frame Q6). Not the
      # editor, where a question is raw markdown: its controls are the
      # reading view's.
      #
      # The tint stays until the next key or click (Paul, 2026-11-05:
      # *"Stays until you move"*), so it is state rather than a timer:
      # `@asked_tint` names the line by id, and `#clear_asked_tint!` is
      # called from every action and every click.
      #
      # **Every question landing comes here**: a search result, an Updates
      # row and a bell row (BELLCARET; burl-coordinator's ruling (B),
      # 2026-11-18, after Paul's "when i click a question from the bell the
      # caret should move to that quetion in thate note"). And it puts the
      # READING caret on the heading, by Ctrl+G's `#jump_to_line!`, with the
      # keys: before BELLCARET the heading was scrolled to and tinted but
      # no caret stood on it. A read-only note gets the same caret, since
      # the reading view moves no text.
      private def open_results_question!(target : Int32) : Nil
        # The strip closes too: Q6 draws the note alone, the search still
        # listed (dimmed) under SEARCHES for the next click.
        close_search!
        @mode = Mode::Tree
        return unless line_id = @body_editor.line_id(target)
        @asked_tint = {@body_note_id, line_id}
        land_caret_on_line!(target)
        # Named in the footer where the view cannot show it (one rule with
        # NEXTACTION): the question's title as BurlMd parses it -- the parse
        # the card draws from, so a `{single stale}` cannot leak into the
        # footer (burl-support, re-read of 9bdc48ae).
        announce_unseen_target(target, question_title_at(target), what: "question")
      end

      private def question_title_at(row : Int32) : String
        BurlMd.questions(body_text).find { |q| q.line == row }.try(&.title) || @body_editor.line(row)
      end

      # The caret to the start of buffer row `row`, with the line scrolled
      # to one row below the top: what a click on an item that names a line
      # does -- a question result (above), the TASKS count's "N open" and an
      # ANNOTATIONS row (TASKCARET; Paul, 2026-11-18: "the tasks item in a
      # note should also carry the cursor to the first todo that needs
      # attention when you click on the open lable or nubmer in the context
      # like annotations do").
      #
      # In the reading view it is the reading caret, with the keys; in the
      # editor, the editor's caret, which the draw then keeps in view
      # (`#jump_to_line!` answers both). The scroll comes first, so the
      # jump's own ensure-visible has nothing to do.
      def land_caret_on_line!(row : Int32) : Nil
        if line_id = @body_editor.line_id(row)
          scroll_to_remarked_line!(line_id)
        end
        jump_to_line!(row + 1)
      end

      # The note and heading line a question result was opened at, while
      # its tint is up.
      @asked_tint : {Int64?, String}? = nil

      def clear_asked_tint! : Nil
        @asked_tint = nil
      end

      # The tint behind the opened question's heading rows, in the embed
      # band's blue (frame Q6), under the text. Drawn only while that note
      # is the one shown in the reading view.
      private def draw_asked_tint(lines : Array(StyledLine)) : Nil
        return unless tint = @asked_tint
        return unless tint[0] == @body_note_id && read_caret_lines.same?(lines)
        return unless row = annotation_buffer_row(tint[1])
        from = body_offset_of(RaylibWidgets::TextEditor::Pos.new(row, 0))
        to = from + @body_editor.line(row).size
        read_stops(lines).each_with_index do |stops, index|
          next unless stops.any? { |s| s.offset >= from && s.offset < to }
          next unless y = read_row_y(index)
          Raylib.draw_rectangle(body_text_x - 4, y, body_text_width + 8, ROW_HEIGHT, Palette.embed_band)
          record_region("body.asked_tint", body_text_x - 4, y, body_text_width + 8, ROW_HEIGHT)
        end
      end

      # ASCII, for `task_list.cr`'s reason: the atlas bakes only
      # `Fonts::CODEPOINTS` (`footer.cr` says why burl's strings stay ASCII).
      RESULTS_LINE_MOVED = "line moved - opened where the text is now"
      RESULTS_NOTE_GONE  = "that note is gone"
    end
  end
end
