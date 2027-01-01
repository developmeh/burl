require "./app"

module Burl
  module UI
    # Asked before the window closes or another notebook replaces this one,
    # while a run would be left half done (REVIEW 2952, frame halfrun-01-a):
    # a run that is paused, or a list being worked through after an earlier
    # step wrote. A list that is the first thing to write lands as one write,
    # so leaving it loses nothing and nothing is said.
    #
    # Nothing traps a signal, so a kill ends the process whatever is up. What
    # quitting keeps is written before the question is drawn, so a session
    # that ends behind the box loses no text.
    @[Part("window")]
    class App
      # What was asked for, held while the box is up.
      record LeaveQuestion, verb : String, what : String, title : String, lost : String, go : Proc(Nil)

      @leave_question : LeaveQuestion? = nil
      # Set while the answered request is carried out, and for good once it
      # was Quit.
      @leaving_answered = false

      # The box's title, its two lines and the button that does what was
      # asked; nil while no box is up.
      def leaving_lines : Array(String)?
        question = @leave_question || return
        # From what was taken when it was asked: a quit reads this after the
        # notebook has closed.
        [question.title, "What it has written stays.", "If you #{question.what} now, #{question.lost}", question.verb]
      end

      # The box's title and what is lost, for the run that would be left half
      # done: one that has written, as there is nothing to lose or undo
      # otherwise. A running list before the rest, as it goes on changing.
      private def left_half_done : {String, String}?
        running = @recipe_kept.working.keys
        @recipe_kept.starting.try { |start| running << start.note }
        running.each do |id|
          # The run's undo entry is pushed by its first step that wrote.
          next if @recipe_kept.runs[id]?.try(&.undo_tag).nil?
          return {"A run of #{left_title(id)} is not finished", "the rest is not done and the run cannot be undone."}
        end
        paused = @recipe_kept.runs.to_a.select do |id, state|
          !running.includes?(id) && !state.undo_tag.nil? && state.run.try(&.status.paused?)
        end
        id, state = paused.find { |other, _| other == recipe_subject_id } || paused.first? || return
        {"A run of #{left_title(id)} is paused after line #{left_line(state.run.not_nil!)}", "the run ends and cannot be undone."}
      end

      private def left_title(id : Int64) : String
        @notes.find(id).try(&.title) || "a deleted recipe"
      end

      # The line of the last step that ran. A run that wrote has one.
      private def left_line(run : Burl::Recipe::Run) : Int32
        run.records.reverse_each.find! { |record| !record.outcome.pending? }.step.line
      end

      # True when the box is up in place of `go`, which its button runs.
      private def ask_before_leaving?(verb : String, what : String, &go : -> Nil) : Bool
        return true if hold_to_finish?(verb, &go)
        return false if @leaving_answered
        title, lost = left_half_done || return false
        # A kill while the box is up keeps what was typed.
        flush_body! if @body_autosaver.dirty?
        @leave_question = LeaveQuestion.new(verb, what, title, lost, go)
        async_changed!
        true
      end

      private def ask_before_new?(&go : -> Nil) : Bool
        ask_before_leaving?("Open", "open another notebook", &go)
      end

      # The quit half, asked by `#leave_frame_loop?` once the edits are kept.
      # A quit that has to be asked about is taken back until it is answered.
      private def quit_waits_for_answer? : Bool
        return false unless @leave_question.try(&.verb) == "Quit" || ask_before_leaving?("Quit", "quit") { request_quit! }
        withdraw_quit_request!
        withdraw_window_close!
        keep_again_at_next_quit!
        true
      end

      # A notebook replaced under the box leaves nothing to answer.
      private def forget_leave_question! : Nil
        @leave_question = nil
      end

      private def leave_escape! : Bool
        return false unless @leave_question
        leave_stay!
        true
      end

      # Stay, and Esc: nothing of what was asked for is done.
      def leave_stay! : Nil
        @leave_question = nil
        async_changed!
      end

      # The box's other button.
      def leave_go! : Nil
        question = @leave_question || return
        @leave_question = nil
        @leaving_answered = true
        dispatch_guarded("leave", -> { question.go.call })
        @leaving_answered = false unless question.verb == "Quit"
        async_changed!
      end

      # Once a frame while the box is up, in place of every mode's input. A
      # list that ended meanwhile leaves nothing to ask about, so what was
      # asked for is done.
      private def update_leave_question : Nil
        return leave_go! unless left_half_done
        leave_stay! if Raylib.key_pressed?(Raylib::KeyboardKey::Escape)
        while Raylib.get_char_pressed != 0
        end
      end

      LEAVE_W   = 460
      LEAVE_H   = 150
      LEAVE_PAD =  18

      # Where the box stands: centred, `h` tall. Also where Decorate draws
      # its shell, which has a two-line box's height.
      def leave_box_bounds(h : Int32 = LEAVE_H) : Tuple(Int32, Int32, Int32, Int32)
        w = {LEAVE_W, @window_w - 2 * LEAVE_PAD}.min
        {(@window_w - w) // 2, (@window_h - h) // 2, w, h}
      end

      private def draw_leave_question : Nil
        Raygui.unlock
        title, stays, lost, verb = leaving_lines || return
        w = leave_box_bounds[2]
        inner = w - 2 * LEAVE_PAD
        lines = [stays] + held_forks_wrap(lost, inner)
        h = LEAVE_H + (lines.size - 2) * 18
        x, y, w, h = leave_box_bounds(h)
        Raylib.draw_rectangle(x, y, w, h, Palette.background)
        draw_thin_outline(x, y, w, h, file_browser_border_color)
        record_thin_outline("panel.leave", x, y, w, h)
        draw_text(Footer.truncate(title, inner) { |s| measure_text(s, MENU_FONT_SIZE, Fonts::Face::Bold) },
          x + LEAVE_PAD, y + 14, MENU_FONT_SIZE, Chrome.ink, Fonts::Face::Bold)
        lines.each_with_index { |line, row| draw_text(line, x + LEAVE_PAD, y + 46 + row * 18, MENU_FONT_SIZE, Chrome.ink) }
        by = (y + h - LEAVE_PAD - FILE_BROWSER_BUTTON_H).to_f32
        stay = Raylib::Rectangle.new(x: (x + LEAVE_PAD).to_f32, y: by, width: 80.0_f32, height: FILE_BROWSER_BUTTON_H.to_f32)
        go = Raylib::Rectangle.new(x: stay.x + stay.width + 8, y: by, width: 100.0_f32, height: stay.height)
        if Raygui.button(stay, "Stay") != 0
          leave_stay!
        elsif Raygui.button(go, verb) != 0
          leave_go!
        end
      end
    end
  end
end
