require "./app"
require "./regions"
require "./shell_panel"

module Burl
  module UI
    # Decorate mode's "panels >" list and its frozen panels (plan 186 slice
    # 9b, ADR-0024 §10 "Panels are decorated from a `panels >` list",
    # frames DM10, DM10ii and DM10s; the slice's AC is on plan 186).
    #
    # Every panel is a mode and so is Decorate mode, so no panel is open
    # while picking. The mode line's "panels >" lists `panel` and the
    # thirteen `panel.*` names; choosing one opens it **frozen**: drawn,
    # with only its regions live to the pick. Choosing `panel` itself goes
    # straight to the bind panel, since binding it decorates every panel
    # at once (coordinator, 2026-10-07).
    #
    # Both the list and the frozen panel are sub-states of `Mode::Decorate`
    # rather than modes, as the wikilink dropdown is of `EditBody`: the
    # update is still Decorate's, so nothing in a frozen panel can act.
    # Every `@mode` write stays in `app_decorate.cr`.
    #
    # ## Shells (Paul, 2026-10-07: DM10ii, DM10s)
    #
    # Some names have nothing to open in an ordinary file. They
    # open as a **shell**: the panel's real bounds, border and title, and
    # DM10s's grey line (the coordinator, 2026-10-14: the approved frame is
    # the spec). conflicts, merge_editor, merge_preview and import_pick
    # are panels whose state exists only inside their own mode,
    # so in Decorate mode they are always shells. The two offer strips are
    # a property of the file: a strip that is up is already drawn and is
    # frozen as it is; one that is not up is drawn as a shell at the
    # rectangle it would take.
    @[Part("window")]
    class App
      # What the list offers, in the region registry's order (DM10's):
      # `panel`, then every `panel.<name>` with no sub-part. `panel.bind` is
      # left out: it would decorate itself (slice 9 mechanics, ruling (a)),
      # and so is `panel.shader_editor` (plan 186 slice 10), which is opened
      # from the bind panel and never frozen as a shell. So is
      # `panel.composition` (plan 186, RV4): it is decoration's own
      # instrument, and it has no real panel or shell to freeze here.
      # So is `panel.key_bindings` (plan 1501 slice 3-2) until plan 186 gives
      # it a frozen shell: listed with none, it would be a name that freezes
      # nothing.
      # So is `panel.puml_view` (plan 1591): with no diagram open, its shell
      # would be an empty panel.
      DECORATE_PANELS = Regions::PROMISED.select { |n| n.matches?(/\Apanel(\.[a-z_]+)?\z/) } - ["panel.bind", "panel.shader_editor", "panel.composition", "panel.key_bindings", "panel.puml_view", "panel.proposals"]

      # DM10: the list is 200 wide, its right edge 150 left of the window's,
      # its bottom on the footer; one 22 px row per name.
      DECORATE_PANELS_W          = 200
      DECORATE_PANELS_RIGHT      = 150
      DECORATE_PANELS_ROW_H      =  22
      DECORATE_PANELS_FONT       =  13
      DECORATE_PANELS_CHIP       = "panels >"
      DECORATE_PANELS_CHIP_RIGHT = 220
      DECORATE_PANELS_LINE       = "choose a panel to decorate - it opens frozen, only its regions live - Esc closes the list"
      DECORATE_FROZEN_OFF        = "point at the panel to name it - Esc closes the panel"
      DECORATE_SHELL_LINE        = "nothing to show in this file - drawn empty to be decorated"
      DECORATE_SHELL_PAD         = 10

      # The panels drawn as shells that carry a title, and the title
      # (DM10s's "Merge conflicts"; the next three are F-c's, pending Paul's
      # answer on plan 186). A shell with no entry here, as the offer strips
      # have, is the grey line alone.
      DECORATE_SHELL_TITLES = {
        "panel.conflicts"     => "Merge conflicts",
        "panel.merge_editor"  => "Editing merge conflict",
        "panel.merge_preview" => "Import from a copy",
        "panel.import_pick"   => "Import into which notebook?",
        # Plan 418 slice 1b's offer, whose state exists only in its mode:
        # the live panel's title, with no SVG to name.
        "panel.svg_offer"  => "Copy the SVG's pictures in?",
        "panel.held_forks" => "Forks held for a phone",
        # Plan 411 ID1-ROOT's walkthrough, whose steps exist only in its
        # mode: the first step's title, with no keys to list.
        "panel.identity" => "Set up identity",
      }

      @decorate_panels_open = false
      @decorate_panels_selected = 0
      # The panel chosen from the list and drawn frozen, by region name.
      @decorate_frozen : String? = nil
      # Where "panels >" was drawn this frame, for a click on it.
      @decorate_panels_chip : {Int32, Int32, Int32, Int32}? = nil

      def decorate_panels_open? : Bool
        @mode == Mode::Decorate && @decorate_panels_open
      end

      def decorate_frozen : String?
        decorating? ? @decorate_frozen : nil
      end

      # --- the list ----------------------------------------------------------

      def open_decorate_panels! : Nil
        return unless @mode == Mode::Decorate
        @decorate_panels_open = true
        @decorate_panels_selected = @decorate_frozen.try { |f| DECORATE_PANELS.index(f) } || 0
      end

      def close_decorate_panels! : Nil
        @decorate_panels_open = false
      end

      def decorate_panels_move!(delta : Int32) : Nil
        return unless decorate_panels_open?
        @decorate_panels_selected = (@decorate_panels_selected + delta).clamp(0, DECORATE_PANELS.size - 1)
      end

      # Enter, or a click on a row: `panel` goes straight to the bind panel;
      # any other name opens frozen, replacing whatever was frozen.
      def decorate_panels_choose! : Nil
        return unless decorate_panels_open?
        name = DECORATE_PANELS[@decorate_panels_selected]
        @decorate_panels_open = false
        if name == "panel"
          decorate_pick_named!("panel")
        else
          freeze_decorate_panel!(name)
        end
      end

      def unfreeze_decorate_panel! : Nil
        release_frozen_panel!
        reset_decorate_pick!
      end

      # A real panel is set up as its own opener sets it up, with no mode
      # and nothing that would let it act (F-b, approved 2026-10-14): each
      # `prepare_frozen_*` lives beside its panel's opener. Conflicts opens
      # for real only in a file that has some; otherwise it is a shell.
      private def freeze_decorate_panel!(name : String) : Nil
        release_frozen_panel!
        @decorate_frozen = name
        @decorate_conflicts_real = false
        case name
        when "panel.settings"     then prepare_frozen_settings!
        when "panel.theme_editor" then prepare_frozen_theme_editor!
        when "panel.tracing"      then prepare_frozen_tracing!
        when "panel.serve"        then prepare_frozen_serve!
        when "panel.file_browser" then prepare_frozen_file_browser!
        when "panel.conflicts"    then @decorate_conflicts_real = prepare_frozen_conflicts!
        when "panel.notices"      then prepare_frozen_notices!
        when "panel.bell"         then prepare_frozen_bell! if bell_counted?
        end
        reset_decorate_pick!
      end

      # Whether the frozen conflicts panel has conflicts to draw.
      @decorate_conflicts_real = false

      # Undoes what freezing set up that would outlive it: the file
      # browser's state, which other code reads as "a browser is open".
      #
      # Not when the browser is open for itself (burl-3a): a door from
      # Decorate into the real browser -- a scripted `open-database` today
      # -- prepares that state, and the invariant releasing the freeze one
      # step later closed it. Mode FileBrowser means the browser is the
      # person's now, not the freeze's.
      private def release_frozen_panel! : Nil
        close_file_browser! if @decorate_frozen == "panel.file_browser" && @mode != Mode::FileBrowser
        @decorate_frozen = nil
      end

      # Leaving the mode closes the list and the frozen panel with it.
      private def reset_decorate_panels! : Nil
        @decorate_panels_open = false
        release_frozen_panel!
      end

      # **Every** exit, not Esc's alone (D1, burl-3a's review of 234aaf16,
      # measured): `#leave_decorate!` is one door, and a `burl:` link with a
      # line is another -- `#follow_burl_link!` sets EditBody straight from
      # Decorate, and an outside link reaches it through
      # `#receive_note_link!` -- which left the file browser frozen open and
      # undrawn, read by export-links' base dir and the browse verbs, and
      # still frozen when Decorate was entered again. So it is an invariant
      # rather than a door: not decorating means no list and no frozen
      # panel. Asserted at the end of every `#update`, the existing idiom
      # for exactly this (`#update_in_frame`), and before every script step,
      # because a script runs all of its steps before the first `#update`.
      def release_decorate_unless_decorating! : Nil
        return if decorating?
        reset_decorate_panels! if @decorate_panels_open || @decorate_frozen
      end

      # Esc's first arms while picking: the list, then the frozen panel.
      # True when one of them took it.
      private def decorate_panels_escape! : Bool
        if @decorate_panels_open
          close_decorate_panels!
          true
        elsif @decorate_frozen
          unfreeze_decorate_panel!
          true
        else
          false
        end
      end

      # A press while picking, real or scripted: the chip opens the list, a
      # row of the open list chooses it, and a press anywhere else closes the
      # list. True when the press was the list's.
      def decorate_panels_press(px : Int32, py : Int32) : Bool
        if @decorate_panels_open
          x, y, w, h = decorate_panels_bounds
          if px >= x && px < x + w && py >= y && py < y + h
            row = (py - y - 2) // DECORATE_PANELS_ROW_H
            if row >= 0 && row < DECORATE_PANELS.size
              @decorate_panels_selected = row
              decorate_panels_choose!
            end
          else
            close_decorate_panels!
          end
          return true
        end
        if (chip = @decorate_panels_chip) && inside?(chip, px, py)
          open_decorate_panels!
          return true
        end
        false
      end

      # What can be picked while a panel is frozen: only its own regions
      # and `panel` (§10: "drawn, with only its regions live to the pick").
      private def decorate_frozen_candidate?(name : String) : Bool
        return true unless frozen = @decorate_frozen
        name == "panel" || name == frozen || name.starts_with?("#{frozen}.")
      end

      # --- geometry ------------------------------------------------------------

      def decorate_panels_bounds : Tuple(Int32, Int32, Int32, Int32)
        h = DECORATE_PANELS.size * DECORATE_PANELS_ROW_H + 4
        x = (@window_w - DECORATE_PANELS_RIGHT - DECORATE_PANELS_W).clamp(0, {@window_w - DECORATE_PANELS_W, 0}.max)
        y = {content_h - h, 0}.max
        {x, y, DECORATE_PANELS_W, h}
      end

      # --- the frozen panel, as the kit sees it (seam A) ------------------------

      include ShellPanel::Host

      @shell_panels = {} of String => ShellPanel

      # What `#open_kit_panel` answers while picking with a panel frozen:
      # the real panel's own declaration, or its shell. Nil while the bind
      # panel is up, which is then the frame's one covering panel (F-e,
      # Paul 2026-10-14; region-drawn-check rule 5, #514), and nil for an
      # offer strip that is up, which is already drawn and is frozen as it
      # is.
      def decorate_frozen_kit_panel : RaylibCompose::Panel?
        return nil unless @mode == Mode::Decorate
        name = @decorate_frozen || return
        if real = decorate_frozen_real_panel(name)
          return real
        end
        return nil unless decorate_shell?(name)
        @shell_panels[name] ||= ShellPanel.new(self, name, !DECORATE_SHELL_TITLES.has_key?(name))
      end

      private def decorate_frozen_real_panel(name : String) : RaylibCompose::Panel?
        case name
        when "panel.help"         then @help_panel
        when "panel.file_browser" then kit_panel(HostPanel::Id::FileBrowser)
        when "panel.settings"     then kit_panel(HostPanel::Id::Settings)
        when "panel.theme_editor" then kit_panel(HostPanel::Id::ThemeEditor)
        when "panel.serve"        then kit_panel(HostPanel::Id::Serve)
        when "panel.tracing"      then kit_panel(HostPanel::Id::Tracing)
        when "panel.conflicts"    then @decorate_conflicts_real ? kit_panel(HostPanel::Id::Conflicts) : nil
        when "panel.notices"      then @notices_panel
        when "panel.bell"         then bell_counted? ? kit_panel(HostPanel::Id::Bell) : nil
        end
      end

      # Whether `name` is drawn as a shell in this file: conflicts with
      # nothing to resolve, the titled panels and the leave box always (their
      # state exists only inside their own mode, and the box's only while a run
      # is left), the bell before the file has a count, a strip only when it is
      # not up.
      private def decorate_shell?(name : String) : Bool
        case name
        when "panel.shader_offer"   then !shader_offer_visible?
        when "panel.guidance_offer" then !guidance_offer_visible?
        when "panel.conflicts"      then !@decorate_conflicts_real
        when "panel.bell"           then !bell_counted?
        when "panel.leave"          then true
        else                             DECORATE_SHELL_TITLES.has_key?(name)
        end
      end

      def decorate_shell_rect(name : String) : Tuple(Int32, Int32, Int32, Int32)
        case name
        when "panel.conflicts"      then conflict_panel_bounds
        when "panel.merge_editor"   then merge_editor_panel_bounds
        when "panel.merge_preview"  then merge_preview_bounds
        when "panel.import_pick"    then import_pick_bounds
        when "panel.svg_offer"      then svg_offer_bounds
        when "panel.held_forks"     then held_forks_bounds
        when "panel.shader_offer"   then shader_offer_bounds
        when "panel.guidance_offer" then guidance_offer_bounds
        when "panel.identity"       then identity_panel_bounds
        when "panel.bell"           then bell_popup_bounds
        when "panel.leave"          then leave_box_bounds
        else                             {0, 0, 0, 0}
        end
      end

      # DM10s: the fill and border every floating panel has, the title, and
      # the grey line. A panel's border is recorded as its ring
      # (`panel.<name>.border`), as the real panels' drawers record theirs; an
      # untitled shell has no border region.
      def draw_decorate_shell(name : String, x : Int32, y : Int32, w : Int32, h : Int32) : Nil
        Raylib.draw_rectangle(x, y, w, h, Palette.background)
        draw_thin_outline(x, y, w, h, Chrome.border)
        if title = DECORATE_SHELL_TITLES[name]?
          record_thin_outline("#{name}.border", x, y, w, h)
          draw_text(title, x + DECORATE_SHELL_PAD, y + 5, DECORATE_PANELS_FONT, Palette.text)
          draw_text(DECORATE_SHELL_LINE, x + DECORATE_SHELL_PAD, y + 27, 12, Palette.muted)
        else
          draw_text(DECORATE_SHELL_LINE, x + DECORATE_SHELL_PAD, y + (h - 12) // 2, 12, Palette.muted)
        end
      end

      # --- drawing -------------------------------------------------------------

      # DM10: the list above the mode line at its right, the selected row in
      # the highlight. Recorded as `decorate.panels`, which picking ignores
      # with the rest of Decorate's own chrome.
      def draw_decorate_panels_list : Nil
        return unless decorate_panels_open?
        x, y, w, h = decorate_panels_bounds
        Raylib.draw_rectangle(x, y, w, h, Palette.background)
        draw_thin_outline(x, y, w, h, Chrome.ink)
        record_region("decorate.panels", x, y, w, h)
        DECORATE_PANELS.each_with_index do |name, i|
          ry = y + 2 + i * DECORATE_PANELS_ROW_H
          Raylib.draw_rectangle(x + 1, ry, w - 2, DECORATE_PANELS_ROW_H, Chrome.selection) if i == @decorate_panels_selected
          draw_text(name, x + 8, ry + 4, DECORATE_PANELS_FONT, Chrome.ink)
        end
      end

      # "panels >" in link ink where DM2-DM10 put it: its right end 220 px
      # from the window's right edge (x 1060 at 1280), not at the mode
      # line's end, and never past the chips when they move left (the
      # footer's "unsaved" text is wider). Answers the width the line before
      # it gives up, gap included.
      private def draw_decorate_panels_chip(x : Int32, text_y : Int32, max_w : Int32, size : Int32) : Int32
        cw = measure_text(DECORATE_PANELS_CHIP, size)
        right = {x + max_w, @window_w - DECORATE_PANELS_CHIP_RIGHT}.min
        cx = right - cw
        draw_text(DECORATE_PANELS_CHIP, cx, text_y, size, Palette.link)
        @decorate_panels_chip = {cx, text_y - 2, cw, size + 4}
        x + max_w - cx
      end

      # --- scripting -----------------------------------------------------------

      private def decorate_panels_actions : Hash(String, Proc(Nil))
        verb_table({
          # A click on "panels >"; there is no key (coordinator, 2026-10-14).
          "decorate-panels"        => -> { open_decorate_panels! },
          "decorate-panels-down"   => -> { decorate_panels_move!(1) },
          "decorate-panels-up"     => -> { decorate_panels_move!(-1) },
          "decorate-panels-choose" => -> { decorate_panels_choose! },
        })
      end
    end
  end
end
