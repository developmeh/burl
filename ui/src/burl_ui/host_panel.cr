require "raylib-compose"

module Burl
  module UI
    # A floating panel declared through the composition kit whose drawing
    # and input are still `App`'s own (#571 slice 3).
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
        LineConflict
        Serve
        MergePreview
        ImportPick
        Tracing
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
        in .conflicts?     then "panel.conflicts"
        in .merge_editor?  then "panel.merge_editor"
        in .line_conflict? then "panel.line_conflict"
        in .serve?         then "panel.serve"
        in .merge_preview? then "panel.merge_preview"
        in .import_pick?   then "panel.import_pick"
        in .tracing?       then "panel.tracing"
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

      # Every panel declares the kit's two regions except the icon
      # picker, which has none (see `#name`).
      def region? : Bool
        !@id.icon_picker?
      end
    end
  end
end
