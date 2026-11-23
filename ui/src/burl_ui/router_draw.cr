require "raylib-cr"
require "raylib-widgets/button"
require "./palette"
require "./chrome"
require "./router_state"
require "./router_form"
require "./router_start"

module Burl
  module UI
    module RouterWindow
      # The three faces the window draws in. Bold and mono fall back to the
      # regular face, as `burl-ui` does when its files are missing.
      record Faces, regular : Raylib::Font, bold : Raylib::Font, mono : Raylib::Font

      # The window of frames router-1, router-3 and router-6, as REVIEW 1633
      # drew them, in the person's own palette. A pure function of the
      # state and the window's size: nothing here reads input or the
      # service, so a render scenario states a state and gets a frame.
      #
      # What is not drawn yet, and why: the frames' "2 keys paired", "last
      # sync" and "1 waiting to pair" come from the service's pairing
      # state, which ROUTER-3 and ROUTER-5 build, so they are left out
      # rather than invented. "Attach a notebook..." is enabled while a
      # service answers and opens the form of frame router-2 (ROUTER-4b,
      # slice 1); "Copy address" and "Start the service now" stay greyed
      # until the slices that give them something to do.
      module Draw
        MARGIN   =  24
        BAR_H    =  28
        STATUS_H =  24
        ROW_H    =  74
        ROW_GAP  =   8
        ROWS_TOP =  84
        FORM_H   = 250
        FIELD_H  =  28
        NAME_W   = 250

        # The buttons, placed by `layout`, so a later slice's input finds
        # them where they are drawn.
        class Buttons
          getter attach : RaylibWidgets::Button
          getter copy : RaylibWidgets::Button
          getter start : RaylibWidgets::Button
          getter submit : RaylibWidgets::Button
          getter cancel : RaylibWidgets::Button
          # Where the form's two fields are drawn, as {x, y, w, h}, so a click finds them.
          property path_box : {Int32, Int32, Int32, Int32} = {0, 0, 0, 0}
          property name_box : {Int32, Int32, Int32, Int32} = {0, 0, 0, 0}

          def initialize
            @attach = RaylibWidgets::Button.new("Attach a notebook...", "router-attach", 190, 30, false)
            @copy = RaylibWidgets::Button.new("Copy address", "router-copy", 150, 30, false)
            @start = RaylibWidgets::Button.new("Start the service now", "router-start", 190, 30, false)
            @submit = RaylibWidgets::Button.new("Attach", "router-attach-go", 100, 32, true)
            @cancel = RaylibWidgets::Button.new("Cancel", "router-attach-cancel", 100, 32, true)
          end
        end

        # `form` is the attach form when it is open: it takes the place of the
        # button row, as frame router-2 draws it, and sits above the status
        # line however long the list is.
        def self.frame(state : State, width : Int32, height : Int32, faces : Faces, buttons : Buttons,
                       form : AttachForm? = nil,
                       attempt : StartAttempt? = nil) : Nil
          Raylib.clear_background(Palette.background)
          title_bar(width, faces)
          heading(state, width, faces)
          y = ROWS_TOP
          state.entries.each do |entry|
            row(entry, y, width, faces)
            y += ROW_H + ROW_GAP
          end
          if !state.running
            y = down_band(y, width, faces, buttons, attempt)
          elsif problem = state.problem
            y = problem_band(problem, y, width, faces)
          elsif state.entries.empty?
            y = empty_note(y, faces)
          end
          buttons.attach.enabled = state.running
          if form && state.running
            attach_form(form, [y, height - STATUS_H - FORM_H - 8].min, width, faces, buttons)
          else
            buttons.attach.place(MARGIN, y + 4)
            buttons.copy.place(MARGIN + 190 + 10, y + 4)
            button(buttons.attach, faces) if state.running
            button(buttons.copy, faces) if state.running
          end
          status_bar(state, width, height, faces)
        end

        private def self.text(face : Raylib::Font, text : String, x : Int32, y : Int32, size : Int32, color : Raylib::Color) : Nil
          Raylib.draw_text_ex(face, text, Raylib::Vector2.new(x: x.to_f32, y: y.to_f32), size.to_f32, 1_f32, color)
        end

        # A one-pixel box outline as four rectangles, which is what burl-ui's
        # `App#draw_thin_outline` is and why: a rotated or line primitive is
        # not pixel-exact across drivers (`ui/gl-primitive-check.sh`).
        private def self.outline(x : Int32, y : Int32, w : Int32, h : Int32, color : Raylib::Color) : Nil
          Raylib.draw_rectangle(x, y, w, 1, color)
          Raylib.draw_rectangle(x, y + h - 1, w, 1, color)
          Raylib.draw_rectangle(x, y, 1, h, color)
          Raylib.draw_rectangle(x + w - 1, y, 1, h, color)
        end

        private def self.width_of(face : Raylib::Font, text : String, size : Int32) : Int32
          Raylib.measure_text_ex(face, text, size.to_f32, 1_f32).x.to_i
        end

        private def self.title_bar(width : Int32, faces : Faces) : Nil
          Raylib.draw_rectangle(0, 0, width, BAR_H, Chrome.control)
          Raylib.draw_rectangle(0, BAR_H, width, 1, Chrome.rule)
          text(faces.bold, "burl router", 14, 6, 15, Chrome.text)
        end

        private def self.heading(state : State, width : Int32, faces : Faces) : Nil
          label = "Notebooks this router serves"
          text(faces.bold, label, MARGIN, 42, 24, Palette.text)
          pill(state.running ? "service running" : "service not running",
            state.running ? Palette.seen_added : Chrome.error,
            MARGIN + width_of(faces.bold, label, 24) + 18, 46, faces)
        end

        # A small outlined label: the frames' "serving", "paused" and so on.
        private def self.pill(label : String, color : Raylib::Color, x : Int32, y : Int32, faces : Faces) : Nil
          w = width_of(faces.regular, label, 13) + 20
          outline(x, y, w, 22, color)
          text(faces.regular, label, x + 10, y + 4, 13, color)
        end

        private def self.state_color(state : String) : Raylib::Color
          case state
          when "serving" then Palette.seen_added
          when "paused"  then Palette.muted
          else                Chrome.error
          end
        end

        private def self.row(entry : Entry, y : Int32, width : Int32, faces : Faces) : Nil
          w = width - 2 * MARGIN
          outline(MARGIN, y, w, ROW_H, Chrome.border_quiet)
          text(faces.bold, entry.name, MARGIN + 16, y + 10, 18, Palette.text)
          text(faces.mono, entry.address, MARGIN + 16, y + 36, 12, Palette.muted)
          text(faces.mono, entry.path, MARGIN + 16, y + 52, 12, Palette.muted)
          pill(entry.state, state_color(entry.state), MARGIN + 330, y + 10, faces)
          if detail = entry.detail
            text(faces.regular, detail, MARGIN + 330, y + 44, 13, Palette.muted)
          end
        end

        # Frame router-2: the form that attaches a notebook, in the place the
        # button row takes. There is no "Choose..." button yet (a file picker
        # is its own slice); the path is typed or pasted.
        private def self.attach_form(form : AttachForm, y : Int32, width : Int32, faces : Faces, buttons : Buttons) : Nil
          x = MARGIN
          w = width - 2 * MARGIN
          Raylib.draw_rectangle(x, y, w, FORM_H, Palette.embed_band)
          outline(x, y, w, FORM_H, Raylib::SKYBLUE)
          outline(x + 1, y + 1, w - 2, FORM_H - 2, Raylib::SKYBLUE)
          text(faces.bold, "Attach a notebook", x + 16, y + 14, 16, Palette.text)
          text(faces.regular, "File", x + 16, y + 44, 12, Palette.muted)
          buttons.path_box = {x + 16, y + 62, w - 32, FIELD_H}
          field(form.path, form.focus == AttachForm::FOCUS_PATH, buttons.path_box, faces)
          text(faces.regular, "Name on the address", x + 16, y + 98, 12, Palette.muted)
          buttons.name_box = {x + 16, y + 116, NAME_W, FIELD_H}
          field(form.name, form.focus == AttachForm::FOCUS_NAME, buttons.name_box, faces)
          text(faces.mono, form.address, x + 16 + NAME_W + 14, y + 122, 12, Palette.muted)
          if error = form.error
            lines = wrap(error, w - 32, faces.regular, 13)
            lines.first(3).each_with_index { |line, i| text(faces.regular, line, x + 16, y + 156 + i * 17, 13, Chrome.error) }
          else
            text(faces.regular, "Attaching opens the file read-only to check it is a burl notebook and read its root.", x + 16, y + 156, 13, Palette.muted)
            text(faces.regular, "Receiving is off: this notebook can be fetched, and nothing can be sent back into it.", x + 16, y + 173, 13, Palette.muted)
          end
          buttons.submit.place(x + 16, y + 208)
          buttons.cancel.place(x + 16 + 100 + 10, y + 208)
          primary_button(buttons.submit, faces)
          button(buttons.cancel, faces)
        end

        # A one-line input: its text clipped to the box (scrolled to the
        # caret), and a caret in the one that has the keyboard.
        private def self.field(edit : RaylibWidgets::LineEdit, focused : Bool, box : {Int32, Int32, Int32, Int32}, faces : Faces) : Nil
          x, y, w, h = box
          Raylib.draw_rectangle(x, y, w, h, Palette.background)
          outline(x, y, w, h, Chrome.border)
          inner = w - 16
          shown = edit.shown_text(inner) { |s| width_of(faces.mono, s, 13) }
          text(faces.mono, shown, x + 8, y + 7, 13, Chrome.ink)
          return unless focused
          offset = width_of(faces.mono, edit.text[edit.view_start, edit.caret - edit.view_start], 13)
          Raylib.draw_rectangle(x + 8 + offset, y + 5, 1, h - 10, Chrome.ink)
        end

        # `text` broken into lines no wider than `max` pixels, at spaces.
        private def self.wrap(text : String, max : Int32, face : Raylib::Font, size : Int32) : Array(String)
          lines = [] of String
          current = ""
          text.split(' ').each do |word|
            candidate = current.empty? ? word : "#{current} #{word}"
            if width_of(face, candidate, size) > max && !current.empty?
              lines << current
              current = word
            else
              current = candidate
            end
          end
          lines << current unless current.empty?
          lines
        end

        private def self.primary_button(button : RaylibWidgets::Button, faces : Faces) : Nil
          b = button.bounds
          Raylib.draw_rectangle(b.x, b.y, b.w, b.h, Raylib::SKYBLUE)
          outline(b.x, b.y, b.w, b.h, Chrome.border)
          text(faces.regular, button.label, b.x + 14, b.y + 8, 14, Chrome.ink)
        end

        private def self.down_band(y : Int32, width : Int32, faces : Faces, buttons : Buttons, attempt : StartAttempt? = nil) : Int32
          w = width - 2 * MARGIN
          failure = attempt.try(&.message)
          failure_lines = failure ? wrap(failure, w - 32, faces.regular, 13).first(3) : [] of String
          h = 150 + failure_lines.size * 17
          Raylib.draw_rectangle(MARGIN, y, w, h, Palette.embed_band)
          outline(MARGIN, y, w, h, Palette.remark)
          text(faces.bold, "Nothing is serving these notebooks.", MARGIN + 16, y + 14, 16, Palette.text)
          text(faces.regular, "Phones that try now get no answer. Nothing was lost: the list above is", MARGIN + 16, y + 40, 13, Palette.text)
          text(faces.regular, "read from the router's own settings file, and shows its last known state.", MARGIN + 16, y + 58, 13, Palette.text)
          starting = attempt.try(&.starting?) || false
          buttons.start.enabled = !starting
          buttons.start.place(MARGIN + 16, y + 84)
          button(buttons.start, faces, starting ? "Starting..." : buttons.start.label)
          failure_lines.each_with_index { |line, i| text(faces.regular, line, MARGIN + 16, y + 124 + i * 17, 13, Chrome.error) }
          text(faces.mono, "To keep it running unattended: systemctl --user enable --now burl-router", MARGIN + 16, y + 124 + failure_lines.size * 17, 12, Palette.muted)
          y + h + 12
        end

        private def self.problem_band(problem : String, y : Int32, width : Int32, faces : Faces) : Int32
          w = width - 2 * MARGIN
          outline(MARGIN, y, w, 44, Chrome.error)
          text(faces.regular, "The service refused the question: #{problem}", MARGIN + 16, y + 14, 13, Chrome.error)
          y + 56
        end

        private def self.empty_note(y : Int32, faces : Faces) : Int32
          text(faces.regular, "No notebook is attached. Attach one to serve it at /n/<name>/.", MARGIN, y + 6, 14, Palette.muted)
          y + 40
        end

        # A button drawn greyed: ROUTER-4b enables them.
        private def self.button(button : RaylibWidgets::Button, faces : Faces, label : String = button.label) : Nil
          b = button.bounds
          Raylib.draw_rectangle(b.x, b.y, b.w, b.h, Chrome.control)
          outline(b.x, b.y, b.w, b.h, Chrome.border_quiet)
          text(faces.regular, label, b.x + 14, b.y + 8, 14, button.enabled? ? Chrome.text : Palette.muted)
        end

        private def self.status_bar(state : State, width : Int32, height : Int32, faces : Faces) : Nil
          y = height - STATUS_H
          Raylib.draw_rectangle(0, y, width, STATUS_H, Chrome.control)
          Raylib.draw_rectangle(0, y, width, 1, Chrome.rule)
          line = if state.running
                   n = state.entries.size
                   "service running - #{n} notebook#{n == 1 ? "" : "s"}"
                 else
                   "service not running#{state.seen ? " - last seen #{state.seen}" : ""}"
                 end
          text(faces.regular, line, 10, y + 5, 13, Chrome.text)
        end
      end
    end
  end
end
