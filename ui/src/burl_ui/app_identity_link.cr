require "raylib-cr/raygui"
require "burl-backend/burl/identity_link"
require "burl-backend/burl/identity_alias"
require "burl-backend/burl/identity_trust_seen"
require "burl-backend/burl/identity_words"
require "./app"
require "./write_reason"
require "./footer"

module Burl
  module UI
    # Linking your own machines (plan 411, SLICE ID1-LINK, note 1107): the
    # Settings row "Machines: N linked", the Identity dialog it opens and
    # the Link a machine picker, drawn to REVIEW 1555's frames
    # (link-settings-row, link-dialog, link-picker, link-picker-empty) as
    # Paul approved them.
    #
    # The dialog and the picker are two more steps of the identity panel,
    # "machines" and "link", so they sit in its place and share its keys,
    # its Escape and its click-away; the walkthrough's own steps are
    # untouched by them.
    #
    # **Everything here is read from the file, never stored.** Which
    # machines are linked is `Burl::Identity::Link.state`, computed from the
    # halves each time the file's halves or keys change. The one write is
    # pressing Link, which signs this machine's half through ssh-agent
    # (`Link.sign_half!`); the other machine's half arrives with its copy.
    @[Part("identity")]
    class App
      LINK_ROW_H        = 48
      LINK_ALIAS_ROW_H  = 24
      LINK_ALIAS_INDENT = 26
      # What the dialog keeps below the aliases for the machines section and
      # its button, so a long list cannot push them off.
      LINK_ALIAS_RESERVED = 200
      LINK_PICK_ROW_H     =  68
      LINK_CHIP_H         =  18
      LINK_BUTTON_H       =  24
      LINK_OPEN_W         = 150
      LINK_PICK_W         =  70
      LINK_FP_X           = 120
      LINK_FONT_SIZE      =  14
      LINK_SMALL_SIZE     =  12
      LINK_WORDS_SIZE     =  15
      LINK_NAME_W         = 110
      LINK_GREEN          = Raylib::Color.new(r: 0x2e, g: 0x7d, b: 0x32, a: 0xff)
      LINK_GREEN_BG       = Raylib::Color.new(r: 0xe6, g: 0xf4, b: 0xe6, a: 0xff)
      LINK_PENDING        = Raylib::Color.new(r: 0x9a, g: 0x5b, b: 0x00, a: 0xff)
      LINK_PENDING_BG     = Raylib::Color.new(r: 0xff, g: 0xf4, b: 0xdc, a: 0xff)
      LINK_ASKS           = Raylib::Color.new(r: 0x2c, g: 0x53, b: 0x6f, a: 0xff)
      LINK_ASKS_BG        = Raylib::Color.new(r: 0xea, g: 0xf5, b: 0xff, a: 0xff)
      LINK_LIST_RULE      = Raylib::Color.new(r: 0xcc, g: 0xcc, b: 0xcc, a: 0xff)
      LINK_ROW_RULE       = Raylib::Color.new(r: 0xe2, g: 0xe2, b: 0xe2, a: 0xff)

      # The machines read last, and what they were read from: this file's
      # root, its halves and its keys. Any of the three changing (a link
      # made here, a copy drained in, identity changed) reads them again.
      @link_machines_cache : Tuple(Tuple(String, String, Int64, Int64, Int64), Array(Burl::Identity::Link::Machine))? = nil
      @link_aliases_cache : Tuple(Tuple(String, String, String), Array(Burl::Identity::Alias::Listed))? = nil

      # Forgets the machines and aliases read last, so the next frame reads them again. The one place the
      # two caches are written, for every action that changes who is linked (Link, Revoke key).
      def link_forget! : Nil
        link_drop_lists!
        # A machine linked or ended changes whose shaders draw (SHADER-TRUST).
        redecide_shaders!
      end

      # A write that links, and `#link_forget!` after it: also where it raises,
      # which may come after the link was written.
      private def forgetting_link(&) : Nil
        yield
      ensure
        link_forget!
      end

      # The two lists dropped and nothing more, for a change of notebook:
      # the notebook's own reset decides whose shaders draw.
      private def link_drop_lists! : Nil
        @link_machines_cache = nil
        @link_aliases_cache = nil
      end

      # The root this file signs as: its pin, else the global choice, else
      # nil, which is identity off for this file and no machines row.
      def link_home : Burl::Identity::Root?
        identity_store.for_file(@db.path)
      end

      # link-settings-row: "shown only while identity is on". Decided once
      # a frame: every place in the Settings form reads it, per row, and a
      # stat and a realpath each time would be ~100 a frame. Once a frame
      # also means an identity.json rewritten mid-frame cannot leave some
      # rows placed with the row and some without (burl-support2).
      @machines_shown_frame : Int32? = nil
      @machines_shown = false

      def machines_row_shown? : Bool
        return @machines_shown if @machines_shown_frame == @frame
        @machines_shown_frame = @frame
        @machines_shown = !link_home.nil?
      end

      # Every other machine root in this file, with where this machine
      # stands with each (`Link.machines`); empty with identity off.
      def link_machines : Array(Burl::Identity::Link::Machine)
        home = link_home || return [] of Burl::Identity::Link::Machine
        halves = @db.db.scalar("SELECT count(*) FROM cross_signatures").as(Int64)
        keys = @db.db.scalar("SELECT count(*) FROM identity_keys").as(Int64)
        # A revocation changes who is linked without touching either count.
        revocations = @db.db.scalar("SELECT count(*) FROM key_revocations").as(Int64)
        # The notebook is in the key: two notebooks can hold the same counts.
        key = {home.fingerprint, @db.notebook_id, halves, keys, revocations}
        if (cached = @link_machines_cache) && cached[0] == key
          return cached[1]
        end
        machines = Burl::Identity::Link.machines(@db.db, home.fingerprint)
        @link_machines_cache = {key, machines}
        machines
      rescue SQLite3::Exception
        [] of Burl::Identity::Link::Machine
      end

      # The aliases this machine's root certified, as the Identity dialog lists
      # them (ID1-ALIAS-2, j2-identity-aliases mark 1): read from the file and
      # kept until an identity row is added or taken away.
      def link_aliases : Array(Burl::Identity::Alias::Listed)
        home = link_home || return [] of Burl::Identity::Alias::Listed
        key = {home.fingerprint, @db.notebook_id, Burl::Identity::TrustSeen.stamp(@db.db)}
        if (cached = @link_aliases_cache) && cached[0] == key
          return cached[1]
        end
        aliases = Burl::Identity::Alias.list(@db.db, home.fingerprint)
        @link_aliases_cache = {key, aliases}
        aliases
      rescue SQLite3::Exception
        [] of Burl::Identity::Alias::Listed
      end

      # link-dialog marks 2 and 3: complete links, then pending ones, each
      # in `Link.machines`' order (by name).
      def link_listed(machines = link_machines) : Array(Burl::Identity::Link::Machine)
        machines.select(&.state.linked?) + machines.select(&.state.pending?)
      end

      # link-picker: every machine this one has not signed for yet, which
      # is the ones with no half and the ones whose half alone is here.
      def link_candidates(machines = link_machines) : Array(Burl::Identity::Link::Machine)
        machines.select { |m| m.state.none? || m.state.theirs? }
      end

      # The count the Settings row shows: complete links only, as the
      # frame's legend says ("a pending link is not counted").
      def linked_count : Int32
        link_machines.count(&.state.linked?)
      end

      def machines_row_label : String
        n = linked_count
        n.zero? ? "Machines: none linked" : "Machines: #{n} linked"
      end

      # The Settings row's words as the last frame drew them, for the render
      # manifest: counting linked machines is a query, and the manifest is
      # written after the database has closed, where a read opens a new
      # connection (plan 430's audit; the manifest read guard flagged every
      # identity scenario here). Written only by `#draw_settings_machines_row`.
      @drawn_machines_row : String? = nil

      # The manifest's `machines_row`: the drawn row while Settings shows
      # it, "absent" otherwise.
      def manifest_machines_row : String
        return "absent" unless @mode == Mode::Settings && machines_row_shown?
        @drawn_machines_row || "absent"
      end

      # A key's words, or its short fingerprint if it has none (a
      # fingerprint `Words` cannot read, which `Link.machines` never
      # lists, but this machine's own root could be).
      def link_words(fingerprint : String) : String
        Burl::Identity::Words.for(fingerprint) || short_fingerprint(fingerprint)
      end

      # ------------------------------------------------ the doors

      # "manage..." is `#open_machines_panel!`, in `app_identity.cr`.

      # The fingerprint each picker row showed on the last frame drawn,
      # by row. **A Link press acts on the machine the person saw**, never
      # on whatever the row holds by the time the press is handled: a drain
      # or another writer landing in between re-sorts the list, and signing
      # by index would sign this machine's half for a machine whose words
      # were never on screen (burl-support2's break pass, burl-coordinator's
      # must-fix). Cleared on the way in, so a press on the picker's first
      # frame, before anything was seen, signs nothing.
      @link_seen = {} of Int32 => String

      # The picker's first shown row, and how many rows showed on the last
      # frame (L4).
      @link_scroll = 0
      @link_fit = 0

      # The machine the pressed row showed on the frame BEFORE the button
      # went down on its Link (`#link_press_begin!`), or nil. raygui fires a
      # button on the RELEASE over it,
      # wherever the press began, and a drain can re-sort the list while the
      # button is held, so @link_seen alone proves only that the list held
      # still for the last frame, not that it shows what the person pressed
      # (burl-support2's M1 on the LINK break pass). Set on every press, to
      # nil when the press was not on a Link button, so a stale capture can
      # never match a later release.
      @link_pressed : String? = nil

      LINK_LIST_CHANGED = "The list changed as you pressed Link, so nothing was signed. Check the words, then press Link again."

      # link-dialog mark 4.
      def open_link_picker! : Nil
        identity_show!("link")
        @link_seen = {} of Int32 => String
        @link_scroll = 0
        @link_pressed = nil
      end

      # A press going down on the picker's row `index`: captures the
      # machine that row showed on the LAST frame, which is what the person
      # saw when they pressed, not the one this frame is drawing. A list
      # that re-sorts on the press frame itself then refuses too
      # (burl-support2's residual on M1, re-break of 880abd5d).
      def link_press_begin!(index : Int32) : Nil
        @link_pressed = @link_seen[index]?
      end

      # A release on the picker's row `index`. Signs only when the machine
      # under the pointer at the press, the machine the row showed on the
      # last frame and the machine it holds now are one and the same;
      # otherwise it signs nothing and says the list changed.
      def link_press!(index : Int32) : Nil
        identity_say!(nil)
        pressed = @link_pressed
        @link_pressed = nil
        seen = @link_seen[index]?
        if seen.nil? || pressed != seen || link_candidates[index]?.try(&.fingerprint) != seen
          identity_say!(LINK_LIST_CHANGED)
          return
        end
        link_machine!(seen)
      end

      # Signs this machine's half for `fingerprint`, by fingerprint, and
      # goes back to the dialog, where the machine now shows as linked or
      # pending. Refused unless the machine is still one the picker offers.
      # A refusal (no agent, the key not in it, the file busy) stays on the
      # picker with the line saying why, as ID1-ROOT's refusals read.
      def link_machine!(fingerprint : String) : Nil
        identity_say!(nil)
        unless link_candidates.any? { |m| m.fingerprint == fingerprint }
          identity_say!(LINK_LIST_CHANGED)
          return
        end
        home = link_home || return
        # Refuses at once on a held lock rather than waiting out the
        # connection's busy timeout inside the frame (Bind's reason,
        # `app_decorate.cr`).
        Burl::WriteTransaction.with_busy_timeout(0) do
          Burl::Identity::Link.sign_half!(@db.db, identity_store.signer(home), fingerprint)
        end
        link_forget!
        identity_show!("machines")
      rescue ex : Burl::Identity::SignRefused
        identity_say!(sign_refusal_line(ex) || ex.message)
      rescue ex : ArgumentError
        identity_say!(ex.message)
      rescue ex : SQLite3::Exception
        identity_say!(Burl::UI.identity_write_words(Burl::UI.write_reason(ex), "Not linked: the file is busy. Press Link again."))
      end

      # ------------------------------------------------ the Settings row

      # link-settings-row mark 1.
      private def draw_settings_machines_row(row : Int32) : Nil
        control = settings_control_bounds(row)
        record_region("panel.settings.machines_row", SETTINGS_PANEL_X, control.y.to_i,
          SETTINGS_LABEL_W + SETTINGS_CONTROL_W, SETTINGS_CONTROL_H)
        label = @drawn_machines_row = machines_row_label
        draw_settings_label(label, row)
        @actions["identity-machines"].call if Raygui.button(control, "manage...") != 0
      end

      # ------------------------------------------------ drawing

      # A chip, right-aligned at `right`, as the Serve list draws its tags.
      private def draw_link_chip(label : String, right : Int32, y : Int32,
                                 fg : Raylib::Color, bg : Raylib::Color) : Nil
        w = measure_text(label, LINK_SMALL_SIZE) + 24
        x = right - w
        Raylib.draw_rectangle(x, y, w, LINK_CHIP_H, bg)
        draw_thin_outline(x, y, w, LINK_CHIP_H, fg)
        draw_text(label, x + 12, y + 2, LINK_SMALL_SIZE, fg)
        record_region("panel.identity.chip", x, y, w, LINK_CHIP_H)
      end

      private def draw_link_name(name : String, x : Int32, y : Int32) : Nil
        draw_text(Footer.truncate(name, LINK_NAME_W) { |s| measure_text(s, LINK_FONT_SIZE) },
          x, y, LINK_FONT_SIZE, Palette.text)
      end

      # What the machines step draws in a box `room` pixels tall, from its
      # first line down: how many agents and linked machines get a row, and
      # the pixels left under them. `home_extra` is what this machine's row
      # takes over its usual height. The draw reads its counts from here.
      # While a trust change is not yet seen, the rows leave it room
      # (`#trust_look_held`).
      record LinkLayout, aliases : Int32, machines : Int32, under : Int32

      def link_machines_layout(room : Int32, home_extra : Int32 = 0) : LinkLayout
        home = link_home
        ended = home ? !link_home_ended_by.nil? : false
        held = home ? trust_look_held(ended) : 0
        row = 26 + (home ? home_extra : 0) + 46
        aliases = 0
        if home && !ended
          count = link_aliases.size
          if count.zero?
            row += IDENTITY_LINE_H + 8
          else
            aliases = {count, {(room - held - row - LINK_ALIAS_RESERVED) // LINK_ALIAS_ROW_H, 1}.max}.min
            row += (aliases + (count > aliases ? 1 : 0)) * LINK_ALIAS_ROW_H + 8
          end
        end
        row += 38
        listed = link_listed.size
        row += IDENTITY_LINE_H + 8 if listed.zero?
        machines = ((room - held - LINK_BUTTON_H - row) // LINK_ROW_H).clamp(0, listed)
        LinkLayout.new(aliases, machines, room - row - machines * LINK_ROW_H)
      end

      # link-dialog: this machine and its words, the linked and pending
      # machines, and Link a machine....
      private def draw_link_machines_step(left : Int32, row : Int32, text_w : Int32, bottom : Int32) : Int32
        right = left + text_w - 10
        home = link_home
        # Whose revocation ended this machine's own key, if one did (frame
        # f4b-r4). Kept for the manifest, which must not query.
        ended_by = @drawn_home_ended_by = home ? link_home_ended_by : nil
        top = row
        draw_text("This machine", left, row, LINK_WORDS_SIZE, Palette.text, Fonts::Face::Bold)
        row += 26
        home_row = row
        row = draw_link_home(home, ended_by, left, row, text_w) if home
        layout = link_machines_layout(bottom - top, row - home_row)
        row += 46
        row = draw_link_aliases(left, row, text_w, layout.aliases) if home && !ended_by
        draw_hrule(left, row, text_w, LINK_LIST_RULE)
        row += 12
        draw_text("Linked machines (yours)", left, row, LINK_WORDS_SIZE, Palette.text, Fonts::Face::Bold)
        row += 26
        listed = link_listed
        if listed.empty?
          draw_text(ended_by ? "No machine linked: this machine's key was ended." : "No machine linked yet.",
            left + 10, row, LINK_FONT_SIZE, Palette.muted)
          row += IDENTITY_LINE_H + 8
        end
        listed.first(layout.machines).each do |machine|
          draw_link_name(machine.name, left + 10, row)
          draw_text(short_fingerprint(machine.fingerprint), left + LINK_FP_X + 10, row + 2, LINK_SMALL_SIZE, Palette.muted)
          if machine.state.linked?
            draw_link_chip("linked", right, row - 2, LINK_GREEN, LINK_GREEN_BG)
            draw_revoke_button(machine, right, row)
            sub = "both halves are in this file; its writes read as yours"
          else
            draw_link_chip("pending", right, row - 2, LINK_PENDING, LINK_PENDING_BG)
            sub = "your half is signed; theirs has not reached this file yet"
          end
          draw_text(Footer.truncate(sub, text_w - 10) { |s| measure_text(s, LINK_SMALL_SIZE + 1) },
            left + 10, row + 20, LINK_SMALL_SIZE + 1, Palette.muted)
          record_region("panel.identity.machine", left, row - 2, text_w, LINK_ROW_H - 4)
          row += LINK_ROW_H
        end
        if ended_by
          # Off: a half signed by an ended key would never count (f4b-r4).
          # Drawn, not pressed, so nothing here can open the picker.
          Raylib.draw_rectangle(left, row, LINK_OPEN_W, LINK_BUTTON_H, Raylib::Color.new(r: 0xe0, g: 0xe0, b: 0xe0, a: 0xff))
          draw_thin_outline(left, row, LINK_OPEN_W, LINK_BUTTON_H, Raylib::Color.new(r: 0xaa, g: 0xaa, b: 0xaa, a: 0xff))
          label = "Link a machine..."
          draw_text(label, left + (LINK_OPEN_W - measure_text(label, LINK_SMALL_SIZE)) // 2, row + 5, LINK_SMALL_SIZE, Palette.muted)
          record_region("panel.identity.link_off", left, row, LINK_OPEN_W, LINK_BUTTON_H)
          draw_text("To link machines again, set up a new key for this file.", left + 10, row + LINK_BUTTON_H + 8,
            LINK_SMALL_SIZE + 1, Palette.muted)
          # What changed since the last look is listed here too: no row of
          # Other people is drawn in this state (REVIEW 3080).
          return draw_trust_since_ended(left, row + LINK_BUTTON_H + 26, text_w, bottom)
        end
        # TRUST-DIALOG: Other people, then its button beside Link a machine....
        row = draw_people_section(left, row, text_w, bottom) if home
        open = Raylib::Rectangle.new(x: left.to_f32, y: row.to_f32, width: LINK_OPEN_W.to_f32, height: LINK_BUTTON_H.to_f32)
        @actions["identity-link-open"].call if Raygui.button(open, "Link a machine...") != 0
        draw_people_add_button(left, row) if home
        row + LINK_BUTTON_H
      end

      # This machine's own row: its name, fingerprint and chip, the red line
      # naming who ended its key when one did (frame f4b-r4), and its words.
      # Returns the row the words sit above, as the caller adds the gap.
      private def draw_link_home(home : Burl::Identity::Root, ended_by : String?, left : Int32, row : Int32, text_w : Int32) : Int32
        right = left + text_w - 10
        draw_link_name(home.name, left + 10, row)
        draw_text(short_fingerprint(home.fingerprint), left + LINK_FP_X + 10, row + 2, LINK_SMALL_SIZE, Palette.muted)
        if ended_by
          draw_link_chip("ended", right, row - 2, LINK_ENDED, LINK_ENDED_BG)
          line = row + 20
          Footer.wrap("#{ended_by} ended this machine's key. Other machines no longer count its writes as theirs.", text_w - 10, 2) { |s| measure_text(s, LINK_SMALL_SIZE + 1) }.each do |text|
            draw_text(text, left + 10, line, LINK_SMALL_SIZE + 1, LINK_ENDED)
            record_region("panel.identity.home_ended", left + 10, line, text_w - 10, IDENTITY_LINE_H)
            line += IDENTITY_LINE_H
          end
          row = line - 20
        else
          draw_link_chip("root", right, row - 2, LINK_GREEN, LINK_GREEN_BG)
          draw_copy_key_button(right, row)
        end
        draw_text("its words:  #{link_words(home.fingerprint)}", left + 10, row + 20, LINK_FONT_SIZE, Palette.text)
        record_region("panel.identity.home_words", left + 10, row + 20, text_w - 10, IDENTITY_LINE_H)
        row
      end

      # Who ended this machine's key, as the last frame drew it, for the
      # render manifest (which must not query).
      @drawn_home_ended_by : String? = nil

      # j2-identity-aliases mark 1: each alias under the root that certified
      # it, oldest first, with when it was certified. With none, one quiet
      # line saying how to make one (ruled by burl-coordinator, 2026-11-24,
      # note 1106: "No agent aliases yet: start burl-mcp with --as NAME").
      # What does not fit above the Link button is counted, not drawn.
      private def draw_link_aliases(left : Int32, row : Int32, text_w : Int32, fit : Int32) : Int32
        aliases = link_aliases
        if aliases.empty?
          draw_text("No agent aliases yet: start burl-mcp with --as NAME", left + 10, row, LINK_FONT_SIZE, Palette.muted)
          record_region("panel.identity.alias_none", left + 10, row, text_w - 10, IDENTITY_LINE_H)
          return row + IDENTITY_LINE_H + 8
        end
        shown = aliases.first(fit)
        shown.each do |entry|
          draw_text(Footer.truncate(entry.name, LINK_NAME_W) { |s| measure_text(s, LINK_FONT_SIZE) },
            left + LINK_ALIAS_INDENT, row, LINK_FONT_SIZE, Palette.text)
          draw_text("agent alias . certified #{link_alias_clock(entry.certified_at)}",
            left + LINK_FP_X + LINK_ALIAS_INDENT - 10, row + 2, LINK_SMALL_SIZE, Palette.muted)
          record_region("panel.identity.alias", left + 10, row - 2, text_w - 10, LINK_ALIAS_ROW_H)
          draw_alias_tick(entry, left + text_w - 10, row)
          row += LINK_ALIAS_ROW_H
        end
        if aliases.size > shown.size
          draw_text("and #{aliases.size - shown.size} more", left + LINK_ALIAS_INDENT, row, LINK_SMALL_SIZE, Palette.muted)
          row += LINK_ALIAS_ROW_H
        end
        row + 8
      end

      # "10:12", the certificate's time in this machine's clock, as the pair
      # rows print a time. The file's own spelling when it is not a time.
      private def link_alias_clock(at : String) : String
        Time.parse_iso8601(at).to_local.to_s("%H:%M")
      rescue Time::Format::Error
        at
      end

      # link-picker and link-picker-empty.
      private def draw_link_pick_step(left : Int32, row : Int32, text_w : Int32, bottom : Int32) : Int32
        row = identity_wrapped("Machines that have written to this file. Link one only if its words match the words that machine shows under This machine.",
          left, row, text_w, Palette.text)
        row += 10
        if home = link_home
          draw_text("This machine, #{home.name}:  #{link_words(home.fingerprint)}", left, row, LINK_FONT_SIZE, Palette.text)
          record_region("panel.identity.home_words", left, row, text_w, IDENTITY_LINE_H)
        end
        row += IDENTITY_LINE_H + 14
        candidates = link_candidates
        if candidates.empty?
          ["No other machine has written to this file yet.",
           "Turn identity on there, write anything, and bring that copy here",
           "with Pull, Send or a drain. It then shows in this list."].each do |line|
            draw_text(line, left, row, LINK_FONT_SIZE, Palette.muted)
            row += IDENTITY_LINE_H + 2
          end
          @link_seen = {} of Int32 => String
          return row
        end
        fit = link_fit_rows(bottom - row, candidates.size)
        box_h = fit * LINK_PICK_ROW_H
        link_wheel!(left, row, text_w, box_h)
        first = @link_scroll
        draw_link_pick_rows(candidates[first, fit], first, left, row, text_w)
        row += box_h
        more_above, more_below = first, candidates.size - first - fit
        if more_above + more_below > 0
          draw_text("#{more_above} more above, #{more_below} more below: scroll the list to see them",
            left + 10, row + 4, LINK_SMALL_SIZE + 1, Palette.muted)
          record_region("panel.identity.more", left, row + 4, text_w, IDENTITY_LINE_H)
          row += IDENTITY_LINE_H + 4
        end
        row
      end

      # How many candidate rows fit in `height`, keeping a line for "N
      # more" when they don't all fit. Also clamps the scroll to the list.
      private def link_fit_rows(height : Int32, total : Int32) : Int32
        fit = (height // LINK_PICK_ROW_H).clamp(0, total)
        fit = ((height - IDENTITY_LINE_H - 4) // LINK_PICK_ROW_H).clamp(0, total) if fit < total
        @link_fit = fit
        @link_scroll = @link_scroll.clamp(0, Math.max(0, total - fit))
        fit
      end

      private def link_wheel!(x : Int32, y : Int32, w : Int32, h : Int32) : Nil
        wheel = Raylib.get_mouse_wheel_move
        return if wheel == 0
        mx, my = Raylib.get_mouse_x, Raylib.get_mouse_y
        return unless mx >= x && mx < x + w && my >= y && my < y + h
        link_scroll_by!(wheel > 0 ? -1 : 1)
      end

      # Moves the picker's list by `rows`, clamped to the list (burl-support2's
      # L4: rows a hostile copy adds, sorting first, must not push a real
      # machine out of reach).
      def link_scroll_by!(rows : Int32) : Nil
        @link_scroll = (@link_scroll + rows).clamp(0, Math.max(0, link_candidates.size - @link_fit))
      end

      # The candidates the picker shows now, by their place in the list.
      def link_visible : Array(Burl::Identity::Link::Machine)
        link_candidates[@link_scroll, @link_fit]? || [] of Burl::Identity::Link::Machine
      end

      private def draw_link_pick_rows(visible : Array(Burl::Identity::Link::Machine), first : Int32,
                                      left : Int32, row : Int32, text_w : Int32) : Nil
        box_h = visible.size * LINK_PICK_ROW_H
        Raylib.draw_rectangle(left, row, text_w, box_h, Raylib::WHITE)
        draw_thin_outline(left, row, text_w, box_h, LINK_LIST_RULE)
        right = left + text_w - 10
        press = Raylib.mouse_button_pressed?(Raylib::MouseButton::Left)
        @link_pressed = nil if press
        mx, my = Raylib.get_mouse_x, Raylib.get_mouse_y
        visible.each_with_index do |machine, i|
          top = row + i * LINK_PICK_ROW_H
          draw_hrule(left + 1, top, text_w - 2, LINK_ROW_RULE) if i > 0
          draw_link_name(machine.name, left + 10, top + 8)
          draw_link_chip("asks to link", right - LINK_PICK_W - 20, top + 6, LINK_ASKS, LINK_ASKS_BG) if machine.state.theirs?
          # Five words take the row's width (REVIEW 1555 item 4), so Link
          # sits on the fingerprint's line rather than beside the words.
          draw_text(link_words(machine.fingerprint), left + 10, top + 26, LINK_WORDS_SIZE, Palette.text, Fonts::Face::Bold)
          draw_text(short_fingerprint(machine.fingerprint), left + 10, top + 47, LINK_SMALL_SIZE, Palette.muted)
          record_region("panel.identity.candidate", left, top, text_w, LINK_PICK_ROW_H)
          link = Raylib::Rectangle.new(x: (right - LINK_PICK_W).to_f32, y: (top + 40).to_f32,
            width: LINK_PICK_W.to_f32, height: LINK_BUTTON_H.to_f32)
          if press && mx >= link.x && mx < link.x + link.width && my >= link.y && my < link.y + link.height
            link_press_begin!(first + i)
          end
          link_press!(first + i) if Raygui.button(link, "Link") != 0
        end
        # What the person saw this frame, by place in the whole list, for a
        # press handled on the next.
        @link_seen = visible.each_with_index.to_h { |machine, i| {first + i, machine.fingerprint} }
      end

      # The one button at the panel's foot: Close on the dialog, Cancel on
      # the picker (back to the dialog), where the walkthrough's verb sits.
      private def draw_link_buttons(x : Int32, y : Int32, w : Int32, h : Int32) : Nil
        by = (y + h - IDENTITY_PAD - IDENTITY_BUTTON_H).to_f32
        go = Raylib::Rectangle.new(x: (x + w - IDENTITY_PAD - IDENTITY_BUTTON_W).to_f32, y: by,
          width: IDENTITY_BUTTON_W.to_f32, height: IDENTITY_BUTTON_H.to_f32)
        if @identity_step == "link"
          @actions["identity-back"].call if Raygui.button(go, "Cancel") != 0
        else
          @actions["escape"].call if Raygui.button(go, "Close") != 0
        end
      end

      # What a rule reads while the dialog or the picker is open: the
      # machines as the last frame drew them, the list `#link_machines`
      # kept then. Asking it again would run its key's two counts, queries
      # the render manifest must not make after the database has closed
      # (plan 430's audit; the manifest read guard flagged link-dialog and
      # link-picker here). The dialog and the picker ask it every frame they
      # draw.
      private def manifest_link(j : JSON::Builder) : Nil
        machines = @link_machines_cache.try(&.[1]) || [] of Burl::Identity::Link::Machine
        j.field "linked", machines.count(&.state.linked?).to_s
        j.field "home_words", link_home.try { |home| link_words(home.fingerprint) } || ""
        j.field "machines", link_listed(machines).map { |m| "#{m.name}:#{m.state.to_s.downcase}" }.join(" | ")
        # The cache the frame filled, never a query: the manifest is written after
        # the database has closed (`ManifestReadError`, as `machines` above).
        aliases = @link_aliases_cache.try(&.[1]) || [] of Burl::Identity::Alias::Listed
        j.field "aliases", aliases.map { |a| "#{a.name}:#{link_alias_clock(a.certified_at)}" }.join(" | ")
        j.field "candidates", link_candidates(machines).map { |m| m.state.theirs? ? "#{m.name}:asks" : m.name }.join(" | ")
        # F4b: the confirmation over the dialog, who ended this machine's own key (both
        # as the last frame drew them), and the line a refusal left in the box.
        j.field "revoke_open", revoke_open?.to_s
        j.field "revoke_for", revoke_open? ? (machines.find { |m| m.fingerprint == @revoke_target }.try(&.name) || "") : ""
        j.field "home_ended_by", @drawn_home_ended_by || ""
        j.field "revoke_error", revoke_open? ? (@identity_error || "") : ""
        manifest_people(j)
      end

      # The picker's Link by row, for a script: a press needs a pointer.
      # A script names the row as the list stands when the step runs, so it
      # signs that row's machine, by fingerprint.
      private def run_link_step(step : String) : Bool
        return true if run_trust_step(step)
        # `attribute-alias:<name>:<host>:<hhmm>` (ID1-ALIAS-2): the script's
        # writes as a certified alias's, see `#script_attribute_alias!`
        # (app_author_card.cr). It sits here, with the identity steps, because
        # `run_state_step` is at its complexity limit.
        if step.starts_with?("attribute-alias:")
          script_attribute_alias!(step.lchop("attribute-alias:"))
          return true
        end
        # `ended-by:<name>` (F4b, frame f4b-r4): another machine ends this one's key.
        if step.starts_with?("ended-by:")
          script_ended_by!(step.lchop("ended-by:"))
          return true
        end
        # `revoke-machine:<n>` (F4b): press Revoke... on the nth linked row.
        if step.starts_with?("revoke-machine:")
          machine = link_listed.select(&.state.linked?)[step.lchop("revoke-machine:").to_i]?
          machine ? open_revoke_confirm!(machine.fingerprint) : identity_say!(LINK_LIST_CHANGED)
          return true
        end
        return false unless step.starts_with?("link-machine:")
        machine = link_candidates[step.lchop("link-machine:").to_i]?
        machine ? link_machine!(machine.fingerprint) : identity_say!(LINK_LIST_CHANGED)
        true
      end
    end
  end
end
