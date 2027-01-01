require "raylib-cr/raygui"
require "./app"
require "./shader_feature"
# `Footer.truncate`, for the shader row's sentence -- the same shortener
# the offer strip measures its own message with.
require "./footer"
# Plan 411 ID1-ROOT: the identity rows this panel draws, and the
# walkthrough they open. Here rather than in ui.cr, which is at its limit.
require "./app_identity"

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
    #   - the `"escape"` action (`app_actions_modes.cr`) keeps the
    #     panel's dismissal cleanup (closing the menu, clearing the
    #     dropdown flag): escape
    #     is one shared action with a branch per mode, not per-mode
    #     copies.
    #   - `app_draw.cr` keeps `#modal_overlay_bounds`' `Mode::Settings`
    #     arm (it is the overlay *dispatch*, like `#draw`'s), and
    #     `#draw_popup_entries`, which the File menu shares.
    #   - `MENU_FONT_SIZE` stays in `app.cr`: it is the app's fixed
    #     chrome size, used by the popup menus, the context menu and the
    #     rich-text toolbar as much as by this panel.
    @[Part("window")]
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
      # (`app_regions.cr` emits `panel.settings` from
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
      # "Keep my place" (plan 285, BUG TREEJUMP; Paul, 2026-11-18, REVIEW
      # note 1514, frame 12: *"A checkbox in the Settings panel"*), in the
      # group of preferences after Tab size and above the divider, not
      # appended below it. That moves every row under it down one row and
      # re-records every settings golden, which the frame he approved
      # accepted; the rows below are numbered from `SETTINGS_ROW_PAST_PREFS`,
      # so none of them is renumbered by hand.
      SETTINGS_ROW_KEEP_PLACE = 8
      # The two switches that stood behind the File menu's "Show >" (Paul,
      # 2026-12-27, REVIEW note 3106), after "Keep my place". The frame view
      # is for one launch and is not saved, as before.
      SETTINGS_ROW_SHOW_NOTE_IDS   =  9
      SETTINGS_ROW_SHOW_FRAME_VIEW = 10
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
      # feature is off, so it is defined in terms of the switch
      # alongside the count and the two move together by construction.
      # Turning the feature on restores nine rows and the 2px of
      # headroom described above, which is a fit rather than a
      # comfortable one; that measurement stands and is the first thing
      # to re-check.
      #
      # **It says -1 rather than 8 since #330, and the change is not
      # cosmetic.** "8 is a row nobody draws" was true and safe for as
      # long as nothing else lived at 8. #330's rows land immediately
      # after this one, so in a dormant build `SETTINGS_ROW_COMPOSITE`
      # *is* 8 -- and a `case row` with both names in it would have
      # dispatched the frame-gate row into the shader arm, silently, in
      # the shipping configuration and not in the one anybody testing
      # shaders would be looking at. -1 is a row index no loop over
      # `0...SETTINGS_FORM_ROWS` can produce, which turns that from a
      # thing to remember into a thing that cannot happen.
      SETTINGS_ROW_PAST_PREFS = 11
      SETTINGS_ROW_SHADERS    = ShaderFeature::ENABLED ? SETTINGS_ROW_PAST_PREFS : -1

      # #324's frame gates, given the panel rows #326 could not give
      # them (ticket #330). Two rows rather than one, and appended
      # rather than placed, for the reasons below.
      #
      # **They are two rows because rows stopped being scarce in this
      # commit.** #330 offered a single "Off / 30 fps / 15 fps" control
      # as a way to spend one row instead of two and make the dependency
      # between them disappear. It was rejected, and the argument is
      # arithmetic rather than taste: `idle_fps` is a *number* -- `Pacer`
      # clamps it at 1 and honours whatever it finds -- so a three-item
      # list would be a control that cannot say what the file says. A
      # hand-edited `idle_fps: 20` would run at 20 and the panel would
      # draw "15 fps", which is precisely the disagreement
      # `Settings#wrap_at_index` and `#theme_index` are allowed to have
      # only because the *app* falls back with them. Nothing falls back
      # here. And the row it would have saved is a row the scrollbar
      # this ticket built already pays for.
      #
      # **The dependency between them is carried by the labels.**
      # `idle_fps` does nothing while `composite_frames` is off, which
      # would be a live control beside a dead one under any arrangement.
      # This panel's answer to a control with nothing to do is to remove
      # it, not to grey it (`#settings_shader_button` returns nil rather
      # than a disabled button, and raygui's disabled state is a global
      # style anyway) -- but a row that comes and goes would renumber
      # every row below it, which is the one thing the four sites that
      # agree about these coordinates cannot survive. So the pair is
      # named instead: "Slow when idle" is the switch and "Idle fps" is
      # its parameter, and a reader who can see both rows at once can
      # see which is which.
      # Stated in terms of the switch rather than as literals, exactly
      # as `SETTINGS_FORM_ROWS` already was and for the same reason: the
      # shader row is a row nobody draws in a dormant build, so a pair
      # that sat at 9 and 10 come what may would leave a blank slot in
      # the middle of the form. Written this way they move together by
      # construction and turning the feature on inserts its row rather
      # than colliding with one.
      #
      # Two since review 2045 item 2 A (Paul, 2026-12-01): the shader row,
      # and under it the warning line Enable is given in front of. The
      # warning row is in the form only while the file has shaders that
      # are not enabled (`#settings_absent_rows`), so a file with none, or
      # with them enabled, draws the panel exactly as before.
      SETTINGS_SHADER_ROWS        = ShaderFeature::ENABLED ? 2 : 0
      SETTINGS_ROW_SHADER_WARNING = ShaderFeature::ENABLED ? SETTINGS_ROW_PAST_PREFS + 1 : -2
      # The warning line: the offer strip's sentence (`#shader_offer_message`,
      # "They are code from whoever made it, and they run on your GPU."),
      # shortened to fit the 300 px panel. Review 2045 item 2 A's words.
      SETTINGS_SHADER_WARNING = "Code from the file's maker; it runs on your GPU."

      # #525's `guidance_enable` pin, and **the second member of the
      # band past the preferences** -- the first being the shader row
      # directly above.
      #
      # ## Why it is here and not in the settings chain
      #
      # Rows 0..`SETTINGS_ROW_PAST_PREFS - 1` are the person's tastes
      # about the app, and four of them can be pinned by a file through
      # `Settings::PINNABLE`. This row is not one of those: the pin it
      # writes is `FileSettings`' `guidance_enable`, which is portable
      # and is deliberately NOT a `Settings` value
      # (`FileSettings::NON_SETTINGS_KEYS` names the category). Nothing
      # in the settings chain reads it; `Guidance#guidance_enabled?`
      # reads the row directly.
      #
      # It belongs beside the shader row because they are the same
      # question about different payloads: *may this file's GLSL run on
      # my GPU* and *may this file's text instruct my agent*. Both are
      # answers about a FILE rather than tastes about an app.
      #
      # **`SETTINGS_ROW_PAST_PREFS` is not a boundary between those two
      # kinds, and this comment used to say it was.** It is the end of
      # the preferences a file can PIN, and what follows it is the
      # trust pair and then #330's frame gates, which are tastes and
      # were appended after. The adjacency to the shader row is the
      # argument; the band below the line is not all one thing.
      #
      # ## Unconditional, and that is a decision
      #
      # #330's reason first: a row that comes and goes renumbers every
      # row below it, which is the one thing the sites sharing these
      # coordinates cannot survive. And a better one second -- *"this
      # notebook may not instruct an agent"* is a statement somebody
      # wants to be able to make BEFORE they are sent one that tries,
      # so a row that appeared only once guidance existed would be
      # missing exactly when it was first wanted.
      SETTINGS_ROW_GUIDANCE = SETTINGS_ROW_PAST_PREFS + SETTINGS_SHADER_ROWS

      # Plan 430 RECIPE-TIMERS T2: *Run recipes when closed*, a question
      # about this notebook on this computer, drawn as the guidance row is.
      #
      # **Inserted, not appended, and that breaks this panel's habit on
      # purpose.** Since #261 a new row goes at the end, because every row
      # below an insertion moves in every settings golden (see
      # `SETTINGS_ROW_IMAGE_SCALE`). Paul approved this row directly under
      # the guidance row (REVIEW 2188, frames rt-settings-*), beside the
      # other answer about the file rather than among the tastes below, and
      # burl-coordinator ruled the approved frame beats the habit
      # (2026-12-05). Its cost was paid once, as its own golden re-record:
      # every row from `SETTINGS_ROW_COMPOSITE` down moved one row.
      SETTINGS_ROW_RECIPE_TIMER = SETTINGS_ROW_GUIDANCE + 1
      SETTINGS_ROW_COMPOSITE    = SETTINGS_ROW_RECIPE_TIMER + 1
      SETTINGS_ROW_IDLE_FPS     = SETTINGS_ROW_COMPOSITE + 1

      # #261's thumbnail scale, and **appended rather than placed beside
      # `SETTINGS_ROW_TAB_SIZE` where it belongs by subject.** Every row
      # above this one has committed goldens keyed to its index; the
      # shader row's own comment records its number moving twice because
      # later work slotted rows in above it, and calls surviving that
      # "exactly the situation an appended row is supposed to survive".
      # Appending costs one row's pixels. Inserting costs every row
      # below the insertion, in every settings golden, for a tidier
      # reading order.
      #
      # It waited on #256 -- the panel was already 32px taller than a
      # 500x300 window allows, and a ninth form row made it 58 -- and
      # #330 answered that by making the panel scroll. So this row is
      # the eleventh of eleven and the ninth of them is the last one
      # visible at the minimum window; `Overlay::Scroll` decides the
      # rest, which is the arrangement that made rows cheap again.
      # Plan 186, REVIEW 1532 RV1 (Paul: "Approved as drawn"): Animation fps,
      # Animation stops, and the line that says what the rate costs, after
      # Idle fps because they trade the same thing.
      #
      # **Hidden until the flip**, like the shader row above: in a build
      # where `ShaderFeature::ENABLED` is false nothing animates, so the two
      # controls would change nothing and the line would only ever say so
      # (burl-release, 2026-11-19; Paul's standing rule for decoration,
      # `app_decorate.cr`). Absent, their rows are -1 and take no space.
      # `.settings_animation_rows` is the seam a spec flips.
      def self.settings_animation_rows(enabled : Bool, after : Int32) : {Int32, Int32, Int32, Int32}
        enabled ? {after + 1, after + 2, after + 3, 3} : {-1, -1, -1, 0}
      end

      SETTINGS_ANIMATION_LAYOUT   = settings_animation_rows(ShaderFeature::ENABLED, SETTINGS_ROW_IDLE_FPS)
      SETTINGS_ROW_ANIMATION_FPS  = SETTINGS_ANIMATION_LAYOUT[0]
      SETTINGS_ROW_ANIMATION_STOP = SETTINGS_ANIMATION_LAYOUT[1]
      SETTINGS_ROW_ANIMATION_COST = SETTINGS_ANIMATION_LAYOUT[2]
      SETTINGS_ANIMATION_ROWS     = SETTINGS_ANIMATION_LAYOUT[3]
      # The cost line is a sentence, not a control, set smaller than a label.
      SETTINGS_NOTE_FONT_SIZE = 12 # as RV1 and RV2 were drawn and approved

      # Plan 1857 G4 (REVIEW 2053 items 1 and 2): Text contrast, the contrast
      # floor's level under every ground, after the animation rows so the
      # three settings about how shaders draw sit together. Absent, as they
      # are, in a build with `ShaderFeature` off, where no ground draws.
      SETTINGS_GROUND_CONTRAST_ROWS = ShaderFeature::ENABLED ? 1 : 0
      SETTINGS_ROW_GROUND_CONTRAST  = ShaderFeature::ENABLED ? SETTINGS_ROW_IDLE_FPS + SETTINGS_ANIMATION_ROWS + 1 : -1

      SETTINGS_ROW_IMAGE_SCALE = SETTINGS_ROW_IDLE_FPS + SETTINGS_ANIMATION_ROWS + SETTINGS_GROUND_CONTRAST_ROWS + 1

      # ## "This file" (ADR-0040 §4, ticket #49)
      #
      # A heading and one line per pinnable key, appended under the
      # person's own rows -- Paul's choice on 2026-09-08, a separate
      # section rather than a toggle beside each row, because it keeps
      # *follows me* and *travels with the file* visibly apart. Each line
      # is a state and one action: `Font size: follows you · [pin 14]`
      # or `Font size: pinned · [unpin]`. Pin writes the current
      # effective value -- the number in the button, so "pin what?" is
      # answered without a value editor -- through `FileSettings#set!`;
      # unpin deletes it and the row above falls back to settings.json.
      #
      # **The section decides which layer a row writes to; the row
      # always edits the value you can see.** While a key is pinned the
      # spinner above shows the pin (that is the overlay in `Settings`)
      # and editing it writes the file -- editing what you see and having
      # nothing change is the one trap this must not have. Unpinned, the
      # row writes settings.json exactly as before. This section is the
      # only place pin *state* changes.
      #
      # Appended, on the rule every row above was placed by: five rows
      # take the form from 11 to 16, past the 14 an 800x450 window has
      # room for, so the panel grows to its budget and gains a bar, and
      # every settings golden re-recorded with this -- #187's and #330's
      # shape, the change rather than drift. Bottom rather than top
      # because something is below the fold either way and the person's
      # own rows are the common case. **The cost owned**: a section
      # below the fold announces itself to nobody, so the "four
      # *follows you* lines tell a person the feature exists" argument
      # is halved. Recorded rather than compensated for -- a second
      # discoverability mechanism is scope nobody asked for.
      # Plan 411 ID1-ROOT: whether this machine signs what it writes, and
      # the door into the walkthrough that turns it on (REVIEW 1097 item 1,
      # j1-settings-identity-off mark 1). Appended to the person's rows on
      # `SETTINGS_ROW_IMAGE_SCALE`'s rule; the frame drew it over another
      # row "only to show its size". Every row below it moves down one.
      SETTINGS_ROW_IDENTITY = SETTINGS_ROW_IMAGE_SCALE + 1

      # REVIEW 1686 (Paul, 2026-11-22: option A, "one section, This notebook
      # first, Other notebooks beside it, key named"; frames id-03 and id-04):
      # the identity section answers "does this notebook sign, and as whom"
      # before it names the default. `SETTINGS_ROW_IDENTITY` above is its
      # heading. One row comes and goes (see `#settings_absent_rows`): the
      # unpin button while a key is pinned here. REVIEW 1692: what is wrong
      # with a key is a red ! beside its control, not rows.
      SETTINGS_ROW_ID_THIS        = SETTINGS_ROW_IDENTITY + 1
      SETTINGS_ROW_ID_THIS_LINE   = SETTINGS_ROW_ID_THIS + 1
      SETTINGS_ROW_ID_UNPIN       = SETTINGS_ROW_ID_THIS_LINE + 1
      SETTINGS_ROW_ID_OTHERS      = SETTINGS_ROW_ID_UNPIN + 1
      SETTINGS_ROW_ID_OTHERS_LINE = SETTINGS_ROW_ID_OTHERS + 1

      # Plan 411 ID1-LINK, link-settings-row mark 1: "Machines: N linked"
      # and the door into the Identity dialog (Paul, REVIEW 1555 item 1).
      # Under the identity row, and **the one row in this form that comes
      # and goes**: it is there only while this file signs as a machine,
      # because the frame draws no row with identity off. Every reader of
      # a row's place asks `#settings_slot` rather than using the index,
      # so with the row absent the rows below it close up and no blank
      # slot is left (see `#settings_row_present?`).
      SETTINGS_ROW_MACHINES = SETTINGS_ROW_ID_OTHERS_LINE + 1

      SETTINGS_ROW_THIS_FILE     = SETTINGS_ROW_MACHINES + 1
      SETTINGS_ROW_PIN_FONT_SIZE = SETTINGS_ROW_THIS_FILE + 1
      SETTINGS_ROW_PIN_WRAP_AT   = SETTINGS_ROW_PIN_FONT_SIZE + 1
      SETTINGS_ROW_PIN_TAB_SIZE  = SETTINGS_ROW_PIN_WRAP_AT + 1
      SETTINGS_ROW_PIN_THEME     = SETTINGS_ROW_PIN_TAB_SIZE + 1
      # Text contrast's pin, named "Contrast" because the row's full name
      # does not fit the label column beside "follows you" (REVIEW 2053
      # item 2). Present with the row it pins.
      SETTINGS_ROW_PIN_GROUND_CONTRAST = ShaderFeature::ENABLED ? SETTINGS_ROW_PIN_THEME + 1 : -1
      # Plan 409 slice 4, frame S1: "what changed since you looked", per
      # file and off by default, as a row of this section rather than
      # appended at the bottom -- **the one row here placed rather than
      # appended**, because the approved frame draws it directly under the
      # theme pin, with the rows below it moved down one. Every settings
      # golden that shows those rows moves with it, which the frame
      # already showed.
      SETTINGS_ROW_CHANGES = SETTINGS_ROW_PIN_THEME + SETTINGS_GROUND_CONTRAST_ROWS + 1
      # Plan 411 ID1-ROOT, j1-settings-identity-off mark 2: which identity
      # this file signs as, "follows you" or pinned. **Not a `Settings`
      # pin**, whatever its neighbours are: an identity pin is kept on this
      # machine in identity.json, keyed by the file, and never travels in
      # the `.burl` (Paul, REVIEW 1097 item 1). Under "What changed", the
      # last per-file row, so only the section rows below it move.

      # --- #494: a row per bounded CONTEXT section ----------------------
      #
      # Note 81 §14 Q5 asked for the row count to be settable **both**
      # ways, and this is the half that persists visibly: the section
      # header's right-click is discoverable where the bound is felt,
      # and these rows are where somebody looking for the setting will
      # look. They write the same value through the same setter.
      #
      # **Only the bounded sections get a row**, which is
      # `ContextSection#bounded?` deciding it rather than a list chosen
      # here. REFLOW, EXTENSION, TODO and TASKS have no bound to
      # configure -- they are controls and counts, not lists -- and a
      # `Show 5` beside one of them would be the inert control this
      # panel's own plan says not to ship: a widget that looks like it
      # does something and does not.
      #
      # **Keyed by region id, in the order the column draws them.** The
      # ids are the vocabulary #492 established, and the order is
      # `#context_sections`' so that reading the panel and reading the
      # column give the same answer. The labels are derived from the ids
      # rather than written twice, so a section renamed in one place
      # cannot keep its old name here.
      SETTINGS_SECTION_ROW_IDS = %w[
        context.backlinks
        context.attachments
        context.links_out
      ]
      SETTINGS_ROW_SECTION_FIRST = SETTINGS_ROW_CHANGES + 1
      SETTINGS_ROW_SECTION_LAST  = SETTINGS_ROW_SECTION_FIRST +
                                   SETTINGS_SECTION_ROW_IDS.size - 1

      # **This is the count the panel outgrew, and #330 is why that is
      # no longer the same thing as the count it draws.**
      #
      # Ten rows is 260px of form against the 236 a 500x300 window has
      # left after the popup strip, so the arithmetic every comment
      # above this one is written in -- how many rows fit -- has a new
      # answer: nine fit, and `Overlay::Scroll` decides which nine.
      # `#settings_visible_rows` is what the drawing, the hit test and
      # the manifest all read; `SETTINGS_FORM_ROWS` is only ever how
      # many rows *exist*.
      #
      # The two are still the same number at every window with room for
      # them, which is every other render scenario in the suite, so the
      # scrollbar is absent and no committed golden gains one.
      SETTINGS_FORM_ROWS = SETTINGS_ROW_SECTION_LAST + 1

      # The scroll bar's width, and the reason it is 8 rather than
      # anything raygui would have chosen: it has to fit in the margin
      # the form already leaves, or every control in the panel moves.
      #
      # `SETTINGS_PANEL_X + SETTINGS_LABEL_W + SETTINGS_CONTROL_W` is
      # 330 and the panel's right edge is 340, so there are ten pixels
      # between the control column and the border. The bar takes eight
      # of them and leaves one on each side. Nothing in the form moves,
      # at any window size, whether the bar is there or not -- which is
      # what keeps "the panel scrolls" from being a change to where
      # every value in it is.
      SETTINGS_SCROLLBAR_W = 8

      # raygui has no `GuiScrollBar` to bind -- it is `static` in
      # raygui.h, used by `GuiScrollPanel` and never exported (checked
      # in the header, and `raylib-cr`'s binding lists `GuiScrollPanel`
      # and no bar). `GuiScrollPanel` is the exported control and is the
      # wrong shape: it owns a scissored viewport and a `Vector2` of its
      # own, which would put this panel's offset back inside an
      # immediate-mode control that decides it halfway through the frame
      # it is drawing.
      #
      # So the bar is drawn by hand and hit-tested in `#update_settings`
      # with everything else -- which is not a workaround, it is the
      # property the design needs. See `Overlay::Scroll`.
      SETTINGS_SCROLLBAR_MARGIN = 1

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
        if @settings.pinned?("font_size")
          pin_for_file!("font_size", size.clamp(Settings::MIN_FONT_SIZE, Settings::MAX_FONT_SIZE).to_s)
          return
        end
        @settings.set_font_size!(size)
        @settings.save
      end

      # ## Pins (ADR-0040 §4)
      #
      # The four `set_*!` methods above and below route through here
      # when their key is pinned: the row edits the layer the section
      # chose. `value` is the text `Burl::FileSettings` stores and
      # `settings.json` would hold -- see `Settings#effective`.
      #
      # `@tail_autosaver.edited` on the Bool `set!`/`unset!` return, the
      # way `@dictionary.learn` marks the file: a pin moves the root
      # (`FileSettings` ends every write in `update_root!`), so the file
      # is dirty exactly when the answer is true.
      private def pin_for_file!(key : String, value : String? = @settings.effective(key)) : Nil
        return unless value
        return if key == "theme" && value == Settings::CUSTOM_THEME_OPTION
        changed = @file_settings.set!(key, value)
        @settings.pin!(key, value)
        @tail_autosaver.edited if changed
        Palette.current = settings_theme if key == "theme"
      end

      private def unpin_for_file!(key : String) : Nil
        went = @file_settings.unset!(key)
        @settings.unpin!(key)
        @tail_autosaver.edited if went
        Palette.current = settings_theme if key == "theme"
      end

      # Every pin the open file holds, onto the overlay. Called where the
      # database is opened (`App#initialize`, `#reset_to!`), so the
      # overlay is a function of the file the way `@dictionary` is.
      private def load_pins! : Nil
        @settings.pins = @file_settings.all.to_h { |pin| {pin.key, pin.value} }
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

      # "Keep my place": the nav tree keeps the person's scroll and expansion
      # when another writer changes notes (`app_keep_place.cr`). Read at the
      # moment a reload lands, so a change takes effect on the next write.
      private def set_keep_place!(value : Bool) : Nil
        return if value == @settings.keep_place
        @settings.keep_place = value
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

      # Saved at once, like every other toggle here, so a crash or a
      # killed window still comes back with the ids as they were (#354).
      # The tree reads the setting each frame, so nothing else changes.
      private def set_show_note_ids!(value : Bool) : Nil
        @settings.show_note_ids = value
        @settings.save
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
        chosen = Settings::THEME_OPTIONS[index % Settings::THEME_OPTIONS.size]
        if @settings.pinned?("theme")
          # A pinned theme row edits the file -- except that `custom`
          # cannot be pinned (its colours would not travel), so choosing
          # it while pinned is the one edit that changes layer: the pin
          # comes off and the person's own theme becomes custom.
          if chosen == Settings::CUSTOM_THEME_OPTION
            unpin_for_file!("theme")
          else
            pin_for_file!("theme", chosen)
            return
          end
        end
        @settings.set_theme_index!(index)
        @settings.save
        Palette.current = settings_theme
      end

      private def set_wrap_at_index!(index : Int32) : Nil
        return if index == @settings.wrap_at_index
        if @settings.pinned?("wrap_at")
          pin_for_file!("wrap_at", Settings::WRAP_AT_OPTIONS[index % Settings::WRAP_AT_OPTIONS.size])
          return
        end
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
        if @settings.pinned?("tab_size")
          pin_for_file!("tab_size", size.clamp(Settings::MIN_TAB_SIZE, Settings::MAX_TAB_SIZE).to_s)
          return
        end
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
      # Reached from both surfaces now, like every other `set_*!` here:
      # a named action, and a raygui control read back in
      # `#draw_settings_panel`.
      #
      # **It had only the first for a while, and that was #256 rather
      # than an oversight.** The panel was already 32 pixels taller than
      # the 280 a 500x300 window has for it, a ninth form row made it
      # 58, and the fix was a decision about the whole surface rather
      # than something a second ticket should guess at. #330 took that
      # decision -- the panel scrolls -- and #256 closed, which is what
      # made `SETTINGS_ROW_IMAGE_SCALE` one spinner rather than an
      # argument. The storage, the clamp, the bounds arithmetic and the
      # verbs had all been waiting here for it.
      private def set_image_scale_percent!(percent : Int32) : Nil
        return if percent == @settings.image_scale_percent
        @settings.set_image_scale_percent!(percent)
        @settings.save
      end

      # What the Image scale row does with the value its spinner hands
      # back. An arrow moves raygui's value by 1, and only an arrow can
      # move it (`Settings::IMAGE_SCALE_STEP_PERCENT`), so a change says
      # which way was pressed and `.image_scale_step` says how far: the
      # step the verbs take too (#467). The `image-scale-spinner-right`
      # / `-left` steps call this with raygui's result, because a render
      # scenario cannot press the arrow itself.
      private def take_image_scale_spinner!(raw : Int32) : Nil
        stored = @settings.image_scale_percent_clamped
        set_image_scale_percent!(raw == stored ? stored : Settings.image_scale_step(stored, raw > stored))
      end

      # #324's two frame gates (#326, given a row by #330).
      #
      # The live half is the point, exactly as it is for the autosave
      # interval and for spellcheck: a setting that only took effect on
      # the next launch is indistinguishable from one that does nothing,
      # and these two were reachable only by hand-editing `settings.json`
      # precisely because nobody had wired them anywhere a person could
      # reach them. Shipping the row without the liveness would have
      # moved that failure rather than fixed it.
      #
      # Nothing to push from *here*, though, and that is deliberate.
      # `Composite` and `Pacer` hold the `Settings` they were built from
      # and re-read it at the top of the two methods `ui.cr` already
      # calls every frame -- so the value the gates use is this file's
      # value by construction, with no second copy for `App` to
      # remember to update and no reference to two objects `ui.cr` owns
      # because they own a GL resource and a raylib frame target.
      private def set_composite_frames!(value : Bool) : Nil
        return if value == @settings.composite_frames
        @settings.composite_frames = value
        @settings.save
      end

      # The number `Pacer` runs the idle window at. Clamped by
      # `Settings#set_idle_fps!` on the same standard `MIN_TAB_SIZE`
      # sets: a spinner cannot leave the range, and a hand-edited file
      # can, so the clamp belongs to the value rather than to the
      # control.
      #
      # `Pacer` clamps again at 1 and keeps doing so. That is not a
      # duplicate: this one is what the panel may write, that one is
      # what a division inside raylib's frame pacing may receive, and
      # the file between them is hand-editable.
      private def set_idle_fps!(fps : Int32) : Nil
        return if fps == @settings.idle_fps
        @settings.set_idle_fps!(fps)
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
        checkbox = row == SETTINGS_ROW_SAVE_ON_CLOSE ||
                   row == SETTINGS_ROW_SPELLCHECK ||
                   row == SETTINGS_ROW_KEEP_PLACE ||
                   row == SETTINGS_ROW_SHOW_NOTE_IDS ||
                   row == SETTINGS_ROW_SHOW_FRAME_VIEW ||
                   row == SETTINGS_ROW_COMPOSITE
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
      getter drawn_settings_shader_warning : String = ""

      # #525's guidance row, as drawn -- the same pair the shader row
      # above keeps and for the same reason: the manifest reports the
      # frame that was drawn, and a row still listing a button it did
      # not paint would be the manifest claiming a clickable rectangle
      # that is not on screen.
      getter drawn_settings_guidance_button : SettingsShaderButton? = nil
      getter drawn_settings_guidance_message : String = ""

      # #525's guidance row, for the manifest.
      #
      # Here rather than in `app_manifest.cr` because this is the
      # surface's own file, and that is this project's split: *"one
      # surface's own state, drawing and manifest support in its own
      # reopened-class file"* (`app_shader_offer.cr`'s header;
      # `app_empty_state.cr` and `app_footer.cr` follow it).
      #
      # Reported whenever the panel is open -- unconditionally, unlike
      # the shader row's block, because this row is drawn
      # unconditionally.
      #
      # **The message AND the button, because they answer different
      # questions**: the message is the file's state, the button is
      # what pressing it would do. A rule asserting only the message
      # could not tell "in force, with a Turn off button" from "in
      # force, with no button at all" -- and no button is a real state,
      # the one a file with no guidance in it shows.
      def write_settings_guidance_manifest(j : JSON::Builder) : Nil
        return unless @mode == Mode::Settings
        j.field "settings_guidance_row" do
          j.object do
            j.field "message", @drawn_settings_guidance_message
            if b = @drawn_settings_guidance_button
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

      # The row's sentence, and the deliberate decision the ticket asked
      # for: **what this says about a file with no shaders in it.**
      #
      # Every fixture in the render corpus is such a file, and so is very
      # nearly every `.burl` anyone will ever open, so this string is the
      # one this row mostly *is*.
      #
      # Though not today, and the qualifier matters more than the count
      # this used to carry: `SETTINGS_SHADER_ROWS` is
      # `ShaderFeature::ENABLED ? 1 : 0` and the constant is `false`, so
      # the row this sentence belongs to **is not built at all**. What
      # follows is the decision as it was taken, kept whole against the
      # day the feature comes back, rather than a description of
      # anything currently on screen.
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
      #
      # Per shader since SHADER-TRUST (Paul, REVIEW 2247 item 3 A):
      # "turned off" for a file this person turned off, and "3 enabled"
      # when some draw and some wait.
      def settings_shader_message : String
        return "No shaders in this file" if @shader_count == 0
        noun = @shader_count == 1 ? "1 shader" : "#{@shader_count} shaders"
        return "#{noun}, turned off" if @shader_trust.off?(shader_trust_key)
        return "#{noun}, enabled" if shader_icons_enabled?
        drawing = shader_verdicts.count(&.draws?)
        drawing == 0 ? "#{noun}, not enabled" : "#{noun}, #{drawing} enabled"
      end

      # The muted line under the row, or nil for none: the warning beside
      # Enable when nothing draws, who signed them when one person's
      # signature lets them all draw, and who changed what waits when some
      # draw and some do not (`ShaderGate.settings_note`, item 3 A's frame).
      def settings_shader_note : String?
        return nil if @shader_count == 0
        return SETTINGS_SHADER_WARNING if @shader_trust.off?(shader_trust_key)
        verdicts = shader_verdicts
        return SETTINGS_SHADER_WARNING if verdicts.none?(&.draws?)
        ShaderGate.settings_note(verdicts)
      end

      # The row's button, or nil for a file with no shaders, which has
      # nothing to dispatch. Nil rather than a greyed-out control:
      # raygui's disabled state is a global style, and a dead button is a
      # worse answer than no button to "can I do something here".
      #
      # **Enable is here since review 2045 item 2 A** (Paul, 2026-12-01:
      # "be able to turn shaders on in the setting and that counts as
      # accepted"; ADR-0023 section 5, amended). Until then the gold strip
      # was the only place trust was granted (#128), because
      # `#shader_offer_message` is the sentence a yes has to be given in
      # front of. That half still holds: Enable is offered only with the
      # warning row under it (`SETTINGS_SHADER_WARNING`), in both
      # untrusted states, strip up or waved away. It is the strip's own
      # action, `trust-shaders`. Revoking is the asymmetry and is meant to
      # be: the safe direction needs no warning, and one click is the
      # right price for it.
      def settings_shader_button : SettingsShaderButton?
        return nil if @shader_count == 0
        label, action =
          if shader_icons_enabled?
            {"Turn off", "untrust-shaders"}
          else
            {"Enable", "trust-shaders"}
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

      # --- the scroll offset, as one fact (#330) -----------------------
      #
      # This frame's answer to "which rows are on screen and where",
      # rebuilt from the live window every time it is asked rather than
      # stored. `Overlay::Scroll` argues both halves of that at length:
      # why the offset is a value and not an integer somebody adds, and
      # why it is clamped on read rather than on write.
      #
      # `@settings_scroll_row` is only ever the *wanted* first row.
      # `#update_settings` is the only thing that writes it, before
      # anything in the frame is drawn, which is what makes every reader
      # below agree with every other one within a frame.
      #
      # Cheap enough to call several times a frame: two integer
      # divisions and an array of two `PopupMenu::Entry`.
      def settings_scroll : Overlay::Scroll
        Overlay::Scroll.fit(overlay_budget, SETTINGS_ROW_H, settings_form_rows,
          reserved: settings_menu_h, want: @settings_scroll_row)
      end

      # Whether `row` is in the form this frame. Every row is, but
      # `SETTINGS_ROW_MACHINES`, which is there only while this file signs
      # as a machine (link-settings-row: "With identity off the row is not
      # drawn").
      def settings_row_present?(row : Int32) : Bool
        !settings_absent_rows.includes?(row)
      end

      # The rows this frame leaves out, in order. Every translation from a
      # row to a place reads this one list.
      def settings_absent_rows : Array(Int32)
        return @settings_absent_rows if @settings_absent_frame == @frame
        @settings_absent_frame = @frame
        absent = [] of Int32
        absent << SETTINGS_ROW_SHADER_WARNING if ShaderFeature::ENABLED && !settings_shader_warning_shown?
        absent << SETTINGS_ROW_ID_UNPIN unless identity_pinned?
        absent << SETTINGS_ROW_MACHINES unless machines_row_shown?
        @settings_absent_rows = absent
      end

      @settings_absent_rows = [] of Int32
      @settings_absent_frame : Int32? = nil

      # How many rows the form has this frame: `SETTINGS_FORM_ROWS`, less
      # the machines row while it is absent.
      def settings_form_rows : Int32
        SETTINGS_FORM_ROWS - settings_absent_rows.size
      end

      # The slot `row` is drawn in: its index, less one below an absent
      # machines row. **The one translation from a row to a place**, read
      # by `#row_offset` and `#settings_row_visible?`, which every other
      # site reaches a row's coordinates through, so the rows below close
      # up by construction rather than by each site remembering to.
      def settings_slot(row : Int32) : Int32
        row - settings_absent_rows.count { |absent| absent < row }
      end

      # Whether `row` is on screen this frame.
      #
      # **The one predicate the drawing and the hit test share**, which
      # is what stops a scrolled panel misrouting a click. Every raygui
      # control in this form is drawn and hit-tested by the same call
      # against the same rectangle, so a row that is drawn cannot be hit
      # somewhere else; and a row that is *not* drawn is not hit-tested
      # at all, because an immediate-mode control that is never called
      # never reads the mouse. So "is it drawn" and "can it be clicked"
      # are the same question, and this is it.
      def settings_row_visible?(row : Int32) : Bool
        settings_row_present?(row) && settings_scroll.visible?(settings_slot(row))
      end

      # A control's own box measured from the panel's top edge rather
      # than from the window's. Everything below is stated this way so
      # that where the panel *is* can be decided once, in
      # `#settings_panel_y`, from a height these offsets are what
      # produce -- an absolute `y` in here would need the answer before
      # it could help compute the question.
      #
      # Since #330 the row's index is turned into a slot by
      # `Overlay::Scroll#top_of` rather than multiplied here. That is
      # the whole of the scroll from this side: one call, in the one
      # function every other site reaches a row's coordinates through.
      private def row_offset(row : Int32) : Int32
        settings_scroll.top_of(settings_slot(row)) + (SETTINGS_ROW_H - SETTINGS_CONTROL_H) // 2
      end

      # The form block as a whole -- everything above the popup menu.
      # The rows that are *on screen*, since #330, which is what the
      # panel's box, this file's click-away test and the manifest's
      # overlay rectangle all have to mean by it.
      private def settings_form_h : Int32
        settings_scroll.height
      end

      private def in_settings_form?(px : Int32, py : Int32) : Bool
        top = settings_panel_y
        px >= SETTINGS_PANEL_X && px < SETTINGS_PANEL_X + SETTINGS_PANEL_W &&
          py >= top && py < top + settings_form_h
      end

      # Whether the scroll bar's thumb is being dragged, and how far
      # down it the pointer grabbed it.
      #
      # `nil` for "not dragging" rather than a separate `Bool`, because
      # the two are one fact -- and the grab offset is what stops the
      # thumb jumping under the pointer on the first frame of every
      # drag, which is the difference between dragging a bar and
      # teleporting it.
      #
      # Declared here with a default rather than in `App#initialize`,
      # the way `@drawn_settings_shader_button` above already is: it is
      # a nilable this file alone touches, and `initialize` cannot state
      # a type.
      @settings_scroll_grab : Int32? = nil

      # **The one writer of `@settings_scroll_row` for every input.**
      #
      # Four inputs can move the panel -- the wheel, a drag of the bar,
      # Up/Down, and the two named `@actions` entries a render scenario
      # drives -- and all four arrive here, which is what makes "the
      # offset is one fact" a property of the code rather than a habit.
      # The only other writes are not inputs: `App#initialize` starts it
      # at 0, and `#update_settings_scroll` puts it back to 0 when the
      # form fits and there is nothing to scroll.
      #
      # Two things happen on every write and neither is optional:
      #
      # The offset is clamped, so no input can invent a position the
      # others cannot reach. A `"settings-scroll-down"` that stepped the
      # raw ivar would be a fourth opinion about where the end of the
      # form is, and `settings-small-window-scrolled` steps twice
      # precisely to prove there is not one.
      #
      # And a dropdown whose row has left the view is shut. That is not
      # cosmetic: `#draw_settings_panel` calls `Raygui.lock` whenever
      # either flag is set, and the only thing that clears one is a
      # click the *open list* reports -- so a flag left standing over a
      # row nobody draws is a panel that has silently stopped accepting
      # clicks, with nothing on screen to explain why.
      # `#settings_panel_h` states the same fact from the other side,
      # and `#draw_wrap_dropdown` from a third.
      private def set_settings_scroll!(row : Int32) : Nil
        scroll = settings_scroll
        @settings_scroll_row = row.clamp(0, scroll.max_offset)
        moved = Overlay::Scroll.fit(overlay_budget, SETTINGS_ROW_H, settings_form_rows,
          reserved: settings_menu_h, want: @settings_scroll_row)
        @wrap_dropdown_open = false unless moved.visible?(settings_slot(SETTINGS_ROW_WRAP_AT))
        @theme_dropdown_open = false unless moved.visible?(settings_slot(SETTINGS_ROW_THEME))
        @animation_stop_dropdown_open = false unless moved.visible?(settings_slot(SETTINGS_ROW_ANIMATION_STOP))
        close_ground_contrast_dropdown! unless moved.visible?(settings_slot(SETTINGS_ROW_GROUND_CONTRAST))
      end

      # This frame's scroll offset, decided before anything is drawn.
      #
      # Note what is deliberately *not* here: a press on the bar is not
      # excluded from the click-away test afterwards, because it does not
      # need to be. The bar lives inside `SETTINGS_PANEL_W` and inside
      # `#settings_form_h`, so `#in_settings_form?` already swallows it
      # for the same reason it swallows a press on a spinner. One test,
      # not two that have to agree.
      private def update_settings_scroll : Nil
        scroll = settings_scroll
        unless scroll.scrolls?
          @settings_scroll_grab = nil
          @settings_scroll_row = 0
          return
        end

        # One row per notch, rather than the `wheel * 3` the tree and the
        # pickers use. Those are lists hundreds of rows long; this is a
        # form with one or two rows off screen, and three rows a notch
        # would mean the wheel could only ever be at one end or the
        # other.
        #
        # Ignored while a dropdown is open, which is the same rule the
        # rest of this method's frame already follows: an open list
        # swallows the frame's input wherever it landed.
        wheel = Raylib.get_mouse_wheel_move
        if wheel != 0 && !settings_dropdown_open? &&
           in_settings_form?(Raylib.get_mouse_x, Raylib.get_mouse_y)
          set_settings_scroll!(scroll.offset - wheel.sign)
        end

        update_settings_scroll_drag(scroll)
      end

      # The bar itself: press to grab, hold to drag, release to let go.
      #
      # Hit-tested here rather than drawn as an immediate-mode control,
      # which is not a workaround for raygui having no bindable
      # `GuiScrollBar` (see `SETTINGS_SCROLLBAR_MARGIN`) but the reason
      # the offset can be a single fact at all: a control that decides
      # the offset while the frame is being drawn decides it *after*
      # some of the rows have already been placed.
      #
      # A press on the bare track centres the thumb under the pointer
      # and continues as a drag from there, so click-to-jump and
      # drag-the-thumb are one code path with one rounding rule --
      # `Overlay::Scroll#offset_at`, which is `#thumb`'s stated inverse.
      private def update_settings_scroll_drag(scroll : Overlay::Scroll) : Nil
        track = settings_scrollbar_bounds
        unless track
          @settings_scroll_grab = nil
          return
        end
        bx, by, bw, bh = track
        thumb_y, thumb_h = scroll.thumb(bh)

        if Raylib::MouseButton::Left.pressed?
          mx, my = Raylib.get_mouse_x, Raylib.get_mouse_y
          return unless mx >= bx && mx < bx + bw && my >= by && my < by + bh
          local = my - by
          if local >= thumb_y && local < thumb_y + thumb_h
            @settings_scroll_grab = local - thumb_y
          else
            @settings_scroll_grab = thumb_h // 2
            set_settings_scroll!(scroll.offset_at(local - thumb_h // 2, bh))
          end
        elsif Raylib::MouseButton::Left.down?
          if grab = @settings_scroll_grab
            set_settings_scroll!(scroll.offset_at(Raylib.get_mouse_y - by - grab, bh))
          end
        else
          @settings_scroll_grab = nil
        end
      end

      # What Up/Down and the two named `@actions` entries call (#330),
      # through the one writer above so that the keyboard, the wheel and
      # the bar cannot disagree about where the end of the form is.
      def scroll_settings!(rows : Int32) : Nil
        set_settings_scroll!(settings_scroll.offset + rows)
      end

      # The scroll bar's track, or nil when every row is on screen.
      #
      # Nil rather than a zero-width rectangle so that "there is nothing
      # to scroll" is one answer in one place: the drawing skips it, the
      # press router skips it, and the manifest reports the panel it
      # would have had either way. It lives in the ten pixels between
      # the control column and the panel's border, so no control moves
      # when it appears -- see `SETTINGS_SCROLLBAR_W`.
      def settings_scrollbar_bounds : Tuple(Int32, Int32, Int32, Int32)?
        return nil unless settings_scroll.scrolls?
        {SETTINGS_PANEL_X + SETTINGS_PANEL_W - SETTINGS_SCROLLBAR_W - SETTINGS_SCROLLBAR_MARGIN,
         settings_panel_y + SETTINGS_SCROLLBAR_MARGIN,
         SETTINGS_SCROLLBAR_W,
         {settings_form_h - 2 * SETTINGS_SCROLLBAR_MARGIN, 0}.max}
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
      # Sliding rather than scrolling or paging, and the reason was the
      # shape of the thing: these rows are *values* at coordinates four
      # separate sites agree about (the drawing, the hit test, the
      # dropdown arithmetic, the panel bounds), and a form that hides one
      # of its rows is a settings panel with a setting missing. A list
      # can page because a row it does not show is still a row somebody
      # can ask for; a value that is not on screen is a value that cannot
      # be changed. #256 names all three answers and this was the one
      # that suits a fixed grid.
      #
      # **Both halves of that were answered in #330 rather than
      # overridden.** The four sites still agree, because the scroll
      # offset is one value they all read (`Overlay::Scroll`) exactly as
      # the slide is one number they all read -- and the second half,
      # that an off-screen value cannot be changed, is why this panel
      # scrolls with a bar somebody can drag and why every value in it
      # also has a named `@actions` entry that addresses it by name and
      # not by coordinate. Sliding did not go away: it still runs first,
      # so a panel that fits sits where it always has and no committed
      # golden moves.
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
      #
      # **The two spills are gated on their row being on screen since
      # #330**, which is one fact stated in two places on purpose: this
      # one keeps the manifest from claiming an occluded strip below a
      # list nobody drew, and `#draw_wrap_dropdown`/`#draw_theme_dropdown`
      # keep the list from being drawn there. `#update_settings` closes
      # a dropdown whose row scrolls away, so neither should ever fire
      # -- and a flag that could outlive its row would otherwise leave
      # `Raygui.lock` held with no list on screen to dismiss it, which
      # is a panel that has silently stopped taking clicks.
      private def settings_panel_h : Int32
        h = settings_form_h + settings_menu_h
        if @wrap_dropdown_open && settings_row_visible?(SETTINGS_ROW_WRAP_AT)
          h = {h, dropdown_extent(SETTINGS_ROW_WRAP_AT, Settings::WRAP_AT_OPTIONS.size)}.max
        end
        if @theme_dropdown_open && settings_row_visible?(SETTINGS_ROW_THEME)
          h = {h, dropdown_extent(SETTINGS_ROW_THEME, Settings::THEME_OPTIONS.size)}.max
        end
        if @animation_stop_dropdown_open && settings_row_visible?(SETTINGS_ROW_ANIMATION_STOP)
          h = {h, dropdown_extent(SETTINGS_ROW_ANIMATION_STOP, Settings::ANIMATION_STOP_OPTIONS.size)}.max
        end
        if @ground_contrast_dropdown_open && settings_row_visible?(SETTINGS_ROW_GROUND_CONTRAST)
          h = {h, dropdown_extent(SETTINGS_ROW_GROUND_CONTRAST, Settings::GROUND_CONTRAST_OPTIONS.size)}.max
        end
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
      #
      # **"Tracing..." is the second door, on that same test** (#563 S6b,
      # ADR-0044 §4). `tracing_enabled` alone would make a perfectly good
      # eighth form row; the endpoint, the CA path, the health sentence
      # and the test button are not values, and a form whose rows are six
      # different shapes is a panel that has not admitted it yet. The
      # popup costs 22px and overhangs nothing, exactly as the row above
      # it does.
      #
      # **"Key bindings..." is the third door** (plan 1501 slice 3-2, frame
      # KB1, Paul's pick on note 1520): after "Edit theme...", because a
      # theme will carry keys (slice 4) and changing a key is changing how
      # burl behaves. It costs the popup one more 22px row.
      #
      # It sits **above** `Close` rather than below it, because `Close`
      # is the way out and a way out in the middle of a list is a row
      # people stop reading past.
      # How many forks are held, read when Settings opens and when the Held
      # forks window closes back onto it. The popup is rebuilt every frame
      # and must not read the notebook.
      @held_forks_count = 0

      private def count_held_forks! : Nil
        @held_forks_count = Burl::Fork.listed_forks(@db).size
      end

      private def settings_entries : Array(RaylibWidgets::PopupMenu::Entry)
        [
          RaylibWidgets::PopupMenu::Entry.new("Edit theme...", "theme-editor"),
          RaylibWidgets::PopupMenu::Entry.new("Key bindings...", "key-bindings"),
          RaylibWidgets::PopupMenu::Entry.new("Tracing...", "tracing"),
          # The forks this notebook holds for a phone (plan 280, ORPHANFORKS),
          # moved here from the File menu (Paul, 2026-12-27, "move show and
          # held imports into settings"). The number is the router page's
          # button's; with none held the row has no number.
          RaylibWidgets::PopupMenu::Entry.new(
            @held_forks_count > 0 ? "Held forks (#{@held_forks_count})..." : "Held forks...", "held-forks"),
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
        # The frame's scroll offset is decided here, first, and nothing
        # after this line moves it (#330). See `Overlay::Scroll` for why
        # that is a correctness property rather than tidiness: an offset
        # that changed partway through a frame would place the rows above
        # the change by one number and the rows below it by another,
        # which is exactly the misrouted click this design is about.
        update_settings_scroll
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
        escaped = dispatch_keys(Keys::Chain::SettingsCommit) do |row|
          # Unwinds one layer at a time, the same rule `#update_edit_body`
          # follows for multiple carets: an open dropdown is a thing you
          # can be inside, and dismissing the whole panel because you
          # changed your mind about one row would cost more than the
          # keypress asked for. Closing a dropdown is not the row's
          # action, so it is not traced.
          if settings_dropdown_open?
            close_settings_dropdowns!
          else
            fire!(row)
          end
          true
        end
        return if escaped
        # = and - set the font size. Up/Down scroll the form (#330); they
        # are this mode's own rows because the panel is a mode, and the
        # same two keys move the tree's selection in the one underneath.
        dispatch_keys(Keys::Chain::SettingsKeys) { |row| fire!(row); true }

        return unless Raylib::MouseButton::Left.pressed?
        settings_press!(Raylib.get_mouse_x, Raylib.get_mouse_y)
      end

      # A press at (mx, my) while the panel is open: the real press, from
      # `#update_settings`, and a scripted `click:x:y` (`#scripted_click`),
      # so both take one path (SETROUTE). It reaches the menu rows below the
      # form and the click-away. A press on the form is the raygui
      # control's, which reads raylib's own mouse in `#draw`; a script
      # cannot press one, so a scripted click there only shows that this
      # arm leaves it alone.
      private def settings_press!(mx : Int32, my : Int32) : Nil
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
        return if settings_dropdown_open? || in_settings_form?(mx, my)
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
        draw_thin_outline(px, py, pw, box_h, Chrome.border)
        record_thin_outline("panel.settings.border", px, py, pw, box_h)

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
        locked = settings_dropdown_open?
        Raygui.lock if locked

        draw_settings_form_rows

        # After the rows and before the popup, so the bar is inside the
        # box that was drawn above it and no row's control can be drawn
        # over it -- it lives in the margin between the control column
        # and the border, so nothing overlaps either way.
        draw_settings_scrollbar
        draw_identity_bang_popup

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
        # Animation stops' list overhangs Text contrast, the row under it.
        draw_ground_contrast_dropdown
        draw_animation_stop_dropdown

        Raygui.unlock if locked
      end

      # Every row that is on screen, in order (#330).
      #
      # **A loop with one gate rather than ten calls each carrying their
      # own**, and that is the point of the shape rather than a saving.
      # A row drawn without the gate would be painted outside the panel's
      # own box *and* hit-tested there, since an immediate-mode control
      # is one call that does both -- so the failure mode of forgetting
      # is precisely the misrouted click #330 is about. There is one
      # place to forget it and it is this line.
      #
      # The corollary is the `else` in `#draw_settings_row`: a row index
      # inside `SETTINGS_FORM_ROWS` that nothing draws is a blank slot
      # in a form, so it raises rather than drawing nothing. That is
      # #205's rule -- a scenario that asserts nothing fails -- in the
      # one place a settings row could go missing.
      private def draw_settings_form_rows : Nil
        scroll = settings_scroll
        (0...SETTINGS_FORM_ROWS).each do |row|
          next unless settings_row_present?(row)
          draw_settings_row(row) if scroll.visible?(settings_slot(row))
        end
      end

      # One row: its label and its control, drawn and hit-tested by the
      # same raygui call against the same rectangle.
      #
      # The values are read out of `@settings` into locals every frame
      # and committed back through the `set_*!` methods only when they
      # actually changed -- see `#draw_settings_panel` for why locals
      # rather than ivars.
      # The on/off rows share one shape: a label, a check box and a
      # setter. One arm in `#draw_settings_row` for all of them keeps that
      # method under ameba's complexity limit as rows are added (plan 186's
      # animation rows met TREEJUMP's "Keep my place" there).
      #
      # `GuiCheckBox` returns 0 unconditionally in raygui 4.0 and toggles
      # through the pointer instead (checked in raygui.h, and it is the sort
      # of thing that would otherwise read as a dead control) -- so the
      # change is detected by comparing, not by believing the return value:
      # each setter compares and does nothing when the value is unchanged.
      private def settings_check_value(row : Int32) : {String, Bool}
        case row
        when SETTINGS_ROW_SAVE_ON_CLOSE   then {"Save on close", @settings.save_on_close}
        when SETTINGS_ROW_SPELLCHECK      then {"Spellcheck", @settings.spellcheck}
        when SETTINGS_ROW_KEEP_PLACE      then {"Keep my place", @settings.keep_place}
        when SETTINGS_ROW_SHOW_NOTE_IDS   then {"Show note ids", @settings.show_note_ids}
        when SETTINGS_ROW_SHOW_FRAME_VIEW then {"Show frame view", frame_view_shown?}
        else                                   raise ArgumentError.new("no check box in settings row #{row}")
        end
      end

      private def set_settings_check!(row : Int32, value : Bool) : Nil
        case row
        when SETTINGS_ROW_SAVE_ON_CLOSE   then set_save_on_close!(value)
        when SETTINGS_ROW_SPELLCHECK      then set_spellcheck!(value)
        when SETTINGS_ROW_KEEP_PLACE      then set_keep_place!(value)
        when SETTINGS_ROW_SHOW_NOTE_IDS   then set_show_note_ids!(value) unless value == @settings.show_note_ids
        when SETTINGS_ROW_SHOW_FRAME_VIEW then toggle_frame_view! unless value == frame_view_shown?
        else                                   raise ArgumentError.new("no check box in settings row #{row}")
        end
      end

      private def draw_settings_check_row(row : Int32) : Nil
        label, value = settings_check_value(row)
        draw_settings_label(label, row)
        Raygui.check_box(settings_control_bounds(row), Pointer(LibC::Char).null, pointerof(value))
        set_settings_check!(row, value)
      end

      # The two rows that answer a question about this notebook, words then
      # a button: #525's guidance row and plan 430 RECIPE-TIMERS' row under
      # it. One guard for both keeps `#draw_settings_row` under ameba's
      # complexity limit, which the second `if` crossed. True when it drew.
      private def draw_settings_notebook_row?(row : Int32) : Bool
        case row
        when SETTINGS_ROW_GUIDANCE     then draw_settings_guidance_row
        when SETTINGS_ROW_RECIPE_TIMER then draw_settings_recipe_timer_row
        else                                return false
        end
        true
      end

      private def draw_settings_row(row : Int32) : Nil
        # Before the `case`, because in a dormant build
        # `SETTINGS_ROW_SHADERS` is -1 and this can never fire, while in
        # a live one it is 8 and no other arm claims 8. Written as a
        # guard rather than as a `when` so that reading it does not
        # require holding both of those in your head at once. The warning
        # row under it (review 2045 item 2 A) is the same guard's, and both
        # live in `#draw_settings_shader_rows?`.
        return if draw_settings_shader_rows?(row)

        # #525's guidance row and the recipe-timer row under it, before the
        # `case` for the shader row's reason one guard up: each is
        # unconditional, so it always claims
        # its index, and a `when` would put two names for one number in
        # the same `case` the day the shader row wakes up.
        return if draw_settings_notebook_row?(row)
        case row
        when SETTINGS_ROW_FONT_SIZE
          draw_settings_label("Font size", row)
          font_size = @settings.font_size
          Raygui.spinner(settings_control_bounds(row),
            Pointer(LibC::Char).null, pointerof(font_size),
            Settings::MIN_FONT_SIZE, Settings::MAX_FONT_SIZE, false)
          set_font_size!(font_size)
        when SETTINGS_ROW_AUTOSAVE
          draw_settings_label("Autosave (s)", row)
          interval = @settings.autosave_interval_seconds
          Raygui.spinner(settings_control_bounds(row),
            Pointer(LibC::Char).null, pointerof(interval),
            Settings::MIN_AUTOSAVE_INTERVAL_SECONDS, Settings::MAX_AUTOSAVE_INTERVAL_SECONDS, false)
          set_autosave_interval!(interval)
        when SETTINGS_ROW_THEME
          # Label only: the list itself is drawn last, after everything
          # it overhangs. See `#draw_settings_panel`.
          draw_settings_label("Theme", row)
        when SETTINGS_ROW_WRAP_AT
          draw_settings_label("Wrap at", row)
        when SETTINGS_ROW_SAVE_ON_CLOSE, SETTINGS_ROW_SPELLCHECK, SETTINGS_ROW_KEEP_PLACE,
             SETTINGS_ROW_SHOW_NOTE_IDS, SETTINGS_ROW_SHOW_FRAME_VIEW
          draw_settings_check_row(row)
        when SETTINGS_ROW_ATTACH_THRESHOLD
          # The unit rides in the label rather than sitting after the
          # control the way the mockup draws it ("Link instead above
          # [50] MB"): this grid has one label column and one control
          # column, the control ends 10px from the panel's right edge,
          # and there is no third column to put a trailing "MB" in.
          # `Autosave (s)` above already made that trade.
          #
          # Nothing reads this value yet -- see
          # `#set_attachment_link_threshold_mb!`. The row ships so the
          # number is real, persisted and adjustable before the code
          # that consumes it exists, rather than that code arriving with
          # a hardcoded ceiling nobody chose.
          draw_settings_label("Link above (MB)", row)
          threshold = @settings.attachment_link_threshold_mb
          Raygui.spinner(settings_control_bounds(row),
            Pointer(LibC::Char).null, pointerof(threshold),
            Settings::MIN_ATTACHMENT_LINK_THRESHOLD_MB, Settings::MAX_ATTACHMENT_LINK_THRESHOLD_MB, false)
          set_attachment_link_threshold_mb!(threshold)
        when SETTINGS_ROW_TAB_SIZE
          # #187's tab width. "Tab size" rather than "Indent" because
          # the key is what the user is looking for, and the unit rides
          # in nothing: it is spaces, which is the soft-tab decision and
          # is written down in `Settings::DEFAULT_TAB_SIZE`.
          draw_settings_label("Tab size", row)
          tab_size = @settings.tab_size
          Raygui.spinner(settings_control_bounds(row),
            Pointer(LibC::Char).null, pointerof(tab_size),
            Settings::MIN_TAB_SIZE, Settings::MAX_TAB_SIZE, false)
          set_tab_size!(tab_size)
        when SETTINGS_ROW_COMPOSITE
          # #324's frame gates, reachable at last (#326, #330). "Slow
          # when idle" rather than "Composite frames", because the key
          # names the mechanism and the row has to name what a person
          # would go looking for -- and because it is the half of the
          # sentence the row below it finishes.
          draw_settings_label("Slow when idle", row)
          composite = @settings.composite_frames
          Raygui.check_box(settings_control_bounds(row),
            Pointer(LibC::Char).null, pointerof(composite))
          set_composite_frames!(composite)
        when SETTINGS_ROW_IDLE_FPS
          # The parameter of the row above, and a spinner rather than
          # half of a three-item dropdown for the reason
          # `SETTINGS_ROW_COMPOSITE` gives at length: this is a number,
          # `Pacer` honours whatever number it finds, and a control that
          # could not show 20 would be a control that lies about a file
          # somebody edited.
          draw_settings_label("Idle fps", row)
          idle_fps = @settings.idle_fps
          Raygui.spinner(settings_control_bounds(row),
            Pointer(LibC::Char).null, pointerof(idle_fps),
            Settings::MIN_IDLE_FPS, Settings::MAX_IDLE_FPS, false)
          set_idle_fps!(idle_fps)
        when SETTINGS_ROW_ANIMATION_FPS, SETTINGS_ROW_ANIMATION_STOP, SETTINGS_ROW_ANIMATION_COST
          draw_animation_settings_row(row)
        when SETTINGS_ROW_GROUND_CONTRAST
          # Label only; the box is `#draw_ground_contrast_dropdown`.
          draw_settings_label("Text contrast", row)
        when SETTINGS_ROW_IMAGE_SCALE
          # #261's last missing piece: the storage, the clamp, the
          # bounds arithmetic and the stepping verbs all shipped with
          # #87's revision, and this is the surface that lets somebody
          # who is not a render scenario choose a value.
          #
          # `(%)` for `"Autosave (s)"` and `"Link above (MB)"`'s reason
          # -- a bare 100 beside "Image scale" names no unit, and this
          # one has two plausible ones. The percentage is of the
          # *bound*, not of the image: 100 is "as large as the pane and
          # the eight-row cap allow", which is why the range stops
          # there. See `App#image_max_width`.
          draw_settings_label("Image scale (%)", row)
          image_scale = @settings.image_scale_percent_clamped
          Raygui.spinner(settings_control_bounds(row),
            Pointer(LibC::Char).null, pointerof(image_scale),
            Settings::MIN_IMAGE_SCALE_PERCENT, Settings::MAX_IMAGE_SCALE_PERCENT, false)
          take_image_scale_spinner!(image_scale)
        when SETTINGS_ROW_IDENTITY..SETTINGS_ROW_ID_OTHERS_LINE
          draw_settings_identity_rows(row)
        when SETTINGS_ROW_MACHINES
          draw_settings_machines_row(row)
        when SETTINGS_ROW_THIS_FILE
          draw_settings_label("This file", row)
        when SETTINGS_ROW_PIN_FONT_SIZE
          draw_settings_pin_row(row, "font_size", "Font size", "font-size")
        when SETTINGS_ROW_PIN_WRAP_AT
          draw_settings_pin_row(row, "wrap_at", "Wrap at", "wrap-at")
        when SETTINGS_ROW_PIN_TAB_SIZE
          draw_settings_pin_row(row, "tab_size", "Tab size", "tab-size")
        when SETTINGS_ROW_PIN_THEME
          if !@settings.pinned?("theme") && @settings.theme == Settings::CUSTOM_THEME_OPTION
            # A refusal a person can read, rather than a disabled button
            # with the reason hidden in a tooltip (#466's family).
            draw_settings_label("Theme: cannot pin custom", row)
          else
            draw_settings_pin_row(row, "theme", "Theme", "theme")
          end
        when SETTINGS_ROW_PIN_GROUND_CONTRAST
          draw_settings_pin_row(row, "ground_contrast", "Contrast", "ground-contrast")
        when SETTINGS_ROW_CHANGES
          # S1, worded as drawn: the state as the label, and a button that
          # says what pressing it does, in this section's lower case. Its
          # region is what a frame showing "This file" asserts the row by.
          control = settings_control_bounds(row)
          record_region("panel.settings.changes_row", SETTINGS_PANEL_X, control.y.to_i,
            SETTINGS_LABEL_W + SETTINGS_CONTROL_W, SETTINGS_CONTROL_H)
          if changes_enabled?
            draw_settings_label("What changed: on", row)
            @actions["disable-changes"].call if Raygui.button(control, "turn off") != 0
          else
            draw_settings_label("What changed: off", row)
            @actions["enable-changes"].call if Raygui.button(control, "turn on") != 0
          end
        when SETTINGS_ROW_SECTION_FIRST..SETTINGS_ROW_SECTION_LAST
          draw_settings_section_rows_row(row)
        else
          raise "burl: settings form row #{row} has nothing to draw"
        end
      end

      # One line of the "This file" section: the key's state as its
      # label, and one button whose text carries the value it would pin.
      # `verb` is the action-name stem: `pin-font-size`/`unpin-font-size`,
      # the same `App#build_actions` entries a render scenario drives,
      # so a click and a script cannot diverge in what they persist.
      private def draw_settings_pin_row(row : Int32, key : String, name : String, verb : String) : Nil
        if @settings.pinned?(key)
          draw_settings_label("#{name}: pinned", row)
          @actions["unpin-#{verb}"].call if Raygui.button(settings_control_bounds(row), "unpin") != 0
        else
          draw_settings_label("#{name}: follows you", row)
          value = @settings.effective(key) || return
          # Text contrast stores "4.5" and names it "4.5:1", as its row does.
          value = Settings.ground_contrast_label(value) if key == "ground_contrast"
          @actions["pin-#{verb}"].call if Raygui.button(settings_control_bounds(row), "pin #{value}") != 0
        end
      end

      # The scroll bar, or nothing at all when every row is on screen
      # (#330).
      #
      # Drawn rather than hit-tested here: the press that moves it is
      # read in `#update_settings_scroll_drag`, before the frame is
      # drawn, which is what keeps the offset one fact for the whole
      # frame. So this method is exactly what its name says, and is the
      # only method in this file about which that is true.
      #
      # `#draw_thin_outline` rather than `Raylib.draw_rectangle_lines`,
      # which is the rule `app_draw.cr` owns since #326: raylib draws
      # that as four line segments on pixel centres and OpenGL resolves
      # the shared corner by the framebuffer's y orientation, so a
      # compositing build and a direct one disagree by one pixel.
      private def draw_settings_scrollbar : Nil
        return unless track = settings_scrollbar_bounds
        x, y, w, h = track
        draw_panel_scrollbar(x, y, w, h, settings_scroll.thumb(h))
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
      #
      # Gated on the row being on screen since #330, exactly as
      # `#settings_panel_h`'s matching spill term is: the two are one
      # fact and both have to hold, or the manifest would claim an
      # occluded strip below a list nobody drew.
      # The third dropdown (plan 186, REVIEW 1532 RV1): Animation stops, the
      # same raygui contract as Wrap at (see `#draw_wrap_dropdown`).
      private def draw_animation_stop_dropdown : Nil
        return unless settings_row_visible?(SETTINGS_ROW_ANIMATION_STOP)
        active = @settings.animation_stop_index
        clicked = Raygui.dropdown_box(settings_control_bounds(SETTINGS_ROW_ANIMATION_STOP),
          Settings::ANIMATION_STOP_LABELS.to_unsafe.as(Pointer(LibC::Char)), pointerof(active), @animation_stop_dropdown_open)
        set_animation_stop_index!(active)
        toggle_animation_stop_dropdown! unless clicked.zero?
      end

      @animation_stop_dropdown_open = false

      # Whether any of the panel's four dropdowns is open. Each one's flag
      # is the control's whole memory (see `@wrap_dropdown_open`), and an
      # open list swallows the frame's input, so every reader asks all four.
      private def settings_dropdown_open? : Bool
        @wrap_dropdown_open || @theme_dropdown_open || @animation_stop_dropdown_open ||
          @ground_contrast_dropdown_open
      end

      # Closes all four. One place, so another dropdown is one line here
      # rather than a line at each of the six places that close them.
      protected def close_settings_dropdowns! : Nil
        @wrap_dropdown_open = false
        @theme_dropdown_open = false
        @animation_stop_dropdown_open = false
        close_ground_contrast_dropdown!
      end

      protected def toggle_animation_stop_dropdown! : Nil
        # No row before the flip (`.settings_animation_rows`), and an open
        # flag with no row would hold the panel's wheel and click-away.
        return unless @mode == Mode::Settings && SETTINGS_ROW_ANIMATION_STOP >= 0
        @animation_stop_dropdown_open = !@animation_stop_dropdown_open
        fit_animation_stop_dropdown! if @animation_stop_dropdown_open
      end

      # raygui 4.0's dropdown only opens downward, and "Animation stops"
      # sits low in the panel: open at the top of the scroll, its five
      # choices would carry the panel past the footer. So opening it
      # scrolls the panel just far enough for the list to end above the
      # content's floor. Its row stays visible, so the scroll keeps it open.
      private def fit_animation_stop_dropdown! : Nil
        over = settings_panel_y + settings_panel_h - content_h
        scroll_settings!((over + SETTINGS_ROW_H - 1) // SETTINGS_ROW_H) if over > 0
      end

      private def draw_wrap_dropdown : Nil
        return unless settings_row_visible?(SETTINGS_ROW_WRAP_AT)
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
        @drawn_settings_shader_message = message
        @drawn_settings_shader_button = button
        # The warning row is drawn after this one, when it is drawn at all.
        @drawn_settings_shader_warning = ""
        draw_text(message, text_x,
          row.y.to_i + (SETTINGS_CONTROL_H - MENU_FONT_SIZE) // 2,
          MENU_FONT_SIZE, Chrome.ink)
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

      # The shader row and its warning row, when `row` is one of them; true
      # when it drew one. Both are -1 and -2 in a dormant build, which no
      # row index is.
      private def draw_settings_shader_rows?(row : Int32) : Bool
        return false unless ShaderFeature::ENABLED
        case row
        when SETTINGS_ROW_SHADERS        then draw_settings_shader_row
        when SETTINGS_ROW_SHADER_WARNING then draw_settings_shader_warning
        else                                  return false
        end
        true
      end

      # Whether the note row is in the form: whenever `#settings_shader_note`
      # has something to say. That includes every state in which the row
      # above offers Enable (review 2045 item 2 A), and, since SHADER-TRUST,
      # the line naming who signed a file's shaders.
      def settings_shader_warning_shown? : Bool
        !settings_shader_note.nil?
      end

      # The warning under Enable, muted as the animation cost line is, and
      # cut to the panel rather than run past it.
      private def draw_settings_shader_warning : Nil
        row = settings_control_bounds(SETTINGS_ROW_SHADER_WARNING)
        text_x = SETTINGS_PANEL_X + 6
        line = Footer.truncate(settings_shader_note || "",
          {SETTINGS_PANEL_X + SETTINGS_PANEL_W - 6 - text_x, 0}.max) do |candidate|
          measure_text(candidate, SETTINGS_NOTE_FONT_SIZE)
        end
        @drawn_settings_shader_warning = line
        draw_text(line, text_x,
          row.y.to_i + (SETTINGS_CONTROL_H - SETTINGS_NOTE_FONT_SIZE) // 2,
          SETTINGS_NOTE_FONT_SIZE, Chrome.hint)
      end

      # --- #525's guidance row ---------------------------------------

      # What the row says. Three things, like the shader row's message
      # and for its reason: the third is the state with no decision in
      # it, and it gets no button.
      #
      # **Says the answer, never greys anything.** Paul asked
      # specifically to watch this and the section already answers it
      # the same way: disabled guidance is entirely real, and a person
      # deciding about enabling needs to READ the state rather than
      # infer it from a colour. `.dimmed` is `desaturated` in this
      # palette, which says "less than fully real" about something that
      # is.
      #
      # ASCII only, `app_empty_state.cr`'s rule: the atlas bakes only
      # `Fonts::CODEPOINTS`, and anything outside it draws as `?`.
      #
      # **No note count, and the wording is short on purpose.** The
      # first version read "2 notes carry guidance, disabled for this
      # file" and the row TRUNCATED it to "...disable.." beside the
      # button -- half a sentence in the line whose whole job is to
      # state the answer, and the half that survived could be read as
      # an instruction. The same failure the guidance section's header
      # had, one surface over.
      #
      # The count came out rather than the state: how many notes carry
      # guidance is already visible as marks in the tree, and the state
      # is what this row exists to say. `Footer.truncate` is still
      # applied below, but nothing should reach it -- if a future
      # wording does, that is the wording to change rather than the
      # limit.
      def settings_guidance_message : String
        return "No guidance in this file" if @guided_notes.empty?
        guidance_enabled_for_file? ? "Guidance in force" : "Guidance not in force"
      end

      # The button, or nil when there is nothing to decide.
      #
      # Nil for a file with no guidance at all -- the same shape the
      # shader row takes for a file with no shaders, and the same
      # reason: this panel's answer to a control with nothing to do is
      # to remove it rather than to grey it. The MESSAGE still states
      # the file's answer, so the row is not silent; it just offers no
      # switch for a question nothing is asking.
      #
      # **The label names what pressing it DOES, not the current
      # state.** "Disabled" beside "in force" reads as a status in two
      # places disagreeing; "Turn off" reads as an action. The shader
      # row's "Turn off" is the same choice.
      def settings_guidance_button : SettingsShaderButton?
        return nil if @guided_notes.empty?
        label, action = guidance_enabled_for_file? ? {"Turn off", "disable-guidance"} : {"Turn on", "enable-guidance"}
        row = settings_control_bounds(SETTINGS_ROW_GUIDANCE)
        w = measure_text(label, MENU_FONT_SIZE) + 2 * SETTINGS_SHADER_BTN_PAD
        right = SETTINGS_PANEL_X + SETTINGS_LABEL_W + SETTINGS_CONTROL_W
        SettingsShaderButton.new(label, action,
          right - w, row.y.to_i, w, SETTINGS_CONTROL_H)
      end

      # Whether this file's guidance may instruct an agent. The panel's
      # read of the same pin `Guidance#guidance_enabled?` answers from,
      # asked through the backend rather than cached here so the row and
      # the section cannot disagree about it within a frame.
      def guidance_enabled_for_file? : Bool
        Burl::Guidance.new(@db.db).guidance_enabled?
      end

      # Writes the file's `guidance_enable` pin.
      #
      # **Through `FileSettings#set!`**, not a raw INSERT: the allowlist
      # is consulted, the merkle root moves, and the row drains like any
      # other pin. `Guidance#guidance_enabled?` reads it back through
      # the same allowlist, so a key removed from `PORTABLE_KEYS` stops
      # being written AND stops being honoured rather than half of each.
      #
      # **Tells the autosaver**, which last night's pass proved is not
      # optional: a write that does not reach `Database#save` shows the
      # new state in the panel and leaves the `.burl` unchanged, which
      # is the shape where the app tells you it worked.
      def set_guidance_enabled!(on : Bool) : Nil
        Burl::FileSettings.new(@db.db, Burl::Merkle.new(@db.db))
          .set!("guidance_enable", on ? "true" : "false")
        @tail_autosaver.edited
        # The marks and the selected note's view both derive from the
        # cascade, and the cascade's first step is this pin -- so every
        # guidance surface in the window is stale until this runs.
        refresh_guidance_marks!
      end

      # Drawn like the shader row above it -- message left, button
      # right -- and with **a rule along the top marking where the
      # PINNABLE PREFERENCES end**.
      #
      # ## What that boundary actually is, corrected against the frame
      #
      # I first wrote that the rule separates "answers about a file"
      # from "tastes about an app", and the rendered panel refutes it:
      # `Slow when idle` and `Idle fps` sit BELOW this row and are
      # tastes. `SETTINGS_ROW_PAST_PREFS` is the end of the
      # preferences a file can pin through `Settings::PINNABLE`, and
      # what follows it is two different things -- the trust rows
      # (shaders, this) and then #330's frame gates, which were
      # *appended* rather than placed.
      #
      # So the rule says "the pinnable preferences stop here", which is
      # true, rather than "everything below is about the file", which
      # is not. The trust pair happens to sit first in what follows,
      # and that adjacency is the reason this row is here -- not a
      # claim about everything under the line.
      #
      # It is drawn by this row because this is the first row past the
      # boundary that anything actually paints, and it would move to
      # the shader row the day `ShaderFeature::ENABLED` flips.
      #
      # **Worth knowing while reading this: the shader row is
      # dormant.** `ShaderFeature::ENABLED` is `false`, so
      # `SETTINGS_ROW_SHADERS` is -1 and nothing draws it. This row is
      # the only visible member of the trust pair -- which is why the
      # pair is explained at `SETTINGS_ROW_GUIDANCE` rather than left
      # to be inferred from one example.
      private def draw_settings_guidance_row : Nil
        row = settings_control_bounds(SETTINGS_ROW_GUIDANCE)
        draw_hrule(SETTINGS_PANEL_X + 6, row.y.to_i - 4,
          SETTINGS_LABEL_W + SETTINGS_CONTROL_W - 12, Palette.muted)
        text_x = SETTINGS_PANEL_X + 6
        button = settings_guidance_button
        limit = button ? button.x : SETTINGS_PANEL_X + SETTINGS_PANEL_W
        message = Footer.truncate(settings_guidance_message,
          {limit - 6 - text_x, 0}.max) do |candidate|
          measure_text(candidate, MENU_FONT_SIZE)
        end
        @drawn_settings_guidance_message = message
        @drawn_settings_guidance_button = button
        draw_text(message, text_x,
          row.y.to_i + (SETTINGS_CONTROL_H - MENU_FONT_SIZE) // 2,
          MENU_FONT_SIZE, Chrome.ink)
        return unless button
        bounds = Raylib::Rectangle.new(
          x: button.x.to_f32, y: button.y.to_f32,
          width: button.w.to_f32, height: button.h.to_f32)
        return if Raygui.button(bounds, button.label) == 0
        unless act = @actions[button.action]?
          raise "burl: guidance row action #{button.action.inspect} has no matching action"
        end
        act.call
      end

      # #164's scheme picker, the same control as the wrap row above and
      # deliberately the same six lines -- see that method for what
      # every one of them is doing and why raygui needs the flag.
      private def draw_theme_dropdown : Nil
        return unless settings_row_visible?(SETTINGS_ROW_THEME)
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
      # One `Rows: BACKLINKS` spinner (#494).
      #
      # `0` is `all`, which is `Settings::CONTEXT_SECTION_ROWS_ALL` and
      # is the value the *storage* uses -- so the spinner's floor is 0
      # rather than 1, and stepping down past 1 reaches "show all"
      # instead of stopping. That reads oddly stated and correctly on
      # screen: the numbers a person walks through are 1, 2, 3 ... and
      # then 0 for "no limit", which is the same convention
      # `Settings#context_section_rows_for` translates into an `Int32?`
      # for everything above it.
      #
      # The label is `#context_sections`' own, less the `context.`
      # prefix, so a section renamed there is renamed here. Deriving it
      # beats a second table for the reason #492 gives about names
      # generally: two lists of the same strings drift, and the drift is
      # silent.
      private def draw_settings_section_rows_row(row : Int32) : Nil
        id = SETTINGS_SECTION_ROW_IDS[row - SETTINGS_ROW_SECTION_FIRST]
        draw_settings_label("Rows: #{id.sub("context.", "").tr("_", " ")}", row)
        value = @settings.context_section_rows_for(id) ||
                Settings::CONTEXT_SECTION_ROWS_ALL
        Raygui.spinner(settings_control_bounds(row),
          Pointer(LibC::Char).null, pointerof(value),
          Settings::CONTEXT_SECTION_ROWS_ALL, Settings::MAX_CONTEXT_SECTION_ROWS,
          false)
        set_section_rows_setting!(id, value)
      end

      # The panel's half of #494's one setting.
      #
      # Guarded on no-change like `#set_font_size!` and every other
      # setter this panel drives: raygui hands back the current value on
      # every frame whether or not anybody touched it, so an unguarded
      # write would call `Settings#save` sixty times a second while the
      # panel is open.
      #
      # Writes through `Settings#set_context_section_rows!` -- the same
      # method `#set_section_rows!` calls for the header menu -- which is
      # what makes §14 Q5's "they write the same per-section setting"
      # true by construction rather than by two call sites agreeing.
      private def set_section_rows_setting!(id : String, value : Int32) : Nil
        rows = value <= Settings::CONTEXT_SECTION_ROWS_ALL ? nil : value
        return if rows == @settings.context_section_rows_for(id)
        @settings.set_context_section_rows!(id, rows)
        @settings.save
        update_context_scroll!
      end

      private def draw_settings_label(text : String, row : Int32) : Nil
        bounds = settings_control_bounds(row)
        draw_text(text, SETTINGS_PANEL_X + 6,
          bounds.y.to_i + (SETTINGS_CONTROL_H - MENU_FONT_SIZE) // 2,
          MENU_FONT_SIZE, Chrome.ink)
      end
    end
  end
end
