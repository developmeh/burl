require "raylib-compose"

module Burl
  module UI
    # A floating panel or popup menu declared through the composition kit
    # whose drawing and input are still `App`'s own (#571 slices 3 and 4:
    # the modal panels, then the five popup menus).
    #
    # ADR-0048 puts a modal overlay inside the kit's spec so that "one
    # declaration is the only way the region/overlay-label equality stops
    # being a hand-kept pair". This is that declaration for every panel
    # that has not moved its drawing into the canvas yet: its name, its
    # placement (the `*_bounds` method it has today, per ADR-0048's
    # "moved as the rectangle it has today"), its regions, its overlay
    # label, its draw and its update all come from here. The draw and the
    # update delegate to the `App` methods that already did them, so
    # every raylib and raygui call stays exactly where it was and no
    # pixel can move. Moving a panel's drawing into the canvas, as
    # `HelpPanel` did, is a later change per panel, and that panel then
    # stops being a `HostPanel`.
    class HostPanel
      include RaylibCompose::Panel

      # The panels declared this way. An enum so that every question the
      # host answers about them is an exhaustive `case` (ADR-0047): a
      # panel added here fails to compile until `App` says where it is,
      # how it draws and how it updates.
      enum Id
        FileBrowser
        IconPicker
        Settings
        ThemeEditor
        Conflicts
        MergeEditor
        Serve
        MergePreview
        ImportPick
        SvgOffer
        PumlView
        HeldForks
        Tracing
        Identity
        FileMenu
        ContextMenu
        ViewMenu
        SectionMenu
        SpellMenu
        Bind
        ShaderEditor
        Bell
        Composition
        KeyBindings
        Proposals
      end

      # `App`, answering for each panel with the method that did the job
      # before the panel was declared here.
      module Host
        abstract def host_panel_bounds(id : Id) : Tuple(Int32, Int32, Int32, Int32)
        abstract def host_panel_draw(id : Id) : Nil
        abstract def host_panel_update(id : Id) : Nil
      end

      getter id : Id

      def initialize(@host : Host, @id : Id)
      end

      # The region name, which is also the overlay label. The icon
      # picker's is a bare `icon_picker`, because it has no region: it
      # was only ever an overlay label (ADR-0024 §10 left it out of
      # `Regions::PROMISED`), and declaring it here does not promise one.
      def name : String
        case @id
        in .file_browser?  then "panel.file_browser"
        in .icon_picker?   then "icon_picker"
        in .settings?      then "panel.settings"
        in .theme_editor?  then "panel.theme_editor"
        in .key_bindings?  then "panel.key_bindings"
        in .conflicts?     then "panel.conflicts"
        in .merge_editor?  then "panel.merge_editor"
        in .proposals?     then "panel.proposals"
        in .serve?         then "panel.serve"
        in .merge_preview? then "panel.merge_preview"
        in .import_pick?   then "panel.import_pick"
        in .svg_offer?     then "panel.svg_offer"
        in .puml_view?     then "panel.puml_view"
        in .held_forks?    then "panel.held_forks"
        in .tracing?       then "panel.tracing"
        in .identity?      then "panel.identity"
        in .file_menu?     then "file_menu"
        in .context_menu?  then "context_menu"
        in .view_menu?     then "view_menu"
        in .section_menu?  then "section_menu"
        in .spell_menu?    then "spell_menu"
        in .bind?          then "panel.bind"
        in .shader_editor? then "panel.shader_editor"
        in .bell?          then "panel.bell"
        in .composition?   then "panel.composition"
        end
      end

      # The rectangle the panel has today, from its own `*_bounds`
      # method. `view` is not read: each of those methods already reads
      # the window and `#content_h` itself, and re-deriving them from
      # `view` would be a second copy of arithmetic ADR-0048 moved
      # unchanged on purpose.
      def placement(view : RaylibCompose::Viewport) : RaylibCompose::Rect
        x, y, w, h = @host.host_panel_bounds(@id)
        RaylibCompose::Rect.new(x, y, w, h)
      end

      # `App`'s own drawer, which draws with raylib directly and so
      # ignores the canvas. Called from the draw site the panel always
      # had, so the z-order is unchanged.
      def draw(canvas : RaylibCompose::Canvas, rect : RaylibCompose::Rect) : Nil
        @host.host_panel_draw(@id)
      end

      # `App`'s own update, which reads raylib and dispatches through
      # `@actions` itself, including its own dismissal. So the answer
      # to the kit is always `Stay`.
      def update(input : RaylibCompose::Input, rect : RaylibCompose::Rect) : Outcome
        @host.host_panel_update(@id)
        Outcome::Stay
      end

      # Every panel declares the kit's two regions except the icon picker
      # and the five popup menus (#571 slice 4), which have none: they
      # were only ever overlay labels, and `regions.cr`'s note on the
      # `overlay` key refuses the menus a region on purpose.
      def region? : Bool
        case @id
        in .icon_picker?, .file_menu?, .context_menu?, .view_menu?, .section_menu?, .spell_menu?
          false
        in .file_browser?, .settings?, .theme_editor?, .key_bindings?, .conflicts?, .merge_editor?, .proposals?,
           .serve?, .merge_preview?, .import_pick?, .svg_offer?, .puml_view?, .held_forks?, .tracing?, .identity?, .bind?, .shader_editor?, .bell?,
           .composition?
          true
        end
      end

      # Whether a left press outside the panel closes it, as its update in
      # `App` does today (each read off that update, 2026-10-17). The offer
      # strips ask (`#update_guidance_offer`): under a panel that clicks
      # away they leave every press to it, so a press on a strip closes the
      # panel as a press anywhere outside it does; under one that stays,
      # the strip's buttons still act beside it (plan 285, BUG STRIPMENU).
      def clicks_away? : Bool
        case @id
        in .icon_picker?, .settings?, .theme_editor?, .key_bindings?, .serve?,
           .merge_preview?, .tracing?, .identity?, .file_menu?, .context_menu?, .view_menu?,
           .section_menu?, .spell_menu?, .bind?, .bell?, .composition?, .puml_view?
          true
        in .file_browser?, .conflicts?, .merge_editor?, .proposals?, .import_pick?, .svg_offer?, .held_forks?, .shader_editor?
          false
        end
      end
    end
  end
end
