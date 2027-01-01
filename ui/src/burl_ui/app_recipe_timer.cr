require "burl-backend/burl/recipe_timer"
require "./app"

module Burl
  module UI
    # Plan 430 RECIPE-TIMERS T2 (REVIEW 2188): the Settings row that turns
    # this notebook's recipes on while burl is closed, frames
    # rt-settings-off, rt-settings-on, rt-settings-off-again and
    # rt-settings-cannot. The timer itself is `Burl::RecipeTimer`; this row
    # does what `burl-backend recipes timer on|off PATH` does and says what
    # happened in the footer, in the same words.
    @[Part("window")]
    class App
      # A stand-in for the computer's timer under the render harness, so a
      # scenario that presses the button never touches the machine's
      # systemd or launchd. `installs` takes it; `no-session` refuses as a
      # Linux computer with no systemd user session does.
      #
      #   BURL_UI_RECIPE_TIMER=installs | no-session
      RECIPE_TIMER_STAND_IN = ENV["BURL_UI_RECIPE_TIMER"]?.presence

      @recipe_timer_service : Burl::RecipeTimer::Service? = nil

      private def recipe_timer_service : Burl::RecipeTimer::Service
        @recipe_timer_service ||= case RECIPE_TIMER_STAND_IN
                                  when nil          then Burl::RecipeTimer::Service.for_this_computer
                                  when "installs"   then Burl::RecipeTimer::StandIn.new(nil)
                                  when "no-session" then Burl::RecipeTimer::StandIn.new("this computer has no systemd user session")
                                  else                   raise ArgumentError.new("BURL_UI_RECIPE_TIMER is #{RECIPE_TIMER_STAND_IN.inspect}: expected installs or no-session")
                                  end
      end

      # Whether this notebook is on this computer's list, read again only
      # when the list file changes, so an open panel does not read it every
      # frame. Keyed on the notebook's path too, for a switch of notebook.
      # The link's own time, not its target's: home-manager links the list
      # from the store, where every file is dated 1970, and a switch
      # changes the link (plan 430 RECIPE-TIMERS T4).
      @recipe_timer_listed : {String, Time?, Bool, Bool}? = nil

      private def recipe_timer_list_state : {Bool, Bool}
        return {false, false} unless db_on_disk?
        path = File.expand_path(@db.path)
        stamp = File.info?(Burl::RecipeTimer::List.path, follow_symlinks: false).try(&.modification_time)
        if (memo = @recipe_timer_listed) && memo[0] == path && memo[1] == stamp
          return {memo[2], memo[3]}
        end
        listed = (Burl::RecipeTimer::List.read.includes?(path) rescue false)
        declared = Burl::RecipeTimer::List.declared?
        @recipe_timer_listed = {path, stamp, listed, declared}
        {listed, declared}
      end

      def recipe_timer_on? : Bool
        recipe_timer_list_state[0]
      end

      # Whether the list was set outside burl (home-manager's
      # services.burl-recipes writes it so): then that configuration, not
      # this row, decides which notebooks the timer runs.
      def recipe_timer_declared? : Bool
        recipe_timer_list_state[1]
      end

      def settings_recipe_timer_message : String
        if recipe_timer_declared?
          # Paul on 430: most people will not use home-manager, so the row
          # says what happens, and Show how says where to change it.
          recipe_timer_on? ? "Recipes run when closed" : "Runs only while burl is open"
        else
          recipe_timer_on? ? "Recipes run when closed" : "Run recipes when closed"
        end
      end

      # The button names what pressing it does, as the guidance row's does.
      # None for a notebook that is not a file on disk: there is nothing
      # for a timer to open. Show how when the list is set outside burl,
      # where no press here could change it (frames rt-settings-declared*).
      def settings_recipe_timer_button : SettingsShaderButton?
        return nil unless db_on_disk?
        label, action = if recipe_timer_declared?
                          {"Show how", "recipe-timer-how"}
                        elsif recipe_timer_on?
                          {"Turn off", "recipe-timer-off"}
                        else
                          {"Turn on", "recipe-timer-on"}
                        end
        row = settings_control_bounds(SETTINGS_ROW_RECIPE_TIMER)
        w = measure_text(label, MENU_FONT_SIZE) + 2 * SETTINGS_SHADER_BTN_PAD
        right = SETTINGS_PANEL_X + SETTINGS_LABEL_W + SETTINGS_CONTROL_W
        SettingsShaderButton.new(label, action, right - w, row.y.to_i, w, SETTINGS_CONTROL_H)
      end

      # `recipes timer on|off`'s own lines, said in the footer: the success
      # in its ordinary ink, "Can't run recipes when closed: ..." in error
      # ink (frame rt-settings-cannot).
      def set_recipe_timer!(on : Bool) : Nil
        return unless db_on_disk?
        said, err = IO::Memory.new, IO::Memory.new
        if on
          Burl::RecipeTimer.turn_on(@db.path, recipe_timer_service, said, err)
        else
          Burl::RecipeTimer.turn_off(@db.path, recipe_timer_service, said)
        end
        @recipe_timer_listed = nil
        if (refused = err.to_s.strip).empty?
          say_status!(said.to_s.strip)
        else
          say_refusal!(refused)
        end
      rescue Burl::RecipeTimer::List::Declared
        # The actions stay reachable from the keyboard with no button drawn.
        # The CLI names the option (`List::Declared`); here, the guide says how.
        say_refusal!("The timer is set outside burl. The guide says how to change it.")
      rescue ex : Burl::RecipeTimer::List::Unreadable | File::Error
        say_refusal!("Can't run recipes when closed: #{ex.message}")
      end

      # Show how, for a list set outside burl: where to change it, said in
      # the footer, with the guide's *Run recipes while burl is closed*
      # for the how (frames rt-settings-declared-how and -other-how).
      def show_recipe_timer_how! : Nil
        verb = recipe_timer_on? ? "remove" : "add"
        say_status!("The timer is set outside burl. The guide says how to #{verb} this notebook.")
      end

      getter drawn_settings_recipe_timer_button : SettingsShaderButton? = nil
      getter drawn_settings_recipe_timer_message : String = ""

      # Words, then a button, as the guidance row above it is drawn.
      private def draw_settings_recipe_timer_row : Nil
        row = settings_control_bounds(SETTINGS_ROW_RECIPE_TIMER)
        text_x = SETTINGS_PANEL_X + 6
        button = settings_recipe_timer_button
        limit = button ? button.x : SETTINGS_PANEL_X + SETTINGS_PANEL_W
        message = Footer.truncate(settings_recipe_timer_message, {limit - 6 - text_x, 0}.max) do |candidate|
          measure_text(candidate, MENU_FONT_SIZE)
        end
        @drawn_settings_recipe_timer_message = message
        @drawn_settings_recipe_timer_button = button
        draw_text(message, text_x, row.y.to_i + (SETTINGS_CONTROL_H - MENU_FONT_SIZE) // 2, MENU_FONT_SIZE, Chrome.ink)
        return unless button
        bounds = Raylib::Rectangle.new(x: button.x.to_f32, y: button.y.to_f32,
          width: button.w.to_f32, height: button.h.to_f32)
        return if Raygui.button(bounds, button.label) == 0
        unless act = @actions[button.action]?
          raise "burl: recipe timer row action #{button.action.inspect} has no matching action"
        end
        act.call
      end

      # The row, for the manifest, whenever the panel is open: the message
      # and the button, for the guidance row's reason.
      def write_settings_recipe_timer_manifest(j : JSON::Builder) : Nil
        return unless @mode == Mode::Settings
        j.field "settings_recipe_timer_row" do
          j.object do
            j.field "message", @drawn_settings_recipe_timer_message
            if b = @drawn_settings_recipe_timer_button
              j.field "button" do
                j.object do
                  j.field "label", b.label
                  j.field "action", b.action
                  j.field "bbox" { j.array { [b.x, b.y, b.w, b.h].each { |v| j.number v } } }
                end
              end
            end
          end
        end
      end

      # --- what ran while burl was closed (REVIEW 2188 items 5 and 6) -----

      # Which runs and reasons burl-ui has already said, per notebook: the
      # minute it last opened each one. burl-ui's own file, beside the
      # timer's `recipe-timer-checks.json`, which it only reads.
      RECIPE_TIMER_SEEN_FILE = "recipe-timer-seen.json"

      # The occurrence a check found busy, for `#recipe_timer_ran_message`
      # (frame rt-open-busy-then-ran).
      @recipe_timer_busy_at : String? = nil

      # Once per open, from `#reset_to!`: says in the footer what the timer
      # ran since burl last opened this notebook, or, in error ink, why it
      # couldn't run (frames rt-open-after-closed-runs, rt-open-could-not-run).
      # A busy check says nothing yet: burl runs what is due on its first
      # frame, and `#recipe_timer_ran_message` says it then.
      # Whether this launch has asked if the timer's burl moved: once, not
      # at every notebook switch.
      @recipe_timer_repoint_asked = false

      # The footer's line when the timer's burl-backend is gone and this
      # burl re-pointed it (plan 430 RECIPE-TIMERS T3: a moved burl.app), or
      # nil. A notebook's own news on opening is said instead, when it has
      # some.
      private def recipe_timer_repointed : {String, Bool}?
        return nil if @recipe_timer_repoint_asked
        @recipe_timer_repoint_asked = true
        now = Burl::RecipeTimer.repoint(recipe_timer_service, Burl::RecipeTimer.program[0]) || return nil
        {"burl moved, so the recipe timer now runs the burl in #{Burl::RecipeTimer.place(now)}.", false}
      rescue ex : Burl::RecipeTimer::CannotInstall
        {"burl moved, and the recipe timer can't follow it: #{ex.message}.", true}
      end

      private def say_recipe_timer_on_open! : Nil
        @recipe_timer_busy_at = nil
        return unless db_on_disk?
        path = File.expand_path(@db.path)
        seen_file = File.join(Burl::Paths.state_dir, RECIPE_TIMER_SEEN_FILE)
        seen_all = File.exists?(seen_file) ? (Hash(String, String).from_json(File.read(seen_file)) rescue {} of String => String) : {} of String => String
        seen = seen_all[path]?
        entry = (Burl::RecipeTimer::Checks.read[path]? rescue nil)
        refused = nil
        if entry && entry.outcome == "not_run" && (seen.nil? || entry.at > seen)
          if entry.reason == Burl::RecipeTimer::Reason::BUSY
            @recipe_timer_busy_at = entry.at[11, 5]?
          else
            refused = Burl::RecipeTimer::Notice.opened_not_run_text(entry.reason, entry.detail)
          end
        end
        moved = recipe_timer_repointed
        message = refused || recipe_timer_closed_runs_message(seen)
        if moved && !message
          message = moved[0]
          refused = moved[0] if moved[1]
        end
        # Nothing checked and nothing to say: the timer has never touched
        # this notebook on this computer, and a stamp would change nothing
        # the next open says. Writing it anyway put a file in the state
        # folder on every open of every notebook, which burl-crash-artifact
        # refuses: a run that only opens a notebook leaves nothing there.
        return unless entry || message
        seen_all[path] = Burl::Recipe::Schedule.stamp(schedule_now)
        Burl::RecipeTimer::Store.write_atomically(seen_file, seen_all.to_json)
        return unless message
        refused || message.includes?(" failed") ? say_refusal!(message) : say_status!(message)
      rescue File::Error | SQLite3::Exception | JSON::ParseException
        # The seen file could not be read or written, or the runs could not
        # be read: the footer still said it, and
        # the next open says it again rather than nothing.
      end

      # This computer's runs the timer made since `seen` (every one, the
      # first time), in the order they ran
      # (`Notice.closed_runs_text` words it), or nil.
      private def recipe_timer_closed_runs_message(seen : String?) : String?
        rows = @db.db.query_all(<<-SQL, Burl::DeviceId.current, seen || "", as: {String, String, String, String})
          SELECT recipe_stable_id, scheduled_for, outcome, detail FROM recipe_runs
           WHERE device = ? AND ran_at > ? AND outcome IN ('ran', 'failed')
           ORDER BY ran_at, scheduled_for
          SQL
        counts = [] of Int32
        runs = rows.select { |r| Burl::Recipe::Schedule.while_closed?(r[3]) }.map do |r|
          title = @notes.resolve_stable_id(r[0]).try { |id| @notes.find(id).try(&.title) } || "a recipe"
          count, at = recipe_timer_run_of(r[1], r[3])
          counts << count
          {title, at, r[2] == "failed"}
        end
        Burl::RecipeTimer::Notice.closed_runs_text(runs, counts)
      end

      # How many runs a row stands for, and when the last of them ran: a
      # group's are read with a bound, since a row can arrive from another file.
      private def recipe_timer_run_of(scheduled_for : String, detail : String) : {Int32, String}
        said = Burl::Recipe::RunDetail.read(detail)
        count = said["count"]?.try(&.as_i64?)
        last = said["last"]?.try(&.as_s?).try { |stamp| stamp[11, 5]? }
        if count && 1 < count <= 999_999_999 && last && last.matches?(/\A\d\d:\d\d\z/)
          return {count.to_i, last}
        end
        {1, scheduled_for.lchop(Burl::Recipe::Schedule::TRIGGERED)[11, 5]? || "?"}
      end

      # What `#run_due_recipes!` says when burl ran something the timer
      # found busy (frame rt-open-busy-then-ran), or nil. Said once. Nil too
      # when one of them failed or was skipped: that is said instead.
      def recipe_timer_ran_message(done : Array(Burl::Recipe::Schedule::Done)) : String?
        at = @recipe_timer_busy_at || return nil
        @recipe_timer_busy_at = nil
        return nil if done.empty? || done.any?(&.outcome.!=("ran"))
        Burl::RecipeTimer::Notice.busy_then_ran_text(at, done.map(&.title))
      end
    end
  end
end
