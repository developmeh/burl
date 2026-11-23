require "raylib-cr/raygui"
require "./app"
require "./footer"

module Burl
  module UI
    class App
      # Plan 280, ORPHANFORKS (REVIEW 1589; Paul, 2026-11-22: "B. But call
      # it Held Forks", the row spelled "Held forks...", and frames 04 to 06
      # "Yes, as drawn"): the forks this notebook holds for a phone, from
      # the File menu, each with a Forget button. It is
      # `burl-backend forks` and `burl-backend forget` without the command
      # line.
      #
      # A fork stays pinned here until the phone's next pull retires it, so
      # a phone that lost its copy leaves one behind that nothing but a
      # person can release. Forgetting cannot be undone, so it asks first
      # (frame 05) and says what happens to a phone still holding the copy.
      #
      # The list is read once, when the panel opens and after each Forget:
      # `Fork.held_forks` walks the store twice per fork, which is about what
      # a compaction's mark costs and is not something to do every frame.

      HELD_FORKS_W         = 440
      HELD_FORKS_H         = 600
      HELD_FORKS_CARD_H    =  76
      HELD_FORKS_CARD_GAP  =   8
      HELD_FORKS_LIST_TOP  = 104
      HELD_FORKS_CLOSE_W   = 120
      HELD_FORKS_FORGET_W  =  76
      HELD_FORKS_CONFIRM_W = 380
      HELD_FORKS_CONFIRM_H = 170

      # The cards' second and third lines, at the size frame 04 draws them: at
      # the menu size the drained line did not fit beside Forget.
      HELD_FORKS_DETAIL_SIZE = 12

      HELD_FORKS_TITLE = "Forks held for a phone"
      HELD_FORKS_INTRO = "Forks served to a phone, newest first. Each keeps its notes from " \
                         "being freed here until it is forgotten. A phone's next Sync retires " \
                         "the fork it holds; one a phone lost stays until you forget it."
      HELD_FORKS_EMPTY      = "No forks are held for a phone."
      HELD_FORKS_EMPTY_HINT = "A phone's pull makes one; its next Sync retires it."
      HELD_FORKS_NEWEST     = "the newest: a phone likely holds it"

      @held_forks = [] of Burl::Fork::Held
      # The fork a Forget is being asked about, by index into the list.
      @held_forks_confirm : Int32? = nil
      @held_forks_scroll = 0
      @held_forks_return : Mode = Mode::Tree

      private def held_forks_actions : Hash(String, Proc(Nil))
        verb_table({
          "held-forks"        => -> { open_held_forks!; nil },
          "held-forks-close"  => -> { close_held_forks!; nil },
          "held-forks-escape" => -> { held_forks_escape!; nil },
          "held-forks-ask"    => -> { ask_forget_held_fork!(0); nil },
          "held-forks-cancel" => -> { @held_forks_confirm = nil; nil },
          "held-forks-forget" => -> { forget_held_fork!; nil },
        } of String => Proc(Nil))
      end

      private def open_held_forks! : Nil
        # Opened from the File menu, whose row fires while `@mode` is still
        # `FileMenu`: closing returns to the tree, not to a menu that is no
        # longer drawn (found by the real-display pass, which pressed F10
        # again after closing and got nothing).
        @held_forks_return = @mode.file_menu? ? Mode::Tree : @mode
        refresh_held_forks!
        @held_forks_confirm = nil
        @held_forks_scroll = 0
        enter_held_forks_mode!
      end

      # The `serve-fork:<title>[:drained]` script step: what a serve does for a
      # phone that pulls, without a phone. The fork file is deleted at once;
      # home keeps the pin and the row, which is all the panel lists.
      def script_serve_fork!(title : String, drained : Bool) : Nil
        id = @notes.resolve_title(title) || raise "no note titled #{title.inspect}"
        path = File.tempname("burl-script-fork", ".burl")
        begin
          earlier = @db.published_copies.size
          copy = Burl::Fork.write!(@db, id, path, reason: Burl::Fork::SERVED_REASON)
          # A fixed clock, a day apart, so a frame and its rule do not depend
          # on when the harness ran: frame 04 is drawn at 2026-11-18 21:12 and
          # 2026-11-19 20:31.
          served = Time.utc(2026, 11, 18, 21, 12) + earlier.days
          drained_at = drained ? (served + 28.minutes).to_s("%Y-%m-%dT%H:%M:%S.000Z") : nil
          @db.db.exec("UPDATE published_copies SET created_at = ?, consumed_at = ? WHERE copy_id = ?",
            served.to_s("%Y-%m-%dT%H:%M:%S.000Z"), drained_at, copy.copy_id)
        ensure
          File.delete?(path)
        end
      end

      # The panel's rows and open question, as the text drawn, for the render
      # manifest (`app_manifest_pickers.cr`).
      private def held_forks_manifest(j : JSON::Builder) : Nil
        j.field "held_forks" do
          j.object do
            j.field "rows" do
              j.array do
                @held_forks.each_with_index do |fork, index|
                  j.string "#{held_fork_title(fork)} | #{held_fork_served_line(fork)} | #{held_fork_holds_line(fork, index.zero?)}"
                end
              end
            end
            question = @held_forks_confirm.try { |index| @held_forks[index]? }
            j.field "confirm", question ? "Forget the fork of “#{held_fork_title(question)}”?" : ""
          end
        end
      end

      private def refresh_held_forks! : Nil
        @held_forks = Burl::Fork.held_forks(@db)
      end

      private def close_held_forks! : Nil
        @held_forks_confirm = nil
        @held_forks = [] of Burl::Fork::Held
        leave_held_forks_mode!(@held_forks_return)
      end

      # Esc closes the question first and the panel second, as every
      # dialog with a nested question here does.
      private def held_forks_escape! : Nil
        if @held_forks_confirm
          @held_forks_confirm = nil
        else
          close_held_forks!
        end
      end

      private def ask_forget_held_fork!(index : Int32) : Nil
        @held_forks_confirm = index if @held_forks[index]?
      end

      private def forget_held_fork! : Nil
        index = @held_forks_confirm || return
        fork = @held_forks[index]? || return
        @held_forks_confirm = nil
        if @db.forget_copy!(fork.copy_id)
          say_status!("Forgot the fork of #{held_fork_title(fork)}")
        else
          say_status!("That fork is already gone")
        end
        refresh_held_forks!
        @held_forks_scroll = 0
      end

      # --- text ------------------------------------------------------------

      # The note's own title, without the quotes `Fork.note_of` puts round
      # it and without its "(not in this notebook now)" tail, for the row
      # and the question. A fork whose note cannot be read is "a fork".
      def held_fork_title(fork : Burl::Fork::Held) : String
        note = fork.note || return "a fork"
        return note unless note.starts_with?('"')
        close = note.rindex('"')
        close && close > 0 ? note[1...close] : note
      end

      # "2026-11-19 20:31" from the stored stamp.
      private def held_fork_stamp(stamp : String) : String
        stamp[0, 16].tr("T", " ")
      end

      def held_fork_served_line(fork : Burl::Fork::Held) : String
        drained = fork.consumed_at.try { |at| "drained #{held_fork_stamp(at)}" } || "never drained"
        "served #{held_fork_stamp(fork.created_at)} · #{drained}"
      end

      def held_fork_holds_line(fork : Burl::Fork::Held, newest : Bool) : String
        line = "holds #{held_fork_size(fork.bytes)}"
        newest ? "#{line} · #{HELD_FORKS_NEWEST}" : line
      end

      private def held_fork_size(bytes : Int64) : String
        if bytes < 1024
          "#{bytes} B"
        elsif bytes < 1024 * 1024
          "#{(bytes / 1024.0).round.to_i} KB"
        else
          "#{(bytes / (1024.0 * 1024)).round(1)} MB"
        end
      end

      # --- geometry --------------------------------------------------------

      def held_forks_bounds : Tuple(Int32, Int32, Int32, Int32)
        w = {HELD_FORKS_W, @window_w - 2 * FILE_BROWSER_MARGIN}.min
        h = {HELD_FORKS_H, content_h - 2 * FILE_BROWSER_MARGIN}.min
        {(@window_w - w) // 2, (content_h - h) // 2, w, h}
      end

      private def held_forks_close_bounds : Raylib::Rectangle
        x, y, w, h = held_forks_bounds
        Raylib::Rectangle.new(x: (x + w - FILE_BROWSER_PAD - HELD_FORKS_CLOSE_W).to_f32,
          y: (y + h - FILE_BROWSER_PAD - FILE_BROWSER_BUTTON_H).to_f32,
          width: HELD_FORKS_CLOSE_W.to_f32, height: FILE_BROWSER_BUTTON_H.to_f32)
      end

      # How many cards fit between the introduction and the Close button.
      private def held_forks_visible : Int32
        _, _, _, h = held_forks_bounds
        room = h - HELD_FORKS_LIST_TOP - FILE_BROWSER_BUTTON_H - 2 * FILE_BROWSER_PAD
        {room // (HELD_FORKS_CARD_H + HELD_FORKS_CARD_GAP), 1}.max
      end

      private def held_forks_card_y(slot : Int32) : Int32
        _, y, _, _ = held_forks_bounds
        y + HELD_FORKS_LIST_TOP + slot * (HELD_FORKS_CARD_H + HELD_FORKS_CARD_GAP)
      end

      private def held_forks_forget_bounds(slot : Int32) : Raylib::Rectangle
        x, _, w, _ = held_forks_bounds
        Raylib::Rectangle.new(x: (x + w - FILE_BROWSER_PAD - FILE_BROWSER_PAD - HELD_FORKS_FORGET_W).to_f32,
          y: (held_forks_card_y(slot) + 24).to_f32,
          width: HELD_FORKS_FORGET_W.to_f32, height: FILE_BROWSER_BUTTON_H.to_f32)
      end

      def held_forks_confirm_bounds : Tuple(Int32, Int32, Int32, Int32)
        x, y, w, _ = held_forks_bounds
        cw = {HELD_FORKS_CONFIRM_W, w - 2 * FILE_BROWSER_PAD}.min
        {x + (w - cw) // 2, y + 210, cw, HELD_FORKS_CONFIRM_H}
      end

      private def held_forks_confirm_button(index : Int32) : Raylib::Rectangle
        x, y, w, h = held_forks_confirm_bounds
        bw = index.zero? ? 100 : 104
        bx = index.zero? ? x + w - FILE_BROWSER_PAD - 104 - FILE_BROWSER_BUTTON_GAP - 100 : x + w - FILE_BROWSER_PAD - 104
        Raylib::Rectangle.new(x: bx.to_f32, y: (y + h - FILE_BROWSER_PAD - FILE_BROWSER_BUTTON_H - 8).to_f32,
          width: bw.to_f32, height: FILE_BROWSER_BUTTON_H.to_f32)
      end

      # --- input -----------------------------------------------------------

      private def update_held_forks : Nil
        return if dispatch_keys(Keys::Chain::HeldForksCommit) { |row| fire!(row); true }
        wheel = Raylib.get_mouse_wheel_move
        return if wheel.zero? || @held_forks_confirm
        overflow = {@held_forks.size - held_forks_visible, 0}.max
        @held_forks_scroll = (@held_forks_scroll - wheel.round.to_i).clamp(0, overflow)
      end

      # --- drawing ---------------------------------------------------------

      private def held_forks_wrap(text : String, width : Int32) : Array(String)
        lines = [] of String
        current = ""
        text.split(' ').each do |word|
          trial = current.empty? ? word : "#{current} #{word}"
          if current.empty? || measure_text(trial, MENU_FONT_SIZE) <= width
            current = trial
          else
            lines << current
            current = word
          end
        end
        lines << current unless current.empty?
        lines
      end

      private def draw_held_forks : Nil
        x, y, w, h = held_forks_bounds
        asking = !@held_forks_confirm.nil?
        Raylib.draw_rectangle(x, y, w, h, Palette.background)
        draw_thin_outline(x, y, w, h, file_browser_border_color)
        record_thin_outline("panel.held_forks.border", x, y, w, h)
        draw_text(HELD_FORKS_TITLE, x + FILE_BROWSER_PAD,
          y + (FILE_BROWSER_TITLE_H - MENU_FONT_SIZE) // 2, MENU_FONT_SIZE, Chrome.ink)
        draw_hrule(x + 1, y + FILE_BROWSER_TITLE_H, w - 2, file_browser_border_color)

        if @held_forks.empty?
          draw_held_forks_empty(x, y, w, h)
        else
          draw_held_forks_list(x, y, w, asking)
        end

        close = held_forks_close_bounds
        if asking
          draw_held_forks_inert_button(close, "Close")
          draw_held_forks_confirm
        elsif Raygui.button(close, "Close") != 0
          @actions["held-forks-close"].call
        end
      end

      private def draw_held_forks_empty(x : Int32, y : Int32, w : Int32, h : Int32) : Nil
        cx = x + w // 2
        mid = y + h // 2 - 40
        first = measure_text(HELD_FORKS_EMPTY, MENU_FONT_SIZE)
        draw_text(HELD_FORKS_EMPTY, cx - first // 2, mid, MENU_FONT_SIZE, Chrome.ink)
        second = measure_text(HELD_FORKS_EMPTY_HINT, MENU_FONT_SIZE)
        draw_text(HELD_FORKS_EMPTY_HINT, cx - second // 2, mid + 24, MENU_FONT_SIZE, Palette.muted)
      end

      private def draw_held_forks_list(x : Int32, y : Int32, w : Int32, asking : Bool) : Nil
        inner = w - 2 * FILE_BROWSER_PAD
        held_forks_wrap(HELD_FORKS_INTRO, inner).each_with_index do |line, index|
          draw_text(line, x + FILE_BROWSER_PAD, y + 34 + index * 19, MENU_FONT_SIZE, Palette.muted)
        end
        @held_forks.skip(@held_forks_scroll).first(held_forks_visible).each_with_index do |fork, slot|
          index = @held_forks_scroll + slot
          card_y = held_forks_card_y(slot)
          Raylib.draw_rectangle(x + FILE_BROWSER_PAD, card_y, inner, HELD_FORKS_CARD_H, Palette.background)
          draw_thin_outline(x + FILE_BROWSER_PAD, card_y, inner, HELD_FORKS_CARD_H, file_browser_border_color)
          text_w = inner - HELD_FORKS_FORGET_W - 3 * FILE_BROWSER_PAD
          left = x + 2 * FILE_BROWSER_PAD
          draw_text(Footer.truncate(held_fork_title(fork), text_w) { |s| measure_text(s, @settings.font_size) },
            left, card_y + 6, @settings.font_size, Chrome.ink)
          draw_text(Footer.truncate(held_fork_served_line(fork), text_w) { |s| measure_text(s, HELD_FORKS_DETAIL_SIZE) },
            left, card_y + 31, HELD_FORKS_DETAIL_SIZE, Palette.muted)
          draw_text(Footer.truncate(held_fork_holds_line(fork, index.zero?), text_w) { |s| measure_text(s, HELD_FORKS_DETAIL_SIZE) },
            left, card_y + 50, HELD_FORKS_DETAIL_SIZE, index.zero? ? Palette.remark : Palette.muted)
          button = held_forks_forget_bounds(slot)
          if asking
            draw_held_forks_inert_button(button, "Forget")
          elsif Raygui.button(button, "Forget") != 0
            ask_forget_held_fork!(index)
          end
        end
      end

      # A button that only looks like one, while a question is open over
      # it: a real one would take the click meant for the question.
      private def draw_held_forks_inert_button(bounds : Raylib::Rectangle, label : String) : Nil
        Raylib.draw_rectangle(bounds.x.to_i, bounds.y.to_i, bounds.width.to_i, bounds.height.to_i, Palette.background)
        draw_thin_outline(bounds.x.to_i, bounds.y.to_i, bounds.width.to_i, bounds.height.to_i, file_browser_border_color)
        label_w = measure_text(label, MENU_FONT_SIZE)
        draw_text(label, bounds.x.to_i + (bounds.width.to_i - label_w) // 2,
          bounds.y.to_i + (bounds.height.to_i - MENU_FONT_SIZE) // 2, MENU_FONT_SIZE, Palette.muted)
      end

      private def draw_held_forks_confirm : Nil
        index = @held_forks_confirm || return
        fork = @held_forks[index]? || return
        x, y, w, h = held_forks_confirm_bounds
        Raylib.draw_rectangle(x - 1, y - 1, w + 2, h + 2, Palette.muted)
        Raylib.draw_rectangle(x, y, w, h, Palette.background)
        draw_thin_outline(x, y, w, h, file_browser_border_color)
        record_thin_outline("panel.held_forks.question", x, y, w, h)
        draw_text("Forget the fork of “#{held_fork_title(fork)}”?", x + 14, y + 12, MENU_FONT_SIZE, Chrome.ink)
        body = "It frees #{held_fork_size(fork.bytes)} here. If a phone still holds this copy, its next Sync " \
               "still sends its answers home and pulls a new fork. Forgetting cannot be undone."
        held_forks_wrap(body, w - 28).each_with_index do |line, row|
          draw_text(line, x + 14, y + 40 + row * 18, MENU_FONT_SIZE, Chrome.ink)
        end
        if Raygui.button(held_forks_confirm_button(0), "Cancel") != 0
          @actions["held-forks-cancel"].call
        elsif Raygui.button(held_forks_confirm_button(1), "Forget") != 0
          @actions["held-forks-forget"].call
        end
      end
    end
  end
end
