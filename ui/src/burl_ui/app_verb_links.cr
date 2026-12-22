require "./app"

module Burl
  module UI
    # Plan 430, VERBLINKS (review 2026-11-28; Paul's answers: item 1 VL-A,
    # item 2 yes, item 3 no row). A recipe step that calls one of this
    # notebook's verb notes is drawn apart from a built-in step, follows
    # to its verb like a link, and the context pane lists what a note
    # calls (CALLS) and what calls it (USED BY), at the end of the column
    # (rulings A-C, 2026-10-15; frames VL-02, VL-03, VL-05).
    #
    # Everything here reads one list, `#verb_step_reads`: the steps of the
    # open body that read as exactly one verb (`Recipe.step_reads`). A
    # line no verb reads is in none of it, so CALLS lists only calls that
    # resolve and the body's lint mark is what says a step is broken
    # (item 3).
    class App
      @verb_reads = [] of Burl::Recipe::StepRead
      # The verb-note words of each body row, in buffer columns: row =>
      # [{from, to, verb note id}], one entry per underline run.
      @verb_runs = VerbRuns.new

      # What the frame drew, for the manifest: each verb run's target
      # title and box, and each new section's header and rows.
      getter drawn_body_verbs = [] of DrawnLink
      getter drawn_calls = [] of String
      getter drawn_used_by = [] of String
      getter drawn_fence_calls = [] of String
      @drawn_calls_header : String? = nil
      @drawn_used_by_header : String? = nil
      @drawn_fence_calls_header : String? = nil

      CALLS_LABEL       = "CALLS"
      USED_BY_LABEL     = "USED BY"
      FENCE_CALLS_LABEL = "CALLS - this fence"
      CALLS_MARKER      = "=> "
      BUILT_IN_MARKER   = "= "
      USED_BY_MARKER    = "<= "
      FENCE_LINK_MARKER = "-> "
      BUILT_IN_SUFFIX   = " (built-in)"
      LOCAL_SUFFIX      = " (this note)"

      # The steps of the open body that read as one verb, for a recipe
      # note or a markdown note's fences; empty for any other note. Kept
      # while the note, its text and every recipe-kind note it can call
      # are unchanged (`#recipe_inputs`, the lint's own key).
      def verb_step_reads : Array(Burl::Recipe::StepRead)
        id = @body_note_id
        format = @body_format || ""
        unless id && (format == Burl::Recipe::FORMAT || format == "markdown")
          @recipe_kept.verb_reads_key = nil
          @verb_reads = [] of Burl::Recipe::StepRead
          @verb_runs = VerbRuns.new
          return @verb_reads
        end
        text = @body_editor.text
        key = {id, text.hash, format, recipe_inputs(id)}
        return @verb_reads if key == @recipe_kept.verb_reads_key
        vocabulary = recipe_vocabulary(id, text)
        @recipe_kept.verb_vocab = vocabulary
        @verb_reads = Burl::Recipe.step_reads(text, format, vocabulary, id)
        @verb_runs = verb_runs_of(@verb_reads)
        @recipe_kept.verb_reads_key = key
        @verb_reads
      end

      private def verb_runs_of(reads : Array(Burl::Recipe::StepRead)) : VerbRuns
        runs = VerbRuns.new
        reads.each do |read|
          next unless note = verb_target(read.signature)
          row = read.line - 1
          line = @body_editor.line(row)
          Burl::Recipe.word_runs(line, read.words).each do |(from, to)|
            (runs[row] ||= [] of {Int32, Int32, VerbTarget}) << {from, to, note}
          end
        end
        runs
      end

      # Whether the body draws verb words in the verb ink: always in a
      # recipe note, and in a markdown note only while editing, which is
      # the only view that draws a fence's lines as source. The reading
      # view marks a fence's verb words itself
      # (app_recipe_fence_reading.cr).
      def verb_runs_shown? : Bool
        @body_format == Burl::Recipe::FORMAT || (@body_format == "markdown" && editing_body?)
      end

      # The verb words of the whole body, for one frame to draw from. Asked
      # once before the rows and not for each of them: `#verb_step_reads`
      # joins and hashes the note to know whether its answer still holds.
      def frame_verb_runs : VerbRuns
        return NO_VERB_RUNS unless verb_runs_shown?
        verb_step_reads
        @verb_runs
      end

      # Splits a row's token runs where a verb run starts and stops, and
      # gives the verb's columns the `:verb` kind. `kind_runs` are in the
      # wrapped segment's display columns; the verb runs are in buffer
      # columns, so each edge goes through `#display_pos`, as the caret
      # does.
      def overlay_verb_runs(kind_runs : Array({Int32, Int32, Symbol}),
                            wl : RaylibWidgets::TextEditor::WrappedLine,
                            frame : VerbRuns) : Array({Int32, Int32, Symbol})
        verbs = frame[wl.logical_row]? || return kind_runs
        cut_runs(kind_runs, wl, verbs.map { |(from, to, _)| {from, to} }, :verb)
      end

      # `kind_runs` with the buffer columns `columns`, in order, given `ink`.
      private def cut_runs(kind_runs : Array({Int32, Int32, Symbol}), wl : RaylibWidgets::TextEditor::WrappedLine,
                           columns : Array({Int32, Int32}), ink : Symbol) : Array({Int32, Int32, Symbol})
        return kind_runs if columns.empty?
        seg_start = wl.start_col
        seg_end = seg_start + wl.text.size
        cuts = columns.compact_map do |(from, to)|
          a = display_pos(RaylibWidgets::TextEditor::Pos.new(wl.logical_row, from)).col
          b = display_pos(RaylibWidgets::TextEditor::Pos.new(wl.logical_row, to)).col
          a = {a, seg_start}.max
          b = {b, seg_end}.min
          {a - seg_start, b - seg_start} if b > a
        end
        return kind_runs if cuts.empty?
        out = [] of {Int32, Int32, Symbol}
        kind_runs.each do |(from, to, kind)|
          at = from
          cuts.each do |(a, b)|
            next if b <= at || a >= to
            out << {at, a, kind} if a > at
            out << { {a, at}.max, {b, to}.min, ink }
            at = {b, to}.min
          end
          out << {at, to, kind} if at < to
        end
        out
      end

      # Under a run of a verb's words, the dotted rule in the run's own
      # ink, so the words read as something to follow (item 1, frame
      # VL-A: "a dotted underline"); and the run recorded for the
      # manifest with the verb note a click on it opens (item 2). `from`
      # is the run's column in the wrapped segment `wl`. Every run of the
      # body passes through here and only a `:verb` one draws, so the
      # body's run loop carries no branch for it (ameba's complexity cap
      # on `#draw_body_pane`).
      private def draw_verb_rule(wl : RaylibWidgets::TextEditor::WrappedLine, from : Int32,
                                 text : String, x : Int32, y : Int32,
                                 color : Raylib::Color, face : Fonts::Face, kind : Symbol?) : Nil
        return unless kind == :verb
        at = buffer_pos(RaylibWidgets::TextEditor::Pos.new(wl.logical_row, wl.start_col + from))
        # `@verb_runs` is the frame's own here: `#frame_verb_runs` read it.
        return unless verb = verb_in(@verb_runs, at.row, at.col)
        rule_verb_words(verb, x, y, measure_text(text, @settings.font_size, face), color)
      end

      # The dotted rule under a run of a verb's words, and its record.
      private def rule_verb_words(verb : VerbTarget, x : Int32, y : Int32, w : Int32, color : Raylib::Color) : Nil
        LinkRule.dots(x, w).each do |(dx, dw)|
          Raylib.draw_rectangle(dx, y + {@settings.font_size, ROW_HEIGHT - 2}.min, dw, 1, color)
        end
        @drawn_body_verbs << DrawnLink.new(target: verb_label(verb), x: x, y: y, w: w, h: ROW_HEIGHT)
      end

      # The verb note whose words cover buffer column `col` of `row`.
      def verb_note_at(row : Int32, col : Int32) : VerbTarget?
        verb_in(frame_verb_runs, row, col)
      end

      private def verb_in(runs : VerbRuns, row : Int32, col : Int32) : VerbTarget?
        runs[row]?.try(&.find { |(from, to, _)| col >= from && col < to }).try(&.[2])
      end

      # Item 2 (Paul: "Yes"): the verb's words follow to its note, as a
      # link does. `#navigate_to!` pushes the Alt+Left history.
      def follow_verb_at?(row : Int32, col : Int32) : Bool
        return false unless target = verb_note_at(row, col)
        follow_verb!(target)
        true
      end

      # A verb written in this note, after its recipe: its `Verb:` line and
      # the words a step calls it by (ADR-0064, section 1).
      record LocalVerb, line : Int32, label : String

      # Where a step's verb words lead: a verb note, by id, or a verb in
      # this note, by its line.
      alias VerbTarget = Int64 | LocalVerb

      # The verb words of each body row, as `@verb_runs` keeps them.
      alias VerbRuns = Hash(Int32, Array({Int32, Int32, VerbTarget}))

      NO_VERB_RUNS = VerbRuns.new

      private def verb_target(sig : BurlRecipe::Signature) : VerbTarget?
        case sig.origin
        in .local?    then LocalVerb.new(sig.line, sig.label)
        in .notebook? then sig.burl_own? ? nil : sig.note_id
        in .built_in? then nil
        end
      end

      # Following a verb note opens it; following one of this note's own
      # verbs moves the caret to its `Verb:` line, so it never leaves the
      # note (Paul, REVIEW 2114 item 1). A recipe note has no reading caret,
      # so the caret is the editor's, opened there as following a link to a
      # line opens it (`#edit_at_line!`).
      def follow_verb!(target : VerbTarget) : Nil
        case target
        in Int64     then navigate_to!(target)
        in LocalVerb then edit_at_line!(target.line - 1)
        end
      end

      def verb_label(target : VerbTarget) : String
        case target
        in Int64     then verb_title(target)
        in LocalVerb then target.label + LOCAL_SUFFIX
        end
      end

      # The verb note under the pointer, or nil. A markdown note's reading
      # view marks a fence's verb words in the pieces it draws.
      def verb_note_at_point(px : Int32, py : Int32) : VerbTarget?
        return nil unless in_body_pane?(px, py)
        if lines = structured_body_lines
          return recipe_fence_note? ? fence_verb_at(lines, px, py) : nil
        end
        return nil unless pos = body_position_at(px, py)
        verb_note_at(pos.row, pos.col)
      end

      def follow_verb_at_point?(px : Int32, py : Int32) : Bool
        return false unless target = verb_note_at_point(px, py)
        follow_verb!(target)
        true
      end

      def verb_title(id : Int64) : String
        @recipe_kept.verb_vocab.try(&.verb_notes[id]?.try(&.title)) || @notes.find(id).try(&.title) || "note #{id}"
      end

      # --- the context pane's sections ---------------------------------

      # CALLS and USED BY on every recipe note, recipe or verb (ruling B:
      # a recipe shows USED BY with "(none)").
      def calls_sections_visible? : Bool
        !@body_note_id.nil? && @body_format == Burl::Recipe::FORMAT
      end

      # The recipe fence the editing caret is in, as its first and last
      # note rows (0-based), or nil. Ruling C: a fence's links show only
      # while the caret is in that fence.
      def caret_fence_rows : {Int32, Int32}?
        return nil unless @body_note_id && @body_format == "markdown" && editing_body?
        row = @body_editor.cursor.row
        Burl::Recipe.fences(@body_editor.text).each do |doc|
          first = doc.first - 1
          last = first + doc.lines.size - 1
          return {first, last} if row >= first && row <= last
        end
        nil
      end

      def fence_calls_visible? : Bool
        !caret_fence_rows.nil?
      end

      # CALLS' rows: each verb note it calls, then each of this note's own
      # verbs it calls, then each built-in, in first-use order (frame VL-02;
      # rl2-02, REVIEW 2114 item 1). The verb rows come first, in the verb
      # ink, and are the ones a click follows, so their count is returned.
      def calls_rows : {Array(String), Array(String), Int32}
        list = Burl::Recipe.call_list(own_step_reads)
        titles = list.verbs.map { |id| CALLS_MARKER + verb_title(id) } +
                 list.locals.map { |s| CALLS_MARKER + s.label + LOCAL_SUFFIX } +
                 list.built_ins.map { |p| BUILT_IN_MARKER + built_in_label(p) }
        suffixes = (list.verbs.size + list.locals.size).times.map { "" }.to_a + list.built_ins.map { BUILT_IN_SUFFIX }
        {titles, suffixes, list.verbs.size + list.locals.size}
      end

      # A built-in's row in CALLS: its words, "Rename"; burl's own verbs by
      # their title, "Add rows", not "Add rows to" (frame rl8-17's
      # "= Move (built-in)").
      private def built_in_label(sig : BurlRecipe::Signature) : String
        sig.burl_own? ? sig.name : sig.label
      end

      # Where each of CALLS' verb rows leads, in row order.
      def calls_targets : Array(VerbTarget)
        list = Burl::Recipe.call_list(own_step_reads)
        list.verbs.map(&.as(VerbTarget)) + list.locals.map { |s| LocalVerb.new(s.line, s.label).as(VerbTarget) }
      end

      # The steps the note itself runs: every step but those inside one of
      # its private verbs, whose own calls are that verb's business. So a
      # recipe's CALLS lists what its steps call, and a private verb it
      # calls appears once, as "(this note)" (frame rl2-02).
      private def own_step_reads : Array(Burl::Recipe::StepRead)
        reads = verb_step_reads
        parsed = BurlRecipe::Parser.note(@body_editor.text)
        private_blocks = BurlRecipe::Vocabulary.private_clauses(parsed, "", @body_note_id).map(&.line).to_set
        return reads if private_blocks.empty?
        reads.reject { |read| private_blocks.includes?(read.block) }
      end

      @used_by = [] of {Note, Bool}

      # Every recipe and verb note that calls the open one (frame VL-03),
      # kept while no recipe-kind note has changed. A recipe has none.
      def used_by : Array({Note, Bool})
        id = @body_note_id
        return [] of {Note, Bool} unless id && calls_sections_visible?
        key = {id, recipe_inputs(id)}
        return @used_by if key == @recipe_kept.used_by_key
        verb_step_reads
        @used_by = if Burl::Recipe.verb_body?(@body_editor.text) && (vocabulary = @recipe_kept.verb_vocab)
                     Burl::Recipe.callers(@notes, vocabulary, id)
                   else
                     [] of {Note, Bool}
                   end
        @recipe_kept.used_by_key = key
        @used_by
      end

      def used_by_rows : Array(String)
        used_by.map { |(note, verb)| "#{USED_BY_MARKER}#{note.title} (#{verb ? "verb" : "recipe"})" }
      end

      # The fence's rows: its verb calls and built-ins as CALLS draws
      # them, then each note its lines link to, `-> Inbox (note)`
      # (frame VL-05). Links that resolve to nothing are left out.
      def fence_calls_rows : {Array(String), Array(String), Array(Int64?), Int32}
        titles = [] of String
        suffixes = [] of String
        targets = [] of Int64?
        return {titles, suffixes, targets, 0} unless rows = caret_fence_rows
        reads = verb_step_reads.select { |r| r.line - 1 >= rows[0] && r.line - 1 <= rows[1] }
        list = Burl::Recipe.call_list(reads)
        list.verbs.each do |id|
          titles << CALLS_MARKER + verb_title(id)
          suffixes << ""
          targets << id
        end
        list.built_ins.each do |phrase|
          titles << BUILT_IN_MARKER + built_in_label(phrase)
          suffixes << BUILT_IN_SUFFIX
          targets << nil
        end
        seen = Set(Int64).new
        (rows[0]..rows[1]).each do |row|
          Burl::WikiLinks.extract(@body_editor.line(row)).each do |ref|
            next if ref.transclude
            next unless id = @notes.resolve_ref(ref)
            next unless seen.add?(id)
            titles << FENCE_LINK_MARKER + (@notes.find(id).try(&.title) || ref.target)
            suffixes << " (note)"
            targets << id
          end
        end
        {titles, suffixes, targets, list.verbs.size}
      end

      def calls_section : ContextSection
        titles, _, verbs = calls_rows
        context_section("context.calls", CALLS_LABEL, titles.size, count: verbs)
      end

      def used_by_section : ContextSection
        context_section("context.used_by", USED_BY_LABEL, used_by.size,
          bound: context_row_bound("context.used_by"))
      end

      def fence_calls_section : ContextSection
        titles, _, _, verbs = fence_calls_rows
        context_section("context.fence_calls", FENCE_CALLS_LABEL, titles.size, count: verbs)
      end

      # Where the new sections start: after TASKS when it is drawn,
      # otherwise in the slot TASKS would take.
      def context_after_tasks_top : Int32
        top = context_tasks_top
        tasks_section_visible? ? top + context_tasks_height + CONTEXT_SECTION_GAP : top
      end

      def context_calls_top : Int32
        context_after_tasks_top
      end

      def context_used_by_top : Int32
        context_calls_top + calls_section.height(ROW_HEIGHT) + CONTEXT_SECTION_GAP
      end

      def context_fence_calls_top : Int32
        context_after_tasks_top
      end

      # Where the column's content ends, these sections included.
      def context_calls_bottom : Int32?
        if calls_sections_visible?
          context_used_by_top + used_by_section.height(ROW_HEIGHT)
        elsif fence_calls_visible?
          context_fence_calls_top + fence_calls_section.height(ROW_HEIGHT)
        end
      end

      # Called first in `#draw_context_pane`, which returns early on a
      # frame with no note open, so a section the last frame drew is not
      # reported for this one.
      def forget_drawn_calls! : Nil
        @drawn_calls.clear
        @drawn_used_by.clear
        @drawn_fence_calls.clear
        @drawn_calls_header = @drawn_used_by_header = @drawn_fence_calls_header = nil
      end

      private def draw_calls_sections(x : Int32) : Nil
        forget_drawn_calls!
        if calls_sections_visible?
          titles, suffixes, verbs = calls_rows
          inks = titles.map_with_index { |_, i| i < verbs ? Palette.verb : context_section_color }
          calls = calls_section
          @drawn_calls_header = calls.header_text
          draw_context_section(x, context_calls_top, calls, titles, "",
            record: @drawn_calls, suffixes: suffixes, row_inks: inks)
          users = used_by_section
          @drawn_used_by_header = users.header_text
          draw_context_section(x, context_used_by_top, users, used_by_rows, "",
            record: @drawn_used_by)
        elsif fence_calls_visible?
          titles, suffixes, targets, verbs = fence_calls_rows
          # A verb row in the verb ink, a built-in dimmed, a note link in
          # the column's text ink, as LINKS OUT draws one.
          inks = targets.map_with_index do |target, i|
            i < verbs ? Palette.verb : (target.nil? ? context_section_color : nil)
          end
          fence = fence_calls_section
          @drawn_fence_calls_header = fence.header_text
          draw_context_section(x, context_fence_calls_top, fence, titles, "",
            record: @drawn_fence_calls, suffixes: suffixes, row_inks: inks)
        end
      end

      # A click on a CALLS, USED BY or fence row: a verb note or a linked
      # note opens; a built-in row has no note behind it and does
      # nothing (ruling A).
      def handle_calls_click?(px : Int32, py : Int32) : Bool
        if calls_sections_visible?
          targets = calls_targets
          if index = context_list_row_at(context_calls_top, calls_rows[0].size, px, py)
            return true if calls_section.collapsed?
            if target = targets[index]?
              follow_verb!(target)
            end
            return true
          end
          callers = used_by
          if index = context_list_row_at(context_used_by_top, callers.size, px, py)
            return true if used_by_section.collapsed? || index >= used_by_section.shown_rows
            navigate_to!(callers[index][0].id)
            return true
          end
        elsif fence_calls_visible?
          _, _, targets, _ = fence_calls_rows
          if index = context_list_row_at(context_fence_calls_top, targets.size, px, py)
            return true if fence_calls_section.collapsed?
            if id = targets[index]?
              navigate_to!(id)
            end
            return true
          end
        end
        false
      end

      # The rows (0-based) inside a markdown body's recipe fences.
      private def fenced_rows(text : String) : Set(Int32)
        fenced = Set(Int32).new
        return fenced unless @body_format == "markdown"
        Burl::Recipe.fences(text).each { |doc| (0...doc.lines.size).each { |i| fenced << doc.first - 1 + i } }
        fenced
      end

      # `text` with every recipe fence's lines emptied, so the links
      # counted from it are the prose's alone (ruling C, for the dangling
      # rows of LINKS OUT).
      def text_outside_fences(text : String) : String
        fenced = fenced_rows(text)
        return text if fenced.empty?
        text.split('\n').map_with_index { |line, row| fenced.includes?(row) ? "" : line }.join('\n')
      end

      # Ruling C: a fence's note links are not LINKS OUT's. A note that
      # is also linked from outside every fence stays.
      #
      # Asked once a pass by `#refresh_links_out`, so it is memoised on what
      # it reads (plan 1509 IDLEUPDATE): the buffer's lines by identity
      # (`BodyMemo`); the `linked` array by identity, held so it cannot be
      # freed and its address reused (`Fingerprint`; `ContextMemo` hands
      # back the same one while nothing changed); the note and its format;
      # and the file, through `@db_data_version` for another writer and
      # `Database#commits` for this window's own, since `resolve_ref` reads
      # titles. Unmemoised, it built and re-parsed the whole body every
      # pass: about a third of an idle pass with a 730-line note open.
      def without_fence_only_links(linked : Array(Note)) : Array(Note)
        key = {RaylibWidgets::Fingerprint.of(linked), @body_note_id, @body_format, @db_data_version, @db.commits}
        @fence_links_memo.get(@body_editor, key) { |_lines| fence_links_filtered(linked) }
      end

      @fence_links_memo = RaylibWidgets::BodyMemo(Array(Note), {RaylibWidgets::Fingerprint(Note), Int64?, String?, Int64, Int64}).new

      private def fence_links_filtered(linked : Array(Note)) : Array(Note)
        text = @body_editor.text
        fenced = fenced_rows(text)
        return linked if fenced.empty?
        outside = Set(Int64).new
        text.split('\n').each_with_index do |line, row|
          next if fenced.includes?(row)
          Burl::WikiLinks.extract(line).each do |ref|
            if id = @notes.resolve_ref(ref)
              outside << id
            end
          end
        end
        inside = Set(Int64).new
        fenced.each do |row|
          Burl::WikiLinks.extract(@body_editor.line(row)).each do |ref|
            if id = @notes.resolve_ref(ref)
              inside << id
            end
          end
        end
        linked.reject { |note| inside.includes?(note.id) && !outside.includes?(note.id) }
      end
    end
  end
end
