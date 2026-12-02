require "raylib-compose"
require "raylib-compose/raylib_adapter"
require "./app"
require "./host_panel"
require "./host_surface"
require "./kit_colours"
require "./host_mode"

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

      # The same `FaceSet` `#draw_text` and `#measure_text` use, so the
      # kit's text and burl's are one pipeline, not two that agree.
      def kit_faces : RaylibCompose::FaceSet
        @faces
      end

      def kit_record(name : String, rect : RaylibCompose::Rect) : Nil
        record_region(name, rect.x, rect.y, rect.w, rect.h)
      end

      # A kit panel's border is drawn and not yet recorded: its ground goes
      # inside it now, as `#record_thin_outline` does for the panels burl
      # draws itself (`app_ground.cr`).
      def kit_outlined(name : String, rect : RaylibCompose::Rect) : Nil
        paint_panel_ground(name, rect.x, rect.y, rect.w, rect.h)
      end

      # What each kit role is in burl's scheme: the reads each surface
      # made itself before it moved. The help panel's fill, lines and
      # outline (`Palette.background`, `Palette.text`, `Chrome.border`);
      # the footer's rule, text, chips and lit band (`Chrome.rule`,
      # `Chrome.text`, `Chrome.hint`, `Chrome.ink`, `HIGHLIGHT`).
      #
      # Which call a role reads is `KitColours.source` (`kit_colours.cr`),
      # pinned by name there because Border and Label coincide in colour
      # today; this only resolves each name to the call it spells.
      def kit_colour(role : RaylibCompose::Role) : Raylib::Color
        case KitColours.source(role)
        in .palette_background? then Palette.background
        in .palette_text?       then Palette.text
        in .chrome_border?      then Chrome.border
        in .chrome_rule?        then Chrome.rule
        in .chrome_text?        then Chrome.text
        in .chrome_hint?        then Chrome.hint
        in .chrome_ink?         then Chrome.ink
        in .highlight?          then HIGHLIGHT
        in .chrome_error?       then Chrome.error
        end
      end

      private def draw_kit_panel(panel : RaylibCompose::Panel) : Nil
        panel.draw(kit_canvas, panel.placement(kit_viewport))
      end

      # A pane's draw. The host computes `rect`, every frame, and hands
      # the same rectangle to `#each_kit_surface_region`.
      private def draw_kit_surface(surface : RaylibCompose::Surface, rect : RaylibCompose::Rect) : Nil
        survive_damaged_read { surface.draw(kit_canvas, rect) }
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
      # `#open_kit_panel` is the one place a mode is mapped to its panel (or
      # to the panel Decorate mode has frozen, plan 186 slice 9b),
      # and `#layout_regions`, `#modal_overlay`, `#draw` and `#update` all
      # read it. A panel declared with a region and no overlay -- #514,
      # `Mode::MergePreview` for its whole life -- cannot be written: both
      # are the same object's answers.

      include HostPanel::Host

      # Where in `App#draw`'s order a panel is painted. Reproduces today's
      # order and decides nothing more (ADR-0048 leaves the kit's z-order
      # model open). Five positions, in the order `#draw` reaches them;
      # each member says what is drawn there and why it cannot move.
      enum KitLayer
        # Inside the body scissor, before the conflict hover card: the
        # spell menu, which the card can be up beside.
        BodyMenu
        # Inside the body scissor, after it: the line-conflict resolver,
        # which suppresses the card.
        BodyPanel
        # Over both panes, before the CONTEXT column.
        Floating
        # After the CONTEXT column, which would otherwise paint its rows
        # through a menu opened over it (#494, #497): the section and
        # view menus.
        AboveContext
        # Last of all, over the footer: the file browser (#71).
        AboveFooter
      end

      @kit_panels = {} of HostPanel::Id => HostPanel

      private def kit_panel(id : HostPanel::Id) : HostPanel
        @kit_panels[id] ||= HostPanel.new(self, id)
      end

      # **The one registry of modes (#571 slice 5).** For every `App::Mode`,
      # what it opens: a kit panel (a covering panel or a popup menu,
      # whose declaration answers its regions, its overlay label, its
      # draw and its update), or a `HostMode` (a mode that opens nothing
      # and only updates). `#open_kit_panel`, `#modal_overlay`,
      # `#layout_regions`, `#draw` and `#update` all read it, so a mode is
      # mapped to what it opens in exactly one place.
      #
      # `in` with no `else` (#510): a mode added to `App::Mode` fails to
      # compile until it says here what it opens. That refusal is plan
      # 191 slice 5's acceptance criterion, and it was shown with a
      # deliberately missing arm before this landed (see the commit).
      #
      # Two exhaustive `case @mode`s used to do this between them --
      # `App#update`'s dispatch and this method's panel map -- and a mode
      # answered in one could be forgotten in the other. The nine other
      # `case @mode` sites in the app (text focus, the clipboard, typing,
      # the footer chip) answer input and chrome questions, not "what does
      # this mode open", and are not this registry's; see the commit.
      private def mode_answer : RaylibCompose::Panel | HostMode
        case @mode
        in Mode::FileBrowser  then kit_panel(HostPanel::Id::FileBrowser)
        in Mode::IconPicker   then kit_panel(HostPanel::Id::IconPicker)
        in Mode::Settings     then kit_panel(HostPanel::Id::Settings)
        in Mode::ThemeEditor  then kit_panel(HostPanel::Id::ThemeEditor)
        in Mode::KeyBindings  then kit_panel(HostPanel::Id::KeyBindings)
        in Mode::Conflicts    then kit_panel(HostPanel::Id::Conflicts)
        in Mode::MergeEditor  then kit_panel(HostPanel::Id::MergeEditor)
        in Mode::LineConflict then kit_panel(HostPanel::Id::LineConflict)
        in Mode::Help         then @help_panel
        in Mode::Notices      then @notices_panel
        in Mode::Serve        then kit_panel(HostPanel::Id::Serve)
        in Mode::MergePreview then kit_panel(HostPanel::Id::MergePreview)
        in Mode::ImportPick   then kit_panel(HostPanel::Id::ImportPick)
        in Mode::SvgOffer     then kit_panel(HostPanel::Id::SvgOffer)
        in Mode::HeldForks    then kit_panel(HostPanel::Id::HeldForks)
        in Mode::Tracing      then kit_panel(HostPanel::Id::Tracing)
        in Mode::Identity     then kit_panel(HostPanel::Id::Identity)
        in Mode::FileMenu     then kit_panel(HostPanel::Id::FileMenu)
        in Mode::ContextMenu  then kit_panel(HostPanel::Id::ContextMenu)
        in Mode::ViewMenu     then kit_panel(HostPanel::Id::ViewMenu)
        in Mode::SectionMenu  then kit_panel(HostPanel::Id::SectionMenu)
        in Mode::SpellMenu    then kit_panel(HostPanel::Id::SpellMenu)
        in Mode::DecorateBind then kit_panel(HostPanel::Id::Bind)
        in Mode::ShaderEdit   then kit_panel(HostPanel::Id::ShaderEditor)
        in Mode::Bell         then kit_panel(HostPanel::Id::Bell)
        in Mode::Composition  then kit_panel(HostPanel::Id::Composition)
          # --- the modes that cover nothing, named rather than defaulted ---
          #
          # **`in` with no `else`, and it is the guard this method's own
          # comment has been asking for (#510).** That comment already
          # says an overlay the manifest forgot to name is an overlay the
          # "no ink outside the declared regions" rule cannot see, and
          # calls it the shape `ContextMenu`'s missing arm took once. An
          # `else` is how a *new* mode joins that shape: it returns nil,
          # and five readers all take nil to mean no overlay is up.
          # `app_manifest.cr` writes no region for it,
          # `#draw_tree_column` stops reporting the rows under it as
          # occluded, `app_body.cr`'s link cursor and
          # `app_write_conflicts.cr`'s conflict hover both draw *through*
          # it, and `app_shader_offer.cr` accepts presses through it.
          # Every one of the five fails confident.
          #
          # So the modes that cover nothing say so by name. These nine open
          # no panel, and answer a `HostMode`, which only updates.
          #
          # **`in Mode::Tree` with no `else`, and that is a guard rather
          # than a tidy-up (#510)**, from `App#update`'s own dispatch, which
          # this registry absorbed:
          #
          # This was `else update_tree`, and an `else` silently adopts
          # every mode nobody wrote an arm for. Measured when it was
          # changed: `Mode` has 22 members and this dispatch named 21,
          # so exactly one mode reached the `else` -- and nothing
          # anywhere said so. Add a mode tomorrow and forget its arm
          # and it lands in `#update_tree`, which is the one update
          # method that offers a press to the search drawer
          # (`PressRoute.tree_press`). A modal overlay mode would then
          # take drawer clicks through the panel drawn over the top of
          # it, and nothing in this tree could see it: a scripted
          # `click:x:y` already reaches the drawer in every mode, and
          # `app_*.cr` is in no spec's require graph.
          #
          # Exhausting the `case` makes that a **compile error in the
          # `burl-ui` build**. That the file is unreachable from any
          # spec is exactly what makes the compiler the only instrument
          # that can reach it, and it fails safe: the arm cannot be
          # forgotten rather than being reported after it shipped.
          #
          # A future mode that genuinely wants the tree's frame is
          # `in Mode::Tree, Mode::Whatever` -- one token, and a
          # decision somebody made on purpose.
        in Mode::Tree         then host_mode(HostMode::Id::Tree)
        in Mode::EditBody     then host_mode(HostMode::Id::EditBody)
        in Mode::EditGuidance then host_mode(HostMode::Id::EditGuidance)
        in Mode::EditRemark   then host_mode(HostMode::Id::EditRemark)
        in Mode::Rename       then host_mode(HostMode::Id::Rename)
        in Mode::Find         then host_mode(HostMode::Id::Find)
        in Mode::Tasks        then host_mode(HostMode::Id::Tasks)
        in Mode::Search       then host_mode(HostMode::Id::Search)
        in Mode::Dictionary   then host_mode(HostMode::Id::Dictionary)
        in Mode::Decorate     then host_mode(HostMode::Id::Decorate)
        end
      end

      # The panel or menu the current mode opens, or nil when it opens
      # nothing that covers the frame: `#mode_answer`'s panels, projected --
      # **or the panel Decorate mode has frozen** (plan 186 slice 9b, seam A,
      # coordinator 2026-10-07). Decorate opens nothing of its own, so while
      # it picks with a panel frozen this answers that panel, and the
      # region, overlay and draw come from its one declaration as for any
      # open panel. `#update_mode_answer` reads `#mode_answer`, not this, so
      # the frozen panel's own update never runs: Decorate's does.
      private def open_kit_panel : RaylibCompose::Panel?
        decorate_frozen_kit_panel || mode_answer.as?(RaylibCompose::Panel)
      end

      # Whether the open panel or menu closes on a press outside it
      # (`HostPanel#clicks_away?`, `HelpPanel#clicks_away?`); false with
      # none open.
      private def open_panel_clicks_away? : Bool
        case panel = open_kit_panel
        when HostPanel, HelpPanel, NoticesPanel then panel.clicks_away?
        else                                         false
        end
      end

      include HostMode::Host

      @host_modes = {} of HostMode::Id => HostMode

      private def host_mode(id : HostMode::Id) : HostMode
        @host_modes[id] ||= HostMode.new(self, id)
      end

      # The frame's mode dispatch, from the registry: a panel updates
      # through its kit declaration, a mode that opens nothing through
      # its own update.
      private def update_mode_answer : Nil
        case answer = mode_answer
        in RaylibCompose::Panel then update_kit_panel(answer)
        in HostMode             then answer.update
        end
      end

      # Each mode-without-a-panel's update, the method `App#update`'s
      # `case` called for it before the registry.
      def host_mode_update(id : HostMode::Id) : Nil
        # Ctrl+F's bar (plan 410 slice 2) lies over the tree or the editor
        # and has the keyboard while it is open; a press outside it closes
        # it and still reaches the mode underneath.
        if note_find_open?
          if id.tree? || id.edit_body?
            return if update_note_find
          else
            close_note_find!
          end
        end
        # The "+ stamp" button, the sticker panel it opens, and a sticker being
        # dragged lie over the tree in the same way (plan 1857, ADR-0062
        # design F; app_stamp_panel.cr, app_stamp_drag.cr). A drag has every
        # frame until it is let go.
        return if id.tree? && update_stamp_drag
        if stamp_panel_open?
          if id.tree?
            return if update_stamp_panel
          else
            close_stamp_panel!
          end
        elsif id.tree?
          return if update_stamp_hover_press || update_stamp_button
        end
        # A verb note's VALUES field (plan 430 slice 4b) the same way: it
        # lies in the RUN panel over the tree or the editor.
        if recipe_verb_value_focused?
          if id.tree? || id.edit_body?
            return if update_recipe_verb_value
          else
            blur_recipe_verb_value!(keep: true)
          end
        end
        case id
        in .tree?          then update_tree
        in .rename?        then update_rename
        in .find?          then update_find
        in .tasks?         then update_tasks
        in .search?        then update_search
        in .dictionary?    then update_dictionary
        in .decorate?      then update_decorate
        in .edit_guidance? then update_edit_guidance
          # Never `update_edit_body`, which is the whole of plan 185 S2d's
          # invariant: the body's keys and its caret block are not asked
          # while a remark has the keyboard (`remark_editor_spec.cr`).
        in .edit_remark? then update_edit_remark
        in .edit_body?
          # The wikilink dropdown (ticket #41) is a *sub-state* of this
          # mode rather than a mode of its own, and this is the one place
          # that decides which of the two owns a frame's input.
          # `#update_link_picker` handles the four keys the list owns and
          # then calls `#update_edit_body` itself, so typing never stops
          # reaching the buffer -- the caret has not gone anywhere, which
          # is exactly why the picker is not a mode. See
          # `app_link_picker.cr`.
          # The recipe completer (plan 430 slice 2) is the same kind of
          # sub-state, and never open beside the picker: a slot it fills
          # keeps the picker shut.
          if recipe_complete_open?
            update_recipe_complete
          else
            link_picker_open? ? update_link_picker : update_edit_body
          end
        end
      end

      # `in` with no `else` at both levels, on `#open_kit_panel`'s own #510
      # argument (the support seat, on slice 4): a default layer would draw a
      # future in-body panel outside the body scissor, silently. So a new
      # kind of panel fails to compile until it says which layer it is in,
      # and so does a new `HostPanel::Id`.
      private def kit_panel_layer(panel : RaylibCompose::Panel) : KitLayer
        case panel
        in HelpPanel, NoticesPanel then KitLayer::Floating
        in ShellPanel              then KitLayer::Floating
        in HostPanel               then host_panel_layer(panel.id)
        end
      end

      private def host_panel_layer(id : HostPanel::Id) : KitLayer
        case id
        in .spell_menu?                then KitLayer::BodyMenu
        in .line_conflict?             then KitLayer::BodyPanel
        in .section_menu?, .view_menu? then KitLayer::AboveContext
          # Above the CONTEXT column too, so the outline it draws on
          # `context.rule` (RV4) is not painted over by the column.
        in .composition?  then KitLayer::AboveContext
        in .file_browser? then KitLayer::AboveFooter
        in .icon_picker?, .settings?, .theme_editor?, .key_bindings?, .conflicts?, .merge_editor?,
           .serve?, .merge_preview?, .import_pick?, .svg_offer?, .held_forks?, .tracing?, .identity?, .file_menu?, .context_menu?, .bind?, .shader_editor?, .bell?
          KitLayer::Floating
        end
      end

      # Draw the open panel if it belongs to `layer`. `App#draw` calls this
      # once per layer, at the point in its order that layer always had.
      private def draw_open_kit_panel(layer : KitLayer) : Nil
        return unless panel = open_kit_panel
        return unless kit_panel_layer(panel) == layer
        # A panel Decorate mode froze is drawn under `Raygui.lock` for the
        # whole of its draw (plan 186 slice 9b, AC 7). raygui is
        # immediate-mode, so its controls act as they are drawn, and an
        # update that never runs is not enough on its own: a click on a
        # frozen Serve panel's Start would otherwise start serving.
        frozen = panel.same?(decorate_frozen_kit_panel)
        Raygui.lock if frozen
        draw_kit_panel(panel)
        Raygui.unlock if frozen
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
        in .key_bindings?  then key_bindings_bounds
        in .conflicts?     then conflict_panel_bounds
        in .merge_editor?  then merge_editor_panel_bounds
        in .line_conflict? then line_conflict_panel_bounds
        in .serve?         then serve_panel_bounds
        in .merge_preview? then merge_preview_bounds
        in .import_pick?   then import_pick_bounds
        in .svg_offer?     then svg_offer_bounds
        in .held_forks?    then held_forks_bounds
        in .tracing?       then tracing_panel_bounds
        in .identity?      then identity_panel_bounds
        in .file_menu?     then popup_bounds(@file_menu)
        in .context_menu?  then popup_bounds(@context_menu)
        in .view_menu?     then popup_bounds(@view_menu)
        in .section_menu?  then section_menu_bounds
        in .spell_menu?    then popup_bounds(@spell_menu)
        in .bind?          then bind_panel_bounds
        in .shader_editor? then shader_editor_bounds
        in .bell?          then bell_panel_bounds
        in .composition?   then composition_panel_bounds
        end
      end

      def host_panel_draw(id : HostPanel::Id) : Nil
        case id
        in .file_browser?  then draw_file_browser
        in .icon_picker?   then draw_icon_picker
        in .settings?      then draw_settings_panel
        in .theme_editor?  then draw_theme_editor
        in .key_bindings?  then draw_key_bindings
        in .conflicts?     then draw_conflicts
        in .merge_editor?  then draw_merge_editor
        in .line_conflict? then draw_line_conflict
        in .serve?         then draw_serve_panel
        in .merge_preview? then draw_merge_preview_panel
        in .import_pick?   then draw_import_pick
        in .svg_offer?     then draw_svg_offer
        in .held_forks?    then draw_held_forks
        in .tracing?       then draw_tracing_panel
        in .identity?      then draw_identity_panel
        in .file_menu?     then draw_file_menu
        in .context_menu?  then draw_context_menu
        in .view_menu?     then draw_view_menu
        in .section_menu?  then draw_section_menu
        in .spell_menu?    then draw_spell_menu
        in .bind?          then draw_bind_panel
        in .shader_editor? then draw_shader_editor
        in .bell?          then draw_bell_popup
        in .composition?   then draw_composition_panel
        end
      end

      def host_panel_update(id : HostPanel::Id) : Nil
        case id
        in .file_browser?  then update_file_browser
        in .icon_picker?   then update_icon_picker
        in .settings?      then update_settings
        in .theme_editor?  then update_theme_editor
        in .key_bindings?  then update_key_bindings
        in .conflicts?     then update_conflicts
        in .merge_editor?  then update_merge_editor
        in .line_conflict? then update_line_conflict
        in .serve?         then update_serve
        in .merge_preview? then update_merge_preview
        in .import_pick?   then update_import_pick
        in .svg_offer?     then update_svg_offer
        in .held_forks?    then update_held_forks
        in .tracing?       then update_tracing
        in .identity?      then update_identity
        in .file_menu?     then update_file_menu
        in .context_menu?  then update_context_menu
        in .view_menu?     then update_view_menu
        in .section_menu?  then update_section_menu
        in .spell_menu?    then update_spell_menu
        in .bind?          then update_decorate_bind
        in .shader_editor? then update_shader_editor
        in .bell?          then update_bell
        in .composition?   then update_composition
        end
      end

      # --- the offer strips and the in-body cards (#571 slices 3, 4) ----
      #
      # Declared as kit Surfaces: the name and the regions come from the
      # declaration, and the drawing is still each one's own method. The
      # host computes each rectangle every frame: a strip's from the
      # bounds method it already had, a card's as the body pane it is
      # clipped to.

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
            # The cards are handed the body pane they are clipped to --
            # the scissor rectangle `#draw` opens around them -- and
            # place themselves inside it, as they always have.
          in .link_picker?, .conflict_hover?, .author_card?, .body_pane?
            {@body_pane_x, 0, @body_pane_width, content_h}
            # The three panes and the divider (#571 slice 5): the
            # rectangles `#layout_regions` declared them over, unchanged.
            # The divider is two columns, `x - 1` and `x`, because the
            # rule it draws lands on `x - 1` (#329) and which side of a
            # coordinate a thin line rasterises on is a driver detail.
          in .tree_pane?    then {0, 0, @tree_pane_width, content_h}
          in .divider?      then {@tree_pane_width - 1, 0, 2, content_h}
          in .context_pane? then {@context_pane_x - 1, 0, @context_pane_width + 1, content_h}
            # Its own box while one is showing, and no box otherwise.
          in .tree_tooltip? then @tree_tip_layout.try(&.bounds) || {0, 0, 0, 0}
          end
        RaylibCompose::Rect.new(x, y, w, h)
      end

      private def draw_host_surface(id : HostSurface::Id) : Nil
        draw_kit_surface(kit_surface(id), kit_surface_rect(id))
      end

      # A declared surface's regions over the rectangle it is drawn in.
      private def each_host_surface_region(id : HostSurface::Id, & : String, Int32, Int32, Int32, Int32 ->) : Nil
        each_kit_surface_region(kit_surface(id), kit_surface_rect(id)) { |name, x, y, w, h| yield name, x, y, w, h }
      end

      def host_surface_draw(id : HostSurface::Id) : Nil
        case id
        in .shader_offer?   then draw_shader_offer
        in .guidance_offer? then draw_guidance_offer
        in .link_picker?
          draw_link_picker
          # The recipe completer floats where the picker does, and the two
          # are never open together (app_recipe_complete.cr).
          draw_recipe_complete
        in .conflict_hover? then draw_body_conflict_hover
        in .tree_pane?
          # A reaching edge band's part in the column, behind its text
          # (REVIEW 1947 B, app_edge_band.cr); nothing unless a bound shader
          # declares reach. Here rather than in each pane's draw, which
          # this is the one dispatch of. The column's ground goes first, so
          # the band lies over it (plan 1857 G2, app_ground.cr).
          paint_ground_in("tree", reach_panes[:tree])
          paint_reach_bands_in(reach_panes[:tree])
          draw_tree_pane
        in .divider? then draw_divider
        in .body_pane?
          paint_ground_in("body", reach_panes[:body])
          paint_reach_bands_in(reach_panes[:body])
          draw_body_surface
        in .context_pane? then draw_context_pane
        in .tree_tooltip? then draw_tree_tooltip
        in .author_card?  then draw_author_card
        end
      end

      # The body pane's region name (#571 slice 5): the condition
      # `#layout_regions` had, moved with the declaration. `body.results`
      # while `#draw_body_pane` shows a result list (ADR-0041), `body` while
      # it shows a note, and no region at all otherwise, because then
      # nothing is drawn there.
      def host_body_region_name : String?
        if virtual_note_shown?
          "body.results"
        elsif updates_shown?
          # Plan 369 slice 3: the Updates view, with or without a note
          # under it.
          "body.updates"
        elsif @body_note_id
          "body"
        end
      end
    end
  end
end
