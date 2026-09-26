require "raylib-compose"
require "raylib-compose/raylib_adapter"
require "./app"
require "./host_panel"
require "./host_surface"

module Burl
  module UI
    # `App`'s side of the composition kit (#571): the four calls a kit
    # panel is reached through -- drawn, declared as regions, reported as
    # the frame's overlay, and updated -- the two a surface is reached
    # through (drawn, declared), and the viewport and canvas they share.
    #
    # Dispatch stays `App`'s (ADR-0047): each call site is gated on the
    # panel's own `Mode` exactly where the per-panel call it replaced
    # was, so the draw order, the region order and the exhaustive
    # `case @mode` arms are unchanged. What moved is that the four
    # answers now come from one declaration, the panel.
    class App
      # The space a panel is placed in: the window's width and
      # `content_h`, which is what `help_panel_bounds` measured against
      # before the move.
      private def kit_viewport : RaylibCompose::Viewport
        RaylibCompose::Viewport.new(@window_w, content_h)
      end

      # `App` is the canvas's host: every question the adapter asks is
      # answered by the method burl's own drawing already calls, so the
      # kit draws through burl's font path and burl's region list rather
      # than a second copy of either. Asked on every call, so a font
      # reload or a theme edit shows on the next frame, and the canvas
      # itself holds nothing that could go stale.
      include RaylibCompose::RaylibCanvas::Host

      @kit_canvas : RaylibCompose::RaylibCanvas? = nil

      private def kit_canvas : RaylibCompose::RaylibCanvas
        @kit_canvas ||= RaylibCompose::RaylibCanvas.new(self)
      end

      def kit_font : Raylib::Font
        face_font(Fonts::Face::Regular)
      end

      def kit_text_spacing : Float32
        Fonts::TEXT_SPACING
      end

      # The regular face through `Fonts::MeasureCache`, which is what
      # `#measure_text` is, so a width the kit lays out with is the width
      # burl would have measured.
      def kit_measure(text : String, size : Int32) : Int32
        measure_text(text, size)
      end

      def kit_record(name : String, rect : RaylibCompose::Rect) : Nil
        record_region(name, rect.x, rect.y, rect.w, rect.h)
      end

      # What each kit role is in burl's scheme: the reads each surface
      # made itself before it moved. The help panel's fill, lines and
      # outline (`Palette.background`, `Palette.text`, `Chrome.border`);
      # the footer's rule, text, chips and lit band (`Chrome.rule`,
      # `Chrome.text`, `Chrome.hint`, `Chrome.ink`, `HIGHLIGHT`).
      def kit_colour(role : RaylibCompose::Role) : Raylib::Color
        case role
        in .background? then Palette.background
        in .text?       then Palette.text
        in .border?     then Chrome.border
        in .rule?       then Chrome.rule
        in .label?      then Chrome.text
        in .hint?       then Chrome.hint
        in .ink?        then Chrome.ink
        in .highlight?  then HIGHLIGHT
        end
      end

      private def draw_kit_panel(panel : RaylibCompose::Panel) : Nil
        panel.draw(kit_canvas, panel.placement(kit_viewport))
      end

      # A pane's draw. The host computes `rect`, every frame, and hands
      # the same rectangle to `#each_kit_surface_region`.
      private def draw_kit_surface(surface : RaylibCompose::Surface, rect : RaylibCompose::Rect) : Nil
        surface.draw(kit_canvas, rect)
      end

      private def each_kit_surface_region(surface : RaylibCompose::Surface, rect : RaylibCompose::Rect,
                                          & : String, Int32, Int32, Int32, Int32 ->) : Nil
        surface.each_region(rect) { |name, r| yield name, r.x, r.y, r.w, r.h }
      end

      # A kit panel's regions, in the order `#layout_regions` emitted
      # them by hand: `panel.<name>`, then `panel`.
      private def each_kit_panel_region(panel : RaylibCompose::Panel, & : String, Int32, Int32, Int32, Int32 ->) : Nil
        panel.each_region(panel.placement(kit_viewport)) do |name, r|
          yield name, r.x, r.y, r.w, r.h
        end
      end

      private def kit_panel_overlay(panel : RaylibCompose::Panel) : Tuple(String, Tuple(Int32, Int32, Int32, Int32))
        name, r = panel.overlay(panel.placement(kit_viewport))
        {name, r.to_tuple}
      end

      # A panel's dismissal is the `"escape"` verb, the one every modal
      # here leaves by, so a key, a click away and a script close it the
      # same way.
      private def update_kit_panel(panel : RaylibCompose::Panel) : Nil
        outcome = panel.update(RaylibCompose::RaylibInput.poll, panel.placement(kit_viewport))
        @actions["escape"].call if outcome.dismiss?
      end

      # --- every floating panel, declared once (#571 slice 3) ----------
      #
      # ADR-0048: a floating panel's region and its overlay label come
      # from one declaration, so the equality `ui/region-drawn-check.sh`
      # used to hold by a hand list of nine names holds by construction.
      # `#open_kit_panel` is the one place a mode is mapped to its panel,
      # and `#layout_regions`, `#modal_overlay`, `#draw` and `#update` all
      # read it. A panel declared with a region and no overlay -- #514,
      # `Mode::MergePreview` for its whole life -- cannot be written: both
      # are the same object's answers.

      include HostPanel::Host

      # Where in `App#draw`'s order a panel is painted. Reproduces today's
      # order and decides nothing more (ADR-0048 leaves the kit's z-order
      # model open): most panels float over both panes, the line-conflict
      # resolver is anchored in the body and clipped by its scissor
      # (#338), and the file browser is drawn last of all, over the
      # footer (#71).
      enum KitLayer
        Floating
        InBody
        AboveFooter
      end

      @kit_panels = {} of HostPanel::Id => HostPanel

      private def kit_panel(id : HostPanel::Id) : HostPanel
        @kit_panels[id] ||= HostPanel.new(self, id)
      end

      # The panel the current mode opens, or nil when it opens none that
      # is declared through the kit. `in` with no `else` (#510): a mode
      # added to `App::Mode` fails to compile until it says here whether
      # it opens a panel. The five popup menus answer nil because they
      # are slice 4's; their overlay labels are still
      # `#popup_menu_overlay`'s.
      private def open_kit_panel : RaylibCompose::Panel?
        case @mode
        in Mode::FileBrowser  then kit_panel(HostPanel::Id::FileBrowser)
        in Mode::IconPicker   then kit_panel(HostPanel::Id::IconPicker)
        in Mode::Settings     then kit_panel(HostPanel::Id::Settings)
        in Mode::ThemeEditor  then kit_panel(HostPanel::Id::ThemeEditor)
        in Mode::Conflicts    then kit_panel(HostPanel::Id::Conflicts)
        in Mode::MergeEditor  then kit_panel(HostPanel::Id::MergeEditor)
        in Mode::LineConflict then kit_panel(HostPanel::Id::LineConflict)
        in Mode::Help         then @help_panel
        in Mode::Serve        then kit_panel(HostPanel::Id::Serve)
        in Mode::MergePreview then kit_panel(HostPanel::Id::MergePreview)
        in Mode::ImportPick   then kit_panel(HostPanel::Id::ImportPick)
        in Mode::Tracing      then kit_panel(HostPanel::Id::Tracing)
        in Mode::FileMenu, Mode::ContextMenu, Mode::ViewMenu, Mode::SectionMenu, Mode::SpellMenu,
           Mode::Tree, Mode::EditBody, Mode::EditGuidance, Mode::Rename, Mode::Find,
           Mode::Tasks, Mode::Dictionary, Mode::Search
          nil
        end
      end

      private def kit_panel_layer(panel : RaylibCompose::Panel) : KitLayer
        return KitLayer::Floating unless panel.is_a?(HostPanel)
        case panel.id
        in .file_browser?  then KitLayer::AboveFooter
        in .line_conflict? then KitLayer::InBody
        in .icon_picker?, .settings?, .theme_editor?, .conflicts?, .merge_editor?,
           .serve?, .merge_preview?, .import_pick?, .tracing?
          KitLayer::Floating
        end
      end

      # Draw the open panel if it belongs to `layer`. `App#draw` calls this
      # once per layer, at the point in its order that layer always had.
      private def draw_open_kit_panel(layer : KitLayer) : Nil
        return unless panel = open_kit_panel
        return unless kit_panel_layer(panel) == layer
        draw_kit_panel(panel)
      end

      private def update_open_kit_panel : Nil
        open_kit_panel.try { |panel| update_kit_panel(panel) }
      end

      # Each panel's rectangle: the `*_bounds` method it has today, which
      # its drawer, its click-away test and its declaration all read.
      #
      # The icon picker is declared on `#modal_overlay`'s old rule that
      # every covering panel is listed whether or not it visually hides
      # anything: it paints `Palette.background` over the tree rows behind
      # it, so those rows really are covered and a rule asserting their
      # ink would be asserting the panel is see-through. It has no region.
      #
      # Settings is not `popup_bounds(@settings_menu)` any more: the menu
      # is only the bottom strip of a panel that also holds four rows of
      # controls above it and, while it is open, a dropdown list below.
      # See `#settings_panel_bounds`. The conflicts panel, the theme
      # editor, help, serve and tracing are fixed boxes with nothing
      # overhanging them, so they need no open-list arithmetic.
      #
      # The line-conflict resolver is the first panel that covers *body*
      # rows rather than tree rows. It paints `Palette.background` over
      # the lines under it, so those lines really are hidden. It
      # intersects no tree row, so `#draw_tree_column`'s occlusion
      # bookkeeping reads it and correctly finds nothing occluded. See
      # `app_write_conflicts.cr` for why it is anchored rather than
      # centred.
      #
      # **The merge preview was missing from the overlay list for its
      # whole life (#514)**, while `#layout_regions` declared its region
      # on its own account -- so the "no ink outside" rule was satisfied
      # by a second door, and the four quiet readers of the overlay (row
      # occlusion, the body's link cursor, the conflict hover, the shader
      # offer's refusal of a press) all failed confident. That is the
      # pair this declaration exists to make impossible, not merely
      # checked.
      #
      # **From `#layout_regions`, where each panel's region used to be
      # declared on its own (moved verbatim with #571 slice 3):**
      #
      # The settings panel and the theme editor (ticket #174), on
      # exactly the file browser's terms above -- and the correction of
      # a claim `SETTINGS_PANEL_X` used to make.
      #
      # That claim was "40 + 300 = 340 is left of the divider's 380, so
      # these pixels are already inside `tree` and need no region of
      # their own". It is true of the *default* divider and only of it:
      # `App#initialize` builds the splitter with `min: 200`, so a user
      # who drags the divider left leaves a 340px-wide panel hanging
      # 140px past a 200px pane -- across the divider, across the
      # `DIVIDER_GAP` strip that belongs to no region, and over the body
      # pane's first column of text. No golden caught it because no
      # scenario dragged the splitter; two now do
      # (`settings-narrow-tree`, `theme-editor-narrow-tree`).
      #
      # So these are floating overlays that *may* cross, said out loud,
      # rather than column-bound panels that happen not to at one
      # divider position. Which is what the panels already were:
      # `pane_gap_clear` has named the settings panel as a legitimate
      # crosser since it was written, `#modal_overlay_bounds` has had an
      # arm for each since #164 and #166, and both are dismissed by
      # clicking away like every other modal here.
      #
      # Bounds from the very methods `#modal_overlay_bounds` uses, not a
      # second guess at the layout -- so the settings region grows with
      # an open dropdown exactly as the occlusion bookkeeping does, and a
      # panel that grew a row cannot outgrow its own declaration. The
      # 1px of slack is the panels' own `draw_rectangle_lines` border and
      # the same rasterisation allowance the divider region above
      # documents.
      #
      # That last sentence is the one ADR-0023 leans on. The settings
      # panel grew a row here -- the shader-trust row, ticket #128 --
      # and it needed no edit at this line, because the bounds come from
      # the panel rather than from a number written down beside it.
      #
      # #338's line resolver, on the same terms as every arm above --
      # and it is the one whose *position* is the feature. The three
      # panels before it are centred on the window, because what they
      # are about is the file. This one is anchored under the mark it
      # was opened from, inside the body pane, because what it is about
      # is one line of one note and the ticket asked for it "in
      # context, not a modal over the whole note". A region declared
      # here is what lets a rule assert that rather than trust it: an x
      # inside the body pane's band, not at the window's margin.
      #
      # #394's serve panel, on exactly the same "bounds from the method
      # that actually draws it" terms as every arm above -- found
      # missing by `just goldens` refusing to record `serve-panel-open`
      # ("found ink at {381, 65}") rather than by inspection, which is
      # the whole point of the rule: a panel that forgets to declare
      # itself here fails the "no ink outside" check instead of quietly
      # painting over whatever the manifest still thinks is underneath.
      def host_panel_bounds(id : HostPanel::Id) : Tuple(Int32, Int32, Int32, Int32)
        case id
        in .file_browser?  then file_browser_bounds
        in .icon_picker?   then icon_picker_bounds
        in .settings?      then settings_panel_bounds
        in .theme_editor?  then theme_panel_bounds
        in .conflicts?     then conflict_panel_bounds
        in .merge_editor?  then merge_editor_panel_bounds
        in .line_conflict? then line_conflict_panel_bounds
        in .serve?         then serve_panel_bounds
        in .merge_preview? then merge_preview_bounds
        in .import_pick?   then import_pick_bounds
        in .tracing?       then tracing_panel_bounds
        end
      end

      def host_panel_draw(id : HostPanel::Id) : Nil
        case id
        in .file_browser?  then draw_file_browser
        in .icon_picker?   then draw_icon_picker
        in .settings?      then draw_settings_panel
        in .theme_editor?  then draw_theme_editor
        in .conflicts?     then draw_conflicts
        in .merge_editor?  then draw_merge_editor
        in .line_conflict? then draw_line_conflict
        in .serve?         then draw_serve_panel
        in .merge_preview? then draw_merge_preview_panel
        in .import_pick?   then draw_import_pick
        in .tracing?       then draw_tracing_panel
        end
      end

      def host_panel_update(id : HostPanel::Id) : Nil
        case id
        in .file_browser?  then update_file_browser
        in .icon_picker?   then update_icon_picker
        in .settings?      then update_settings
        in .theme_editor?  then update_theme_editor
        in .conflicts?     then update_conflicts
        in .merge_editor?  then update_merge_editor
        in .line_conflict? then update_line_conflict
        in .serve?         then update_serve
        in .merge_preview? then update_merge_preview
        in .import_pick?   then update_import_pick
        in .tracing?       then update_tracing
        end
      end

      # --- the two offer strips (#571 slice 3) -------------------------
      #
      # Declared as kit Surfaces: the name and the regions come from the
      # declaration, and the drawing is still the strip's own method. The
      # host computes each rectangle from the bounds method both already
      # had, every frame.

      include HostSurface::Host

      @kit_surfaces = {} of HostSurface::Id => HostSurface

      private def kit_surface(id : HostSurface::Id) : HostSurface
        @kit_surfaces[id] ||= HostSurface.new(self, id)
      end

      private def kit_surface_rect(id : HostSurface::Id) : RaylibCompose::Rect
        x, y, w, h =
          case id
          in .shader_offer?   then shader_offer_bounds
          in .guidance_offer? then guidance_offer_bounds
          end
        RaylibCompose::Rect.new(x, y, w, h)
      end

      private def draw_kit_strip(id : HostSurface::Id) : Nil
        draw_kit_surface(kit_surface(id), kit_surface_rect(id))
      end

      def host_surface_draw(id : HostSurface::Id) : Nil
        case id
        in .shader_offer?   then draw_shader_offer
        in .guidance_offer? then draw_guidance_offer
        end
      end
    end
  end
end
