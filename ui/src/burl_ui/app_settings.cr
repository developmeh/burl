require "raylib-cr/raygui"
require "./app"
require "./shader_feature"
# `Footer.truncate`, for the shader row's sentence -- the same shortener
# the offer strip measures its own message with.
require "./footer"

module Burl
  module UI
    # The settings panel, whole: its layout constants, the geometry three
    # callers must agree on (`#settings_control_bounds` says why), the
    # five `set_*!` committing methods every write to a preference goes
    # through, `#update_settings`, and the raygui form drawing. Split out
    # of `app.cr`/`app_draw.cr` for the reason `app_rich_text.cr` gives
    # for being one file rather than two halves: state, update and draw
    # here are all about one panel nothing else touches, and it had grown
    # into the largest single concern still inlined in those two files.
    #
    # What deliberately stays behind, and where:
    #   - `app.cr` keeps the ivars (`@settings`, `@settings_menu`,
    #     `@wrap_dropdown_open`) in `initialize` -- Crystal rejects
    #     indirect initialization, the same constraint every other
    #     reopened file works under -- and keeps the `"settings"`/
    #     `"font-increase"`/`"wrap-dropdown-toggle"`/... entries in
    #     `build_actions`, because that table staying whole in one
    #     findable place is the "no back door" rule itself.
    #   - `app.cr`'s `"escape"` action keeps the panel's dismissal
    #     cleanup (closing the menu, clearing the dropdown flag): escape
    #     is one shared action with a branch per mode, not per-mode
    #     copies.
    #   - `app_draw.cr` keeps `#modal_overlay_bounds`' `Mode::Settings`
    #     arm (it is the overlay *dispatch*, like `#draw`'s), and
    #     `#draw_popup_entries`, which the File menu shares.
    #   - `MENU_FONT_SIZE` stays in `app.cr`: it is the app's fixed
    #     chrome size, used by the popup menus, the context menu and the
    #     rich-text toolbar as much as by this panel.
    class App
      # Settings panel (docs/design/0001-ui-overview.md's font-size gap,
      # closed this session): a fixed spot over the tree pane, and since
      # #174 a region of its own in the render-harness manifest rather
      # than something the "tree" region was assumed to cover -- see
      # `SETTINGS_PANEL_X` for why that assumption held only at one
      # divider position.
      # Its own chrome uses a fixed size rather than `@settings.font_size`
      # -- the menu that changes the document's font shouldn't itself
      # balloon along with it.
      #
      # Expanded this item into two blocks stacked at one origin and one
      # width: a **form block** of real raygui controls (see
      # `#draw_settings_panel`) above the `RaylibWidgets::PopupMenu` that
      # still holds what remains of the old click-an-entry rows
      # ("Close"). `#settings_control_bounds` says why a raygui control
      # cannot be a `PopupMenu::Entry`.
      #
      # **The reason for these two numbers changed in #174; the numbers
      # did not.** What used to be written here was:
      #
      # > 40 + 300 = 340, comfortably left of the divider's 380 default:
      # > ink outside a declared region fails every render scenario at
      # > once, and the "tree" region ends at the divider.
      #
      # Every clause of that is true and the conclusion does not follow,
      # because the divider is *draggable*: `App#initialize` builds the
      # splitter with `min: 200`, and at 200 this panel hangs 140px past
      # the pane it claimed to be inside -- over the divider, over the
      # `DIVIDER_GAP` strip that belongs to no region at all, and over
      # the body pane's first column of text. The invariant it appealed
      # to would have caught that; nothing ever asked it, because no
      # scenario moved the splitter.
      #
      # The panel is a **declared floating overlay** now
      # (`app_manifest.cr` emits `settings_panel` from
      # `#settings_panel_bounds`), which is what the rest of the panel
      # already behaved like -- a modal, dismissed by clicking away,
      # listed in `pane_gap_clear`'s own comment as a legitimate crosser.
      # So the width is free to be whatever the form needs, and 300 is
      # still what the form needs: `SETTINGS_LABEL_W` (150) plus
      # `SETTINGS_CONTROL_W` (140) is 290 before the 6px the labels are
      # inset by, and shrinking it to fit a 200px pane would leave 160px
      # for a 150px label column -- every label truncated to nothing so
      # that a panel that is on screen for four seconds can stay inside a
      # column it does not belong to.
      #
      # 40 stays for a smaller reason, now that it is not load-bearing:
      # the panel reads as floating over the tree rather than replacing
      # it, and at the default divider it is exactly where every
      # committed golden already has it.
      SETTINGS_PANEL_X = 40
      # Where the panel would *like* to start, which since #256 is not
      # necessarily where it does: `#settings_panel_y` slides it up until
      # it fits above the footer, and 60 is what that returns at every
      # window size with room for it (so every committed golden is
      # unmoved). See that method for the whole of it.
      SETTINGS_PANEL_Y =  60
      SETTINGS_PANEL_W = 300
      # One form row's slot, and the control's own box inside it -- the
      # control is shorter than its row so neighbouring controls don't
      # touch, the same couple of pixels of air `ROW_HEIGHT` leaves the
      # tree's rows.
      SETTINGS_ROW_H     = 26
      SETTINGS_CONTROL_H = 22
      # Labels are drawn by `#draw_text` in the app's own font (exactly
      # as `#draw_popup_menu` draws an entry's label), not handed to
      # raygui as a control's `text` argument: raygui places a control's
      # label from a *global* per-control alignment style, so lining five
      # of them up against this panel's left column would mean mutating
      # four style properties and putting them all back.
      SETTINGS_LABEL_W   = 150
      SETTINGS_CONTROL_W = 140
      # raygui's own `DROPDOWNBOX, DROPDOWN_ITEMS_SPACING` default, read
      # out of `GuiLoadStyleDefault` in raygui.h rather than guessed --
      # `#settings_panel_bounds` needs it to know how far an *open*
      # dropdown reaches below its own row, and raygui offers no way to
      # ask a control how big it currently is.
      SETTINGS_DROPDOWN_SPACING = 2

      # The form rows, in drawn order, as indices into the one row-height
      # grid `#settings_control_bounds` lays out. Named rather than
      # spelled `0`..`4` at each of the four places that need them
      # (drawing, the click-away hit test, the panel's own bounds): those
      # have to agree about where each control is, or the panel stops
      # responding where it looks like it should.
      SETTINGS_ROW_FONT_SIZE = 0
      SETTINGS_ROW_AUTOSAVE  = 1
      # #164's scheme picker, and the one row here that is *not*
      # appended -- which needs saying, because "append it, moving a row
      # costs re-recorded goldens" is the rule the two rows below it
      # were placed by.
      #
      # That rule does not apply: this row makes the form seven rows
      # tall whichever slot it takes, the popup under it moves either
      # way, and every settings golden is re-recorded either way. With
      # the cost identical the geometry decides, and the geometry is one
      # arithmetic constraint that also pinned `wrap_at` to row 3. An
      # open `GuiDropdownBox` is (items + 1) rows tall below its own
      # row, and `ui.cr`'s minimum 500x300 window leaves 280px of
      # content above the footer.
      #
      # **It moved from row 4 to row 2 in #166, and the reason is
      # arithmetic rather than taste.** #164 put it at row 4 because
      # three schemes open to y=262, comfortably inside that budget.
      # #166 adds a fourth entry (`"custom"` -- see
      # `Settings::THEME_OPTIONS` for why it is a real option and not
      # the inert control this panel refuses to ship), and four entries
      # at row 4 reach **286**: six pixels of open dropdown painted over
      # the footer at the minimum window size. At row 2 the same list
      # ends at 234, and `wrap_at` keeps row 3 and its 260. So the two
      # dropdowns are still adjacent -- which #164 wanted and which is
      # still a bonus rather than the argument -- and `save_on_close`,
      # a checkbox that spills nothing, takes the slot that could not
      # hold a four-item list.
      SETTINGS_ROW_THEME         = 2
      SETTINGS_ROW_WRAP_AT       = 3
      SETTINGS_ROW_SAVE_ON_CLOSE = 4
      # D5's attachment row. Appended rather than slotted next to the
      # other spinner for two reasons: the four rows above already have
      # committed goldens and moving one of them would re-record five
      # frames to say nothing about this change, and the wrap dropdown
      # keeping row 3 keeps its *open* list ending at y=260, inside the
      # 280px content area a 500x300 window (`ui.cr`'s minimum) has --
      # from row 4 the same list would end at 286 and paint over the
      # footer.
      #
      # **The mockup's other attachment row is deliberately not here.**
      # docs/design/mockups.html §3 shows two: this one ("Link instead
      # above [50] MB") and "Default: embed in file ▾". The second has
      # nothing behind it. Embedding *is* what burl does with an
      # attachment; the only other outcome the schema offers is the
      # link, and the row above is precisely how you ask for it. A
      # dropdown whose one honest option is the thing that already
      # happens is an inert control that looks like a choice -- and this
      # panel already made that call three times, which is why the
      # mockup's Compression and Show link targets rows are not here
      # either. Its Theme row *was* in that list until #164, and it came
      # off it the moment there was a second honest option to put in it
      # -- which is the standard this paragraph sets, met rather than
      # waived. If "always link, whatever the size" ever becomes a
      # behaviour someone can point at, it arrives as a real second
      # option and this row ships with it.
      SETTINGS_ROW_ATTACH_THRESHOLD = 5
      # Spellcheck (ADR-0022, ticket #117), appended for exactly the
      # reason the attachment row above was: every row before it already
      # has committed goldens, and slotting this one next to the other
      # checkbox would move three rows and re-record five frames to say
      # nothing about spellcheck. It also has to stay below row 3, whose
      # *open* wrap dropdown reaches y=260 and would paint over anything
      # sharing its columns.
      SETTINGS_ROW_SPELLCHECK = 6
      # #187's tab width, appended for the reason the two rows above it
      # were: every row before it already has committed goldens, and
      # slotting a number next to the other numbers would move four rows
      # and re-record ten frames to say nothing about tabs.
      #
      # **It was the row that took this panel past the window it has to
      # fit in** -- 60 + 208 + 44 = 312 against 280px of content, where
      # seven rows was already 286 and six over, since #166 put "Edit
      # theme..." in the popup. It shipped anyway because the overhang
      # was cosmetic, and #256 was filed rather than fixed on the way
      # past.
      #
      # #256 is fixed now and the arithmetic above no longer decides
      # anything: `#settings_panel_y` slides the whole panel up until it
      # fits rather than starting it 60px down come what may, so eight
      # rows sit at y=28 at the minimum window and at y=60 everywhere
      # else. What the row count still decides is **how much slack is
      # left**, because sliding buys headroom rather than an unbounded
      # supply of it: 280 - 252 is 28px, i.e. one more `SETTINGS_ROW_H`.
      #
      # The row after that will not fit however it is placed, and the
      # thing that changed is who finds out. Two 500x300 render
      # scenarios (`settings-small-window`, `file-menu-small-window`)
      # and one invariant in `ui/spec/render/rules.cr` fail the frame
      # whose overlay leaves the content area, so the tenth row fails
      # `just check` on the commit that adds it instead of being
      # measured by hand two releases later. Which is what happened
      # twice: #166 measured six pixels and shipped, #187 measured
      # twenty-six more and shipped, and both were right that it was
      # only cosmetic.
      SETTINGS_ROW_TAB_SIZE = 7
      # Shader trust (ADR-0023 section 5, ticket #128), appended for the
      # third time for the same reason the rows above it were: every row
      # before it has committed goldens, and it has to stay below row 3,
      # whose *open* wrap dropdown reaches y=260 and paints over whatever
      # shares its columns.
      #
      # It is row **8**, and the number has now moved twice for the same
      # reason. This branch wrote 6; #164 slotted the theme picker in at
      # row 2 while the work sat unmerged, which made it 7; #187 appended
      # the tab-width row above it, which makes it 8. Nothing about the
      # row changed either time -- the arithmetic under it did, which is
      # exactly the situation an appended row is supposed to survive.
      #
      # **It is the ninth row, and it is the one #187's comment above
      # says spends the last of the slack.** 9 * 26 = 234 of form,
      # against 8 * 26 = 208, so the panel is 26px taller and lands at
      # 280 - 278 = 2px of headroom at a 500x300 window. That is a fit
      # rather than a comfortable one, and it is checked rather than
      # asserted here: `settings-small-window` photographs exactly that
      # frame and `rules.cr`'s overlay invariant fails it if the panel
      # leaves the content area. If this row ever has to move again, it
      # is the row that has to be *placed* rather than appended.
      #
      # **This is not a setting, and the row is written so it does not
      # claim to be one.** Every other row here is a preference that
      # follows the person; this one is a security fact about the one
      # file that happens to be open, and the only reason it is in a
      # preferences panel at all is that burl has no other surface that
      # is per-file, always reachable, and not the tree. What keeps it
      # honest is that it states the file's condition rather than
      # offering a switch: see `#settings_shader_message` for the three
      # things it can say and `#settings_shader_button` for why two of
      # them have no button at all.
      # **Dormant, and this is the third of `ShaderFeature`'s three
      # seams** (`shader_feature.cr`). The two paragraphs above are what
      # this row costs when it is on; what it *says* when the feature is
      # off is why it is not on. `#settings_shader_message` has three
      # answers and a dormant build can only ever reach the first of
      # them, "No shaders in this file", with no button beside it --
      # a row whose entire content is the absence of a feature nothing
      # else in the panel mentions.
      #
      # The row is left written rather than deleted, exactly as the rest
      # of ADR-0023 is: `#draw_settings_shader_row` and its two message
      # methods are still here and still say what they always said. What
      # is gone is its place in the form, which is the only thing that
      # puts it on screen.
      #
      # `SETTINGS_ROW_SHADERS` therefore has no honest value while the
      # feature is off -- 8 is a row nobody draws -- so it is defined in
      # terms of the switch alongside the count, and the two move
      # together by construction. Turning the feature on restores nine
      # rows and the 2px of headroom described above, which is a fit
      # rather than a comfortable one; that measurement stands and is
      # the first thing to re-check.
      SETTINGS_ROW_SHADERS = 8
      SETTINGS_FORM_ROWS   = ShaderFeature::ENABLED ? 9 : 8

      # --- settings: one committing path per value ---------------------
      #
      # Every write to a setting goes through one of these five, from
      # both of the two surfaces that can make one: the named actions in
      # `#build_actions` (keyboard, and every render scenario) and the
      # raygui controls' per-frame read-back in `#draw_settings_panel`.
      # That is the same "no back door" rule the action table itself is
      # about, applied one level down -- a control that wrote
      # `@settings.font_size` itself would be a second place that has to
      # remember to clamp, to persist, and (for the interval) to tell the
      # running autosaver.
      #
      # Persisted immediately, no debounce: a preferences file this small
      # is not worth the machinery the body editor needs, and this is
      # what the font row has always done.
      private def set_font_size!(size : Int32) : Nil
        return if size == @settings.font_size
        @settings.set_font_size!(size)
        @settings.save
      end

      private def set_autosave_interval!(seconds : Int32) : Nil
        return if seconds == @settings.autosave_interval_seconds
        @settings.set_autosave_interval!(seconds)
        # The live timer, not just the file: a setting that only took
        # effect on the next launch would be indistinguishable from one
        # that did nothing, which is precisely what this row is replacing.
        @tail_autosaver.max_interval_seconds = @settings.autosave_interval_seconds.to_f64
        @settings.save
      end

      private def set_save_on_close!(value : Bool) : Nil
        return if value == @settings.save_on_close
        @settings.save_on_close = value
        @settings.save
      end

      # Spellcheck, with the live half the autosave interval's setter
      # already establishes is the point: a setting that only took effect
      # on the next launch is indistinguishable from one that does
      # nothing.
      #
      # Turning it *on* opens the dictionary if it is not already open --
      # deferred until now rather than at startup, so a session that
      # never switches it on never pays for it. Turning it off drops the
      # checker and the memoised misspellings with it, which is what
      # makes "off" mean the work does not happen rather than that its
      # results are not drawn.
      #
      # Through `#reopen_speller!` rather than `Spell::Checker.open`
      # here, since #116: a checker opened without this file's personal
      # dictionary knows none of its words, so switching the setting off
      # and on again would silently undo every "Add to dictionary" of
      # the session -- with the words still in the file, which is the
      # kind of disagreement nobody thinks to check. That method also
      # closes any handle already open, which makes this branch the
      # plain "on" it reads as rather than the `||=` it used to need.
      private def set_spellcheck!(value : Bool) : Nil
        return if value == @settings.spellcheck
        @settings.spellcheck = value
        @settings.save
        reopen_speller!
      end

      # The text palette, live (#164). The live half is the whole point,
      # for the reason `#set_spellcheck!` gives below: a setting that
      # only took effect on the next launch is indistinguishable from
      # one that does nothing.
      #
      # Two things have to happen and both are here rather than spread
      # out. `Palette.current=` is the only writer of the module state
      # every glyph in the app reads, and it rebuilds the token-colour
      # table with it. Then `@body_structured_memo` has to be told: it
      # holds `Array(StyledLine)` computed under the *old* scheme,
      # keyed on content that has not changed, so without naming the
      # theme in that key a themed body would keep its old colours until
      # the next keystroke. It is named in `StructuredKey` rather than
      # forgotten here, which is `BodyMemo`'s own rule -- so this method
      # has nothing to invalidate and the memo misses by itself on the
      # next frame.
      #
      # Resolving the id is `#settings_theme` (`app_theme_editor.cr`),
      # which is the one place `"custom"` is turned back into sixteen
      # colours -- three callers need that and a second copy of it would
      # be a scheme that is live but not stored, or stored but not live.
      private def set_theme_index!(index : Int32) : Nil
        return if index == @settings.theme_index
        @settings.set_theme_index!(index)
        @settings.save
        Palette.current = settings_theme
      end

      private def set_wrap_at_index!(index : Int32) : Nil
        return if index == @settings.wrap_at_index
        @settings.set_wrap_at_index!(index)
        @settings.save
        # Nothing to push anywhere: `#update` reads `wrap_columns` afresh
        # every frame, so the body pane re-wraps on the next one.
      end

      # No live side effect to push anywhere, unlike the interval above:
      # nothing reads this value yet. It is the *setting* half of D5,
      # landed on its own so the attachment writer (a separate item) has
      # a real, persisted number to be handed when it arrives, rather
      # than a hardcoded constant it would then have to be retrofitted
      # off. The value is read at add time, once per attachment, so
      # there is nothing running to inform of a change.
      private def set_attachment_link_threshold_mb!(mb : Int32) : Nil
        return if mb == @settings.attachment_link_threshold_mb
        @settings.set_attachment_link_threshold_mb!(mb)
        @settings.save
      end

      # #187's tab width. Nothing to push anywhere and nothing running
      # to inform, unlike the autosave interval: the value is read fresh
      # by `App#indent_body_lines!` on the keypress that uses it, so the
      # next Tab is already the new width.
      private def set_tab_size!(size : Int32) : Nil
        return if size == @settings.tab_size
        @settings.set_tab_size!(size)
        @settings.save
      end

      # #261's thumbnail scale. Nothing to push anywhere, for
      # `#set_wrap_at_index!`'s reason and by the same mechanism: the
      # value is named in `@body_structured_memo`'s `StructuredKey`
      # (app_body.cr), so the memo misses by itself on the next frame
      # and the pane re-lays out against the new bounds. Naming it there
      # rather than invalidating anything by hand is `BodyMemo`'s own
      # rule, and a thumbnail that kept its old size until the note
      # changed would be the classic memo bug wearing this feature's
      # clothes.
      #
      # **No settings-panel row calls this yet, and that is #256 rather
      # than an oversight.** Every other `set_*!` in this file is
      # reached from two surfaces -- a named action, and a raygui
      # control read back in `#draw_settings_panel` -- and this one has
      # only the first. The panel is already 32 pixels taller than the
      # 280 a 500x300 window has for it (`SETTINGS_ROW_TAB_SIZE`
      # measured that on the way past and shipped anyway); a ninth form
      # row makes it 58, and the fix is a scrolling, shorter or
      # unanchored panel -- a decision about the whole surface, which is
      # what #256 is open to take. A second ticket guessing at that
      # decision while it is being taken is worth less than the row it
      # would add. The storage, the clamp, the bounds arithmetic and the
      # verbs are all here, so the row is one `Raygui.spinner` and a
      # `SETTINGS_ROW_IMAGE_SCALE` the day the panel has room for it.
      private def set_image_scale_percent!(percent : Int32) : Nil
        return if percent == @settings.image_scale_percent
        @settings.set_image_scale_percent!(percent)
        @settings.save
      end

      # --- settings panel geometry -------------------------------------
      #
      # Where one form row's control sits. The single source of truth for
      # it, read by the drawing (`#draw_settings_panel`), by the click
      # router (`#update_settings`, which must *not* treat a press on a
      # control as a click-away) and by `#settings_panel_bounds` -- three
      # callers that have to agree or the panel stops responding where it
      # looks like it should.
      #
      # This is also the answer to "why is a raygui control not a
      # `PopupMenu::Entry`". An entry is a label and an action string, hit
      # tested by the menu and dispatched by name after the fact; a raygui
      # control is the opposite shape -- it hit-tests itself, during
      # drawing, against a live pointer to the value, and (for the
      # dropdown) against state it expects the caller to keep between
      # frames. `PopupMenu` is a zero-dependency geometry widget in a
      # shared shard that has never heard of raylib, and teaching it to
      # host controls would be rewriting it for one consumer. So the two
      # coexist instead: this grid for the controls, the menu for what is
      # left of the click-an-entry rows, one origin and one width between
      # them.
      def settings_control_bounds(row : Int32) : Raylib::Rectangle
        # The checkbox is square: raygui draws a check inside whatever
        # box it is given, so a 140px-wide one would be a 140px-wide
        # check rather than a wide checkbox.
        checkbox = row == SETTINGS_ROW_SAVE_ON_CLOSE || row == SETTINGS_ROW_SPELLCHECK
        width = checkbox ? SETTINGS_CONTROL_H : SETTINGS_CONTROL_W
        Raylib::Rectangle.new(
          x: (SETTINGS_PANEL_X + SETTINGS_LABEL_W).to_f32,
          y: (settings_panel_y + row_offset(row)).to_f32,
          width: width.to_f32,
          height: SETTINGS_CONTROL_H.to_f32)
      end

      # --- the shader row (ticket #128) --------------------------------
      #
      # The row spans both of the grid's columns rather than sitting in
      # them, because it is a sentence and a verb rather than a label
      # and a value: "2 shaders, enabled" does not divide into a noun on
      # the left and a control on the right without one half of it
      # lying. Its button is right-aligned to the same edge every other
      # control ends on, so the column the eye follows down the panel is
      # still there.

      # The padding inside the row's button, matching the offer strip's
      # `SHADER_OFFER_BTN_PAD` -- these two are the same button in two
      # places and a person who has clicked one should recognise the
      # other.
      SETTINGS_SHADER_BTN_PAD = 8

      # What the row's button says and which `@actions` entry it
      # dispatches, recorded as `#draw_settings_panel` actually drew it
      # -- `#write_manifest` runs after `Raylib.close_window`, and the
      # width was measured against a font that is gone by then. Same
      # contract, and the same reason, as
      # `@drawn_shader_offer_buttons`.
      record SettingsShaderButton,
        label : String,
        action : String,
        x : Int32,
        y : Int32,
        w : Int32,
        h : Int32

      getter drawn_settings_shader_button : SettingsShaderButton? = nil
      getter drawn_settings_shader_message : String = ""

      # The row's sentence, and the deliberate decision the ticket asked
      # for: **what this says about a file with no shaders in it.**
      #
      # Every fixture the 111 render goldens were recorded against is
      # such a file, and so is very nearly every `.burl` anyone will ever
      # open, so this string is the one this row mostly *is*.
      #
      # "Shaders: not enabled" was the obvious phrasing and is the wrong
      # one. It answers a question about a permission that has no
      # subject — there is nothing here that is not enabled — and it
      # reads as a switch somebody has left off, which invites the one
      # click this whole boundary exists to make deliberate. "No shaders
      # in this file" is a fact about the file, is true, and is the only
      # one of the two a person could act on.
      #
      # The row is drawn in that case *anyway*, rather than vanishing
      # for the common file, and that is the other half of the decision.
      # A security surface that is present only when the answer is
      # interesting cannot be learned before it is needed: you would
      # find out where burl says this at the same moment you first
      # wanted it to say something else. Costing seven goldens a row of
      # text is what buys "I know where that is" — and the ticket's
      # second complaint, that the trust *state* of a file is a question
      # the UI cannot be asked, is not answered by a row that is only
      # there for files that have some.
      def settings_shader_message : String
        return "No shaders in this file" if @shader_count == 0
        noun = @shader_count == 1 ? "1 shader" : "#{@shader_count} shaders"
        shader_icons_enabled? ? "#{noun}, enabled" : "#{noun}, not enabled"
      end

      # The row's button, or nil for the two states that have nothing to
      # dispatch. Nil rather than a greyed-out control: raygui's disabled
      # state is a global style, and a dead button is a worse answer than
      # no button to "can I do something here".
      #
      # **There is deliberately no "Enable" here.** Granting trust has
      # exactly one surface, the gold strip, and it keeps that monopoly
      # because `#shader_offer_message` is the sentence a yes has to be
      # given in front of — a 140-pixel button in a preferences form is
      # not. So an untrusted file with the strip already up gets no
      # button at all (the control is right there, twenty pixels below,
      # saying what it is for), and an untrusted file whose strip has
      # been waved away gets "Show offer", which brings the sentence
      # back and nothing else. Revoking is the asymmetry and is meant to
      # be: the safe direction needs no warning, and one click is the
      # right price for it.
      def settings_shader_button : SettingsShaderButton?
        return nil if @shader_count == 0
        label, action =
          if shader_icons_enabled?
            {"Turn off", "untrust-shaders"}
          elsif !shader_offer_visible?
            {"Show offer", "reoffer-shaders"}
          else
            return nil
          end
        row = settings_control_bounds(SETTINGS_ROW_SHADERS)
        w = measure_text(label, MENU_FONT_SIZE) + 2 * SETTINGS_SHADER_BTN_PAD
        # The right edge every other control in the panel ends on, so the
        # button lines up with the spinners above it however wide its
        # label turns out to be.
        right = SETTINGS_PANEL_X + SETTINGS_LABEL_W + SETTINGS_CONTROL_W
        SettingsShaderButton.new(label, action,
          right - w, row.y.to_i, w, SETTINGS_CONTROL_H)
      end

      # A control's own box measured from the panel's top edge rather
      # than from the window's. Everything below is stated this way so
      # that where the panel *is* can be decided once, in
      # `#settings_panel_y`, from a height these offsets are what
      # produce -- an absolute `y` in here would need the answer before
      # it could help compute the question.
      private def row_offset(row : Int32) : Int32
        row * SETTINGS_ROW_H + (SETTINGS_ROW_H - SETTINGS_CONTROL_H) // 2
      end

      # The form block as a whole -- everything above the popup menu.
      private def settings_form_h : Int32
        SETTINGS_FORM_ROWS * SETTINGS_ROW_H
      end

      private def in_settings_form?(px : Int32, py : Int32) : Bool
        top = settings_panel_y
        px >= SETTINGS_PANEL_X && px < SETTINGS_PANEL_X + SETTINGS_PANEL_W &&
          py >= top && py < top + settings_form_h
      end

      # Where the panel actually starts (#256).
      #
      # `SETTINGS_PANEL_Y` is where it would rather start, and for most
      # of this panel's life that was the same thing said once. It stopped
      # being: the form is `SETTINGS_FORM_ROWS` rows of 26 with two 22px
      # popup rows under it, which is 252px, and 60 + 252 is 312 against
      # the 280px of content a 500x300 window has. The last rows painted
      # over the footer, and nothing said so because **nothing measured
      # this panel against the window it is in** -- the same defect one
      # panel across from #191's File menu, which is why both go through
      # `Overlay::Budget` now rather than getting a fix each.
      #
      # Sliding rather than scrolling or paging, and the reason is the
      # shape of the thing: these rows are *values* at coordinates four
      # separate sites agree about (the drawing, the hit test, the
      # dropdown arithmetic, the panel bounds), and a form that hides one
      # of its rows is a settings panel with a setting missing. A list
      # can page because a row it does not show is still a row somebody
      # can ask for; a value that is not on screen is a value that cannot
      # be changed. #256 names all three answers and this is the one that
      # suits a fixed grid.
      #
      # It returns 60 whenever there is room for 60 -- which is every
      # window size with more than 312px of content, i.e. everything but
      # the bottom of the resize range -- so no committed golden moves.
      def settings_panel_y : Int32
        overlay_budget.top_for(SETTINGS_PANEL_Y, settings_panel_h)
      end

      # Every pixel the panel can be responsible for this frame, form
      # block and popup together -- plus, while the wrap dropdown is
      # open, the list it spills below its own row.
      #
      # Used for the render manifest's occlusion bookkeeping
      # (`App#modal_overlay_bounds`), which is why the spill has to be in
      # here: a tree row covered by the open list really is covered, and
      # a rule asserting its own ink would be asserting that a dropdown
      # is see-through. The *drawn* panel box stays at its closed height
      # (see `#draw_settings_panel`) -- an open list overhanging its
      # panel is what a dropdown looks like.
      # `#settings_menu_h`, not `@settings_menu.menu_bounds.h`, and the
      # difference is an ordering trap rather than a preference:
      # `#refresh_settings_menu` has to *open* the menu somewhere, the
      # somewhere is `#settings_panel_y`, and that is computed from this
      # height -- so reading the live widget would ask the menu how tall
      # it is before it has been given its rows, get 0, and place the
      # panel 44px lower than it drew. Asking `#settings_entries` instead
      # answers the same question from the same source `#refresh_settings_menu`
      # opens with, at any point in the frame, open or shut.
      private def settings_panel_h : Int32
        h = settings_form_h + settings_menu_h
        h = {h, dropdown_extent(SETTINGS_ROW_WRAP_AT, Settings::WRAP_AT_OPTIONS.size)}.max if @wrap_dropdown_open
        h = {h, dropdown_extent(SETTINGS_ROW_THEME, Settings::THEME_OPTIONS.size)}.max if @theme_dropdown_open
        h
      end

      # The popup strip under the form, as tall as `PopupMenu` will draw
      # it -- the widget's own `row_height`, so the two cannot disagree
      # about what a row is.
      private def settings_menu_h : Int32
        settings_entries.size * @settings_menu.row_height
      end

      def settings_panel_bounds : Tuple(Int32, Int32, Int32, Int32)
        {SETTINGS_PANEL_X, settings_panel_y, SETTINGS_PANEL_W, settings_panel_h}
      end

      # raygui's own arithmetic, from `GuiDropdownBox`: the open box is
      # (items + 1) rows tall, counting the closed control itself.
      # Written once rather than at each dropdown since #164 added the
      # second one -- the two rows are the same shape and the number
      # they produce feeds the manifest's occlusion bookkeeping, where
      # two copies that drift is a rule quietly asserting a dropdown is
      # see-through.
      #
      # Measured from the panel's top edge, like `#row_offset` above and
      # for the same reason: `#settings_panel_h` is one of the two things
      # `#settings_panel_y` is computed from, so anything it reads has to
      # be answerable without knowing where the panel ended up.
      private def dropdown_extent(row : Int32, items : Int32) : Int32
        row_offset(row) +
          (items + 1) * (SETTINGS_CONTROL_H + SETTINGS_DROPDOWN_SPACING)
      end

      # What is left of the panel's click-an-entry rows now that every
      # value in it is a real control: the way out.
      #
      # `PopupMenu` stays rather than this becoming a hand-drawn button,
      # because it is still what routes a click -- including the
      # click-away that dismisses the panel -- through `@actions` by
      # name, and swapping that for a fifth bespoke hit test would be
      # inventing a second dispatch path for the one row that already
      # had one.
      # What is left of the panel's click-an-entry rows, plus the one
      # #166 added.
      #
      # **"Edit theme..." is a menu row rather than an eighth form
      # row**, and that is the whole of what the theme editor costs this
      # panel: a row here is 22px of popup that grows downward from
      # `settings_form_h` and overhangs nothing, while an eighth form
      # row would push every dropdown 26px further down the budget the
      # note beside `SETTINGS_ROW_THEME` is about. It is also the honest
      # shape -- every form row *is* a value, and this one is a door.
      private def settings_entries : Array(RaylibWidgets::PopupMenu::Entry)
        [
          RaylibWidgets::PopupMenu::Entry.new("Edit theme...", "theme-editor"),
          RaylibWidgets::PopupMenu::Entry.new("Close", "escape"),
        ]
      end

      private def refresh_settings_menu : Nil
        @settings_menu.open_at(SETTINGS_PANEL_X, settings_panel_y + settings_form_h, settings_entries)
      end

      # Keyboard and mouse both dispatch through `@actions` here too, same
      # "no back door" rule `build_actions`'s own comment states -- the
      # entries' `action` strings (`"escape"`, ...) are literally the
      # same table keys a keypress looks up, and a typo in a future
      # entry's action string fails loudly here rather than silently
      # doing nothing.
      #
      # The raygui rows above the menu reach the same table by a
      # different road, and it is worth being precise about why: a
      # control cannot dispatch an action *string* -- it produces a
      # *value*, this frame, from a pointer it was handed. So they meet
      # one level down instead, at the `set_*!` committing methods that
      # every one of these actions also calls.
      private def update_settings : Nil
        # Every frame, not only on the way in (#256). The panel's origin
        # is a function of the window now -- `#settings_panel_y` slides
        # it up to fit -- and `PopupMenu` remembers the origin it was
        # opened at, so a window resized while the panel is up would
        # leave this strip where the form used to be: drawn detached
        # from it, hit-tested there too. `#update` has just run
        # `#recompute_layout!`, so this is the first moment in the frame
        # that the answer is current, and `#draw_settings_panel` reads
        # it afterwards.
        refresh_settings_menu
        if Raylib::KeyboardKey::Escape.pressed?
          # Unwinds one layer at a time, the same rule `#update_edit_body`
          # follows for multiple carets: an open dropdown is a thing you
          # can be inside, and dismissing the whole panel because you
          # changed your mind about one row would cost more than the
          # keypress asked for.
          if @wrap_dropdown_open || @theme_dropdown_open
            @wrap_dropdown_open = false
            @theme_dropdown_open = false
          else
            @actions["escape"].call
          end
          return
        end
        @actions["font-increase"].call if Raylib::KeyboardKey::Equal.pressed?
        @actions["font-decrease"].call if Raylib::KeyboardKey::Minus.pressed?

        return unless Raylib::MouseButton::Left.pressed?
        mx, my = Raylib.get_mouse_x, Raylib.get_mouse_y
        # A press over the form block belongs to the raygui control under
        # it, which does its own hit-testing later this same frame in
        # `#draw`. Without this the press would be resolved *here* first,
        # find no `PopupMenu` entry under it, and be read as a click-away
        # -- dismissing the panel before the control it was aimed at ever
        # got the chance to see it, on the frame it was clicked.
        #
        # An open dropdown swallows the whole frame's press wherever it
        # landed, for the same reason plus one: raygui closes the list on
        # a press outside it, and that press must not also close the
        # panel underneath.
        return if @wrap_dropdown_open || @theme_dropdown_open || in_settings_form?(mx, my)
        idx = @settings_menu.index_at(mx, my)
        action = idx ? @settings_menu.entries[idx].action : "escape" # click-away dismisses
        unless act = @actions[action]?
          raise "burl: settings entry #{action.inspect} has no matching action"
        end
        act.call
      end

      # The settings panel: a form of real raygui controls over what is
      # left of the old `PopupMenu` rows, both inside the tree pane so
      # their pixels stay within the "tree" region the manifest already
      # declares unconditionally -- no new region needed for it.
      #
      # **These controls are drawn and updated in the same call, because
      # that is what an immediate-mode control is.** `GuiCheckBox` reads
      # the mouse itself and writes through the pointer it is handed;
      # `GuiSpinner`'s own buttons are `GuiButton`s that fire as they
      # draw. So this method is not "the drawing half" of the three new
      # rows -- it is all of them, and `App#update_settings` deliberately
      # keeps its hands off any press that lands here (see its own note).
      #
      # The values are read out of `@settings` into locals every frame
      # and committed back through `App`'s `set_*!` methods only when
      # they actually changed. Locals rather than instance variables on
      # purpose: `@settings` stays the single source of truth, so there
      # is no second copy of a preference to fall out of step with the
      # file on disk -- `pointerof` on a local is exactly as much state
      # as a control needs to be handed for one frame.
      private def draw_settings_panel : Nil
        px, py, pw, _ = settings_panel_bounds
        # Deliberately the *closed* height, not `settings_panel_bounds`'
        # -- an open dropdown's list is meant to overhang the panel it
        # belongs to, and those bounds exist for the manifest's occlusion
        # bookkeeping, which has to account for the overhang even though
        # nothing paints a box around it.
        box_h = settings_form_h + settings_menu_h
        Raylib.draw_rectangle(px, py, pw, box_h, Palette.background)
        Raylib.draw_rectangle_lines(px, py, pw, box_h, Raylib::DARKGRAY)

        # raygui sizes its own text from a global style property rather
        # than from the font it was handed (`GuiSetFont` in raygui 4.0
        # leaves `TEXT_SIZE` at its 10px default -- read out of the
        # header, not assumed), so every control below would render in
        # 10px text next to 16px labels without this. Set per draw for
        # the same reason the rename box sets it per draw: the value can
        # change between any two frames.
        Raygui.set_style(Raygui::Control::Default.value,
          Raygui::DefaultProperty::TextSize.value, MENU_FONT_SIZE)

        # While the wrap dropdown is open its list overhangs the rows
        # below it, and an immediate-mode control under that list would
        # otherwise hit-test itself against the very click that is
        # picking an item out of the list -- one press incrementing the
        # attachment spinner *and* choosing a wrap width. `GuiLock` is
        # raygui's own answer to exactly this (`guiLocked` is checked by
        # every control's update block, and `GuiDropdownBox` alone reads
        # `(editMode || !guiLocked)` so an already-open list still
        # responds -- raygui.h:2340, checked rather than assumed).
        #
        # Locking the *whole* panel rather than just the rows below the
        # list is deliberate, and it is the same rule `#update_settings`
        # already states for its half of the frame: an open dropdown
        # swallows the frame's press wherever it landed.
        #
        # Held in a local rather than re-read at the unlock below on
        # purpose: `#draw_wrap_dropdown` flips `@wrap_dropdown_open` on
        # the frame the list is dismissed, so re-reading the ivar would
        # skip the unlock on exactly that frame and leave raygui locked
        # for the rest of the session.
        locked = @wrap_dropdown_open || @theme_dropdown_open
        Raygui.lock if locked

        draw_settings_label("Font size", SETTINGS_ROW_FONT_SIZE)
        font_size = @settings.font_size
        Raygui.spinner(settings_control_bounds(SETTINGS_ROW_FONT_SIZE),
          Pointer(LibC::Char).null, pointerof(font_size),
          Settings::MIN_FONT_SIZE, Settings::MAX_FONT_SIZE, false)
        set_font_size!(font_size)

        draw_settings_label("Autosave (s)", SETTINGS_ROW_AUTOSAVE)
        interval = @settings.autosave_interval_seconds
        Raygui.spinner(settings_control_bounds(SETTINGS_ROW_AUTOSAVE),
          Pointer(LibC::Char).null, pointerof(interval),
          Settings::MIN_AUTOSAVE_INTERVAL_SECONDS, Settings::MAX_AUTOSAVE_INTERVAL_SECONDS, false)
        set_autosave_interval!(interval)

        draw_settings_label("Save on close", SETTINGS_ROW_SAVE_ON_CLOSE)
        save_on_close = @settings.save_on_close
        # `GuiCheckBox` returns 0 unconditionally in raygui 4.0 and
        # toggles through the pointer instead (checked in raygui.h, and
        # it is the sort of thing that would otherwise read as a
        # dead control) -- so the change is detected by comparing, not by
        # believing the return value.
        Raygui.check_box(settings_control_bounds(SETTINGS_ROW_SAVE_ON_CLOSE),
          Pointer(LibC::Char).null, pointerof(save_on_close))
        set_save_on_close!(save_on_close)

        draw_settings_label("Wrap at", SETTINGS_ROW_WRAP_AT)
        draw_settings_label("Theme", SETTINGS_ROW_THEME)

        # The unit rides in the label rather than sitting after the
        # control the way the mockup draws it ("Link instead above [50]
        # MB"): this grid has one label column and one control column,
        # the control ends 10px from the panel's right edge, and there is
        # no third column to put a trailing "MB" in. `Autosave (s)` above
        # already made that trade.
        #
        # Nothing reads this value yet -- see
        # `#set_attachment_link_threshold_mb!`. The row ships now so the
        # number is real, persisted and adjustable before the code that
        # consumes it exists, rather than that code arriving with a
        # hardcoded ceiling nobody chose.
        draw_settings_label("Link above (MB)", SETTINGS_ROW_ATTACH_THRESHOLD)
        threshold = @settings.attachment_link_threshold_mb
        Raygui.spinner(settings_control_bounds(SETTINGS_ROW_ATTACH_THRESHOLD),
          Pointer(LibC::Char).null, pointerof(threshold),
          Settings::MIN_ATTACHMENT_LINK_THRESHOLD_MB, Settings::MAX_ATTACHMENT_LINK_THRESHOLD_MB, false)
        set_attachment_link_threshold_mb!(threshold)

        # #187's tab width, the fourth spinner in this panel and
        # deliberately the same five lines as the three above it. "Tab
        # size" rather than "Indent" because the key is what the user is
        # looking for, and the unit rides in nothing: it is spaces, which
        # is the soft-tab decision and is written down in
        # `Settings::DEFAULT_TAB_SIZE`.
        draw_settings_label("Tab size", SETTINGS_ROW_TAB_SIZE)
        tab_size = @settings.tab_size
        Raygui.spinner(settings_control_bounds(SETTINGS_ROW_TAB_SIZE),
          Pointer(LibC::Char).null, pointerof(tab_size),
          Settings::MIN_TAB_SIZE, Settings::MAX_TAB_SIZE, false)
        set_tab_size!(tab_size)

        # Same read-back-and-compare as "Save on close" above, and for
        # the same raygui reason: `GuiCheckBox` returns 0 unconditionally
        # and toggles through the pointer.
        draw_settings_label("Spellcheck", SETTINGS_ROW_SPELLCHECK)
        spellcheck = @settings.spellcheck
        Raygui.check_box(settings_control_bounds(SETTINGS_ROW_SPELLCHECK),
          Pointer(LibC::Char).null, pointerof(spellcheck))
        set_spellcheck!(spellcheck)

        # Dormant -- see `SETTINGS_ROW_SHADERS` above. The row is still
        # written; nothing draws it.
        draw_settings_shader_row if ShaderFeature::ENABLED

        # The menu rows are drawn *before* the dropdown, so an open list
        # covers them instead of being covered by them -- and so is the
        # attachment row above, which the list now overhangs as well
        # (`Raygui.lock` at the top of this method is what keeps that
        # from being a second control taking the same click).
        draw_popup_entries(@settings_menu)
        # WRAP AT before THEME, which is the reverse of the row order
        # and is the point: raygui draws in call order, so an open list
        # must be drawn *after* everything it overhangs. The theme list
        # (row 2) overhangs the wrap row (row 3), so theme goes last.
        # This pair swapped in #166 when the two rows swapped; it is one
        # fact stated twice and both statements move together. Two open
        # at once cannot happen -- `Raygui.lock` above means the frame's
        # press only ever reaches the one already open.
        draw_wrap_dropdown
        draw_theme_dropdown

        Raygui.unlock if locked
      end

      # `Raygui.dropdown_box` takes one `;`-separated string of options
      # and an index into it -- not an array, and not one call per option
      # (checked against `GuiTextSplit(text, ';', ...)` in raygui.h; this
      # was burl's first dropdown, so there was no existing call site to
      # copy -- `#draw_theme_dropdown` below is the second and copies
      # this one whole). It also does not remember whether it is open: `edit_mode`
      # goes *in* every frame, and a click asks the caller to flip it by
      # returning non-zero. That is what `@wrap_dropdown_open` is, and
      # why a checkbox needs no equivalent.
      #
      # The same non-zero return covers "clicked the closed box",
      # "picked an item" and "clicked away while open", so flipping the
      # flag on it is correct for all three: the first opens, the other
      # two close.
      private def draw_wrap_dropdown : Nil
        active = @settings.wrap_at_index
        clicked = Raygui.dropdown_box(settings_control_bounds(SETTINGS_ROW_WRAP_AT),
          Settings::WRAP_AT_LABELS.to_unsafe.as(Pointer(LibC::Char)),
          pointerof(active), @wrap_dropdown_open)
        set_wrap_at_index!(active)
        @wrap_dropdown_open = !@wrap_dropdown_open unless clicked.zero?
      end

      # The shader-trust row (ticket #128): one sentence about the file
      # that is open, and — for the two states that have somewhere to go
      # — one button, right-aligned to the control column's own edge.
      #
      # Drawn from `#draw_settings_panel` and therefore under the same
      # `Raygui.lock` the rest of the form is: an open wrap dropdown
      # overhangs this row, and an immediate-mode button under that list
      # would otherwise take the very click that is picking a wrap width.
      #
      # The button dispatches by name, the same road every other control
      # in this panel reaches `@actions` by, and it fires *during the
      # draw* — which is what an immediate-mode control is, and is
      # already what the file browser's two buttons do. For
      # `"untrust-shaders"` that is safe in the one way it has to be:
      # its effect on the layout is the offer strip coming back, and the
      # strip is latched (`#shader_offer_visible?`), so it arrives on the
      # next frame's `#recompute_layout!` rather than under a frame that
      # has already decided how tall every pane is.
      private def draw_settings_shader_row : Nil
        row = settings_control_bounds(SETTINGS_ROW_SHADERS)
        text_x = SETTINGS_PANEL_X + 6
        button = settings_shader_button
        # Where the sentence has to stop: the button's left edge if there
        # is one, the panel's inner edge otherwise. Measured off the
        # button rather than off a reserved width, exactly as the offer
        # strip's own message is, so a long count shortens the sentence
        # instead of running underneath the control.
        limit = button ? button.x : SETTINGS_PANEL_X + SETTINGS_PANEL_W
        message = Footer.truncate(settings_shader_message,
          {limit - 6 - text_x, 0}.max) do |candidate|
          measure_text(candidate, MENU_FONT_SIZE)
        end
        # Recorded at the moment they are drawn, for `#write_manifest` --
        # see `@drawn_settings_shader_button`.
        @drawn_settings_shader_message = message
        @drawn_settings_shader_button = button
        draw_text(message, text_x,
          row.y.to_i + (SETTINGS_CONTROL_H - MENU_FONT_SIZE) // 2,
          MENU_FONT_SIZE, Raylib::BLACK)
        return unless button
        bounds = Raylib::Rectangle.new(
          x: button.x.to_f32, y: button.y.to_f32,
          width: button.w.to_f32, height: button.h.to_f32)
        return if Raygui.button(bounds, button.label) == 0
        unless act = @actions[button.action]?
          raise "burl: shader row action #{button.action.inspect} has no matching action"
        end
        act.call
      end

      # #164's scheme picker, the same control as the wrap row above and
      # deliberately the same six lines -- see that method for what
      # every one of them is doing and why raygui needs the flag.
      private def draw_theme_dropdown : Nil
        active = @settings.theme_index
        clicked = Raygui.dropdown_box(settings_control_bounds(SETTINGS_ROW_THEME),
          Settings::THEME_LABELS.to_unsafe.as(Pointer(LibC::Char)),
          pointerof(active), @theme_dropdown_open)
        set_theme_index!(active)
        @theme_dropdown_open = !@theme_dropdown_open unless clicked.zero?
      end

      # A form row's label, in the app's own font at the panel's fixed
      # chrome size -- see `App::SETTINGS_LABEL_W` for why raygui is not
      # asked to draw these itself. Vertically centred against the
      # control beside it rather than against the row, so a label and its
      # control share a baseline.
      private def draw_settings_label(text : String, row : Int32) : Nil
        bounds = settings_control_bounds(row)
        draw_text(text, SETTINGS_PANEL_X + 6,
          bounds.y.to_i + (SETTINGS_CONTROL_H - MENU_FONT_SIZE) // 2,
          MENU_FONT_SIZE, Raylib::BLACK)
      end
    end
  end
end
