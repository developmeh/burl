require "raylib-cr/raygui"
require "./app"
require "./app_theme_behaviour"

module Burl
  module UI
    # The theme editor (ticket #166): sixteen swatches, a colour picker,
    # a hex field, and a contrast reading -- over the tree, so the note
    # beside it keeps drawing while the colours move.
    #
    # ## Why a mode of its own and not another settings row
    #
    # #164 put the scheme *picker* in the settings panel and had to
    # argue about six pixels to do it: an open `GuiDropdownBox` is
    # (items + 1) rows tall, `ui.cr`'s minimum window leaves 280px above
    # the footer, and that budget is what pinned both dropdowns to rows
    # 2 and 3 (see `SETTINGS_ROW_THEME`). Sixteen swatches, a picker, a
    # text field and two buttons are 250px on their own. There was no
    # version of this that fitted in that panel, and the shape that
    # *would* have fitted -- one row at a time, no grid -- is the one
    # thing the feature cannot be, because a palette is judged as a set.
    #
    # So it is `Mode::ThemeEditor`, and the wiring `Mode::SpellMenu`'s
    # comment records getting wrong once is all here rather than
    # scattered: the `Mode` arm and `#update` dispatch (`app.cr`), the
    # `#draw` arm and `#modal_overlay_bounds` arm (`app_draw.cr`), the
    # footer chip (`app_footer.cr`, and the `else` really is right for
    # this one -- see there), and the manifest (`app_manifest.cr`).
    # `#editing_body?` deliberately does **not** grow an arm: this
    # overlay is opened from the settings panel with the keyboard in the
    # tree, not from inside the editor, so it is the `Settings` case and
    # not the `SpellMenu` one.
    #
    # ## Live preview is the feature, and burl already had it
    #
    # There is no preview pane here, on purpose. A markdown note with a
    # heading, `**strong**`, a `[[link]]`, a bullet and a fenced block
    # already exercises ten of the eleven roles at once, and it is on
    # screen to the right of this panel the whole time -- so the editor's
    # only obligation is to **not cover it** and to make each change
    # visible immediately. The panel therefore lives inside the tree
    # pane, at the settings panel's own x and width, and every colour
    # change goes through `Palette.current=`, which is the one writer of
    # the module state every glyph in the app reads.
    #
    # `@body_structured_memo` used to be the thing that broke that:
    # `StyledLine`s computed under the old scheme, keyed on content that
    # did not change. #164 named `Palette.current.id` in
    # `StructuredKey` for it, which was enough while a scheme could only
    # be *chosen* -- an edited scheme keeps its id. `Palette.generation`
    # replaced it here, and `palette.cr` explains why it is a counter
    # rather than a fingerprint.
    #
    # ## What raygui contributes, and what it deliberately does not
    #
    # The picker is `Raygui.color_picker`, which is the same trade the
    # settings panel already made for `dropdown_box` and `spinner`: a
    # saturation/value square plus a hue bar is a genuinely fiddly
    # widget and raygui has a working one. It fits at 800x450 -- 240px
    # of square plus raygui's own 8px padding and 16px hue bar (read out
    # of `GuiLoadStyleDefault`, not guessed) is 264 of the 284 the panel
    # has inside its border.
    #
    # The hex field is **not** `Raygui.text_box`, and that is the same
    # decision `app_find.cr#draw_find_field` and `#draw_rename_field`
    # already made twice, for the reason both of them give: raygui's box
    # does its own keyboard reading inside its own draw call, so
    # `BURL_UI_SCRIPT` -- whose steps all run before the first frame --
    # can never reach it, and a golden could only ever photograph it
    # pre-filled. Typing here goes through `App#type_char` like every
    # other typed character in the app, so `type:#1d2021` is a scenario
    # step and the hex path is photographable.
    #
    # ADR-0018's bar is met the same way the settings panel meets it:
    # **the trigger stays burl's**. A swatch is burl's own hit test
    # dispatching `theme-slot:N` by name, the two buttons resolve
    # `theme-slot-reset`/`theme-reset-all` through `@actions`, and the
    # keyboard reaches all of it. What raygui owns is one square of
    # pixels that produces a value.
    @[Part("window")]
    class App
      # The panel, at the settings panel's own x and width -- inheriting
      # that constant's argument whole, including the correction #174
      # made to it. The argument used to be "340 is left of the divider's
      # 380 default, so no new region is needed"; the divider is
      # draggable to 200, so a region *was* needed, and
      # `app_regions.cr` now emits `panel.theme_editor` from
      # `#theme_panel_bounds` below.
      #
      # 300 is load-bearing here in a way it is not for the settings
      # panel, which is why the two did not end up with different
      # answers: the swatch grid measures 277 and raygui's colour picker
      # 266, both against the 284 this width leaves between the padding
      # (see `THEME_SWATCH_W` and `THEME_PICKER_W`). A panel clamped to a
      # 200px tree pane could not draw the grid at all, and a palette
      # judged one swatch at a time is the one shape this feature cannot
      # be -- the same argument the file-level comment makes about why
      # this is a mode and not a settings row.
      #
      # What it costs, stated rather than discovered: at the splitter's
      # minimum this panel covers x=40..340 while the body pane starts at
      # 220, so roughly the leftmost third of the note is behind it. The
      # live preview the file comment calls the feature degrades there
      # and does not disappear -- and it is the user's own drag that
      # narrowed the column the preview was reading from.
      #
      # Higher and taller than the settings panel, because it has to be:
      # `THEME_PANEL_Y + THEME_PANEL_H` was 274, inside the 280px of content
      # `ui.cr`'s minimum 500x300 window has above the footer. Since the
      # fourth swatch row (THEME-5B, REVIEW 2356 item 1, B) it is 296, so at
      # that size the picker always steps aside (`#theme_picker_h`).
      #
      # **These are the panel at full size and where it would rather sit,
      # not where it is** (#265). The content area is the footer minus
      # whatever strips are up, and a strip takes it well under 274: the
      # guidance offer leaves 252 at 500x300 and the search drawer 174.
      # So the colour picker is the row that gives (`#theme_picker_h`)
      # and `Overlay::Budget` places what is left (`#theme_panel_y`), and
      # every site below reads those two rather than these constants.
      THEME_PANEL_X =  40
      THEME_PANEL_Y =  24
      THEME_PANEL_W = 300
      THEME_PANEL_H = 272
      # The border is 1px and the swatch grid is measured against the
      # inside of it.
      THEME_PAD = 8

      # A swatch, and the grid of seventeen. **Two rows, and the second
      # is one longer than the first** -- which is the shape the format
      # actually has and the reason this is not a rectangle.
      #
      # base16's slots are a **ramp** (`base00`-`base07`) and eight
      # **accents** (`base08`-`base0F`), so one row per half was the
      # right structure from #166 onward: `theme.cr` opens with exactly
      # that distinction, and a 4x4 grid would draw a shape the scheme
      # does not have. #173 added `burl00`, which is neither ramp nor
      # accent -- it is base16's sixteen and then one more ink. Drawing
      # it as a ninth cell on the accent row says that: the row of
      # colour keeps going past where base16 stops. A third row of one
      # would say it is a category, and a ninth ramp cell would say it
      # is a background.
      #
      # **The panel cannot grow for a row**, which is worth recording so
      # nobody re-derives it. A swatch row costs 22px, and
      # `THEME_PANEL_Y + THEME_PANEL_H` is already 274 against the 280
      # of content `ui.cr`'s minimum 500x300 window has above the
      # footer. So the swatches shrank first: `33` became `29` and nine
      # now fit where eight did. The third row, burl's three inks
      # (`Theme::INK_NAMES`, Paul's ruling on plan 1857 theme item 5c,
      # A), took its 22px from the color picker instead: 64 became 42.
      # The fourth, the control colors (`burl04`-`burl06`, item 5b), was
      # the one Paul ruled the panel taller for: 250 became 272 (REVIEW
      # 2356, item 1, B), and the picker stays 42 wherever there is room.
      #
      # 9 * 29 + 8 * 2 = 277, inside the 284 the panel has between its
      # padding; the ramp row is the same pitch and simply stops after
      # eight, at 246.
      THEME_SWATCH_W   = 29
      THEME_SWATCH_H   = 20
      THEME_SWATCH_GAP =  2

      # How many swatches each row holds. The ramp is base16's eight;
      # the second row is base16's eight accents plus `burl00`, and
      # `theme_spec.cr`'s slot count is what says the two add up. The
      # third is the three inks, editor indices `Theme::SLOT_COUNT` up,
      # and the fourth the three control colors after them.
      THEME_SWATCH_ROW = 8

      # The third row's label, right of its three swatches, as item 5c's
      # frame draws it.
      THEME_INK_LABEL = "chrome, error, remark inks"
      # The fourth row's, as REVIEW 2356's option B frames draw it.
      THEME_CONTROL_LABEL = "control fill, outline, text"

      # The rows, as offsets from the panel's top edge. Named for the
      # same reason `SETTINGS_ROW_*` are: drawing, hit-testing and the
      # panel's own bounds have to agree about where each thing is.
      THEME_ROW_NAME     =   6 # the scheme's name
      THEME_ROW_CREDIT   =  26 # who to credit, and under what licence
      THEME_ROW_TABS     =  44 # Colours / Behaviour (Paul, REVIEW 1514: a second page)
      THEME_ROW_SWATCH   =  58 # ramp; accents (and burl00) one swatch below; inks, then controls, below that
      THEME_ROW_CAPTION  = 146 # the selected slot, and what draws with it
      THEME_ROW_CONTRAST = 166 # ...and whether it can be read
      THEME_ROW_FIELD    = 188 # the hex field and the two reset buttons
      THEME_ROW_PICKER   = 218 # raygui's saturation/value square

      # The panel's one key hint, and #259 in a constant: #188 moved the
      # swatch grid from the bare arrows to Ctrl+arrows so the hex field
      # could have a caret, and nothing on screen said so.
      #
      # ## Why it is eleven characters and not a sentence
      #
      # The obvious fix -- a hint *row* under the picker -- is the one
      # thing this panel cannot have. `THEME_PANEL_Y + THEME_PANEL_H` is
      # 274 against the 280px `ui.cr`'s minimum 500x300 window leaves
      # above the footer, so there are six pixels of slack and a row of
      # text is twenty. Every other way of finding twenty costs
      # something a reader can see: shrinking the picker makes value
      # selection coarser, and giving the panel a real minimum window is
      # #191's answer and #191's price.
      #
      # So the hint goes on a row that already exists, right-aligned,
      # and the row is the **caption** -- the line naming the selected
      # slot. That is the closest thing in this panel to a label for the
      # grid, it sits directly under it, and somebody wondering how the
      # selection moves is already reading that line to find out what is
      # selected.
      #
      # What that buys is roughly 110 free pixels, measured against the
      # longest caption the panel can draw (`base0E   code_keyword`) in
      # the 284 between the padding. `Ctrl+arrows` fits with room to
      # spare; `Ctrl+arrows pick a slot` does not, and would truncate a
      # caption that is saying something in order to make room for a
      # hint repeating what its own position already says. The verb is
      # the adjacency. `#draw_theme_editor` truncates the caption
      # against this regardless, so the two cannot overlap even if a
      # future slot name is longer than every current one.
      #
      # Ctrl+Up/Down are deliberately not named. They do the
      # geometrically obvious thing once Ctrl+Left/Right are known, and
      # a hint listing four keys in a panel with room for one is a hint
      # the first long theme name cuts in half.
      #
      # ASCII only, like every string this app draws (`footer.cr` says
      # why): the atlas bakes only `Fonts::CODEPOINTS`, and a character
      # outside it draws as `?`.
      THEME_KEY_HINT = "Ctrl+arrows"
      # Between the caption and the hint, so a caption truncated to its
      # exact budget still reads as two things rather than one.
      THEME_HINT_GAP = 10

      THEME_FIELD_W = 96
      THEME_FIELD_H = 22
      # `#rrggbb` is the whole grammar, so seven characters is the whole
      # field. A named constant since #188 only because `LineEdit` takes
      # it as `max_chars` in `App#initialize`, a long way from the two
      # places that used to spell it inline.
      THEME_HEX_MAX_CHARS =  7
      THEME_BUTTON_W      = 86
      # 240 of square, plus raygui's `HUEBAR_PADDING` (8) and
      # `HUEBAR_WIDTH` (16) and the 2px its selector overflows by = 266,
      # inside 284. Read out of `GuiLoadStyleDefault` in raygui.h rather
      # than guessed, exactly as `SETTINGS_DROPDOWN_SPACING` was.
      THEME_PICKER_W = 240
      THEME_PICKER_H =  42
      # raygui's `COLOR_SELECTOR_SIZE` is 8 and the selector is centred
      # on the picked point, so it hangs 4px outside the square on every
      # edge when the selection is at a corner. The square is inset by
      # that much or a fully-saturated colour would put ink 4px left of
      # the panel's padding -- which is still inside the panel, but only
      # by accident rather than by measurement.
      THEME_PICKER_INSET = 4

      # The panel below the picker: what `THEME_PANEL_H` has left after
      # the rows above it and a full-height picker. 12, kept whatever
      # height the picker is given.
      THEME_PANEL_TAIL = THEME_PANEL_H - THEME_ROW_PICKER - THEME_PICKER_H

      # The shortest picker worth drawing (#265). raygui's square takes
      # any height, but under this a drag across it chooses among too
      # few values to be a control, and the hex field below says the same
      # thing exactly. So under 32 the picker steps aside instead.
      THEME_PICKER_MIN_H = 32

      # The panel with the picker stepped aside: it ends after the hex
      # field's row, with the panel's own padding under it.
      THEME_PANEL_NO_PICKER_H = THEME_ROW_FIELD + THEME_FIELD_H + THEME_PAD

      # The inks and controls rows' height, swatch and gap each: what every
      # row below them moves up by when they step aside (`#theme_inks_row?`).
      THEME_INK_ROW_H = 2 * (THEME_SWATCH_H + THEME_SWATCH_GAP)

      # The scheme `Settings` describes, with `"custom"` rebuilt from
      # its sixteen stored hex strings.
      #
      # **The one place an id becomes a `Theme`**, and it has three
      # callers (`App#initialize`, `#set_theme_index!`, and the reset
      # verbs below) for the reason a second copy would be bad rather
      # than merely redundant: the two halves it has to keep together
      # are what is *stored* and what is *live*, and a second resolver
      # that got one of them wrong would be a scheme on screen that no
      # `settings.json` describes, or the reverse. Neither is visible
      # until the next launch.
      #
      # Every failure resolves to the parent scheme rather than to an
      # error, which is the tolerance `Settings#theme_index` and
      # `#wrap_columns` already extend to the same file and for the same
      # reason -- it is hand-editable, and a typo should cost the
      # setting, not the app. `Settings#custom_theme_hexes` has already
      # rejected anything that is not sixteen `#rrggbb` values, so the
      # `RGB.hex` calls here cannot raise.
      def settings_theme : Theme
        id = @settings.theme
        return Theme.find?(id) || Theme.default unless id == Theme::CUSTOM_ID
        Theme.restore(@settings.custom_theme_parent, @settings.custom_theme_hexes,
          @settings.custom_theme_burl01_hex, @settings.custom_theme_burl02_hex,
          @settings.custom_theme_behaviour, @settings.custom_theme_burl03_hex,
          @settings.custom_theme_control_hexes)
      end

      # Open the editor on the live scheme.
      #
      # **Opening forks nothing.** The panel shows `Palette.current`
      # whatever it is, and `settings.json` is not touched until a
      # colour actually moves -- so looking at Solarized Light's sixteen
      # values leaves you on Solarized Light. An open-time fork would
      # make "I wanted to see what was in it" indistinguishable from "I
      # changed it", and the difference matters here more than usual:
      # the shipped schemes carry other people's attribution, and a copy
      # made by accident is a copy nobody knows is a copy.
      def open_theme_editor! : Nil
        @mode = Mode::ThemeEditor
        set_theme_page!(0)
        # **The press that opened this panel must not also drive what is
        # now underneath it**, and this is not hypothetical -- it shipped
        # for about an hour and was found by driving the real binary
        # with xdotool.
        #
        # The door in is the settings panel's "Edit theme..." row, which
        # sits at y=252. The colour picker occupies y=186..262 of the
        # panel that replaces it. raygui's controls respond to a button
        # that is *held*, not only to one that was newly pressed, so
        # every frame between the mousedown that chose the menu row and
        # the mouseup ~50ms later was another frame of `GuiColorPicker`
        # reading a pointer inside its own square -- and the editor
        # opened with `base00` already dragged to a near-black. Opening
        # it changed the theme, which is the one thing
        # `#open_theme_editor!` is documented not to do, two paragraphs
        # up.
        #
        # `BURL_UI_SCRIPT` is structurally blind to it: scripted steps
        # run before the first frame and raygui never sees a mouse at
        # all, so `theme-editor-open` photographs a perfect panel.
        #
        # The fix is to remember that a button was already down when the
        # panel opened and keep raygui locked until it comes back up
        # (`#draw_theme_editor`). Not a frame counter: how long a real
        # person holds a mouse button is not something to guess at.
        @theme_press_swallowed = Raylib::MouseButton::Left.down?
        prepare_theme_editor_state!
      end

      # Plan 186 slice 9b: the panel Decorate mode freezes, set up as
      # `#open_theme_editor!` sets it up, with no mode and no press
      # swallowed. A frozen draw holds `Raygui.lock` for its whole length,
      # which already keeps the opening press out of every control, and a
      # swallow would have the draw unlock it part-way through.
      def prepare_frozen_theme_editor! : Nil
        @theme_press_swallowed = false
        prepare_theme_editor_state!
      end

      private def prepare_theme_editor_state! : Nil
        # Both dropdowns cleared on the way *out* of the settings panel,
        # exactly as `"escape"` does -- the flag is the control's whole
        # memory, and leaving one set would reopen the panel with a list
        # hanging under a row nobody clicked.
        close_settings_dropdowns!
        @settings_menu.close
        select_theme_slot!(@theme_slot)
      end

      # Point the editor at slot `index`, and load that slot's value
      # into the hex field.
      #
      # The field is *reloaded* rather than left alone, which is the
      # whole reason this is a method rather than an assignment: the
      # field and the swatch are two views of one value, and a field
      # still holding the last slot's hex would apply it to this one on
      # the next keystroke.
      #
      # `index` runs past the seventeen slots to the three inks
      # (`Theme::EDITOR_COUNT`), and an ink loads the color it draws
      # with, stored or derived.
      def select_theme_slot!(index : Int32) : Nil
        @theme_slot = index.clamp(0, Theme::EDITOR_COUNT - 1)
        @theme_hex_field.set(Palette.current.editor_color(@theme_slot).to_hex)
      end

      # The ink the selected swatch is (0 is `burl01`), or nil for a slot.
      private def theme_ink_index : Int32?
        @theme_slot >= Theme::SLOT_COUNT ? @theme_slot - Theme::SLOT_COUNT : nil
      end

      # What the hex field holds. A method rather than the `String` ivar
      # this used to be (#188) -- the manifest and `#apply_theme_hex!`
      # both wanted the text and nothing else.
      def theme_hex : String
        @theme_hex_field.text
      end

      # Set slot `index` of the live scheme to `colour`, persist it, and
      # put it on screen.
      #
      # **This is where an edit forks.** Whatever was live becomes the
      # parent, `Theme.derive` carries its author and licence across
      # (see there for why the attribution rides along rather than being
      # replaced), and `Settings#theme` becomes `"custom"` -- so the
      # dropdown in the settings panel agrees with what is on screen,
      # which is the property #164's `#theme_index` note is about.
      # Editing an already-custom scheme keeps the original parent id,
      # or a fork of a fork would claim to descend from itself.
      #
      # Persisted immediately and with no debounce, which is this
      # panel's rule from `#set_font_size!` onward. Worth stating what
      # that costs here, because it is more than it costs a spinner: a
      # drag across the picker writes `settings.json` on every frame the
      # colour changes. It is a sub-kilobyte `File.write` and the
      # alternative is a debounce with a flush obligation on the way out
      # of the mode -- one more thing that has to be remembered, for a
      # write that is already cheaper than the frame drawing it.
      #
      # An ink (`index` past the seventeen) is compared by the color it
      # draws with, not by what is stored: the picker hands back the
      # derived ink on every frame it is up, and that must not fork the
      # scheme. A color that differs is stored, and the ink reads "set".
      private def set_theme_slot!(index : Int32, colour : Theme::RGB) : Nil
        live = Palette.current
        return if live.editor_color(index) == colour
        parent = live.id == Theme::CUSTOM_ID ? @settings.custom_theme_parent : live.id
        edited = if index >= Theme::SLOT_COUNT
                   live.with_ink(index - Theme::SLOT_COUNT, colour)
                 else
                   Theme.derive(live, live.with_slot(index, colour).slots)
                 end
        commit_custom_theme!(edited, parent)
      end

      # One behaviour field of the live theme (`Theme::Behaviour`), forking
      # it into the custom scheme as a colour edit does.
      def set_theme_behaviour!(name : String, value : Bool) : Nil
        live = Palette.current
        return if live.behaviour.field(name) == value
        parent = live.id == Theme::CUSTOM_ID ? @settings.custom_theme_parent : live.id
        commit_custom_theme!(Theme.derive(live, live.slots, behaviour: live.behaviour.with_field(name, value)), parent)
      end

      private def commit_custom_theme!(edited : Theme, parent : String) : Nil
        base = (Theme.find?(parent) || Theme.default).behaviour
        @settings.set_custom_theme!(edited.slots.map(&.to_hex), parent, edited.burl01.try(&.to_hex),
          edited.burl02.try(&.to_hex), edited.behaviour.stored_against(base),
          edited.burl03.try(&.to_hex), [edited.burl04, edited.burl05, edited.burl06].map(&.try(&.to_hex)))
        @settings.theme = Theme::CUSTOM_ID
        @settings.save
        # The one writer of the module state every glyph reads, and it
        # rebuilds the token-colour table and bumps `Palette.generation`
        # with it -- so nothing here has a memo to invalidate. See
        # `palette.cr`.
        Palette.current = edited
      end

      # Put the selected slot back to what the parent scheme has in it.
      #
      # Reverting the *scheme* rather than the edit history: there is no
      # undo stack here and there deliberately isn't one, because the
      # thing somebody actually wants back is "what Solarized Light had"
      # and not "what I had four drags ago".
      #
      # An ink goes back to what the parent stores, which may be nothing:
      # then it derives again, and reads "derived".
      def reset_theme_slot! : Nil
        parent = theme_editor_parent
        if ink = theme_ink_index
          live = Palette.current
          wanted = parent.stored_ink(ink)
          unless live.stored_ink(ink) == wanted
            owner = live.id == Theme::CUSTOM_ID ? @settings.custom_theme_parent : live.id
            commit_custom_theme!(live.with_ink(ink, wanted), owner)
          end
        else
          set_theme_slot!(@theme_slot, parent.slot(@theme_slot))
        end
        select_theme_slot!(@theme_slot)
      end

      # Drop the custom scheme entirely and go back to its parent.
      #
      # This clears `custom_theme` rather than rewriting it with the
      # parent's sixteen, and the difference is visible in the settings
      # dropdown: the point is to stop being on `"custom"`, not to be on
      # a custom scheme that happens to be identical to a shipped one.
      def reset_theme! : Nil
        parent = theme_editor_parent
        @settings.set_custom_theme!([] of String, parent.id)
        @settings.theme = parent.id
        @settings.save
        Palette.current = parent
        select_theme_slot!(@theme_slot)
      end

      # What the live scheme was forked from, or the live scheme itself
      # when it is not a fork.
      private def theme_editor_parent : Theme
        return Palette.current unless Palette.current.id == Theme::CUSTOM_ID
        Theme.find?(@settings.custom_theme_parent) || Theme.default
      end

      # A typed character in the hex field.
      #
      # Routed from `App#type_char` like every other typed character in
      # the app (`app_body.cr`), which is what lets a render scenario
      # reach this field with a `type:` step -- see this file's header
      # for why that ruled out `Raygui.text_box`.
      #
      # Filtered to what a colour can contain: a field that accepted `z`
      # would have to explain itself later, and there is nothing else a
      # keystroke here could mean. Capped at seven characters for the
      # same reason -- `#rrggbb` is the whole grammar.
      #
      # **`#` restarts the field rather than appending to it**, and that
      # is not a nicety -- without it the field is unusable. It arrives
      # pre-filled with the selected slot's value (`#select_theme_slot!`
      # loads it, so the field and the swatch cannot disagree), which
      # means it is already at its seven-character cap the moment you
      # look at it, and every subsequent keystroke would be dropped. A
      # hex colour always begins with `#`, so the character that can
      # only ever start one is the one that clears what was there. It
      # also makes transcribing a scheme from a `.yaml` work the way
      # somebody would expect: select a slot, type the seven characters,
      # done, with no Backspace ritual first.
      #
      # (The alternative -- clearing the field on select -- was worse:
      # an empty box beside a coloured swatch says nothing about what
      # the slot currently is, and reading a value out is half of what
      # this field is for.)
      # (`#` still restarts the field even now that #188 has given it a
      # caret and a Ctrl+A, and it is still worth its branch: it is one
      # keystroke where the general mechanism is two, and it is the
      # keystroke somebody transcribing a scheme was going to type
      # anyway.)
      def theme_type_char(ch : Char) : Nil
        if ch == '#'
          @theme_hex_field.set("#")
          return
        end
        return unless theme_hex_char?(ch)
        return unless @theme_hex_field.insert_char(ch)
        apply_theme_hex!
      end

      # Ctrl+V into the hex field (#188), which had no paste before it:
      # `#update_theme_editor`'s Ctrl guard existed purely to stop a
      # Ctrl+V typing a `v`, and transcribing a colour from somewhere
      # else is the gesture this field exists for.
      #
      # Filtered the same way a keystroke is, rather than refused
      # wholesale, so a `#1d2021` copied out of a stylesheet with its
      # surrounding punctuation still lands as a colour. What that
      # cannot do is start a fresh field the way typing `#` does -- a
      # paste is an insertion at the caret like any other, so pasting
      # over a full field means selecting it first.
      def theme_paste! : Nil
        text = clipboard_single_line.chars.select { |ch| ch == '#' || theme_hex_char?(ch) }.join
        return if text.empty?
        return unless @theme_hex_field.insert(text)
        apply_theme_hex!
      end

      private def theme_hex_char?(ch : Char) : Bool
        ch.ascii_number? || "abcdefABCDEF".includes?(ch)
      end

      # Apply the hex field if it holds a whole colour.
      #
      # **On every keystroke rather than on Enter**, which is the live
      # preview working the way the ticket asks for rather than a
      # shortcut: the field is only ever a complete `#rrggbb` or a
      # prefix of one, so "valid" and "finished" are the same state and
      # there is nothing for a commit key to disambiguate. Typing the
      # seventh character is what changes the note beside the panel.
      #
      # A caret makes one new thing reachable and this method already
      # handles it: a Backspace in the *middle* of a finished colour
      # leaves six characters that are a prefix of nothing, the regex
      # refuses them, and the swatch keeps the last whole colour it was
      # given rather than flickering through a half-edited one.
      private def apply_theme_hex! : Nil
        return unless Settings::HEX_COLOUR.matches?(theme_hex)
        set_theme_slot!(@theme_slot, Theme::RGB.hex(theme_hex))
      end

      # One frame of the editor's input.
      #
      # Everything raygui owns -- the picker's drag, the two buttons --
      # happens later in the same frame inside `#draw_theme_editor`,
      # because that is what an immediate-mode control is; the settings
      # panel's `#update_settings` makes the same split and its comment
      # is the long version. What is here is the keyboard, the swatch
      # hit test, and the click-away.
      private def update_theme_editor : Nil
        return if dispatch_keys(Keys::Chain::ThemeEditorCommit) { |row| fire!(row); true }
        # **Ctrl/Cmd+arrows walk the swatch grid, and they used to be
        # the bare arrows.** Left/Right along a row, Up/Down between the
        # ramp and the accents -- the grid's own geometry either way, so
        # the keys still agree with what is drawn rather than treating
        # seventeen swatches as one list that happens to be folded.
        #
        # This is the one collision #188 had to actually resolve. Find's
        # Up/Down belong to its results list and its Left/Right were
        # free; the rename row's arrows did nothing but clear a flag.
        # Here all four were taken, and something had to give, because
        # "all three fields end up with the same model" is worth more
        # than any one mode's arrow keys: three fields with three
        # different editing behaviours is worse than three that are all
        # limited in the same way.
        #
        # Ctrl rather than Alt, and the alternative is worth recording
        # because it looks better than it is. Alt+Left is
        # navigate-*back* everywhere else in burl (D7, ticket #1) --
        # unreachable from this mode, so it would have worked, and it
        # would have meant one modifier meaning two unrelated things
        # depending on which overlay was up. Ctrl is already the app's
        # "this is a command, not text" modifier (`@accel_down`), which
        # is exactly what moving a swatch is.
        #
        # **That debt came due and was paid the other way** (#258).
        # Word-wise movement now exists in every text surface in burl,
        # bound to Ctrl+Left/Right, which is where every other editor
        # puts it and is exactly what #188 predicted would force this
        # binding to move a second time. It did not move, and
        # `#field_word_motion?` (app_text_field.cr) is where that is
        # decided: this hex field is word movement's one exception,
        # because `#rrggbb` holds a single word and Ctrl+arrows there
        # would be Home and End under another name, while the seventeen
        # destinations they reach here are worth having. So the grid
        # keeps them, permanently rather than provisionally.
        #
        # What that costs is discoverability, and #259 is where it is
        # paid: the caption row draws `Ctrl+arrows` right-aligned, in
        # the panel's only spare horizontal room, because a hint *row*
        # is twenty pixels and this panel has six. See
        # `THEME_KEY_HINT`.
        #
        # **The hex field's typing is the second thing driving the real
        # binary found that no scenario could**, and it is why the drain
        # below sits in the `else`. raylib queues typed characters
        # separately from key-press events and every mode that accepts
        # text drains that queue itself -- `#update_find`,
        # `#update_edit_body` and the rename field each have this exact
        # loop. This one did not, so `App#type_char`'s `ThemeEditor` arm
        # was reachable from `BURL_UI_SCRIPT` (which calls it directly)
        # and from nothing else: every scripted `type:` step worked and
        # the field was stone dead under a real keyboard. That is
        # precisely the shape HANDOFF warns about -- a harness that
        # dispatches into the model verifies a path no user takes -- and
        # it is why the field is drawn by hand in the first place
        # (`Raygui.text_box` reads the keyboard itself and would have
        # had the opposite failure: alive under fingers, invisible to
        # every golden).
        #
        # Ctrl-guarded like the other three: a chord is not text, and
        # without it a Ctrl+V would type a `v` into the field.
        if theme_behaviour_page?
          # No hex field or swatch grid on the Behaviour page: nothing to type into.
        elsif key_input.mods.accel?
          # The field's own chords first, and only then the grid's: a
          # Ctrl+A belongs to the hex field, and `#update_text_field_accel`
          # answering true is what stops it also being read as an arrow
          # key that happens not to be one.
          unless update_text_field_accel
            dispatch_keys(Keys::Chain::ThemeEditorKeys) { |row| fire!(row); true }
          end
        else
          # The caret keys, shared with the other two fields (#188).
          # Backspace used to be a branch of its own at the top of this
          # method, ending in an early `return` -- which is also why it
          # was the one field in the app where Backspace could not be
          # held down, and why a Backspace and a keystroke could not
          # land in the same frame.
          update_text_field_keys
          while (ch = Raylib.get_char_pressed) != 0
            type_char(ch.chr)
          end
        end

        return unless Raylib::MouseButton::Left.pressed?
        mx, my = Raylib.get_mouse_x, Raylib.get_mouse_y
        if page = theme_tab_at(mx, my)
          set_theme_page!(page)
          return
        end
        return if theme_behaviour_page? && in_theme_panel?(mx, my)
        if slot = theme_swatch_at(mx, my)
          # By name, not by calling `#select_theme_slot!` -- the same
          # "no back door" rule the settings panel's popup entries
          # follow, and what makes a clicked swatch and a scripted
          # `theme-slot:13` the identical code path.
          action = App.theme_slot_action(slot)
          unless act = @actions[action]?
            raise "burl: theme swatch #{action.inspect} has no matching action"
          end
          act.call
          return
        end
        # A press anywhere else inside the panel belongs to whatever
        # raygui control is under it, which hit-tests itself later this
        # same frame; the settings panel's own note says why resolving
        # it here first would dismiss the panel on the frame a control
        # was clicked. Outside the panel is a click-away.
        return if in_theme_panel?(mx, my)
        @actions["escape"].call
      end

      # One spelling of the indexed action name, so the swatch that
      # builds it and `#build_actions`, which registers sixteen of them,
      # cannot drift -- the same reason `.spell_suggest_action` exists.
      def self.theme_slot_action(index : Int32) : String
        "theme-slot:#{index}"
      end

      private def in_theme_panel?(px : Int32, py : Int32) : Bool
        x, y, w, h = theme_panel_bounds
        px >= x && px < x + w && py >= y && py < y + h
      end

      # How tall the colour picker is this frame, or 0 when it has
      # stepped aside (#265, option B on the burl note "265 -- the theme
      # editor at the 500x300 minimum window", Paul 2026-09-26).
      #
      # **The picker is the one row that gives.** Every other row is a
      # fixed height of text or a fixed grid, and raygui's colour picker
      # takes whatever rectangle it is handed, so it takes what the
      # budget leaves below its row at the panel's anchored y, up to its
      # full `THEME_PICKER_H`: 42 at every window with no strip but the
      # smallest (64 before the inks row, 76 before the Behaviour toggle). Under
      # `THEME_PICKER_MIN_H` it is not drawn at all, and the slot is still
      # editable by the hex field and Ctrl+arrows -- that is 500x300 with
      # no strip (26px of room since the controls row), under the guidance
      # offer (20px since the inks row; 42 before it) and under the search
      # drawer.
      #
      # Shrink first, then slide: measured at `THEME_PANEL_Y` rather
      # than at wherever `#theme_panel_y` ends up, so the panel keeps its
      # place while the picker can give, and only a panel with nothing
      # left to give moves. Which is also what makes this well-defined:
      # `#theme_panel_y` reads the height this decides, and nothing here
      # reads `#theme_panel_y`.
      def theme_picker_h : Int32
        room = overlay_budget.content_h - THEME_PANEL_Y - THEME_ROW_PICKER - THEME_PANEL_TAIL
        return 0 if room < THEME_PICKER_MIN_H
        {room, THEME_PICKER_H}.min
      end

      private def theme_panel_h : Int32
        picker = theme_picker_h
        return THEME_ROW_PICKER + picker + THEME_PANEL_TAIL unless picker.zero?
        theme_inks_row? ? THEME_PANEL_NO_PICKER_H : THEME_PANEL_NO_PICKER_H - THEME_INK_ROW_H
      end

      # Whether the inks and controls rows (plan 1857, theme items 5c and
      # 5b) are drawn. They are, unless even the panel with its picker
      # stepped aside cannot fit the content area: 500x300 under the search
      # drawer, 174px of content against 218. Then both rows step aside
      # together, as the picker does, and the rows under them move up by
      # their height, so the panel is the 174px it was before them. An ink selected by Ctrl+arrows is still named
      # by the caption and edited by the hex field, as a slot is once its
      # picker has gone.
      def theme_inks_row? : Bool
        overlay_budget.content_h >= THEME_PANEL_NO_PICKER_H
      end

      # A row under the swatches, `offset` from the panel's top, moved up
      # when the inks row has stepped aside.
      private def theme_row(offset : Int32) : Int32
        theme_inks_row? ? offset : offset - THEME_INK_ROW_H
      end

      # Where the panel's top edge is this frame. `THEME_PANEL_Y`
      # whenever the panel fits under it, which is every frame the
      # picker is drawn at all, so the only frames that move are the ones
      # where it has stepped aside. Every row below is an offset from
      # this, for the reason `THEME_ROW_*` gives.
      def theme_panel_y : Int32
        overlay_budget.top_for(THEME_PANEL_Y, theme_panel_h)
      end

      # Every pixel the panel can be responsible for. Nothing overhangs
      # it -- there is no dropdown here -- so unlike
      # `#settings_panel_bounds` this is just the box, and
      # `#modal_overlay_bounds` uses it for the manifest's occlusion
      # bookkeeping: a tree row underneath really is covered.
      def theme_panel_bounds : Tuple(Int32, Int32, Int32, Int32)
        {THEME_PANEL_X, theme_panel_y, THEME_PANEL_W, theme_panel_h}
      end

      # Which row swatch `index` sits on, and which column. The grid's
      # whole geometry, in one place, because three things read it: the
      # drawing, the hit test, and the up/down keys.
      #
      # Not `index // 8`, which is what it was until #173 and which
      # would put `burl00` alone on a third row. The ramp is the first
      # eight and everything after it -- the eight accents *and* the
      # burl slot -- is the second row, so the second row is nine wide.
      # See `THEME_SWATCH_W` for why the rows are uneven rather than the
      # panel being taller. The third row is the three inks, from index
      # `Theme::SLOT_COUNT` (plan 1857, theme item 5c), and the fourth the
      # three control colors after them (item 5b).
      def self.theme_swatch_cell(index : Int32) : Tuple(Int32, Int32)
        if index >= Theme::SLOT_COUNT
          ink = index - Theme::SLOT_COUNT
          return ink < Theme::INK_ROW ? {2, ink} : {3, ink - Theme::INK_ROW}
        end
        index < THEME_SWATCH_ROW ? {0, index} : {1, index - THEME_SWATCH_ROW}
      end

      # Where each row starts, and how long it is: the ramp, the accents
      # with `burl00`, the inks, the control colors.
      THEME_SWATCH_ROWS = { {0, THEME_SWATCH_ROW},
                           {THEME_SWATCH_ROW, Theme::SLOT_COUNT - THEME_SWATCH_ROW},
                           {Theme::SLOT_COUNT, Theme::INK_ROW},
                           {Theme::SLOT_COUNT + Theme::INK_ROW, Theme::INK_COUNT - Theme::INK_ROW} }

      # Where swatch `index` is drawn. The single source of truth for
      # it, read by the drawing and by the hit test.
      def theme_swatch_bounds(index : Int32) : Tuple(Int32, Int32, Int32, Int32)
        row, col = App.theme_swatch_cell(index)
        {THEME_PANEL_X + THEME_PAD + col * (THEME_SWATCH_W + THEME_SWATCH_GAP),
         theme_panel_y + THEME_ROW_SWATCH + row * (THEME_SWATCH_H + THEME_SWATCH_GAP),
         THEME_SWATCH_W, THEME_SWATCH_H}
      end

      private def theme_swatch_at(px : Int32, py : Int32) : Int32?
        (0...(theme_inks_row? ? Theme::EDITOR_COUNT : Theme::SLOT_COUNT)).find do |i|
          x, y, w, h = theme_swatch_bounds(i)
          px >= x && px < x + w && py >= y && py < y + h
        end
      end

      # The swatch in the same column of the row `step` rows down (-1 is
      # up) -- what Down and Up resolve to. The rows wrap, as they did
      # when there were two and both keys meant "the other row".
      #
      # A row shorter than the column lands on its last swatch instead of
      # nowhere: `burl00` (the ninth accent) goes up to `base07`, and any
      # accent past the third goes down to `burl03`. Clamping rather than
      # refusing to move: a key that silently does nothing on some
      # swatches reads as a broken keyboard.
      def self.theme_swatch_row_step(index : Int32, step : Int32) : Int32
        row, col = theme_swatch_cell(index)
        start, size = THEME_SWATCH_ROWS[(row + step) % THEME_SWATCH_ROWS.size]
        start + col.clamp(0, size - 1)
      end

      private def theme_button_bounds(slot : Bool) : Raylib::Rectangle
        x = THEME_PANEL_X + THEME_PAD + THEME_FIELD_W + 6
        x += THEME_BUTTON_W + 4 unless slot
        Raylib::Rectangle.new(
          x: x.to_f32,
          y: (theme_panel_y + theme_row(THEME_ROW_FIELD)).to_f32,
          width: THEME_BUTTON_W.to_f32,
          height: THEME_FIELD_H.to_f32)
      end

      # What the contrast row says about the selected slot: the ratio,
      # and a word for it.
      #
      # **Three answers rather than two**, and `theme.cr`'s two
      # thresholds are why -- see `Theme::MIN_CONTRAST` for the long
      # version. Below 3:1 the glyphs genuinely vanish and that is worth
      # interrupting somebody over; between 3 and 4.5 is where several
      # schemes people like live *by design*, and calling that broken
      # would be the editor arguing with them. A slot burl draws nothing
      # with gets neither, because a contrast reading for a colour that
      # cannot appear on screen is a number about nothing.
      def theme_contrast_text : String
        theme = Palette.current
        # An ink says first whether the scheme sets it or it follows
        # base05, base08 or base09, then reads against the page like any
        # ink (plan 1857, theme item 5c, A).
        if ink = theme_ink_index
          return theme_control_contrast_text(theme, ink) if ink >= Theme::INK_ROW
          state = theme.stored_ink(ink) ? "set" : "derived"
          ratio = theme.ink_contrast(ink)
          return "#{state} -- #{"%.1f" % ratio}:1 against base00 -- #{theme_contrast_verdict(ratio)}"
        end
        role = Theme.slot_words(@theme_slot)
        return "the page itself" if @theme_slot == 0
        return "burl draws nothing with this slot" unless role
        ratio = theme.slot_contrast(@theme_slot) || 1.0
        verdict = theme_contrast_verdict(ratio)
        # A fill (base01 under buttons and chips, base02 under the
        # selection) is measured by the text on it, as `Theme#slot_contrast`
        # does, and says so (plan 1857, theme items 5a and 5d, A).
        return "text on it #{"%.1f" % ratio}:1 -- #{verdict}" if Theme.fill_slot?(@theme_slot)
        "#{"%.1f" % ratio}:1 against base00 -- #{verdict}"
      end

      # A control color's contrast line, as REVIEW 2356's option B frames
      # word it: the fill is measured by the text on it, the text against
      # the fill (`burl04`), and the outline against the page.
      private def theme_control_contrast_text(theme : Theme, ink : Int32) : String
        ratio = theme.ink_contrast(ink)
        figure = "#{"%.1f" % ratio}:1"
        verdict = theme_contrast_verdict(ratio)
        case ink - Theme::INK_ROW
        when 0 then "text on it #{figure} -- #{verdict}"
        when 1 then "#{figure} against base00 -- #{verdict}"
        else        "#{figure} against burl04 -- #{verdict}"
        end
      end

      private def theme_contrast_verdict(ratio : Float64) : String
        if ratio < Theme::LOW_CONTRAST
          "unreadable on this page"
        elsif ratio < Theme::MIN_CONTRAST
          "low"
        else
          "ok"
        end
      end

      # The selected swatch's contrast, slot or ink, or nil for one burl
      # draws nothing with. What the contrast line warns by.
      private def theme_selected_contrast : Float64?
        if ink = theme_ink_index
          Palette.current.ink_contrast(ink)
        else
          Palette.current.slot_contrast(@theme_slot)
        end
      end

      # The selected slot's name and the role that reads it.
      def theme_caption_text : String
        name = Theme.editor_name(@theme_slot)
        role = Theme.slot_words(@theme_slot)
        role ? "#{name}   #{role}" : "#{name}   (unused)"
      end

      # The panel. Drawn and updated together for the controls raygui
      # owns, which is what an immediate-mode control is -- see
      # `#draw_settings_panel`'s note, which this follows exactly.
      private def draw_theme_editor : Nil
        px, py, pw, ph = theme_panel_bounds
        Raylib.draw_rectangle(px, py, pw, ph, Palette.background)
        draw_thin_outline(px, py, pw, ph, Chrome.border)
        record_thin_outline("panel.theme_editor.border", px, py, pw, ph)

        # raygui sizes its own control text from a global style property
        # rather than from the font it was handed, so the two buttons
        # would render in raygui's 10px default beside 16px labels
        # without this. Set per draw for the reason
        # `#draw_settings_panel` sets it per draw: the value can change
        # between any two frames.
        Raygui.set_style(Raygui::Control::Default.value,
          Raygui::DefaultProperty::TextSize.value, MENU_FONT_SIZE)

        # Everything raygui owns stays inert until the button that
        # opened this panel is released -- see `#open_theme_editor!` for
        # the bug that is, and for why it is a held-button check rather
        # than a frame count. `Raygui.lock` is raygui's own answer here,
        # the same one `#draw_settings_panel` uses for an open dropdown,
        # and it is checked by every control's update block.
        #
        # Held in a local rather than re-read at the unlock, exactly as
        # the settings panel does: the flag is cleared on the frame the
        # button comes up, so re-reading it there would skip the unlock
        # and leave raygui locked for the rest of the session.
        swallow = @theme_press_swallowed
        @theme_press_swallowed = false unless Raylib::MouseButton::Left.down?
        Raygui.lock if swallow

        theme = Palette.current
        inner_x = px + THEME_PAD
        inner_w = pw - 2 * THEME_PAD

        draw_text(theme.name, inner_x, py + THEME_ROW_NAME, MENU_FONT_SIZE, Chrome.ink)
        # The attribution, truncated to the panel rather than wrapped.
        # It is here because `theme.cr` put `author`/`licence` on the
        # struct for exactly this: a derived scheme that loses its
        # credit on the way through an editor is the failure that was
        # worth designing out, and a credit nobody can see is the same
        # failure with extra steps.
        credit = Footer.truncate("#{theme.author} -- #{theme.licence}", inner_w) do |s|
          measure_text(s, FOOTER_FONT_SIZE)
        end
        draw_text(credit, inner_x, py + THEME_ROW_CREDIT, FOOTER_FONT_SIZE, Chrome.hint)

        draw_theme_tabs
        if theme_behaviour_page?
          draw_theme_behaviour_page(theme)
          Raygui.unlock if swallow
          return
        end

        draw_theme_swatches(theme)

        # The caption, and the panel's one key hint sharing its row
        # (#259). The hint is measured first and the caption truncated
        # against what is left, so the two cannot overlap for any slot
        # name -- `THEME_KEY_HINT` argues why this row and why it is
        # this short. Drawn in the credit line's grey at the credit
        # line's size, two pixels lower so the two baselines agree
        # rather than the two tops: it is a note about the panel, not a
        # second caption.
        hint_w = measure_text(THEME_KEY_HINT, FOOTER_FONT_SIZE)
        caption = Footer.truncate(theme_caption_text, inner_w - hint_w - THEME_HINT_GAP) do |s|
          measure_text(s, MENU_FONT_SIZE)
        end
        draw_text(caption, inner_x, py + theme_row(THEME_ROW_CAPTION),
          MENU_FONT_SIZE, Chrome.ink)
        draw_text(THEME_KEY_HINT, inner_x + inner_w - hint_w,
          py + theme_row(THEME_ROW_CAPTION) + MENU_FONT_SIZE - FOOTER_FONT_SIZE,
          FOOTER_FONT_SIZE, Chrome.hint)
        # The one line in this panel that changes colour to make its
        # point: an unreadable slot is reported in a colour that is
        # itself readable, which is the whole joke and also the reason
        # `Raylib::MAROON` is hardcoded here rather than taken from the
        # palette. A warning drawn in a scheme the user is in the middle
        # of breaking is a warning that can be broken.
        ratio = theme_selected_contrast
        warn = ratio && ratio < Theme::LOW_CONTRAST
        draw_text(theme_contrast_text, inner_x, py + theme_row(THEME_ROW_CONTRAST),
          FOOTER_FONT_SIZE, warn ? Raylib::MAROON : Chrome.hint)

        draw_theme_hex_field
        draw_theme_buttons
        draw_theme_picker(theme)

        Raygui.unlock if swallow
      end

      # Seventeen swatches, each filled with its slot and outlined; the
      # selected one gets a heavier frame.
      #
      # A slot burl reads nothing from is drawn with a diagonal through
      # it rather than left looking like the twelve that do something.
      # `Theme::SLOT_ROLES`' own comment says why that is worth a line
      # of drawing: two of the seventeen (base02 and base06) cannot
      # appear on screen at all, and a swatch that does not say so is
      # ten minutes of somebody's afternoon. The three the chrome reads
      # (`Theme::CHROME_SLOTS`) are not struck.
      #
      # Then the third row: burl's three inks, each the color it draws
      # with, and their label to the right (plan 1857, theme item 5c, A),
      # and the fourth: the three control colors, labeled the same way
      # (item 5b; REVIEW 2356 item 1, B).
      private def draw_theme_swatches(theme : Theme) : Nil
        inks = theme_inks_row?
        if inks
          {Theme::SLOT_COUNT + Theme::INK_ROW - 1 => THEME_INK_LABEL,
           Theme::EDITOR_COUNT - 1                => THEME_CONTROL_LABEL}.each do |last, label|
            lx, ly, _, _ = theme_swatch_bounds(last)
            draw_text(label, lx + THEME_SWATCH_W + 5, ly + 2, FOOTER_FONT_SIZE, Chrome.hint)
          end
        end
        (inks ? Theme::EDITOR_COUNT : Theme::SLOT_COUNT).times do |i|
          x, y, w, h = theme_swatch_bounds(i)
          c = theme.editor_color(i)
          Raylib.draw_rectangle(x, y, w, h, Raylib::Color.new(r: c.r, g: c.g, b: c.b, a: 255_u8))
          draw_thin_diagonal(x, y, w, h, Chrome.border_quiet) unless Theme.slot_words(i)
          if i == @theme_slot
            draw_thin_outline(x - 1, y - 1, w + 2, h + 2, Chrome.ink)
            draw_thin_outline(x, y, w, h, Chrome.ink)
          else
            draw_thin_outline(x, y, w, h, Chrome.border_quiet)
          end
        end
      end

      # The hex field: a border, the text, a caret. Hand-drawn for the
      # reason this file's header gives at length -- the same one
      # `#draw_find_field` and `#draw_rename_field` give, and it is
      # drawn the way they are, from their constants, rather than
      # inventing a third look for a text field.
      private def draw_theme_hex_field : Nil
        x = THEME_PANEL_X + THEME_PAD
        y = theme_panel_y + theme_row(THEME_ROW_FIELD)
        Raylib.draw_rectangle(x, y, THEME_FIELD_W, THEME_FIELD_H, RENAME_FIELD_BG)
        draw_thin_outline(x, y, THEME_FIELD_W, THEME_FIELD_H, find_border_color)
        text_y = y + (THEME_FIELD_H - MENU_FONT_SIZE) // 2
        draw_boxed_line_edit(@theme_hex_field, "panel.theme_editor.hex_field", {x, y, THEME_FIELD_W, THEME_FIELD_H},
          x + 4, text_y, MENU_FONT_SIZE)
      end

      # The two resets. `Raygui.button` rather than a hand-drawn box for
      # the reason the footer's menu trigger already is one: a button is
      # the most stock control raygui has, it reports a plain click, and
      # burl has nothing to say about how a button should look. What
      # burl keeps is the *dispatch* -- both of these resolve a name in
      # `@actions`, so the render harness can reach them (ADR-0018).
      private def draw_theme_buttons : Nil
        theme_button_clicked(theme_button_bounds(true), "Reset slot", "theme-slot-reset")
        theme_button_clicked(theme_button_bounds(false), "Reset all", "theme-reset-all")
      end

      private def theme_button_clicked(bounds : Raylib::Rectangle, label : String, action : String) : Nil
        return if Raygui.button(bounds, label).zero?
        unless act = @actions[action]?
          raise "burl: theme editor button #{action.inspect} has no matching action"
        end
        act.call
      end

      # raygui's saturation/value square and hue bar, reading and
      # writing the selected slot.
      #
      # Read back and compared rather than trusting the return value,
      # which is the same shape `GuiCheckBox` forced on the settings
      # panel and for the same reason: `GuiColorPicker` reports "a
      # control was interacted with", not "the colour changed", and
      # `#set_theme_slot!` is a no-op when they are equal anyway.
      #
      # The hex field is rewritten from the picked colour rather than
      # left alone. They are two views of one value and the field is the
      # one somebody types into, so a field still showing the old hex
      # after a drag would apply it back on the next keystroke -- which
      # is the field-and-swatch hazard `#select_theme_slot!` is about,
      # arriving from the other direction.
      #
      # Not drawn at all when `#theme_picker_h` has stepped it aside, and
      # that is the whole of its absence: raygui's controls hit-test
      # themselves inside the call, so a picker that is not called has
      # no rectangle a press could land in (#265).
      private def draw_theme_picker(theme : Theme) : Nil
        picker_h = theme_picker_h
        return if picker_h.zero?
        c = theme.editor_color(@theme_slot)
        colour = Raylib::Color.new(r: c.r, g: c.g, b: c.b, a: 255_u8)
        bounds = Raylib::Rectangle.new(
          x: (THEME_PANEL_X + THEME_PAD + THEME_PICKER_INSET).to_f32,
          y: (theme_panel_y + theme_row(THEME_ROW_PICKER)).to_f32,
          width: THEME_PICKER_W.to_f32,
          height: picker_h.to_f32)
        Raygui.color_picker(bounds, Pointer(LibC::Char).null, pointerof(colour))
        picked = Theme::RGB.new(colour.r, colour.g, colour.b)
        return if picked == c
        set_theme_slot!(@theme_slot, picked)
        @theme_hex_field.set(picked.to_hex)
      end
    end
  end
end
