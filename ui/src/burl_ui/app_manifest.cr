require "json"
require "./shader_feature"
require "./app_draw"
require "./app_manifest_recipe"
require "./app_harness_pointer"

module Burl
  module UI
    # `BURL_UI_MANIFEST` support (ADR-0013), split out from `app_draw.cr`
    # since it's purely render-harness plumbing, not app behaviour --
    # reopens `App` for the same reason `app_draw.cr` does: everything
    # here is state `#draw` just finished computing for the frame that
    # was actually photographed.
    @[Part("window")]
    class App
      # Writes a JSON record of what `#draw` actually drew for the
      # captured frame: every row's text, depth, marker and selection
      # state, plus the exact rectangles each occupies.
      #
      # This is the scene graph a vision model would otherwise have to
      # infer from the pixels. `ui.cr` owns the renderer, so it can be
      # emitted as ground truth instead — and the geometry is measured
      # with raylib's own `MeasureText` rather than recomputed from a
      # second guess at the layout, so the manifest cannot disagree with
      # the pixels about *where* things are. That is what makes it
      # usable as a map for the region rules in `ui/spec/render/rules.cr`.
      #
      # Call after the window has closed and one last time from `#draw`'s
      # last frame -- `ui.cr` writes this from the records captured on
      # the frame that was actually photographed, so the manifest and
      # the PNG describe the same frame rather than two adjacent ones.
      #
      # The document is emitted by one section method per surface, and
      # the call list below is the manifest's top-level key order: each
      # section writes its keys in the order it always did, and the
      # sections run in the order the keys used to appear in one flat
      # `JSON.build`. So a new key goes into the section for its surface,
      # at the position it should take in the document, and moving a
      # call moves keys. Nothing downstream reads the manifest by
      # position -- `rules.cr` reads it by key -- so an order change is
      # invisible to every scenario; it is kept stable so that two
      # manifests diff cleanly.
      #
      # The sections live beside this one in `app_manifest_panels.cr`,
      # `app_manifest_context.cr`, `app_manifest_pickers.cr` and
      # `app_manifest_body.cr`; the first and last stay here.
      def write_manifest(path : String) : Nil
        Burl::ManifestGuard.watching { write_manifest_sections(path) }
        puts "burl: wrote manifest #{path} (#{@drawn_rows.size} rows)"
      end

      private def write_manifest_sections(path : String) : Nil
        File.write(path, JSON.build(indent: "  ") do |j|
          j.object do
            manifest_section("manifest_frame") { manifest_frame(j) }
            manifest_section("manifest_shaders") { manifest_shaders(j) }
            manifest_section("manifest_conflicts") { manifest_conflicts(j) }
            manifest_section("manifest_context_pane") { manifest_context_pane(j) }
            manifest_section("manifest_todo") { manifest_todo(j) }
            manifest_section("manifest_settings") { manifest_settings(j) }
            # The key bindings view's selected row (app_key_bindings.cr).
            manifest_section("manifest_key_bindings") { manifest_key_bindings(j) }
            # Beside it, because the three keys it reports live in
            # `settings.json` beside `font_size` (ADR-0044 §4).
            manifest_section("manifest_tracing") { manifest_tracing(j) }
            # Plan 411 ID1-ROOT: the two identity rows and the walkthrough.
            manifest_section("manifest_identity") { manifest_identity(j) }
            manifest_section("manifest_find_and_tasks") { manifest_find_and_tasks(j) }
            manifest_section("manifest_search") { manifest_search(j) }
            manifest_section("manifest_pickers") { manifest_pickers(j) }
            # Plan 430 slice 2: a recipe's lint marks (app_manifest_recipe.cr).
            manifest_section("manifest_recipe") { manifest_recipe(j) }
            manifest_section("manifest_browsers") { manifest_browsers(j) }
            manifest_section("manifest_menus") { manifest_menus(j) }
            manifest_section("manifest_tree_filter") { manifest_tree_filter(j) }
            manifest_section("manifest_menu_chords") { manifest_menu_chords(j) }
            manifest_section("manifest_menu_notes") { manifest_menu_notes(j) }
            manifest_section("manifest_notices") { manifest_notices(j) }
            manifest_section("manifest_body") { manifest_body(j) }
            manifest_section("manifest_body_state") { manifest_body_state(j) }
            manifest_section("manifest_tree") { manifest_tree(j) }
            manifest_section("decorate_manifest") { decorate_manifest(j) }
          end
        end)
      end

      # Writes one section with `Burl::ManifestGuard` naming it (plan 430's
      # audit). The manifest is written after the window and the database
      # have closed, and reports what the photographed frame drew, so a
      # section has no business reading the notebook: a connection opened
      # while a section is named raises `Burl::ManifestReadError` naming it,
      # and `write_manifest` raises again at its end if a helper rescued
      # that, so the scenario fails either way. A read made then would open
      # a new connection, raise while the notebook is away (v1.74.0's KNOWN
      # crash was one), and otherwise report the file after quitting rather
      # than the frame. Every scenario in the corpus is the audit.
      private def manifest_section(name : String, &) : Nil
        Burl::ManifestGuard.in_section(name) { yield }
      end

      private def manifest_frame(j : JSON::Builder) : Nil
        colour = ->(c : Raylib::Color) { [c.r.to_i, c.g.to_i, c.b.to_i] }
        j.field "window" { j.object { j.field "w", @window_w; j.field "h", @window_h } }
        # The ceiling every floating panel must stay under (#572):
        # `#content_h`, the window less the footer and whichever strips
        # are reserved above it. Emitted rather than rebuilt in the rule
        # checker from the footer and the strips' regions, because a
        # rebuilt copy is a second definition that can drift -- and the
        # footer alone, which is what the rule used, is not it.
        j.field "content_h", content_h
        # Where raylib's pointer was on the photographed frame (plan 285
        # HARNESSPOINTER), so a frame's hover can be read and asserted.
        photographed_pointer.try { |(x, y)| j.field "pointer" { j.object { j.field "x", x; j.field "y", y } } }
        j.field "panel" do
          j.object do
            j.field "x", PANEL_X; j.field "y", PANEL_Y
            j.field "w", @panel_w; j.field "h", @panel_h
          end
        end
        # Emitted rather than hardcoded in the rule checker: a theme
        # change should not quietly turn every colour assertion into
        # a lie.
        j.field "colors" do
          j.object do
            j.field "background" { j.array { colour.call(Palette.background).each { |v| j.number v } } }
            j.field "highlight" { j.array { colour.call(Chrome.selection).each { |v| j.number v } } }
            # #476: the tree's selected row, which is dimmed while the
            # reading view has the keys -- a colour of its own, so the
            # built-in row rules check what was meant to be painted.
            j.field "tree_highlight" { j.array { colour.call(read_focus? ? tree_dimmed_highlight_color : Chrome.selection).each { |v| j.number v } } }
          end
        end
        # Every region this frame is allowed to have drawn into.
        #
        # Built by `app_regions.cr` rather than here (ticket #140):
        # ADR-0024 binds decoration to these names, so the list is
        # needed on every frame of an ordinary run and not just when
        # a manifest is being written. This file is harness plumbing;
        # regions stopped being that.
        #
        # Note a name may repeat within one frame -- `body.caret` is
        # one name and N rectangles under multi-cursor. Rules that
        # want "the region called x" and expect one should say so;
        # `Regions.all_named` is the honest accessor.
        j.field "regions" do
          j.array do
            frame_regions.each do |r|
              j.object do
                j.field "name", r.name
                j.field "bbox" { j.array { [r.x, r.y, r.w, r.h].each { |v| j.number v } } }
              end
            end
          end
        end
        j.field "layout_regions", frame_layout_region_count
        j.field "mode", @mode.to_s
        # #525's guidance row. Emitted by `app_settings.cr` rather
        # than written out here, because that is where this project
        # puts a surface's manifest support -- "one surface's own
        # state, drawing and manifest support in its own
        # reopened-class file", the split `app_shader_offer.cr`
        # states and `app_empty_state.cr` and `app_footer.cr`
        # follow.
        #
        # It was written out here first and
        # `checks.burl-shape` refused the file at 506 non-comment
        # lines against a limit of 500. The gate was right about
        # the file and the fix was not to raise it: the block was
        # in the wrong file by the project's own rule, and moving
        # it puts `app_manifest.cr` back at 491.
        write_settings_guidance_manifest(j)
        write_settings_recipe_timer_manifest(j)
      end

      private def manifest_tree(j : JSON::Builder) : Nil
        # The hand-built field that has the keyboard, whichever one
        # that is (#188, `app_text_field.cr`). One object rather
        # than a caret key per field, on the same argument the
        # router itself rests on: this is one field's state, and
        # which field it belongs to is already `mode`.
        #
        # It is here because a caret is the one thing about these
        # fields a golden photographs *and cannot assert*. The
        # caret is two pixels of drawn geometry -- there is no
        # glyph for it, the font atlas holds raylib's 95 ASCII
        # defaults and nothing else -- so a wrong caret position is
        # a two-pixel image diff that reads as noise. `caret` and
        # `anchor` are the model saying where it meant to be.
        #
        # `-1` for both in a mode with no field, on the same "empty
        # means it was not there" convention `theme` and `format`
        # use: a rule naming them in the wrong mode fails on the
        # value rather than on a missing key.
        j.field "text_field" do
          j.object do
            field = focused_field
            j.field "text", field ? field.text : ""
            j.field "caret", field ? field.caret : -1
            j.field "anchor", field ? field.anchor : -1
          end
        end
        j.field "selected", @tree.selected
        write_tree_tooltip_manifest(j)
        write_author_card_manifest(j)
        write_bad_dates_manifest(j)
        # What this session asked the launcher to start (`Platform.requested`),
        # since a harness launcher starts nothing a frame could see.
        j.field "launch_requests" { j.array { Platform.requested.each { |r| j.string r } } }
        j.field "rows" do
          j.array do
            @drawn_rows.each do |r|
              j.object do
                j.field "index", r.index
                j.field "depth", r.depth
                j.field "marker", r.marker
                j.field "title", r.title
                j.field "text", r.text
                j.field "selected", r.selected
                j.field "rendered_as", r.rendered_as
                # **Clipped to the panel**, because the tree column
                # is drawn inside a scissor (`app_draw.cr`) and this
                # manifest's job is to describe ink that reached the
                # framebuffer, not ink a draw call asked for.
                #
                # A title wider than its column is the only case
                # where the two differ, and before this it reported
                # the unclipped extent: a 66-character title
                # measured `[10, 32, 495, 18]`, whose right edge sat
                # 129px past a panel ending at 376, describing ink
                # the GPU had already discarded. `rules.cr`'s
                # "row N is inside the panel" caught exactly that --
                # a global invariant that held across every scenario
                # only because each demo title happens to fit.
                #
                # This narrows what the rectangle *claims*; it does
                # not decide what the row *reads*. The ellipsis
                # question `app_draw.cr` leaves open -- what a user
                # sees on a row too narrow for its title -- is
                # untouched, and would change the glyphs rather than
                # this measurement.
                #
                # Clamped rather than dropped when a row is entirely
                # outside: `w` floors at zero, so a rule keyed to
                # this reads "nothing visible" instead of a negative
                # width that would silently invert every comparison.
                j.field "text_bbox" do
                  # With note ids on, the title is cut at the id's
                  # `clip_x` rather than at the panel (#354).
                  panel_right = r.note_id.try(&.clip_x) || PANEL_X + @panel_w
                  visible_w = { {r.text_x + r.text_w, panel_right}.min - r.text_x, 0 }.max
                  j.array { [r.text_x, r.text_y, visible_w, r.text_h].each { |v| j.number v } }
                end
                j.field "band_bbox" do
                  j.array { [r.band_x, r.band_y, r.band_w, r.band_h].each { |v| j.number v } }
                end
                # The marker's rectangle, beside the `marker` string
                # already emitted above (ADR-0023 §4, ticket #120).
                # That pair is the whole test story for icons: a
                # scenario can assert *where the marker is*, not only
                # what it says, and the hit region is what a shader
                # icon would inherit. The ADR also names an icon id,
                # and since ticket #123 there is one: see `icon`
                # below, emitted from the same `DrawnRow`.
                #
                # Rounded ints in `[x, y, w, h]`, exactly like
                # `text_bbox` and `band_bbox` -- one convention for
                # every rectangle this file reports.
                #
                # **Omitted entirely, not emitted as null or as a
                # zero rect, when the row drew no slot** (a find
                # result, a row being renamed). `rules.cr` turns a
                # missing key into a named failure for a `slot_bbox`
                # expectation; a zero rect would instead quietly
                # satisfy nothing and assert a rectangle at the
                # window's corner.
                if slot = r.slot
                  j.field "slot_bbox" do
                    j.array { [slot.x, slot.y, slot.w, slot.h].each { |v| j.number v } }
                  end
                end
                # What the note wears (ADR-0023 §4, ticket #123) --
                # `notes.icon` exactly as stored, so a rule reads the
                # namespace `Burl::UI::Icon` defines rather than some
                # resolved form this file would have to keep in step
                # with it.
                #
                # **Emitted as `""` for a note with no icon, not
                # omitted**, and that is the opposite call from
                # `slot_bbox` directly above on purpose. A missing
                # slot means the row drew no marker at all, which is
                # a structural fact about three different kinds of
                # row; a missing icon would mean only "this note has
                # the default", which is the overwhelmingly common
                # case and is a *value* worth asserting. Omitting it
                # would make `row 0 icon` unassertable for exactly
                # the state every scenario in the corpus is in.
                j.field "icon", r.icon || ""
                # And what the frame actually put in the slot
                # (ADR-0023 §3, ticket #122). Emitted unconditionally
                # for the same reason `icon` is: `"marker"` is the
                # answer for every row of every fixture here, and an
                # answer that common is exactly the one a rule needs
                # to be able to assert.
                #
                # This is the assertion that holds the trust boundary
                # without photographing a GPU: a row whose `icon`
                # names a shader and whose `slot_paint` is `"marker"`
                # is a row burl declined to run GLSL for, which is
                # the whole of ADR-0023 §5 stated in two fields.
                j.field "slot_paint", r.slot_paint
                # How many notes a section row stands for (#538) --
                # the number drawn after the Archive section's title.
                #
                # **Omitted when the row is not a section**, which is
                # `slot_bbox`'s call rather than `icon`'s two
                # paragraphs up, and for `slot_bbox`'s reason: "this
                # row has no count" is a structural fact about every
                # row of every fixture but one, and not a common
                # *value* worth asserting. A `0` here would be a
                # claim, an empty section, and a false one
                # on every ordinary note. `rules.cr` turns the
                # missing key into a named failure for a
                # `row N count` expectation, so a rule written
                # against the wrong row says which row it was,
                # instead of comparing against a zero nobody wrote.
                #
                # This is the field that makes the count falsifiable
                # at all: the drawn string is `title` plus a suffix,
                # and a manifest that reported only `title` would
                # leave a golden as the sole witness to the number --
                # a golden can see that a number is drawn and cannot
                # say it is 3 rather than 8.
                if section_count = r.section_count
                  j.field "section_count", section_count
                end
                # The note id the row drew (#354). Always present and
                # null when none was drawn, so `row N id none` is a
                # claim about this frame and not a key a manifest
                # written before ids could be shown would also lack.
                j.field "note_id" do
                  if id = r.note_id
                    j.object do
                      j.field "text", id.text
                      j.field "bbox" { j.array { [id.x, id.y, id.w, id.h].each { |v| j.number v } } }
                      j.field "ink", id.ink
                      j.field "clip_x", id.clip_x
                    end
                  else
                    j.null
                  end
                end
              end
            end
          end
        end
      end
    end
  end
end
