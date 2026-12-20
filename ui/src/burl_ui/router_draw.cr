require "raylib-cr"
require "raylib-widgets/button"
require "./palette"
require "./chrome"
require "./router_state"
require "./router_form"
require "./router_start"
require "./router_panels"
require "./router_pairs_draw"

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
        MARGIN       =  24
        BAR_H        =  28
        STATUS_H     =  24
        ROW_H        =  74
        ROW_GAP      =   8
        ROWS_TOP     =  84
        FORM_H       = 250
        FIELD_H      =  28
        NAME_W       = 250
        CHOOSE_W     = 110
        BROWSE_ROWS  =   6
        BROWSE_ROW_H =  22

        # The buttons, placed by `layout`, so a later slice's input finds
        # them where they are drawn.
        class Buttons
          getter attach : RaylibWidgets::Button
          getter copy : RaylibWidgets::Button
          getter start : RaylibWidgets::Button
          getter submit : RaylibWidgets::Button
          getter cancel : RaylibWidgets::Button
          getter detach : RaylibWidgets::Button
          getter pairings : RaylibWidgets::Button
          # Where the pairings page drew its controls (`PairsDraw`), so a click finds them.
          getter pairs_hits = PairsHits.new
          getter detach_go : RaylibWidgets::Button
          getter detach_cancel : RaylibWidgets::Button
          getter restart : RaylibWidgets::Button
          # "Choose..." beside the form's file field, and the open browser's Select and Cancel.
          getter choose : RaylibWidgets::Button
          getter select : RaylibWidgets::Button
          getter browse_cancel : RaylibWidgets::Button
          # Where the open browser drew each listed row (its index in the browser's entries), so a click finds it.
          property browse_rows = [] of {Int32, Int32, Int32, Int32, Int32}
          # Where the LAN tick (and its label) is drawn, as {x, y, w, h}, so a click finds it.
          property lan_tick : {Int32, Int32, Int32, Int32} = {0, 0, 0, 0}
          # Where each row is drawn, by notebook name, so a click selects it.
          property row_boxes = [] of {String, Int32, Int32, Int32, Int32}
          # Where the form's two fields are drawn, as {x, y, w, h}, so a click finds them.
          property path_box : {Int32, Int32, Int32, Int32} = {0, 0, 0, 0}
          property name_box : {Int32, Int32, Int32, Int32} = {0, 0, 0, 0}

          def initialize
            @attach = RaylibWidgets::Button.new("Attach a notebook...", "router-attach", 190, 30, false)
            @copy = RaylibWidgets::Button.new("Copy address", "router-copy", 150, 30, false)
            @start = RaylibWidgets::Button.new("Start the service now", "router-start", 190, 30, false)
            @submit = RaylibWidgets::Button.new("Attach", "router-attach-go", 100, 32, true)
            @cancel = RaylibWidgets::Button.new("Cancel", "router-attach-cancel", 100, 32, true)
            @detach = RaylibWidgets::Button.new("Detach...", "router-detach", 120, 30, false)
            @pairings = RaylibWidgets::Button.new("Pairings...", "router-pairings", 130, 30, false)
            @detach_go = RaylibWidgets::Button.new("Detach", "router-detach-go", 130, 34, true)
            @detach_cancel = RaylibWidgets::Button.new("Cancel", "router-detach-cancel", 110, 34, true)
            @restart = RaylibWidgets::Button.new("Restart the service", "router-restart", 190, 30, true)
            @choose = RaylibWidgets::Button.new("Choose...", "router-choose", CHOOSE_W, FIELD_H, true)
            @select = RaylibWidgets::Button.new("Select", "router-browse-select", 100, 32, false)
            @browse_cancel = RaylibWidgets::Button.new("Cancel", "router-browse-cancel", 100, 32, true)
          end
        end

        # `panels` says what is open over the list: the attach form takes the place of the button row, as
        # frame router-2 draws it, and sits above the status line however long the list is; the selected row
        # has the blue edge and lets "Detach..." act on it; the confirmation covers the window (router-5b).
        def self.frame(state : State, width : Int32, height : Int32, faces : Faces, buttons : Buttons,
                       panels : Panels = Panels.new) : Nil
          form = panels.form
          attempt = panels.attempt
          Raylib.clear_background(Palette.background)
          title_bar(width, faces)
          if (page = panels.pairs) && state.running
            pairs_screen(page, state, panels, width, height, faces, buttons)
            return
          end
          heading(state, width, faces)
          view = ListView.new(state.entries.size * (ROW_H + ROW_GAP), height - STATUS_H - ROWS_TOP - below_list(state, panels, width, faces))
          panels.list.update(view.content, view.height)
          y = rows(state, panels, view, width, faces, buttons)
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
            button_row(state, panels, y, width, height, faces, buttons)
          end
          if (dialog = panels.dialog) && state.running
            detach_dialog(dialog, width, height, faces, buttons)
          end
          status_bar(state, width, height, faces)
        end

        # The room the notebook list has (bug ROUTERSCROLL). Everything under the list -- the service's band,
        # the button row or the attach form, and the LAN section -- is laid out first, from the status line up,
        # and the list gets what is left. When the cards fit, the list is as tall as they are and the window is
        # laid out as it always was. When they do not, the list is the room, it scrolls, and nothing under it
        # moves up over it.
        record ListView, content : Int32, room : Int32 do
          def scrolls? : Bool
            content > room
          end

          # The list's height on screen. A scrolled list keeps a card's gap under it, as a list that fits does
          # under its last card, and is never less than one card, so a window too short for anything still
          # shows one.
          def height : Int32
            scrolls? ? {room - ROW_GAP, ROW_H}.max : content
          end

          # Where what comes under the list starts.
          def bottom : Int32
            ROWS_TOP + (scrolls? ? height + ROW_GAP : content)
          end
        end

        # Each card the list's view shows, scrolled by `panels.list` and cut to the view, and the bar beside them
        # when they do not all fit. Returns where what comes under the list starts.
        private def self.rows(state : State, panels : Panels, view : ListView, width : Int32, faces : Faces,
                              buttons : Buttons) : Int32
          buttons.row_boxes.clear
          top = ROWS_TOP
          bottom = ROWS_TOP + view.height
          offset = panels.list.offset
          Raylib.begin_scissor_mode(0, top, width, view.height) if view.scrolls?
          state.entries.each_with_index do |entry, i|
            y = ROWS_TOP + i * (ROW_H + ROW_GAP) - offset
            next if y + ROW_H <= top || y >= bottom
            row(entry, y, width, faces, entry.name == panels.selected,
              state.status.try { |status| status.scope_text unless status.all_interfaces }, state.summaries[entry.name]?)
            # Only the part of a card that is shown takes a click.
            shown_top = {y, top}.max
            buttons.row_boxes << {entry.name, MARGIN, shown_top, width - 2 * MARGIN, {y + ROW_H, bottom}.min - shown_top}
          end
          Raylib.end_scissor_mode if view.scrolls?
          list_scrollbar(panels, view, width)
          view.bottom
        end

        LIST_BAR_W   = 6
        LIST_BAR_GAP = 8

        # In the margin right of the cards, the height of the list's view. Drawn only while the list scrolls.
        private def self.list_scrollbar(panels : Panels, view : ListView, width : Int32) : Nil
          unless view.scrolls?
            panels.list_bar.drawn(nil)
            return
          end
          track = {width - MARGIN + LIST_BAR_GAP, ROWS_TOP, LIST_BAR_W, view.height}
          panels.list_bar.drawn(track)
          x, y, w, h = track
          thumb_y, thumb_h = panels.list.thumb(h)
          Raylib.draw_rectangle(x, y, w, h, Chrome.control)
          Raylib.draw_rectangle(x, y + thumb_y, w, thumb_h, Chrome.thumb)
          outline(x, y, w, h, Chrome.border)
        end

        # How tall everything under the list is, with the gaps `frame` leaves: the band the service's state
        # draws, then the attach form, or the button row and the LAN section, and the 8 pixels above the
        # status line that `attach_form` and `lan_panel` keep. A list that fits leaves the window laid out
        # exactly as it was before the list could scroll.
        private def self.below_list(state : State, panels : Panels, width : Int32, faces : Faces) : Int32
          return down_band_height(width, faces, panels.attempt) + 12 unless state.running
          band = if state.problem
                   56
                 elsif state.entries.empty?
                   40
                 else
                   0
                 end
          return band + FORM_H + 8 if panels.form
          # With no LAN section the button row may sit on the status line.
          return band + 4 + 30 unless status = state.status
          band + 4 + 30 + 16 + lan_height(status, panels, width, faces) + 8
        end

        # One notebook's pairings page, or its held forks, in place of the list, with the detach confirmation
        # over it when one is open.
        private def self.pairs_screen(page : PairsPage, state : State, panels : Panels, width : Int32, height : Int32,
                                      faces : Faces, buttons : Buttons) : Nil
          if held = page.held
            PairsDraw.held(held, width, height, faces, buttons.pairs_hits)
          else
            key_signed = state.entries.find { |entry| entry.name == page.name }.try(&.key_signed)
            PairsDraw.page(page, state.status, width, height, faces, buttons.pairs_hits, key_signed: key_signed)
            if removing = page.removing
              PairsDraw.remove_dialog(removing, page.path, width, height, faces, buttons.pairs_hits)
            end
          end
          detach_dialog(panels.dialog.not_nil!, width, height, faces, buttons) if panels.dialog
          status_bar(state, width, height, faces)
        end

        # The buttons under the list (Attach, Detach, Pairings, Copy address) and the LAN panel below them.
        private def self.button_row(state : State, panels : Panels, y : Int32, width : Int32, height : Int32,
                                    faces : Faces, buttons : Buttons) : Nil
          buttons.detach.enabled = state.running && !panels.selected.nil?
          buttons.pairings.enabled = state.running && !panels.selected.nil?
          buttons.copy.enabled = state.running && !panels.selected.nil? && !state.status.nil?
          buttons.attach.place(MARGIN, y + 4)
          buttons.detach.place(MARGIN + 190 + 10, y + 4)
          buttons.pairings.place(MARGIN + 190 + 10 + 120 + 10, y + 4)
          buttons.copy.place(MARGIN + 190 + 10 + 120 + 10 + 130 + 10, y + 4)
          button(buttons.attach, faces) if state.running
          if state.running
            buttons.detach.enabled? ? primary_button(buttons.detach, faces) : button(buttons.detach, faces)
            buttons.pairings.enabled? ? primary_button(buttons.pairings, faces) : button(buttons.pairings, faces)
            button(buttons.copy, faces)
          end
          if state.running && (status = state.status)
            lan_panel(status, panels, y + 4 + 30 + 16, width, height, faces, buttons)
          end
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
          # Where it listens, who can reach it, and how long it has run (frames router-5 and router-8).
          if state.running && (status = state.status)
            x = MARGIN + width_of(faces.bold, label, 24) + 18 + width_of(faces.regular, "service running", 13) + 20 + 8
            text(faces.regular, "#{status.address_text}  #{status.scope_text}  #{status.uptime_text}", x, 49, 12, Palette.muted)
          end
        end

        # A small outlined label: the frames' "serving", "paused" and so on.
        private def self.pill(label : String, color : Raylib::Color, x : Int32, y : Int32, faces : Faces) : Nil
          w = width_of(faces.regular, label, 13) + 20
          outline(x, y, w, 22, color)
          text(faces.regular, label, x + 10, y + 4, 13, color)
        end

        # The room a row's name has before the state pill, which starts at MARGIN + 330 (REVIEW 1693: a long notebook
        # name ran under the pill and neither could be read).
        NAME_WIDTH = 330 - 16 - 14

        # `text` cut to `max` pixels wide at `size`, ending in "..." when something was cut.
        private def self.fit(face : Raylib::Font, text : String, size : Int32, max : Int32) : String
          return text if width_of(face, text, size) <= max
          cut = text.size
          while cut > 1 && width_of(face, text[0, cut] + "...", size) > max
            cut -= 1
          end
          text[0, cut] + "..."
        end

        private def self.state_color(state : String) : Raylib::Color
          case state
          when "serving" then Palette.seen_added
          when "paused"  then Palette.muted
          else                Chrome.error
          end
        end

        private def self.row(entry : Entry, y : Int32, width : Int32, faces : Faces, selected : Bool = false,
                             scope : String? = nil, summary : Summary? = nil) : Nil
          w = width - 2 * MARGIN
          outline(MARGIN, y, w, ROW_H, selected ? Raylib::SKYBLUE : Chrome.border_quiet)
          outline(MARGIN + 1, y + 1, w - 2, ROW_H - 2, Raylib::SKYBLUE) if selected
          text(faces.bold, fit(faces.bold, entry.name, 18, NAME_WIDTH), MARGIN + 16, y + 10, 18, Palette.text)
          text(faces.mono, entry.address, MARGIN + 16, y + 36, 12, Palette.muted)
          text(faces.mono, entry.path, MARGIN + 16, y + 52, 12, Palette.muted)
          pill(entry.state, state_color(entry.state), MARGIN + 330, y + 10, faces)
          after = summary_line(summary, entry, MARGIN + 330 + width_of(faces.regular, entry.state, 13) + 20 + 12, y + 10, faces)
          # Frame F7a (plan 2745, HK6e): this computer's key is not signed for the notebook, in "1 waiting"'s amber.
          pill(Entry::KEY_NOT_SIGNED, Palette.remark, after, y + 10, faces) if entry.needs_signing?
          if detail = entry.detail
            text(faces.regular, detail, MARGIN + 330, y + 44, 13, Palette.muted)
          end
          # A serving notebook says who reaches it when the service listens on loopback only (frame router-8).
          text(faces.regular, scope, MARGIN + 330, y + 44, 13, Palette.muted) if scope && entry.detail.nil? && entry.state == "serving"
        end

        # Beside the state pill (frame router-3): how many keys are paired, and an amber "N waiting" when requests
        # wait on the notebook. Nothing for a notebook the service did not report on. Returns where the next pill goes:
        # 14 px past what it drew, or `x` when it drew nothing.
        private def self.summary_line(summary : Summary?, entry : Entry, x : Int32, y : Int32, faces : Faces) : Int32
          return x unless summary && entry.state == "serving"
          label = summary.keys == 0 ? "no key paired yet" : "#{summary.keys} key#{summary.keys == 1 ? "" : "s"} paired"
          text(faces.regular, label, x, y + 4, 13, Palette.muted)
          after = x + width_of(faces.regular, label, 13) + 14
          return after if summary.waiting == 0
          waiting = "#{summary.waiting} waiting"
          pill(waiting, Palette.remark, after, y, faces)
          after + width_of(faces.regular, waiting, 13) + 20 + 14
        end

        # Frame router-2: the form that attaches a notebook, in the place the
        # button row takes. The path is typed, pasted or chosen with "Choose...",
        # which opens the file browser over the form (`browser`).
        private def self.attach_form(form : AttachForm, y : Int32, width : Int32, faces : Faces, buttons : Buttons) : Nil
          x = MARGIN
          w = width - 2 * MARGIN
          Raylib.draw_rectangle(x, y, w, FORM_H, Palette.embed_band)
          outline(x, y, w, FORM_H, Raylib::SKYBLUE)
          outline(x + 1, y + 1, w - 2, FORM_H - 2, Raylib::SKYBLUE)
          if browser = form.browser
            browser(form, browser, x, y, w, faces, buttons)
            return
          end
          text(faces.bold, "Attach a notebook", x + 16, y + 14, 16, Palette.text)
          text(faces.regular, "File", x + 16, y + 44, 12, Palette.muted)
          buttons.path_box = {x + 16, y + 62, w - 32 - CHOOSE_W - 10, FIELD_H}
          field(form.path, form.focus == AttachForm::FOCUS_PATH, buttons.path_box, faces)
          buttons.choose.place(x + w - 16 - CHOOSE_W, y + 62)
          button(buttons.choose, faces)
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

        # The file browser over the attach form: where it is looking, the folders and notebook files in it
        # (the selected one with the blue edge, '..' first), and Select, which takes a notebook file.
        private def self.browser(form : AttachForm, browser : RaylibWidgets::FileBrowser, x : Int32, y : Int32, w : Int32,
                                 faces : Faces, buttons : Buttons) : Nil
          text(faces.bold, "Choose a notebook file", x + 16, y + 14, 16, Palette.text)
          shown = form.browser_label || browser.directory
          text(faces.mono, shown, x + 16, y + 44, 12, Palette.muted)
          buttons.browse_rows.clear
          first = (browser.selected - BROWSE_ROWS + 1).clamp(0, {browser.entries.size - BROWSE_ROWS, 0}.max)
          list_y = y + 64
          Raylib.draw_rectangle(x + 16, list_y - 2, w - 32, BROWSE_ROWS * BROWSE_ROW_H + 4, Palette.background)
          outline(x + 16, list_y - 2, w - 32, BROWSE_ROWS * BROWSE_ROW_H + 4, Chrome.border)
          browser.entries.each_with_index.skip(first).first(BROWSE_ROWS).each_with_index do |(entry, index), slot|
            row_y = list_y + slot * BROWSE_ROW_H
            if index == browser.selected
              Raylib.draw_rectangle(x + 17, row_y, w - 34, BROWSE_ROW_H, Chrome.control)
              Raylib.draw_rectangle(x + 17, row_y, 3, BROWSE_ROW_H, Raylib::SKYBLUE)
            end
            label = entry.directory ? "#{entry.name}/" : entry.name
            text(faces.mono, label, x + 28, row_y + 4, 13, entry.directory ? Palette.muted : Chrome.ink)
            buttons.browse_rows << {index, x + 16, row_y, w - 32, BROWSE_ROW_H}
          end
          buttons.select.enabled = !!browser.selected_entry.try { |entry| !entry.directory }
          buttons.select.place(x + 16, y + 208)
          buttons.browse_cancel.place(x + 16 + 100 + 10, y + 208)
          buttons.select.enabled? ? primary_button(buttons.select, faces) : button(buttons.select, faces)
          button(buttons.browse_cancel, faces)
          text(faces.regular, "Up and Down move, Enter opens a folder or takes a file, Escape comes back.", x + 16 + 220 + 10, y + 216, 12, Palette.muted)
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

        # Frame router-5b: the confirmation to detach, over the dimmed window. It says in plain words what
        # happens and what does not, because the keys outliving the router surprises people.
        private def self.detach_dialog(dialog : DetachDialog, width : Int32, height : Int32, faces : Faces, buttons : Buttons) : Nil
          Raylib.draw_rectangle(0, BAR_H + 1, width, height - BAR_H - STATUS_H - 1, Raylib::Color.new(r: 0, g: 0, b: 0, a: 90))
          w = 580
          x = (width - w) // 2
          y = 96
          lines = [
            {"What happens:", true},
            {"- #{dialog.address} stops answering at once. A phone mid-sync gets 404.", false},
            {"- The router forgets this notebook and its code.", false},
            {"What does not:", true},
            {"- #{dialog.path} is not changed, moved or deleted.", false},
            {"- Its paired keys stay in the file. Attach it again, here or on another router, and they still sign in without a code.", false},
            {"- Answers phones sent are already in the file.", false},
          ]
          wrapped = [] of {String, Bool}
          lines.each { |line, bold| wrap(line, w - 48, bold ? faces.bold : faces.regular, 13).each { |part| wrapped << {part, bold} } }
          error_lines = dialog.error ? wrap(dialog.error.not_nil!, w - 48, faces.regular, 13).first(3) : [] of String
          h = 92 + wrapped.size * 20 + (error_lines.empty? ? 0 : error_lines.size * 17 + 8) + 70
          Raylib.draw_rectangle(x, y, w, h, Palette.background)
          outline(x, y, w, h, Chrome.border)
          outline(x + 1, y + 1, w - 2, h - 2, Chrome.border)
          text(faces.bold, "Detach #{dialog.name} from this router?", x + 24, y + 22, 17, Palette.text)
          ty = y + 58
          wrapped.each do |line, bold|
            text(bold ? faces.bold : faces.regular, line, x + 24, ty, 13, Palette.text)
            ty += 20
          end
          unless error_lines.empty?
            ty += 8
            error_lines.each { |line| text(faces.regular, line, x + 24, ty, 13, Chrome.error); ty += 17 }
          end
          buttons.detach_go.place(x + 24, y + h - 54)
          buttons.detach_cancel.place(x + 24 + 130 + 10, y + h - 54)
          primary_button(buttons.detach_go, faces)
          button(buttons.detach_cancel, faces)
        end

        # Frame router-8: "Who can reach this router", under the buttons: the tick for the LAN, what it means, the
        # service's refusal if it refused, and, while the saved choice is not what the service bound, the amber box
        # with "Restart the service". Drawn above the status line however long the list is.
        private def self.lan_panel(status : ServiceStatus, panels : Panels, y : Int32, width : Int32, height : Int32,
                                   faces : Faces, buttons : Buttons) : Nil
          choice = LanChoice.for(status)
          x = MARGIN
          w = width - 2 * MARGIN
          help = lan_help(choice, width, faces)
          error_lines = lan_errors(panels, width, faces)
          h = lan_height(status, panels, width, faces)
          y = [y, height - STATUS_H - h - 8].min
          outline(x, y, w, h, Raylib::SKYBLUE)
          outline(x + 1, y + 1, w - 2, h - 2, Raylib::SKYBLUE)
          text(faces.bold, "Who can reach this router", x + 16, y + 14, 16, Palette.text)
          box = {x + 16, y + 44, 22, 22}
          outline(box[0], box[1], box[2], box[3], Chrome.border)
          Raylib.draw_rectangle(box[0] + 5, box[1] + 5, 12, 12, Chrome.ink) if choice.checked?
          text(faces.regular, "Allow connections from other devices on this network (LAN)", x + 48, y + 47, 14, Palette.text)
          buttons.lan_tick = {x + 16, y + 40, w - 32, 30}
          ty = y + 76
          help.each { |line| text(faces.regular, line, x + 48, ty, 12, Palette.muted); ty += 16 }
          error_lines.each { |line| text(faces.regular, line, x + 16, ty + 4, 13, Chrome.error); ty += 17 }
          return unless choice.pending?
          by = ty + 10
          Raylib.draw_rectangle(x + 16, by, w - 32, 58, Palette.embed_band)
          outline(x + 16, by, w - 32, 58, Palette.remark)
          text(faces.regular, "This takes effect when the service restarts. Notebooks stop answering for a moment.", x + 28, by + 6, 13, Palette.text)
          restarting = !panels.restart.nil?
          buttons.restart.enabled = !restarting
          buttons.restart.place(x + 28, by + 22)
          restarting ? button(buttons.restart, faces, "Restarting...") : primary_button(buttons.restart, faces)
        end

        private def self.lan_help(choice : LanChoice, width : Int32, faces : Faces) : Array(String)
          wrap(choice.help_lines.join(" "), width - 2 * MARGIN - 70, faces.regular, 12)
        end

        private def self.lan_errors(panels : Panels, width : Int32, faces : Faces) : Array(String)
          panels.lan_error.try { |error| wrap(error, width - 2 * MARGIN - 32, faces.regular, 13).first(2) } || [] of String
        end

        # The LAN section's height, which `below_list` needs before anything is drawn.
        private def self.lan_height(status : ServiceStatus, panels : Panels, width : Int32, faces : Faces) : Int32
          choice = LanChoice.for(status)
          82 + lan_help(choice, width, faces).size * 16 + lan_errors(panels, width, faces).size * 17 + (choice.pending? ? 70 : 0)
        end

        private def self.down_band_failures(width : Int32, faces : Faces, attempt : StartAttempt?) : Array(String)
          attempt.try(&.message).try { |failure| wrap(failure, width - 2 * MARGIN - 32, faces.regular, 13).first(3) } || [] of String
        end

        private def self.down_band_height(width : Int32, faces : Faces, attempt : StartAttempt?) : Int32
          150 + down_band_failures(width, faces, attempt).size * 17
        end

        private def self.down_band(y : Int32, width : Int32, faces : Faces, buttons : Buttons, attempt : StartAttempt? = nil) : Int32
          w = width - 2 * MARGIN
          failure_lines = down_band_failures(width, faces, attempt)
          h = down_band_height(width, faces, attempt)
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
          text(faces.regular, "Question rejected: #{problem}", MARGIN + 16, y + 14, 13, Chrome.error)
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
                   base = state.status.try(&.bar_text(n)) || "service running - #{n} notebook#{n == 1 ? "" : "s"}"
                   needs = state.summaries.values.sum(&.waiting)
                   needs > 0 ? "#{base} - #{needs} need#{needs == 1 ? "s" : ""} you" : base
                 else
                   "service not running#{state.seen ? " - last seen #{state.seen}" : ""}"
                 end
          text(faces.regular, line, 10, y + 5, 13, Chrome.text)
        end
      end
    end
  end
end
