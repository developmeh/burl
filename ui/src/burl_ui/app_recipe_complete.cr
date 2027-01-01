require "./app"
require "./app_recipe_lint"
require "./app_recipe_complete_draw"
require "./app_recipe_hover"

module Burl
  module UI
    # The recipe completer (plan 430 slice 2; review 1483 items 1-5, frames
    # auto-name, auto-slot, auto-fence, auto-no-match, auto-many-ruled,
    # auto-same-step, auto-same-slot).
    #
    # While a step is typed in a recipe note, or inside a markdown note's
    # ```recipe fence, a list opens under it: the verbs the typed words can
    # be, this notebook's first, each with its doc under the rows. Accepting
    # one writes the phrase up to its first slot and moves to that slot,
    # where the list offers values of the slot's kind -- the recipe's own
    # bindings first, then notes for a note slot, the date words for a date
    # slot -- and filling it moves to the next. Nothing typed in a note's
    # prose opens it.
    #
    # Like the `[[` link picker it is a sub-state of `EditBody`, not a mode:
    # it owns Up, Down, Enter, Tab and Escape while it is open, and every
    # other key reaches the editor. While a slot is being filled it owns
    # `[[` too, so the link picker stays shut (auto-slot draws this list
    # after `[[`, not the picker). The one hook is `#sync_recipe_complete!`
    # at the end of an editing frame.
    @[Part("window")]
    class App
      enum RecipeCompleteStage
        Step
        Slot
      end

      # A value row in a slot: what is drawn, the detail on its right, and
      # what Enter writes.
      # A create row (`create` the title to make) writes the new note's link.
      record RecipeValueRow, text : String, detail : String, insert : String, create : String? = nil

      @rc_open : Bool = false
      @rc_stage : RecipeCompleteStage = RecipeCompleteStage::Step
      @rc_row : Int32 = 0
      # Where the step's text (Step) or the slot's value (Slot) starts.
      @rc_start : Int32 = 0
      # Where the step itself starts on its line, in either stage: what an
      # Escape is remembered by, so the step stage does not reopen on the
      # half-filled line a slot's Escape left (found on a real display).
      @rc_step : Int32 = 0
      @rc_query : String = ""
      @rc_offers = [] of Burl::Recipe::Complete::Offer
      @rc_values = [] of RecipeValueRow
      @rc_selected : Int32 = 0
      @rc_scroll : RaylibWidgets::Scrollbar = RaylibWidgets::Scrollbar.new
      # The phrase being filled and which of its slots, in Slot.
      @rc_phrase : BurlRecipe::Signature? = nil
      @rc_slot : Int32 = 0
      # `{row, start}` Escape dismissed, so typing on does not reopen it.
      @rc_dismissed : {Int32, Int32}? = nil
      # The list was opened on a written line by Ctrl+Space (RL8 unit 7): it
      # stays while the caret stays on that line, and Enter replaces the
      # line's step rather than the words typed.
      @rc_reopened : Bool = false
      # The note the list was opened on. Its rows and its anchor are rows
      # of that note's text.
      @rc_note : Int64? = nil

      # Whether the list is open: opened, on the note shown, while that note
      # is in the editor itself (`EditBody` alone: a line conflict rewrites
      # lines with no sync, burl-support2's R2). `@rc_open` alone is not
      # that (plan 430, BUG UPCRASH,
      # note 1550): only `#sync_recipe_complete!` clears it, and that runs
      # in editing frames, so leaving the editor with the list open left
      # it set. Opening another note then drew it against that note's
      # text, and `#recipe_complete_anchor` read a row the note did not
      # have -- an IndexError, found by recipe-verb-changed's script (paste
      # a verb note's last line, Esc, up to a shorter note). Every reader
      # asks this, so a list left set by a note no longer edited is not
      # drawn, reported or acted on, and the next editing frame syncs it.
      def recipe_complete_open? : Bool
        @rc_open && @mode == Mode::EditBody && @rc_note == @body_note_id
      end

      # Whether a slot is being filled, which is when `[[` is this list's
      # and not the link picker's.
      def recipe_slot_active? : Bool
        recipe_complete_open? && @rc_stage.slot?
      end

      # **The one hook**, called at the end of every editing frame before
      # the link picker's: is the caret where a step or a slot is being
      # typed, and what has been typed?
      def sync_recipe_complete! : Nil
        id = @body_note_id
        format = @body_format || ""
        return close_recipe_complete! unless id
        # One caret and no selection, as the link picker asks: a completion
        # has one place to write.
        if (format != Burl::Recipe::FORMAT && format != "markdown") ||
           @body_editor.cursors.size != 1 || @body_editor.selecting?
          return close_recipe_complete!
        end
        cursor = @body_editor.cursor
        if recipe_slot_active?
          return sync_recipe_slot(id, cursor)
        end
        sync_recipe_step(id, format, cursor)
      end

      private def sync_recipe_step(id : Int64, format : String, cursor : RaylibWidgets::TextEditor::Pos) : Nil
        if @rc_reopened
          return refresh_reopened!(id, format, cursor) if @rc_open && @rc_stage.step? && cursor.row == @rc_row
          close_recipe_complete!
        end
        line = @body_editor.line(cursor.row)
        text = @body_editor.text
        before = line[0, cursor.col]
        typed = before.lstrip
        # A leading Given, When, Then or And is no part of the step (plan
        # 430, Paul, 2026-11-28), so what is offered is for the words after it.
        if keyword = BurlRecipe::Steps.keyword_prefix(typed)
          typed = typed[keyword..]
        end
        start = before.size - typed.size
        return if cursor.col == line.size && recipe_step_line?(cursor.row) && offer_or_skip!(id, cursor, typed, start)
        # A step being typed: the caret at the line's end, words typed, no
        # link or quote begun (those are a slot's), and not a schedule.
        typing = cursor.col == line.size && !typed.empty? && !typed.includes?("[[") && !typed.includes?('"') &&
                 !typed.starts_with?(Burl::Recipe::Schedule::WORD) &&
                 recipe_step_line?(cursor.row)
        unless typing
          @rc_dismissed = nil
          return close_recipe_complete!
        end
        return if @rc_dismissed == {cursor.row, start}
        vocabulary = recipe_vocabulary(id, text)
        return close_recipe_complete! if Burl::Recipe::Complete.reads_as_step?(typed, vocabulary)
        return if @rc_open && @rc_stage.step? && @rc_row == cursor.row && @rc_query == typed
        @rc_open = true
        @rc_note = @body_note_id
        @rc_stage = RecipeCompleteStage::Step
        @rc_row, @rc_start, @rc_step, @rc_query = cursor.row, start, start, typed
        # A recipe note offers its own verbs too (REVIEW 2127); a fence has none.
        @rc_offers = if format == Burl::Recipe::FORMAT
                       Burl::Recipe::Complete.steps(typed, vocabulary, text, cursor.row, id)
                     else
                       Burl::Recipe::Complete.steps(typed, vocabulary)
                     end
        reset_recipe_selection!
      end

      # `or` typed after a step that can skip offers `or skip` (note 2943).
      # True when the list is that one row.
      private def offer_or_skip!(id : Int64, cursor : RaylibWidgets::TextEditor::Pos, typed : String, start : Int32) : Bool
        found = Burl::Recipe::Complete.or_skip(typed, recipe_vocabulary(id, @body_editor.text)) || return false
        at = start + found[0]
        return true if @rc_dismissed == {cursor.row, at}
        @rc_open = true
        @rc_note = @body_note_id
        @rc_stage = RecipeCompleteStage::Step
        @rc_row, @rc_start, @rc_step, @rc_query = cursor.row, at, at, typed
        @rc_offers = [found[1]]
        reset_recipe_selection!
        true
      end

      private def sync_recipe_slot(id : Int64, cursor : RaylibWidgets::TextEditor::Pos) : Nil
        if cursor.row != @rc_row || cursor.col < @rc_start
          return close_recipe_complete!
        end
        typed = @body_editor.line(cursor.row)[@rc_start...cursor.col]
        query = typed.lchop("[[")
        return if query == @rc_query && !@rc_values.empty?
        @rc_query = query
        @rc_values = recipe_slot_values(id, query)
        reset_recipe_selection!
      end

      private def reset_recipe_selection! : Nil
        @rc_selected = @rc_stage.step? ? (@rc_offers.index { |o| !o.shadowed } || 0) : 0
        @rc_scroll.scroll_to(0)
      end

      # Closes the list when the editor it belongs to is no longer open
      # (BUG UPCRASH). Called where the editor is left and at the start of
      # every frame's update, so no list survives a leave by any path, and
      # nothing is left for a re-entry to draw from a stale row. The editor
      # is `EditBody` itself: in a line conflict or the spell menu over it
      # the list closes too, and the caret re-derives it on the next
      # editing frame (burl-support2's R2).
      private def close_stale_recipe_complete! : Nil
        close_recipe_complete! if @rc_open && @mode != Mode::EditBody
      end

      # Whether the list's row is a row of the text in the editor now, and
      # if not, closes the list (BUG UPCRASH's last line of defence,
      # burl-coordinator). Every reader that indexes the editor by
      # `@rc_row` asks this first, so a route nobody has found that changes
      # the text under an open list closes the list instead of raising.
      private def recipe_complete_row_in_range? : Bool
        return true if @rc_row < @body_editor.line_count
        close_recipe_complete!
        false
      end

      private def close_recipe_complete! : Nil
        @rc_open = false
        @rc_reopened = false
        @rc_phrase = nil
        @rc_offers = [] of Burl::Recipe::Complete::Offer
        @rc_values = [] of RecipeValueRow
        @rc_query = ""
      end

      private def dismiss_recipe_complete! : Nil
        @rc_dismissed = {@rc_row, @rc_step}
        close_recipe_complete!
      end

      # The slot being filled.
      def recipe_current_slot : Burl::Verbs::Slot?
        @rc_phrase.try(&.slots[@rc_slot]?)
      end

      # Values for the current slot that start with `query`: the bindings
      # of its kind first, then, for a note slot, notes as the link picker
      # finds them, each labelled a verb note or a note (item 5); for a
      # date slot, the date words.
      private def recipe_slot_values(id : Int64, query : String) : Array(RecipeValueRow)
        slot = recipe_current_slot || return [] of RecipeValueRow
        text = @body_editor.text
        vocabulary = recipe_vocabulary(id, text)
        rows = Burl::Recipe::Complete.bindings(text, @body_format || "", @rc_row, vocabulary, id)
          .select { |name, b| b.kind == slot.kind && name.starts_with?(query) }
          .map { |name, b| RecipeValueRow.new(name, "binding  #{b.kind.to_s.downcase}  line #{b.line}", name) }
        case slot.kind
        when .note?
          results = LinkPicker.run(@notes, @tree.items, query)
          results.candidates.each do |c|
            verb = vocabulary.verb_notes.has_key?(c.id) ? "verb note" : "note"
            rows << RecipeValueRow.new(c.title, "#{verb}  #{c.path.empty? ? "(top level)" : c.path}",
              LinkPicker.insertion(c))
          end
          # Create-on-miss, as the link picker offers it and auto-same-slot
          # draws it: the new note is a child of this one, as there.
          if title = results.create_title
            rows << RecipeValueRow.new(%(Create note "#{title}"), "", "", title)
          end
        when .date?
          BurlRecipe::Linter::DATE_WORDS.each do |word|
            rows << RecipeValueRow.new("{#{word}}", "date", %("{#{word}}")) if word.starts_with?(query.lchop('{'))
          end
        end
        rows
      end

      # --- input -----------------------------------------------------------

      private def update_recipe_complete : Nil
        # One arm, each key ending the frame (`Keys::DefaultRows.dialogs`).
        return if dispatch_keys(Keys::Chain::RecipeCompleteCommit) { |row| fire!(row); true }
        # A click on a row chooses it, as the link picker's do, against the
        # box as last drawn.
        if Raylib::MouseButton::Left.pressed? && (index = recipe_row_at(Raylib.get_mouse_x, Raylib.get_mouse_y))
          return recipe_click_row!(index)
        end
        update_edit_body
      end

      # A click on row `index`: it is chosen and inserted, as Enter does. A
      # shadowed verb note is listed, never inserted (REVIEW 2127 item 2),
      # so a click on it does nothing.
      def recipe_click_row!(index : Int32) : Nil
        return if recipe_offer_shadowed?(index)
        @rc_selected = index
        as_typed { @actions["recipe-complete-accept"].call }
      end

      # A scripted press at (`px`, `py`) on the list, through the same hit
      # test a real press takes against the box as last drawn, so a render
      # scenario covers a row click (plan 430 backlog (k)). It needs a frame
      # drawn first: write it after `frame:<n>`. A press that reaches no
      # row raises, since a scenario named for a click would otherwise
      # photograph the list unchanged.
      def recipe_scripted_click!(px : Int32, py : Int32) : Nil
        raise "recipe-complete-click: the list is not open" unless recipe_complete_open?
        index = recipe_row_at(px, py) ||
                raise "recipe-complete-click: (#{px}, #{py}) is on no row of the list as last drawn; is it after frame:<n>?"
        recipe_click_row!(index)
      end

      # The box's rows as last drawn: left, the first row's top, width and
      # how many rows show. Set by the draw (app_recipe_complete_draw.cr).
      @rc_box : {Int32, Int32, Int32, Int32} = {0, 0, 0, 0}

      private def remember_recipe_box(x : Int32, rows_top : Int32, w : Int32, visible : Int32) : Nil
        @rc_box = {x, rows_top, w, visible}
      end

      # The row under (`px`, `py`), or nil.
      private def recipe_row_at(px : Int32, py : Int32) : Int32?
        x, top, w, visible = @rc_box
        return nil unless px >= x && px < x + w && py >= top && py < top + visible * ROW_HEIGHT
        index = @rc_scroll.offset + (py - top) // ROW_HEIGHT
        count = @rc_stage.step? ? @rc_offers.size : @rc_values.size
        index < count ? index : nil
      end

      # Create-on-miss: a child of the note being written, as the link
      # picker makes one, and the link to it.
      private def create_recipe_note(title : String) : String?
        parent_id = @body_note_id || return nil
        flush_body! if @body_autosaver.dirty?
        note = @ctl.create_child_of(parent_id, title) || return nil
        @tail_autosaver.edited
        LinkPicker.insertion(LinkPicker::Candidate.new(id: note.id, title: note.title,
          stable_id: note.stable_id, path: "", archived: false))
      end

      private def move_recipe_selection(delta : Int32) : Nil
        return unless recipe_complete_open? && recipe_complete_row_in_range?
        @rc_scroll.follow!
        count = @rc_stage.step? ? @rc_offers.size : @rc_values.size
        target = stepped_selection(@rc_selected, delta, count)
        # Up and Down step over a shadowed verb note. When only shadowed rows
        # lie that way, the selection stays where it was.
        while recipe_offer_shadowed?(target)
          further = stepped_selection(target, delta, count)
          target = further == target ? @rc_selected : further
          break if target == @rc_selected
        end
        @rc_selected = target
      end

      # Whether row `index` of the step list is a public verb note this note
      # shadows: drawn dimmed, and nothing picks it.
      private def recipe_offer_shadowed?(index : Int32) : Bool
        @rc_stage.step? && !!@rc_offers[index]?.try(&.shadowed)
      end

      # Enter: at a step, the selected verb's words up to its first slot,
      # then that slot; in a slot, the selected value, then the next slot.
      # With nothing to accept (the no-match row) Enter is the editor's.
      def accept_recipe_complete! : Nil
        return unless recipe_complete_open? && recipe_complete_row_in_range?
        if @rc_stage.step?
          offer = @rc_offers[@rc_selected]? || return close_and_newline!
          return if offer.shadowed
          return replace_reopened_step!(offer.signature) if @rc_reopened
          replace_recipe_text!(@rc_start, offer.signature.elements.take_while(&.is_a?(String)).join(" "))
          enter_recipe_slot!(offer.signature, 0)
        else
          row = @rc_values[@rc_selected]? || return finish_recipe_slot!
          value = (title = row.create) ? create_recipe_note(title) : row.insert
          return recipe_next_slot! unless value
          replace_recipe_text!(@rc_start, value)
          recipe_next_slot!
        end
      end

      # Tab: in a slot, keep what was typed and go to the next slot; at a
      # step, the same as Enter.
      def tab_recipe_complete! : Nil
        return unless recipe_complete_open? && recipe_complete_row_in_range?
        # An unmatched step has nothing to insert, and Tab is no newline; it
        # puts the list away as Escape does, or the next frame reopens it.
        return dismiss_recipe_complete! if @rc_stage.step? && @rc_offers.empty?
        return accept_recipe_complete! if @rc_stage.step?
        recipe_next_slot!
      end

      # Enter in a slot with nothing offered: what was typed stands. At the
      # last slot the step is finished and the Enter is the editor's too, as
      # it is anywhere a list has nothing to take it.
      private def finish_recipe_slot! : Nil
        last = (phrase = @rc_phrase) && @rc_slot + 1 >= phrase.slots.size
        recipe_next_slot!
        return unless last
        @body_editor.insert_text("\n")
        @body_autosaver.edited
      end

      private def close_and_newline! : Nil
        close_recipe_complete!
        @body_editor.insert_text("\n")
        @body_autosaver.edited
      end

      private def enter_recipe_slot!(phrase : BurlRecipe::Signature, slot : Int32, space : Bool = true) : Nil
        if phrase.slots.empty?
          return close_recipe_complete!
        end
        insert_recipe_text!(" ") if space
        @rc_open = true
        @rc_note = @body_note_id
        @rc_stage = RecipeCompleteStage::Slot
        @rc_phrase = phrase
        @rc_slot = slot
        @rc_row = @body_editor.cursor.row
        @rc_start = @body_editor.cursor.col
        @rc_query = ""
        @rc_values = recipe_slot_values(@body_note_id || 0_i64, "")
        reset_recipe_selection!
      end

      # After slot `@rc_slot`: the literal words up to the next slot and
      # that slot, or the phrase's last words and the list closed.
      private def recipe_next_slot! : Nil
        phrase = @rc_phrase || return close_recipe_complete!
        slots_seen = 0
        words = [] of String
        phrase.elements.each do |element|
          if element.is_a?(Burl::Verbs::Slot)
            slots_seen += 1
            break if slots_seen > @rc_slot + 1
          elsif slots_seen == @rc_slot + 1
            words << element
          end
        end
        insert_recipe_text!(" " + words.join(" ")) unless words.empty?
        if @rc_slot + 1 < phrase.slots.size
          enter_recipe_slot!(phrase, @rc_slot + 1)
        else
          close_recipe_complete!
        end
      end

      # Replaces the line's text from column `from` to the caret with
      # `text`, as one edit the autosave and the rich spans hear about.
      private def replace_recipe_text!(from : Int32, text : String) : Nil
        before = body_text
        (@body_editor.cursor.col - from).times { @body_editor.delete_backward }
        @body_editor.insert_text(text)
        after = body_text
        return if after == before
        sync_rich_spans!(before, after)
        @body_autosaver.edited
      end

      private def insert_recipe_text!(text : String) : Nil
        replace_recipe_text!(@body_editor.cursor.col, text)
      end

      # --- reopened on a written line (RL8 unit 7) -------------------------
      #
      # The step list reopened on a written line (plan 430, RL8 unit 7; Paul,
      # 2026-12-20: "we should have some way to re-enter the autocomplete
      # while typing"). Ctrl+Space (REVIEW 2793 Q1) opens it for the line the
      # caret is on, filtered by the words before the caret, with the step
      # the whole line reads first, marked "this line" (frame u7-01). Enter
      # or Tab puts the chosen step in place of the line's, its slots empty
      # to fill, as one edit one undo takes back (Q2).

      def reopen_recipe_complete! : Nil
        id = @body_note_id || return
        format = @body_format || ""
        return unless @mode == Mode::EditBody
        return unless format == Burl::Recipe::FORMAT || format == "markdown"
        return if @body_editor.cursors.size != 1 || @body_editor.selecting?
        cursor = @body_editor.cursor
        return unless recipe_step_line?(cursor.row)
        line = @body_editor.line(cursor.row)
        start = reopened_step_start(line)
        return if line[start..].starts_with?(Burl::Recipe::Schedule::WORD)
        @rc_open = true
        @rc_note = id
        @rc_stage = RecipeCompleteStage::Step
        @rc_row, @rc_start, @rc_step = cursor.row, start, start
        @rc_query = reopened_query(line, start, cursor.col)
        @rc_reopened = true
        @rc_dismissed = nil
        @rc_offers = reopened_offers(id, format, line[start..], @rc_query)
        reset_recipe_selection!
      end

      # Where the step starts on `line`: after its indent and any Given,
      # When, Then or And, which are no part of it (plan 430, 2026-11-28).
      private def reopened_step_start(line : String) : Int32
        rest = line.lstrip
        start = line.size - rest.size
        keyword = BurlRecipe::Steps.keyword_prefix(rest)
        keyword ? start + keyword : start
      end

      private def reopened_query(line : String, start : Int32, col : Int32) : String
        col > start ? line[start...col] : ""
      end

      # While the caret stays on the line: the list follows what is typed
      # before it.
      private def refresh_reopened!(id : Int64, format : String, cursor : RaylibWidgets::TextEditor::Pos) : Nil
        line = @body_editor.line(cursor.row)
        query = reopened_query(line, @rc_start, cursor.col)
        return if query == @rc_query
        @rc_query = query
        @rc_offers = reopened_offers(id, format, line[{@rc_start, line.size}.min..], query)
        reset_recipe_selection!
      end

      # The step list for `query`, with the step `step` reads first when it
      # reads as one, marked, and not listed again under it.
      private def reopened_offers(id : Int64, format : String, step : String, query : String) : Array(Burl::Recipe::Complete::Offer)
        text = @body_editor.text
        vocabulary = recipe_vocabulary(id, text)
        own = format == Burl::Recipe::FORMAT
        listed = own ? Burl::Recipe::Complete.steps(query, vocabulary, text, @rc_row, id) : Burl::Recipe::Complete.steps(query, vocabulary)
        reads = own ? Burl::Recipe::Complete.readings(step, vocabulary, text, id) : Burl::Recipe::Complete.readings(step, vocabulary)
        return listed unless reads.size == 1
        mine = reads[0]
        [mine.copy_with(this_line: true)] + listed.reject { |o| same_step?(o, mine) }
      end

      private def same_step?(a : Burl::Recipe::Complete::Offer, b : Burl::Recipe::Complete::Offer) : Bool
        {a.signature.note_id, a.signature.name, a.signature.pattern} == {b.signature.note_id, b.signature.name, b.signature.pattern}
      end

      # Enter on a reopened list: the line's step, from where it starts to
      # the line's end, becomes the chosen step's words up to its first slot
      # and that slot, in one edit, so one undo brings the line back.
      private def replace_reopened_step!(phrase : BurlRecipe::Signature) : Nil
        @rc_reopened = false
        return close_recipe_complete! unless recipe_complete_row_in_range?
        line = @body_editor.line(@rc_row)
        words = phrase.elements.take_while(&.is_a?(String)).join(" ")
        words += " " unless phrase.slots.empty?
        before = body_text
        @body_editor.move_to(RaylibWidgets::TextEditor::Pos.new(@rc_row, @rc_start))
        @body_editor.move_to(RaylibWidgets::TextEditor::Pos.new(@rc_row, line.size), extending: true)
        @body_editor.insert_text(words)
        after = body_text
        unless after == before
          sync_rich_spans!(before, after)
          @body_autosaver.edited
        end
        enter_recipe_slot!(phrase, 0, space: false)
      end
    end
  end
end
