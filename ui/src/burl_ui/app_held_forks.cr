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
      # The list is read off the frame, on a read-only handle of its own, in
      # two parts: the rows, then what each fork holds, which on a large
      # notebook takes seconds. The panel says so meanwhile, and closing it,
      # or quitting, stops the read (`Database#stop_reads_when`).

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
      HELD_FORKS_LOOKING    = "Looking..."
      HELD_FORKS_COUNTING   = "counting..."
      HELD_FORKS_JOB        = Jobs::HELD_FORKS
      HELD_SIZES_JOB        = Jobs::HELD_SIZES

      # nil while the rows are being read.
      @held_forks : Array(Burl::Fork::Listed)? = nil
      # What each holds, by copy id, as far as it is known.
      @held_sizes = {} of String => Int64
      # Which look the window is on: a read for an earlier one lands nowhere.
      @held_forks_look = Atomic(Int32).new(0)
      # The fork a Forget is being asked about, by copy id.
      @held_forks_confirm : String? = nil
      @held_forks_scroll = 0
      @held_forks_return : Mode = Mode::Tree

      private def held_forks_actions : Hash(String, Proc(Nil))
        verb_table({
          "held-forks"        => -> { open_held_forks!; nil },
          "held-forks-close"  => -> { close_held_forks!; nil },
          "held-forks-escape" => -> { held_forks_escape!; nil },
          "held-forks-ask"    => -> { @held_forks.try(&.first?).try { |fork| ask_forget_held_fork!(fork.copy_id) }; nil },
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
        @held_forks = nil
        @held_sizes.clear
        ask_held_rows!
        @held_forks_confirm = nil
        @held_forks_scroll = 0
        enter_held_forks_mode!
      end

      # The `serve-fork:<title>[:drained]` script step: what a serve does for a
      # phone that pulls, without a phone. The fork file is deleted at once;
      # home keeps the pin and the row, which is all the panel lists.
      def script_serve_fork!(title : String, drained : Bool) : Nil
        id = @notes.resolve_title(title) || raise "no note titled #{title.inspect}"
        Burl::PrivateTemp.within(Dir.tempdir, "fork.burl", "burl-script-fork") do |path|
          earlier = @db.published_copies.size
          copy = Burl::Fork.write!(@db, id, path, reason: Burl::Fork::SERVED_REASON)
          # A fixed clock, a day apart, so a frame and its rule do not depend
          # on when the harness ran: frame 04 is drawn at 2026-11-18 21:12 and
          # 2026-11-19 20:31.
          served = Time.utc(2026, 11, 18, 21, 12) + earlier.days
          drained_at = drained ? (served + 28.minutes).to_s("%Y-%m-%dT%H:%M:%S.000Z") : nil
          @db.db.exec("UPDATE published_copies SET created_at = ?, consumed_at = ? WHERE copy_id = ?",
            served.to_s("%Y-%m-%dT%H:%M:%S.000Z"), drained_at, copy.copy_id)
        end
      end

      # The panel's rows and open question, as the text drawn, for the render
      # manifest (`app_manifest_pickers.cr`).
      private def held_forks_manifest(j : JSON::Builder) : Nil
        j.field "held_forks" do
          j.object do
            j.field "rows" do
              j.array do
                if held = @held_forks
                  held.each_with_index do |fork, index|
                    j.string "#{held_fork_title(fork)} | #{held_fork_served_line(fork)} | #{held_fork_holds_line(fork, index.zero?)}"
                  end
                else
                  j.string HELD_FORKS_LOOKING
                end
              end
            end
            question = held_fork_asked
            j.field "confirm", question ? "Forget the fork of “#{held_fork_title(question)}”?" : ""
          end
        end
      end

      # The window has left the list it was reading: nothing more of it lands,
      # and the read itself stops.
      private def drop_held_look! : Nil
        @held_forks_look.add(1)
      end

      private def held_look?(db : Burl::Database, look : Int32) : Bool
        db.same?(@db) && look == @held_forks_look.get
      end

      private def ask_held_rows! : Nil
        db = @db
        look = @held_forks_look.add(1) + 1
        if db.in_memory?
          held_rows_landed!(db, look, Burl::Fork.listed_forks(db))
          return
        end
        path, current = db.path, @held_forks_look
        @jobs.submit(HELD_FORKS_JOB) do
          rows = App.held_read(path, current, look) { |reader| Burl::Fork.listed_forks(reader) }
          -> { held_rows_landed!(db, look, rows) if rows }
        end
        async_changed!
      end

      private def held_rows_landed!(db : Burl::Database, look : Int32, rows : Array(Burl::Fork::Listed)) : Nil
        return unless held_look?(db, look)
        @held_forks = rows
        async_changed!
        ask_held_sizes!(db, look) unless rows.empty?
      end

      # The rows are read again beside their sizes, in one snapshot, so a fork
      # forgotten or added meanwhile leaves or joins the list: no size is
      # matched to a row by its place.
      private def ask_held_sizes!(db : Burl::Database, look : Int32) : Nil
        if db.in_memory?
          held_sizes_landed!(db, look, App.held_sized(db))
          return
        end
        path, current = db.path, @held_forks_look
        @jobs.submit(HELD_SIZES_JOB) do
          found = App.held_read(path, current, look) { |reader| App.held_sized(reader) }
          -> { held_sizes_landed!(db, look, found) if found }
        end
        async_changed!
      end

      private def held_sizes_landed!(db : Burl::Database, look : Int32,
                                     found : {Array(Burl::Fork::Listed), Hash(String, Int64)}) : Nil
        return unless held_look?(db, look)
        rows, @held_sizes = found
        @held_forks = rows.select { |fork| @held_sizes.has_key?(fork.copy_id) }
        @held_forks_confirm = nil unless held_fork_asked
        async_changed!
      end

      def self.held_sized(db : Burl::Database) : {Array(Burl::Fork::Listed), Hash(String, Int64)}
        rows = Burl::Fork.listed_forks(db)
        {rows, Burl::Fork.held_sizes(db, rows.map(&.copy_id))}
      end

      # The work, off the frame, in one snapshot. nil for a look the window
      # has left, which is not read at all, or no further. A class method, so
      # it cannot reach an `App` ivar by accident.
      def self.held_read(path : String, current : Atomic(Int32), look : Int32,
                         & : Burl::Database -> T) : T? forall T
        return unless current.get == look
        reader = Burl::Database.open_reader(path, read_only: true)
        begin
          reader.stop_reads_when { current.get != look }
          reader.snapshot { yield reader }
        rescue ex : SQLite3::Exception
          raise ex if current.get == look
          nil
        ensure
          reader.close
        end
      end

      private def close_held_forks! : Nil
        drop_held_look!
        @held_forks_confirm = nil
        @held_forks = nil
        @held_sizes.clear
        count_held_forks! if @held_forks_return.settings?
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

      private def ask_forget_held_fork!(copy_id : String) : Nil
        @held_forks_confirm = copy_id
      end

      private def held_fork_asked : Burl::Fork::Listed?
        copy_id = @held_forks_confirm || return
        @held_forks.try &.find(&.copy_id.==(copy_id))
      end

      private def forget_held_fork! : Nil
        fork = held_fork_asked || return
        @held_forks_confirm = nil
        if @db.forget_copy!(fork.copy_id)
          say_status!("Forgot the fork of #{held_fork_title(fork)}")
        else
          say_status!("That fork is already gone")
        end
        # The row goes now; what the others hold may have changed with it.
        @held_forks = @held_forks.try &.reject(&.copy_id.==(fork.copy_id))
        @held_sizes.clear
        ask_held_sizes!(@db, @held_forks_look.add(1) + 1)
        @held_forks_scroll = 0
      end

      # --- text ------------------------------------------------------------

      # The note's own title, without the quotes `Fork.note_of` puts round
      # it and without its "(not in this notebook now)" tail, for the row
      # and the question. A fork whose note cannot be read is "a fork".
      def held_fork_title(fork : Burl::Fork::Listed) : String
        note = fork.note || return "a fork"
        return note unless note.starts_with?('"')
        close = note.rindex('"')
        close && close > 0 ? note[1...close] : note
      end

      # "2026-11-19 20:31" from the stored stamp.
      private def held_fork_stamp(stamp : String) : String
        stamp[0, 16].tr("T", " ")
      end

      def held_fork_served_line(fork : Burl::Fork::Listed) : String
        drained = fork.consumed_at.try { |at| "drained #{held_fork_stamp(at)}" } || "never drained"
        "served #{held_fork_stamp(fork.created_at)} · #{drained}"
      end

      def held_fork_holds_line(fork : Burl::Fork::Listed, newest : Bool) : String
        size = @held_sizes[fork.copy_id]?
        line = size ? "holds #{held_fork_size(size)}" : "holds: #{HELD_FORKS_COUNTING}"
        newest ? "#{line} · #{HELD_FORKS_NEWEST}" : line
      end

      def held_fork_question(fork : Burl::Fork::Listed) : String
        size = @held_sizes[fork.copy_id]?
        frees = size ? "It frees #{held_fork_size(size)} here." : "It frees the space only this fork uses here."
        "#{frees} If a phone still holds this copy, its next Sync " \
        "still sends its answers home and pulls a new fork. Forgetting cannot be undone."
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
        overflow = {(@held_forks.try(&.size) || 0) - held_forks_visible, 0}.max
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

        if (held = @held_forks).nil?
          looking = measure_text(HELD_FORKS_LOOKING, MENU_FONT_SIZE)
          draw_text(HELD_FORKS_LOOKING, x + (w - looking) // 2, y + h // 2 - 40, MENU_FONT_SIZE, Chrome.ink)
        elsif held.empty?
          draw_held_forks_empty(x, y, w, h)
        else
          draw_held_forks_list(held, x, y, w, asking)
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

      private def draw_held_forks_list(held : Array(Burl::Fork::Listed), x : Int32, y : Int32, w : Int32, asking : Bool) : Nil
        inner = w - 2 * FILE_BROWSER_PAD
        held_forks_wrap(HELD_FORKS_INTRO, inner).each_with_index do |line, index|
          draw_text(line, x + FILE_BROWSER_PAD, y + 34 + index * 19, MENU_FONT_SIZE, Palette.muted)
        end
        held.skip(@held_forks_scroll).first(held_forks_visible).each_with_index do |fork, slot|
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
            ask_forget_held_fork!(fork.copy_id)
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
        fork = held_fork_asked || return
        x, y, w, h = held_forks_confirm_bounds
        Raylib.draw_rectangle(x - 1, y - 1, w + 2, h + 2, Palette.muted)
        Raylib.draw_rectangle(x, y, w, h, Palette.background)
        draw_thin_outline(x, y, w, h, file_browser_border_color)
        record_thin_outline("panel.held_forks.question", x, y, w, h)
        draw_text("Forget the fork of “#{held_fork_title(fork)}”?", x + 14, y + 12, MENU_FONT_SIZE, Chrome.ink)
        body = held_fork_question(fork)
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
