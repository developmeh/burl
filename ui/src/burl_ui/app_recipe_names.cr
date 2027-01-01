require "./app"
require "./find_notes"
require "./app_recipe_name_calls"
require "./name_card"
require "./name_pass_clock"
require "./tree_tooltip"

module Burl
  module UI
    # A recipe's names (plan 430, slice NAMES; Paul, 2026-12-21: "tooltips
    # and syntax highlighting to show whats a bound variable and its
    # preview value"). A name has an ink of its own in the text, every
    # place of the one at the pointer or the caret is lit, and a card under
    # it shows what it holds: after a second's rest of the pointer, or on
    # Ctrl+I at the caret (frames names-01 to names-09).
    #
    # The places are `BurlRecipe::Names.places`. The values come from a pass
    # off the frame that compiles the open recipe as a preview does, and
    # writes nothing (`Recipe::NamePass`). `NamePassClock` says when. Names
    # set inside a verb are read by a second job once that pass has landed
    # (REVIEW 3201), so the recipe's own names never wait on it.
    @[Part("window")]
    class App
      NAMES_JOB = "recipe-names"
      CALLS_JOB = "recipe-calls"

      # How strongly a lit place's background takes the name ink, of 255.
      NAME_LIT = 56_u8

      # One name as the frame drew it: the pointer is tested against these,
      # so a card belongs to exactly the glyphs under it.
      record NameBox, x : Int32, y : Int32, w : Int32, h : Int32, place : BurlRecipe::Names::Place

      # The names one frame draws from: each body row's, and the lit ones.
      record NameFrame, rows : Hash(Int32, Array(BurlRecipe::Names::Place)), lit : Array(BurlRecipe::Names::Place)

      # What a pass depends on: the open note, its text, and every write to
      # the notebook, this window's (`commits`) or another's.
      alias NamesKey = {Int64, UInt64, Int64, Int64}

      # How a pass ended that read no values: it left for other work, or it
      # could not run.
      enum NamesEnd
        GaveWay
        Failed
      end

      @name_frame = NameFrame.new({} of Int32 => Array(BurlRecipe::Names::Place), [] of BurlRecipe::Names::Place)
      @name_boxes = [] of NameBox
      # What the last frame drew, for the render manifest, which may not ask
      # again: it is written after the notebook has closed.
      @drawn_names_lit = [] of String
      @drawn_name_card = [] of String
      @name_hover = TreeTooltip::Hover(BurlRecipe::Names::Place).new
      # The name Ctrl+I opened the card for, until the next key or click.
      @name_key_place : BurlRecipe::Names::Place? = nil

      # --- where the names are ---------------------------------------------

      # The names of the open recipe note or of a markdown note's fences;
      # none for any other note. Kept as `#verb_step_reads` is.
      def recipe_name_places : Array(BurlRecipe::Names::Place)
        id = @body_note_id
        format = @body_format || ""
        return [] of BurlRecipe::Names::Place unless id && (format == Burl::Recipe::FORMAT || recipe_fence_note?)
        text = @body_editor.text
        key = {id, text.hash, format, recipe_inputs(id)}
        return @recipe_kept.name_places if key == @recipe_kept.name_places_key
        @recipe_kept.name_places_key = key
        library = recipe_vocabulary(id, text).library
        @recipe_kept.name_places = if format == Burl::Recipe::FORMAT
                                     BurlRecipe::Names.places(text, library, id)
                                   else
                                     body_fences.flat_map do |fence|
                                       BurlRecipe::Names.places(fence.lines.join('\n'), library, id, fence: true, first: fence.first)
                                     end
                                   end
      end

      # The name at 0-based `row` and column `col` of the text.
      def recipe_name_at(row : Int32, col : Int32, caret = false) : BurlRecipe::Names::Place?
        BurlRecipe::Names.at(recipe_name_places, row + 1, col, caret)
      end

      # Every place of the name the card is for or the pointer is on, else
      # of the one at the caret while editing.
      def recipe_names_lit : Array(BurlRecipe::Names::Place)
        place = recipe_name_shown || @name_hover.row || recipe_name_at_caret || return [] of BurlRecipe::Names::Place
        BurlRecipe::Names.uses(recipe_name_places, place)
      end

      private def recipe_name_at_caret : BurlRecipe::Names::Place?
        return nil unless @mode == Mode::EditBody
        cursor = @body_editor.cursor
        recipe_name_at(cursor.row, cursor.col, caret: true)
      end

      # --- the ink ----------------------------------------------------------

      # The names for the rows of one frame. Asked once before the rows and
      # not for each of them: `#recipe_name_places` joins and hashes the
      # note to know whether its answer still holds.
      def read_name_frame! : Nil
        @name_frame = NameFrame.new(recipe_name_places.group_by { |place| place.line - 1 }, recipe_names_lit)
      end

      # Gives a segment's name columns the name ink's kind, as
      # `#overlay_verb_runs` does a verb's words.
      def overlay_name_runs(kind_runs : Array({Int32, Int32, Symbol}),
                            wl : RaylibWidgets::TextEditor::WrappedLine) : Array({Int32, Int32, Symbol})
        places = @name_frame.rows[wl.logical_row]? || return kind_runs
        cut_runs(kind_runs, wl, places.map { |place| {place.start, place.stop} }, :name)
      end

      private def forget_drawn_names! : Nil
        @name_boxes.clear
        @drawn_names_lit.clear
      end

      # One drawn run, before its text: a name's box is kept for the
      # pointer, and its ground lit when it is a use of the current name.
      private def draw_name_ground(wl : RaylibWidgets::TextEditor::WrappedLine, from : Int32, text : String,
                                   x : Int32, y : Int32, color : Raylib::Color, face : Fonts::Face, kind : Symbol?) : Nil
        return unless kind == :name
        at = buffer_pos(RaylibWidgets::TextEditor::Pos.new(wl.logical_row, wl.start_col + from))
        places = @name_frame.rows[at.row]? || return
        place = BurlRecipe::Names.at(places, at.row + 1, at.col) || return
        ground_name(place, x, y, measure_text(text, @settings.font_size, face), color)
      end

      # Keeps the box of a name about to be drawn, and lights its ground
      # when it is a use of the current name.
      private def ground_name(place : BurlRecipe::Names::Place, x : Int32, y : Int32, w : Int32, color : Raylib::Color) : Nil
        @name_boxes << NameBox.new(x, y, w, ROW_HEIGHT, place)
        return unless @name_frame.lit.includes?(place)
        lit = "#{place.line}:#{place.start}"
        @drawn_names_lit << lit unless @drawn_names_lit.includes?(lit)
        Raylib.draw_rectangle(x - 1, y - 2, w + 2, ROW_HEIGHT - 2, Raylib::Color.new(r: color.r, g: color.g, b: color.b, a: NAME_LIT))
      end

      # --- the pass ---------------------------------------------------------

      # One frame of `seconds`: starts a pass when one is due, and tells one
      # that has started to give way when something else is waiting.
      def recipe_names_tick!(seconds : Float64) : Nil
        return recipe_names_leave! if recipe_name_places.empty?
        key = names_key || return recipe_names_leave!
        recipe_calls_tick!(key, seconds)
        return unless @recipe_kept.name_clock.tick(key, seconds, quiet: !@jobs.others?(NAMES_JOB), running: recipe_run_going?)
        path, text, format, day, clock = @db.path, @body_editor.text, @body_format || "", recipe_run_day, @recipe_kept.name_clock
        kept = @recipe_kept
        places = recipe_name_places
        @jobs.submit(NAMES_JOB) do
          read = App.recipe_names_job(path, text, format, key[0], day, clock)
          # Another notebook may be open by now.
          -> { recipe_names_landed!(key, read, text, places) if kept.same?(@recipe_kept) }
        end
      end

      private def recipe_names_leave! : Nil
        @recipe_kept.name_clock.leave
        @recipe_kept.calls_clock.leave
      end

      # One frame of the read of the first calls: due once the names pass of
      # this text has landed, for a recipe with a name inside a verb.
      private def recipe_calls_tick!(key : NamesKey, seconds : Float64) : Nil
        kept = @recipe_kept
        clock = kept.calls_clock
        return clock.leave unless @body_format == Burl::Recipe::FORMAT && recipe_name_places.any? { |place| place.verb && !place.bound.zero? }
        quiet = kept.name_clock.fresh?(key) && !@jobs.others?(CALLS_JOB)
        return unless clock.tick(key, seconds, quiet: quiet, running: recipe_run_going?)
        path, text, format, day = @db.path, @body_editor.text, @body_format || "", recipe_run_day
        @jobs.submit(CALLS_JOB) do
          read = App.recipe_calls_job(path, text, format, key[0], day, clock)
          -> { recipe_calls_landed!(key, read) if kept.same?(@recipe_kept) }
        end
      end

      # As `.recipe_names_job`, for the first calls.
      def self.recipe_calls_job(path : String, text : String, format : String, id : Int64, day : Time,
                                clock : NamePassClock(NamesKey)) : Burl::Recipe::NamePass::Calls | NamesEnd
        off_frame_read(path, id, clock) do |notes, give_way|
          Burl::Recipe::NamePass.calls(notes, text, format, id, day, give_way)
        end
      end

      private def recipe_calls_landed!(key : NamesKey, read : Burl::Recipe::NamePass::Calls | NamesEnd) : Nil
        return @recipe_kept.calls_clock.gave_way if read.is_a?(NamesEnd) && read.gave_way?
        @recipe_kept.calls_clock.landed(key)
        @recipe_kept.calls_read = read.is_a?(NamesEnd) ? nil : CallsRead.new(key, read, recipe_run_clock)
        @recipe_kept.name_card_memo = nil
      end

      # The work, off the frame, on a read-only handle of its own (ADR-0050
      # B). A pass nobody asked for must not close the window, so one that
      # fails says why on stderr, and the card says that it could not run.
      def self.recipe_names_job(path : String, text : String, format : String, id : Int64, day : Time,
                                clock : NamePassClock(NamesKey)) : Burl::Recipe::NamePass::Read | NamesEnd
        off_frame_read(path, id, clock) do |notes, give_way|
          Burl::Recipe::NamePass.read(notes, text, format, id, day, give_way)
        end
      end

      private def self.off_frame_read(path : String, id : Int64, clock : NamePassClock(NamesKey), &)
        give_way = -> : Nil { raise BurlRecipe::Run::GaveWay.new if clock.give_way? }
        give_way.call
        reader = Burl::Database.open_reader(path)
        begin
          yield Burl::Notes.new(reader.db), give_way
        ensure
          reader.close
        end
      rescue BurlRecipe::Run::GaveWay
        NamesEnd::GaveWay
      rescue ex
        STDERR.puts "burl: the names of note #{id} could not be read: #{ex.message}"
        NamesEnd::Failed
      end

      private def recipe_names_landed!(key : NamesKey, read : Burl::Recipe::NamePass::Read | NamesEnd,
                                       text = "", places = [] of BurlRecipe::Names::Place) : Nil
        return @recipe_kept.name_clock.gave_way if read.is_a?(NamesEnd) && read.gave_way?
        @recipe_kept.name_clock.landed(key)
        @recipe_kept.names_failed = read.is_a?(NamesEnd)
        @recipe_kept.names_known = read.is_a?(NamesEnd) ? [] of BurlRecipe::Run::Known : read.names
        @recipe_kept.find_notes = read.is_a?(NamesEnd) ? FindNotes.none : FindNotes.new(text.lines, read.nothing, places)
        @recipe_kept.names_note = key[0]
        @recipe_kept.names_read_at = recipe_run_clock
        @recipe_kept.name_card_memo = nil
      end

      # A gray note for each Find that found nothing, as the last pass read
      # it, while the next is pending (`FindNotes`). While a run is paused
      # or counting no pass starts, so a note could stand on what the run
      # has since changed: then only one of the notebook as it is shows.
      private def recipe_nothing_notes : Array(Burl::Recipe::Issue)
        key = names_key
        return [] of Burl::Recipe::Issue if key.nil? || @recipe_kept.names_note != key[0] || @recipe_kept.find_notes.empty? || @body_format != Burl::Recipe::FORMAT
        return [] of Burl::Recipe::Issue if recipe_run_going? && !@recipe_kept.name_clock.fresh?(key)
        @recipe_kept.find_notes.standing(@body_editor.text.lines).map do |found|
          Burl::Recipe::Issue.new(found.line, found.start, found.stop, found.message, info: true)
        end
      end

      private def names_key : NamesKey?
        id = @body_note_id || return nil
        return nil unless @body_format == Burl::Recipe::FORMAT || @body_format == "markdown"
        {id, @body_editor.text.hash, @db_data_version, @db.commits}
      end

      # A run between two steps, or a preview still counting.
      private def recipe_run_going? : Bool
        state = recipe_run_state || return false
        !state.counting.nil? || state.run.try(&.status.paused?) || false
      end

      private def wait_recipe_names(seconds : Float64) : Nil
        recipe_names_tick!(0.0)
        recipe_names_tick!(seconds)
      end

      # --- the card ---------------------------------------------------------

      # The name whose card shows, or nil.
      def recipe_name_shown : BurlRecipe::Names::Place?
        @name_key_place || @name_hover.shown
      end

      # Ctrl+I: the card for the name at the caret, or away again.
      def toggle_recipe_name_card! : Nil
        @name_key_place = @name_key_place ? nil : recipe_name_at_caret
      end

      private def close_recipe_name_card! : Nil
        @name_key_place = nil
      end

      # One frame with the pointer on row `row`, and on the name at `place`
      # if any. One card at a time: a name's on the name, the step's
      # elsewhere, and going from one to the other starts the rest again.
      def recipe_pointer_tick!(row : Int32?, place : BurlRecipe::Names::Place?, seconds : Float64, dismiss : Bool) : Nil
        before = @name_hover.row
        recipe_hover_moved! if @name_hover.tick(place, seconds, dismiss) || before != @name_hover.row
        recipe_hover_tick!(place ? nil : row, seconds, dismiss)
      end

      # The name drawn under the pointer.
      private def recipe_name_under(x : Int32, y : Int32) : BurlRecipe::Names::Place?
        @name_boxes.find { |box| x >= box.x && x < box.x + box.w && y >= box.y && y < box.y + box.h }.try(&.place)
      end

      def recipe_name_card_for(place : BurlRecipe::Names::Place) : NameCard
        key = names_key || return NameCard.of(place, nil, NameCard::From.before_change, step: "", marked: nil)
        run = recipe_names_run
        paused = recipe_run_state.try(&.run).try(&.status.paused?) || false
        memo_key = {place, key, @recipe_kept.names_read_at, run ? run.records.count { |record| !record.outcome.pending? } : -1, paused, recipe_call_key(place)}
        if (memo = @recipe_kept.name_card_memo) && memo[0] == memo_key
          return memo[1]
        end
        call, known, from = recipe_name_read(place, key, run)
        card = NameCard.of(place, known, from, step: recipe_name_step(place.bound), marked: recipe_marked_above(place),
          failed: @recipe_kept.names_failed? && @recipe_kept.name_clock.fresh?(key),
          paused: paused, read: @recipe_kept.name_clock.fresh?(key), call: call)
        @recipe_kept.name_card_memo = {memo_key, card}
        card
      end

      # The run whose values a card shows: one that has started, is at the
      # recipe's own steps and not inside a verb, and was not undone.
      private def recipe_names_run : Burl::Recipe::Run?
        state = recipe_run_state || return nil
        run = state.run
        return nil if run.nil? || state.undone
        run if run.frames.size <= 1 && run.records.any? { |record| !record.outcome.pending? }
      end

      # A name set inside a verb is read from that verb's first call alone: a
      # name of the recipe's own spelled the same is another name.
      private def recipe_name_read(place : BurlRecipe::Names::Place, key : NamesKey,
                                   run : Burl::Recipe::Run?) : {Burl::Recipe::Run::FirstCall?, BurlRecipe::Run::Known?, NameCard::From}
        if place.verb && !place.bound.zero?
          call, from = recipe_call_value(place) || {nil, NameCard::From.before_change}
          return {call, call.try(&.known), from}
        end
        known, from = recipe_name_value(place, key, run)
        {nil, known, from}
      end

      private def recipe_name_value(place : BurlRecipe::Names::Place, key : NamesKey, run : Burl::Recipe::Run?) : {BurlRecipe::Run::Known?, NameCard::From}
        if run && !place.bound.zero? && (value = run.bindings[place.name]?)
          fields = BurlRecipe::Run::Known.fields_of(value, run.host)
          return {BurlRecipe::Run::Known.new(place.name, place.bound, value, fields: fields), NameCard::From.run}
        end
        from = @recipe_kept.name_clock.fresh?(key) ? NameCard::From.preview(@recipe_kept.names_read_at) : NameCard::From.before_change
        return {nil, from} unless @recipe_kept.names_note == key[0]
        found = @recipe_kept.names_known.find { |known| known.name == place.name && known.line == place.bound }
        # A line added above the step moved it since the pass: its name
        # still says which value is its own, when only one step sets it.
        unless found || @recipe_kept.name_clock.fresh?(key)
          same = @recipe_kept.names_known.select(&.name.== place.name)
          found = same.first if same.size == 1
        end
        {found, from}
      end

      # The step that sets a name, as the card repeats it: without its `as`,
      # its brackets and the ids a link hides.
      private def recipe_name_step(line : Int32) : String
        return "" if line.zero?
        recipe_step_text(line).sub(/\s+as\s+[\w\s]+\z/, "").gsub(/\[\[(.*?)(?:::[^\]]*)?\]\]/, "\\1")
      end

      # The first marked line at or above the step that sets a name, where the
      # pass stops: anywhere in a recipe note, in its own block in a fence.
      private def recipe_marked_above(place : BurlRecipe::Names::Place) : Int32?
        from = @body_format == Burl::Recipe::FORMAT ? 1 : place.block
        recipe_issues_by_row.compact_map do |row, issues|
          line = row + 1
          line if line >= from && line <= place.bound && issues.any? { |issue| !issue.info }
        end.min?
      end

      # The marked lines. A fence that is read shows no marks, so they are
      # found for the card alone, which is kept until the note changes.
      private def recipe_issues_by_row : Hash(Int32, Array(Burl::Recipe::Issue))
        id = @body_note_id
        return @recipe_lint_all if id.nil? || recipe_lint_shown?
        text = @body_editor.text
        recipe_marks(id, text).group_by { |issue| issue.line - 1 }
      end

      # The card's lines as the manifest gives them.
      def recipe_name_card_lines(card : NameCard) : Array(String)
        ["#{card.name}  #{card.detail}"] + card.rows.map { |cells| cells.reject(&.empty?).join("  ") } + card.footer
      end

      # --- drawing the card -------------------------------------------------

      NAME_CARD_GAP = 14

      def draw_recipe_name_card : Nil
        @drawn_name_card = [] of String
        place = recipe_name_shown || return
        box = @name_boxes.find(&.place.== place) || return
        bottom = structured_body_lines ? box.y + ROW_HEIGHT : recipe_hover_anchor(place.line - 1).try(&.[1])
        return unless bottom
        card = recipe_name_card_for(place)
        @drawn_name_card = recipe_name_card_lines(card)
        size = @settings.font_size
        columns = name_card_columns(card)
        inner = {measure_text(card.name, size) + 3 * LINK_PICKER_PAD + measure_text(card.detail, MENU_FONT_SIZE), columns.sum,
                 card.footer.max_of? { |line| measure_text(line, MENU_FONT_SIZE) } || 0}.max
        w = (inner + 2 * LINK_PICKER_PAD).clamp(RC_MIN_W, {@body_pane_width - 2, RC_MIN_W}.max)
        h = ROW_HEIGHT + (card.rows.size + card.footer.size) * RC_DOC_ROW + 3 * LINK_PICKER_PAD + 4
        y = bottom + LINK_PICKER_GAP
        y = box.y - h - LINK_PICKER_GAP if y + h > content_h
        y = y.clamp(0, {content_h - h, 0}.max)
        x = box.x.clamp(@body_pane_x, {@body_pane_x + @body_pane_width - w, @body_pane_x}.max)
        Raylib.draw_rectangle(x, y, w, h, Palette.background)
        draw_thin_outline(x, y, w, h, link_picker_border_color)
        draw_name_card_head(card, x, y + LINK_PICKER_PAD, w)
        draw_name_card_rows(card, columns, x, y + LINK_PICKER_PAD + ROW_HEIGHT + LINK_PICKER_PAD, w)
      end

      private def draw_name_card_head(card : NameCard, x : Int32, top : Int32, w : Int32) : Nil
        draw_text(card.name, x + LINK_PICKER_PAD, top, @settings.font_size, Palette.recipe_name)
        dw = measure_text(card.detail, MENU_FONT_SIZE)
        draw_text(card.detail, x + w - LINK_PICKER_PAD - dw, top + 2, MENU_FONT_SIZE, link_picker_detail_color)
        draw_hrule(x, top + ROW_HEIGHT - 2, w)
      end

      private def draw_name_card_rows(card : NameCard, columns : Array(Int32), x : Int32, top : Int32, w : Int32) : Nil
        right = x + w - LINK_PICKER_PAD
        card.rows.each do |cells|
          cx = x + LINK_PICKER_PAD
          cells.each_with_index do |cell, k|
            muted = cells.size > 1 && (k.zero? || cell == "empty")
            shown = elide_to(cell, {right - cx, 0}.max, MENU_FONT_SIZE)
            draw_text(shown, cx, top, MENU_FONT_SIZE, muted ? link_picker_detail_color : Chrome.ink)
            cx += columns[k]? || 0
          end
          top += RC_DOC_ROW
        end
        card.footer.each do |line|
          draw_text(line, x + LINK_PICKER_PAD, top + 2, MENU_FONT_SIZE, link_picker_detail_color)
          top += RC_DOC_ROW
        end
      end

      # Each column's width, its gap to the next included.
      private def name_card_columns(card : NameCard) : Array(Int32)
        count = card.rows.max_of?(&.size) || 0
        Array.new(count) do |k|
          widest = card.rows.max_of { |cells| cells[k]?.try { |cell| measure_text(cell, MENU_FONT_SIZE) } || 0 }
          widest + (k == count - 1 ? 0 : NAME_CARD_GAP)
        end
      end
    end
  end
end
