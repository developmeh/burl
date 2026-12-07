require "./app"
require "./app_settings_refusal"

module Burl
  module UI
    # Actions behind the settings panel's rows and the theme editor:
    # pinned values, autosave, spellcheck, shader trust, guidance, wrap,
    # theme, reflow, sizes and scroll. One of `#build_actions`' tables;
    # see `app_actions.cr` for how they are merged.
    class App
      private def settings_actions : Hash(String, Proc(Nil))
        verb_table({
          # The keyboard's (and a scenario's) way to every value the
          # panel's raygui controls can set with the mouse. They are not
          # a parallel implementation of those controls: each one calls
          # the very same `set_*!` method the control's own read-back
          # calls (see `#draw_settings_panel`), so "clicked the spinner"
          # and "pressed +" cannot drift apart in what they persist or in
          # what they push into the live autosaver.
          #
          # Zero-argument, like every other entry in this table, which is
          # what decides their shape: stepping verbs rather than setters.
          # A `"wrap-at"` that took a value would need a second dispatch
          # mechanism for exactly one caller.
          "font-increase" => -> { set_font_size!(@settings.font_size + 1) },
          "font-decrease" => -> { set_font_size!(@settings.font_size - 1) },
          # ADR-0040's "This file" section (#49): pin the current
          # effective value for the open file, or unpin it. Zero-argument
          # for the reason above -- the value is what the row shows --
          # and named per key because a scenario cannot manufacture the
          # button click any more than it can a spinner's.
          "pin-font-size"              => -> { pin_for_file!("font_size") },
          "unpin-font-size"            => -> { unpin_for_file!("font_size") },
          "pin-wrap-at"                => -> { pin_for_file!("wrap_at") },
          "unpin-wrap-at"              => -> { unpin_for_file!("wrap_at") },
          "pin-tab-size"               => -> { pin_for_file!("tab_size") },
          "unpin-tab-size"             => -> { unpin_for_file!("tab_size") },
          "pin-theme"                  => -> { pin_for_file!("theme") },
          "unpin-theme"                => -> { unpin_for_file!("theme") },
          "pin-ground-contrast"        => -> { pin_for_file!("ground_contrast") },
          "unpin-ground-contrast"      => -> { unpin_for_file!("ground_contrast") },
          "autosave-interval-increase" => -> {
            set_autosave_interval!(@settings.autosave_interval_seconds + 1)
          },
          "autosave-interval-decrease" => -> {
            set_autosave_interval!(@settings.autosave_interval_seconds - 1)
          },
          "save-on-close-toggle" => -> { set_save_on_close!(!@settings.save_on_close) },
          "spellcheck-toggle"    => -> { set_spellcheck!(!@settings.spellcheck) },
          "keep-place-toggle"    => -> { set_keep_place!(!@settings.keep_place) },
          # Note ids in the tree (#354). The chord and the File-menu row
          # both call this, so they cannot disagree about what is saved.
          "note-ids-toggle"   => -> { set_show_note_ids!(!@settings.show_note_ids) },
          "frame-view-toggle" => -> { toggle_frame_view! },
          # #115's menu entries. `MAX_SPELL_SUGGESTIONS` of them,
          # registered unconditionally, exactly as the recent-files list
          # registers `MAX_RECENT_PATHS` `open-recent:n` entries: the
          # *contents* vary per open, the length does not, and an action
          # table that grew and shrank would be a table nothing could
          # dispatch against by name.
          "spell-learn" => -> { learn_spell_word! },
          # The shader-trust boundary's four verbs (ADR-0023 section 5,
          # ticket #124). In the table rather than called from the
          # strip's two buttons directly, for the reason everything else
          # here is: a security decision reachable only through a mouse
          # press is a security decision no spec and no render scenario
          # can drive, and this is the last surface in the app that
          # should be exercised by a path no user takes.
          #
          # `"untrust-shaders"` had no button and no key when #124 landed
          # -- it was here because a trust boundary whose only door opens
          # one way is not a boundary, and the entry cost a line. Ticket
          # #128 gave it, and `"reoffer-shaders"` beside it, the settings
          # panel's shader row (`app_settings.cr`). `"trust-shaders"` was
          # the strip's alone until review 2045 item 2 A (Paul,
          # 2026-12-01; ADR-0023 section 5, amended) gave it the row's
          # Enable too, always with the warning line under it.
          # `"reoffer-shaders"` no longer has a button there, and stays as
          # an action. See `app_shader_offer.cr`.
          "trust-shaders"        => -> { trust_shaders! },
          "dismiss-shader-offer" => -> { dismiss_shader_offer! },
          "reoffer-shaders"      => -> { reoffer_shaders! },
          "untrust-shaders"      => -> { revoke_shaders! },
          # The strip's "Turn it on" after a crash (plan 411, REVIEW 2247
          # item 4 A); its OK is `dismiss-shader-offer`.
          "turn-on-stopped-shaders" => -> { turn_on_stopped_shaders! },
          # #525's three. Registered unconditionally like every other
          # entry; what is gated is which surface offers them.
          #
          # `accept-guidance` has exactly ONE surface -- the strip -- and
          # that is the point rather than an omission. Paul ruled that
          # expanding the section is how you read it and agreeing is a
          # separate act, and an agreement reachable from two places is
          # one somebody performs without meaning to. It is deliberately
          # NOT bound to a key either: `Enter` on a selected note would
          # accept instructions a model then follows.
          "accept-guidance"        => -> { accept_guidance! },
          "dismiss-guidance-offer" => -> { dismiss_guidance_offer! },
          # #525's `enable` pin, from the settings panel's past-prefs
          # band. The CLI verb stays -- this adds a surface rather than
          # moving one -- and both write the same `FileSettings` row
          # through `#set!`, so the pin goes through the allowlist and
          # moves the merkle root the way every other pin does. That is
          # what makes a disagreement about it drain as an ordinary
          # file-setting conflict, resolved by hand.
          "enable-guidance"  => -> { set_guidance_enabled!(true) },
          "disable-guidance" => -> { set_guidance_enabled!(false) },
          # Plan 430 RECIPE-TIMERS T2: the Settings row that runs this
          # notebook's recipes while burl is closed, as
          # `burl-backend recipes timer on|off` does.
          "recipe-timer-on"  => -> { set_recipe_timer!(true) },
          "recipe-timer-off" => -> { set_recipe_timer!(false) },
          # RECIPE-TIMERS T4: the row's button when the list is set outside burl.
          "recipe-timer-how" => -> { show_recipe_timer_how! },
          # Plan 409 slice 4: S1's row in "This file" turns "what changed
          # since you looked" on and off for the file, and the footer's
          # `changes` chip shows the changes view (F4a, F4b).
          "enable-changes"  => -> { set_changes_enabled!(true) },
          "disable-changes" => -> { set_changes_enabled!(false) },
          "toggle-changes"  => -> { toggle_changes_view! },
          # #525: the box is shown and hidden from the CONTEXT column
          # and from nowhere else (rule 1 of the approved frames). The
          # box header's own toggle was removed with this: one box, one
          # show/hide.
          "toggle-guidance-box" => -> { toggle_guidance_box! },
          # What the strip's first press does. Its own verb rather than
          # the toggle, because it must only ever SHOW: a person
          # pressing "Show to accept" on a visible box would otherwise
          # HIDE it, and their next press -- the one they think is
          # accept -- would be the first one again.
          "show-guidance-box" => -> { show_guidance_box! },
          # #525: entering the guidance editor. Its own verb rather than
          # a second meaning for `edit-body`, because they write to
          # different tables -- and a person who meant one and got the
          # other would put a rule in a note or a note in a rule.
          "edit-guidance" => -> { enter_guidance_editor! },
        })
      end

      private def layout_actions : Hash(String, Proc(Nil))
        verb_table({
          "wrap-at-next" => -> { set_wrap_at_index!(@settings.wrap_at_index + 1) },
          # Text contrast, stepped Off, 3:1, 4.5:1, 7:1 and round (plan 1857 G4).
          "ground-contrast-next"            => -> { set_ground_contrast_index!(@settings.ground_contrast_index + 1) },
          "ground-contrast-dropdown-toggle" => -> { toggle_ground_contrast_dropdown!; nil },
          # #164's scheme picker, in the same stepping-verb shape and
          # here for the same reason every other settings verb is: a
          # render scenario cannot manufacture the click that drives a
          # `GuiDropdownBox`, so this is how a theme gets photographed
          # at all. It is also the only way a *golden* can pick a
          # scheme, which is what keeps the default's 133 frames
          # untouched -- a theme costs one deliberate frame, not 133
          # re-recorded ones.
          "theme-next" => -> { set_theme_index!(@settings.theme_index + 1) },
          # Ticket #158's two verbs and the number the second of them
          # uses (`app_reflow.cr`). Here rather than only on the CONTEXT
          # column's buttons because *this table is the dispatch*: the
          # buttons resolve an action name like everything else, so a
          # scripted step and a click reach the identical code and an
          # input path with no entry here would be invisible to the
          # render harness by construction.
          #
          # The column is a *separate* number from `wrap-at-next` above
          # it, and that adjacency is the whole hazard: `wrap_at` moves
          # where the pane draws its soft wrap and touches nothing, while
          # `reflow-fill` rewrites the buffer. `Settings#fill_columns`
          # keeps them apart and `reflow.cr`'s header says why the fill
          # column does not even default from the view one.
          #
          # Stepping verbs, zero-argument like every other entry -- a
          # `"reflow-columns"` that took a value would need a second
          # dispatch mechanism for exactly one caller, the same call
          # `wrap-at-next` and `find-scope-next` already made.
          "reflow-unwrap"           => -> { reflow_body!(nil) },
          "reflow-fill"             => -> { reflow_body!(@settings.fill_columns_clamped) },
          "reflow-columns-increase" => -> { set_fill_columns!(@settings.fill_columns_clamped + 1) },
          "reflow-columns-decrease" => -> { set_fill_columns!(@settings.fill_columns_clamped - 1) },
          # D5's attachment threshold, in the same stepping-verb shape as
          # the autosave interval above. Here for the same reason all of
          # these are: a render scenario cannot manufacture the click that
          # drives the spinner, so this is how the value path gets
          # photographed at all.
          "attachment-threshold-increase" => -> {
            set_attachment_link_threshold_mb!(@settings.attachment_link_threshold_mb + 1)
          },
          "attachment-threshold-decrease" => -> {
            set_attachment_link_threshold_mb!(@settings.attachment_link_threshold_mb - 1)
          },
          # #187's tab width, in the same stepping-verb shape and here
          # for the same reason: a render scenario cannot manufacture
          # the click that drives the spinner, so this is how the value
          # path gets photographed at all.
          "tab-size-increase" => -> { set_tab_size!(@settings.tab_size_clamped + 1) },
          "tab-size-decrease" => -> { set_tab_size!(@settings.tab_size_clamped - 1) },
          # #324's two frame gates, given a panel row by #330 and the
          # same stepping-verb shape as everything above them.
          #
          # These are also the answer to the third of the four sites
          # #330 had to make agree about a scrolled panel -- and the
          # answer is that this one does not read the offset at all.
          # An action addresses a setting **by name**; only the mouse
          # addresses one by coordinate. So a row that has scrolled off
          # screen is still reachable from here, exactly as it always
          # was, and no amount of scrolling can make one of these write
          # a different preference than the one it names.
          "composite-frames-toggle" => -> { set_composite_frames!(!@settings.composite_frames) },
          "idle-fps-increase"       => -> { set_idle_fps!(@settings.idle_fps + 1) },
          "idle-fps-decrease"       => -> { set_idle_fps!(@settings.idle_fps - 1) },
          "animation-fps-increase"  => -> { set_animation_fps!(@settings.animation_fps + 1) },
          "animation-fps-decrease"  => -> { set_animation_fps!(@settings.animation_fps - 1) },
          # The scroll itself (#330). Here rather than only on the wheel
          # and the bar for the reason every setting verb above is here:
          # a render scenario cannot manufacture a drag, so this is how
          # a *scrolled* panel gets photographed at all -- and it is how
          # the keyboard reaches a row the window is too short to show.
          #
          # Through `#scroll_settings!` rather than the ivar, so all
          # three inputs meet the same clamp: an action that stepped the
          # raw offset would be a fourth opinion about where the end of
          # the form is.
          "settings-scroll-down" => -> { scroll_settings!(1) },
          "settings-scroll-up"   => -> { scroll_settings!(-1) },
          # #261's thumbnail scale, in the same stepping-verb shape as
          # every setting above it, and here for the same reason they
          # are: a render scenario cannot manufacture the click that
          # drives a spinner.
          #
          # These two were the *only* surface until the panel row landed
          # -- `#set_image_scale_percent!` (app_settings.cr) records why
          # it waited on #256 and what closed it -- and they now meet
          # `SETTINGS_ROW_IMAGE_SCALE` at the same committing method the
          # other rows meet theirs at, which is what the entry was
          # written to cost nothing either way.
          #
          # `Settings.image_scale_step` rather than the 1 the verbs above
          # step by, because the range is ninety-one values wide; the
          # panel's spinner steps through the same method (#467).
          "image-scale-increase" => -> {
            set_image_scale_percent!(Settings.image_scale_step(@settings.image_scale_percent_clamped, true))
          },
          "image-scale-decrease" => -> {
            set_image_scale_percent!(Settings.image_scale_step(@settings.image_scale_percent_clamped, false))
          },
          # Not verbs: raygui's half of one arrow press on the panel's
          # spinner, for `"wrap-dropdown-toggle"`'s reason
          # (`app_actions_modes.cr`) -- scripted steps run before the first
          # frame, so raygui never sees a press. Each hands
          # `#take_image_scale_spinner!` what raygui would: the value one
          # up or down, held at the range's ends (#467).
          "image-scale-spinner-right" => -> {
            if @mode == Mode::Settings
              take_image_scale_spinner!((@settings.image_scale_percent_clamped + 1)
                .clamp(Settings::MIN_IMAGE_SCALE_PERCENT, Settings::MAX_IMAGE_SCALE_PERCENT))
            end
            nil
          },
          "image-scale-spinner-left" => -> {
            if @mode == Mode::Settings
              take_image_scale_spinner!((@settings.image_scale_percent_clamped - 1)
                .clamp(Settings::MIN_IMAGE_SCALE_PERCENT, Settings::MAX_IMAGE_SCALE_PERCENT))
            end
            nil
          },

          # --- #166's theme editor ---------------------------------------
          #
          # The door, from the settings panel's "Edit theme..." row and
          # from a scripted step. Everything below it is a verb the
          # panel's own controls also reach, which is the same "no back
          # door" rule the settings rows follow one level down at their
          # `set_*!` methods.
          "theme-editor" => -> { open_theme_editor! },
          # Moving the selection around the swatch grid, in the grid's
          # own geometry: left/right along a row, up/down between the
          # ramp (`base00`-`base07`) and the accents (`base08`-`base0F`,
          # plus `burl00` since #173). Wrapping at both ends, like every
          # other stepping verb in this table -- `theme-next` above wraps
          # through `Settings#set_theme_index!` for the same reason, and
          # a keyboard that stops dead at the last slot would make it
          # reachable only by mouse.
          "theme-slot-next" => -> { select_theme_slot!((@theme_slot + 1) % Theme::SLOT_COUNT) },
          "theme-slot-prev" => -> { select_theme_slot!((@theme_slot + Theme::SLOT_COUNT - 1) % Theme::SLOT_COUNT) },
          # Up and down are still the same call, and that is still the
          # grid rather than a copy-paste: it has exactly two rows, so
          # "the other row" is the only place either key can go. Two
          # names anyway, because the *keys* are two and a scenario
          # naming `theme-slot-down` should not have to know that this
          # particular grid makes them agree.
          #
          # What #173 changed is that "the other row" stopped being
          # `+8 % 16`. The rows are uneven now -- eight and nine -- so
          # the arithmetic lives in `App.theme_swatch_other_row` beside
          # the geometry it is about, which is where the drawing and the
          # hit test already read it from.
          "theme-slot-up"                 => -> { select_theme_slot!(App.theme_swatch_other_row(@theme_slot)) },
          "theme-slot-down"               => -> { select_theme_slot!(App.theme_swatch_other_row(@theme_slot)) },
          "theme-slot-reset"              => -> { reset_theme_slot! },
          "theme-reset-all"               => -> { reset_theme! },
          "theme-page-colours"            => -> { set_theme_page!(0) },
          "theme-page-behaviour"          => -> { set_theme_page!(1) },
          "theme-autohide-tree-toggle"    => -> { toggle_theme_behaviour!("autohide_tree") },
          "theme-autohide-context-toggle" => -> { toggle_theme_behaviour!("autohide_context") },
          "theme-autohide-notes-toggle"   => -> { toggle_theme_behaviour!("autohide_notes") },
        })
      end
    end
  end
end
