require "./app"

module Burl
  module UI
    # The RUN panel's "read and accept" body (plan 430, slice 4a; REVIEW
    # 1528, frame vn-accept-transitive): everything an acceptance covers,
    # shown before it is given. The recipe itself is on screen above the
    # panel; under it come the verb notes it reaches, each with its whole
    # text, nested by depth, the one changed since this machine accepted
    # marked in amber; then the built-ins it calls, dimmed, since they are
    # part of burl and nothing about them is accepted.
    @[Part("window")]
    class App
      # The bar while the accept panel is open.
      def recipe_accept_bar : {String, Array({String, String}), String}
        count = recipe_accept_report.size
        noun = count == 1 ? "1 verb note" : "#{count} verb notes"
        # A recipe that reaches none names only itself (frame rl6-accept-02).
        accepts = count.zero? ? "this recipe" : "this recipe and #{noun}"
        right = recipe_accept_end_seen? ? accepts : "read to the end to accept"
        asked = recipe_run_state.try(&.asked)
        return {"read and accept", [{"accept", "recipe-accept-confirm"}, {"close", "recipe-close"}], right} unless asked
        # The question before a run (REVIEW 3101, frame au-06): its accept
        # starts what was pressed.
        button = asked == "recipe-run" ? "accept and run" : "accept and step through"
        label = recipe_run_state.try(&.asked_changed) ? RUN_ASK_CHANGED : RUN_ASK_FIRST
        {label, [{button, "recipe-accept-confirm"}, {"close", "recipe-close"}], right}
      end

      RUN_ASK_FIRST   = "first run here"
      RUN_ASK_CHANGED = "changed since you accepted it"
      # Under the bar of the question before a run, in place of what read
      # and accept says there: for a recipe this computer never accepted,
      # and for one it accepted that reads differently now.
      RUN_ASK_FIRST_LINES = ["burl asks this once for each recipe on this computer.",
                             "What you type or paste here later does not ask again.",
                             "A change by somebody else, or by an assistant, does."]
      RUN_ASK_CHANGED_LINES = ["This recipe, or a verb note it uses, is not as you accepted it here.",
                               "Read it to the end before it runs."]

      # Asked when the question opens, not for each frame.
      private def recipe_accepted_before? : Bool
        id = recipe_subject_id || return false
        Burl::Recipe::Acceptance.new(@db.db, @notes).accepted_before?(id)
      rescue Burl::PathEmptyRefused
        false
      end

      # The panel's first lines: what accepting is, or, for the question
      # before a run, why burl asks.
      private def recipe_accept_head_lines : Array({Int32, String, Symbol})
        asked = recipe_run_state.try(&.asked)
        unless asked
          return [{0, "Accepting lets this machine run what is shown here, as it reads now. " \
                      "Each verb note it reaches is part of it.", :hint}]
        end
        words = recipe_run_state.try(&.asked_changed) ? RUN_ASK_CHANGED_LINES : RUN_ASK_FIRST_LINES
        words.map { |line| {0, line, :hint} }
      end

      # --- scrolling (F3) ------------------------------------------------
      #
      # burl-support2's F3: the panel cut off at the window's foot and
      # did not scroll, yet "accept" accepted all of it. Paul's answer on
      # plan 430: "Scroll it: wheel and PgUp/PgDn over the panel, with a
      # 'more below' line while text is hidden; 'accept' is dimmed and
      # refused until the end has been drawn once" (frames f3-scroll-top
      # and f3-scroll-end). What is on screen is computed from the layout,
      # not remembered from a draw, as `#recipe_run_top` is, so a script
      # step, which runs before any frame, sees what a person would.

      # The panel's rows as drawn: each line wrapped to the room its
      # indent leaves, `{indent, text, ink}`.
      def recipe_accept_rows : Array({Int32, String, Symbol})
        lines = recipe_accept_lines
        key = "#{lines.hash}:#{@body_pane_width}"
        if (memo = @recipe_kept.rows) && memo[0] == key
          return memo[1]
        end
        rows = [] of {Int32, String, Symbol}
        lines.each do |indent, text, ink|
          recipe_run_wrap(text, @body_pane_width - 2 * RUN_PAD - indent * 20).each { |piece| rows << {indent, piece, ink} }
        end
        @recipe_kept.rows = {key, rows}
        rows
      end

      # How many rows the panel has room for under its bar.
      private def recipe_accept_room : Int32
        top = recipe_run_top || return 0
        Math.max(2, (content_h - (top + RUN_BAR_H + RUN_PAD)) // RUN_DOC_ROW)
      end

      # The furthest the panel scrolls: the last row in the last slot, the
      # first slot saying what is above (f3-scroll-end).
      private def recipe_accept_last_first : Int32
        total = recipe_accept_rows.size
        room = recipe_accept_room
        total <= room ? 0 : total - (room - 1)
      end

      # What the panel shows: `{first, count, above, below}`, the rows from
      # `first`, `count` of them, and how many are hidden above and below.
      # A side with rows hidden gives one slot to a line saying so.
      def recipe_accept_window : {Int32, Int32, Int32, Int32}
        total = recipe_accept_rows.size
        room = recipe_accept_room
        return {0, total, 0, 0} if total <= room
        first = (recipe_run_state.try(&.accept_first) || 0).clamp(0, recipe_accept_last_first)
        slots = first > 0 ? room - 1 : room
        return {first, total - first, first, 0} if total - first <= slots
        {first, slots - 1, first, total - first - (slots - 1)}
      end

      # What the end having been seen is kept under: the recipe's text and
      # every line the panel lists, so a change to either starts over, and
      # a write elsewhere in the file does not.
      private def recipe_accept_seen_key : String
        "#{@body_editor.text.hash}:#{recipe_accept_lines.hash}"
      end

      def recipe_accept_end_seen? : Bool
        state = recipe_run_state || return false
        state.panel.accept? && state.accept_seen == recipe_accept_seen_key
      end

      # Notes that the end is on screen, when it is: from then on "accept"
      # is live for this panel, scrolling back up included.
      private def recipe_accept_note_end! : Nil
        state = recipe_run_state || return
        return unless recipe_run_bar? && state.panel.accept?
        # Covered by the To accept page, nothing of the panel is on screen.
        return if to_accept_page_shown?
        recipe_accept_follow_text!(state)
        return unless recipe_accept_window[3].zero? && state.accept_seen != state.accept_key
        state.accept_seen = state.accept_key
        # What accepting would record, as these lines were read (V3).
        state.accept_shown = recipe_accept_shown
      end

      # When what the panel lists has changed since it last looked, it
      # starts over: back to its top, and the end not yet seen.
      private def recipe_accept_follow_text!(state : RecipeRunState) : Nil
        key = recipe_accept_seen_key
        return if state.accept_key == key
        state.accept_first = 0
        state.accept_seen = nil
        state.accept_shown = nil
        state.accept_key = key
      end

      # Scrolls the open accept panel by `rows`; false, doing nothing, when
      # it is not open.
      def recipe_accept_scroll!(rows : Int32) : Bool
        state = recipe_run_state || return false
        return false unless recipe_run_bar? && state.panel.accept?
        return false if to_accept_page_shown?
        recipe_accept_follow_text!(state)
        state.accept_first = (recipe_accept_window[0] + rows).clamp(0, recipe_accept_last_first)
        recipe_accept_note_end!
        true
      end

      # PgUp and PgDn: a page, less a row, so one row stays in view.
      def recipe_accept_page!(direction : Int32) : Nil
        recipe_accept_scroll!(direction * Math.max(1, recipe_accept_room - 3))
      end

      # The wheel over the open panel scrolls it, never the recipe above;
      # true when it was the panel's.
      def handle_recipe_accept_wheel(mx : Int32, my : Int32, wheel : Float32) : Bool
        return false if wheel.zero?
        top = recipe_run_top || return false
        return false unless recipe_run_state.try(&.panel.accept?)
        return false unless mx >= @body_pane_x && mx < @body_pane_x + @body_pane_width && my >= top && my < content_h
        recipe_accept_scroll!(-(wheel * 3).to_i)
      end

      private def recipe_accept_report : Array({Int64, Int32, Bool})
        id = @body_note_id || return [] of {Int64, Int32, Bool}
        key = recipe_memo_key(id)
        if (memo = @recipe_kept.report) && memo[0] == key
          return memo[1]
        end
        report = Burl::Recipe::Acceptance.new(@db.db, @notes).reach_report(id)
        @recipe_kept.report = {key, report}
        report
      rescue Burl::PathEmptyRefused
        # The notebook is away; see `#recipe_changed_verb`.
        memo = @recipe_kept.report
        memo && recipe_kept_for_open_note?(memo[0]) ? memo[1] : [] of {Int64, Int32, Bool}
      end

      # The panel's lines, each `{indent, text, ink}`.
      def recipe_accept_lines : Array({Int32, String, Symbol})
        recipe_accept_head_lines + recipe_accept_body_lines
      end

      # The lines under the first ones, kept for the note as it reads.
      private def recipe_accept_body_lines : Array({Int32, String, Symbol})
        id = @body_note_id || return [] of {Int32, String, Symbol}
        key = recipe_memo_key(id)
        if (memo = @recipe_kept.lines) && memo[0] == key
          return memo[1]
        end
        # First, so that a write landing between the two reads leaves the
        # lines newer than the fingerprint, and accept refuses (V3).
        shown = Burl::Recipe::Acceptance.new(@db.db, @notes).fingerprint(@body_editor.text)
        lines = recipe_accept_lines_now
        @recipe_kept.shown = {key, shown}
        @recipe_kept.lines = {key, lines}
        lines
      rescue Burl::PathEmptyRefused
        # The notebook is away; see `#recipe_changed_verb`.
        memo = @recipe_kept.lines
        memo && recipe_kept_for_open_note?(memo[0]) ? memo[1] : [] of {Int32, String, Symbol}
      end

      private def recipe_accept_shown : {String, Hash(String, String)}?
        lines = @recipe_kept.lines || return nil
        shown = @recipe_kept.shown || return nil
        shown[0] == lines[0] ? shown[1] : nil
      end

      # That it runs by itself, and in what numbers; a raised limit reads as
      # a change does.
      private def recipe_accept_trigger_lines(lines, parent : Burl::Note) : Nil
        lines << {0, Burl::Recipe::Trigger::Words.accept(parent.title), :ink}
        note = BurlRecipe::Parser.note(recipe_subject_text)
        limits = BurlRecipe::Trigger.limits_of(note) || return
        Burl::Recipe::Trigger::Words.pace(limits.wait || BurlRecipe::Trigger::DEFAULT_WAIT,
          limits.spacing || Burl::Recipe::Trigger::FLOOR_SECONDS.seconds,
          limits.per_day || Burl::Recipe::Trigger::DAY_CEILING).each_with_index do |line, i|
          lines << {0, line, i.zero? ? :ink : :changed}
        end
      end

      # That it reads everything, and the limit it names for what it finds; a
      # raised one reads as a change does.
      private def recipe_accept_reading_lines(lines) : Nil
        lines << {0, "Reads the whole notebook.", :ink}
        limit = BurlRecipe::Trigger.found_of(BurlRecipe::Parser.note(@body_editor.text)) || return
        usual = BurlRecipe::Trigger::FOUND_NOTES
        lines << {0, "It may change #{limit} found #{limit == 1 ? "note" : "notes"} in one run. The usual limit is #{usual}.",
                  limit > usual ? :changed : :ink}
      end

      private def recipe_accept_lines_now : Array({Int32, String, Symbol})
        lines = [] of {Int32, String, Symbol}
        recipe_trigger_parent.try { |parent| recipe_accept_trigger_lines(lines, parent) }
        lines << {0, "THIS RECIPE", :hint}
        title = @body_note_id.try { |id| @notes.find(id).try(&.title) } || ""
        lines << {0, "#{title}   #{@body_editor.line_count} lines, shown above", :ink}
        reach = Burl::Recipe::Acceptance.new(@db.db, @notes).reach_of(@body_editor.text)
        recipe_accept_reading_lines(lines) if Burl::Recipe::Acceptance.reads_notebook?(reach)
        report = recipe_accept_report
        # Says so when there are none, rather than a heading over nothing
        # (frame rl6-accept-02).
        lines << {0, report.empty? ? "VERB NOTES IT REACHES   none" : "VERB NOTES IT REACHES", :hint}
        report.each { |verb, depth, changed| recipe_accept_verb_lines(lines, verb, depth, changed) }
        lines << {0, "BUILT-INS IT CALLS   part of burl, so nothing to accept", :hint}
        lines << {0, recipe_built_ins.join("   .   "), :hint}
        lines
      end

      private def recipe_accept_verb_lines(lines : Array({Int32, String, Symbol}), verb : Int64,
                                           depth : Int32, changed : Bool) : Nil
        note = @notes.find(verb) || return
        parent = note.parent_id.try { |id| @notes.find(id).try(&.title) }
        where = parent ? "#{parent} > #{note.title}" : note.title
        head = "#{note.title}   (#{where})"
        head += "   changed since you accepted it" if changed
        lines << {depth - 1, head, changed ? :changed : :bold}
        note.body.split('\n').each { |text| lines << {depth, text.strip, :body} unless text.blank? }
      end

      # The built-ins the recipe calls, at any depth, each once, by
      # registry name.
      private def recipe_built_ins : Array(String)
        plan = recipe_plan
        return [] of String if plan.is_a?(String)
        names = [] of String
        walk = plan.dup
        while step = walk.shift?
          walk.concat(step.inner)
          name = step.signature.name if step.signature.origin.built_in?
          names << name if name && !names.includes?(name)
        end
        names
      end

      # The rows in view, under a line saying what is above and over one
      # saying what is below, when any is hidden, and a thumb at the right
      # edge showing where the view is (frames f3-scroll-top, -end).
      # The panel's lines as this frame drew them, for the manifest, on
      # `@drawn_run_bar`'s terms (app_recipe_run_draw.cr): written only in
      # this file, and emptied by `#draw_recipe_run` each frame through
      # `#forget_drawn_accept_lines!`.
      @drawn_accept_lines = [] of String

      private def forget_drawn_accept_lines! : Nil
        @drawn_accept_lines = [] of String
      end

      private def draw_recipe_accept(top : Int32) : Nil
        recipe_accept_note_end!
        @drawn_accept_lines = recipe_accept_lines.map(&.[1])
        first, count, above, below = recipe_accept_window
        y = top
        x = @body_pane_x + RUN_PAD
        if above > 0
          draw_text(recipe_accept_hint(above, "above", "PgUp"), x, y, MENU_FONT_SIZE, link_picker_detail_color)
          y += RUN_DOC_ROW
        end
        recipe_accept_rows[first, count].each do |indent, text, ink|
          face = ink.in?(:bold, :changed) ? Fonts::Face::Bold : Fonts::Face::Regular
          colour = case ink
                   when :changed then RUN_CHANGED
                   when :hint    then link_picker_detail_color
                   else               Chrome.ink
                   end
          draw_text(text, x + indent * 20, y, MENU_FONT_SIZE, colour, face)
          y += RUN_DOC_ROW
        end
        draw_text(recipe_accept_hint(below, "below", "PgDn"), x, y, MENU_FONT_SIZE, link_picker_detail_color) if below > 0
        draw_recipe_accept_thumb(top - RUN_PAD + 2, first) if above + below > 0
      end

      # "v   16 more lines below   .   wheel or PgDn".
      def recipe_accept_hint(count : Int32, side : String, key : String) : String
        arrow = side == "above" ? "^" : "v"
        noun = count == 1 ? "1 more line" : "#{count} more lines"
        "#{arrow}   #{noun} #{side}   .   wheel or #{key}"
      end

      private def draw_recipe_accept_thumb(track_top : Int32, first : Int32) : Nil
        height = content_h - track_top - 2
        total = recipe_accept_rows.size
        thumb = Math.max(24, height * recipe_accept_room // Math.max(1, total))
        y = track_top + (height - thumb) * first // Math.max(1, recipe_accept_last_first)
        tx = @body_pane_x + @body_pane_width - 8
        Raylib.draw_rectangle(tx, track_top, 5, height, RUN_TRACK)
        Raylib.draw_rectangle(tx, y, 5, thumb, RUN_THUMB)
      end
    end
  end
end
