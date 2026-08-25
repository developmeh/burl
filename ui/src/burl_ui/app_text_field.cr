require "raylib-widgets/line_edit"
require "./app"

module Burl
  module UI
    # The editing model burl's hand-built text fields share (#188).
    #
    # ## Why there are hand-built text fields at all
    #
    # `Raygui.text_box` reads the keyboard *inside its own draw call*.
    # Every step of a `BURL_UI_SCRIPT` scenario runs before the first
    # frame, so raygui never sees one: a raygui field is invisible to
    # the render harness by construction, and #166 found that the hard
    # way when its hex field worked from a scripted `type:` and from
    # nothing else. That decision is unchanged and is not what this
    # file is about. Typing routes through `App#type_char` instead,
    # which is why `type:hello` is a scenario step.
    #
    # What those fields were *given* was an editing model of one verb.
    # Each kept its own `String` and appended to it, so Backspace at
    # the end was the whole of it: type twenty characters, spot the
    # typo in the third, and the only fix was deleting seventeen you
    # meant to keep. This file is the other half -- one
    # `RaylibWidgets::LineEdit` per field, one router that says which
    # one has the keyboard, and one set of key bindings over the
    # router, so the three fields cannot drift into three different
    # editing behaviours (which is worse than three that are all
    # limited in the same way).
    #
    # ## The seam, and the fourth caller
    #
    # `#focused_field` is the whole of it. A new field is a `LineEdit`
    # ivar, one `when` arm here, and its own drawing; every binding,
    # every action-table entry and the render manifest's `text_field`
    # object follow from the arm without being touched. #248's filename
    # field for the file browser is that fourth caller and is why the
    # router exists rather than three copies of the same six lines --
    # landing a field there first would have bought a fourth copy of
    # the thing this ticket exists to delete.
    #
    # It is the same shape `App#type_char` (app_body.cr) and
    # `#paste_from_clipboard!` already have, and for the identical
    # reason both of those give: a gesture whose only variable is which
    # surface owns the caret is one verb, not one verb per surface.
    #
    # ## What is bound, and what is deliberately not
    #
    # Left/Right/Home/End move the caret, Shift+them extend a
    # selection, Backspace and Delete cut either side of it, and
    # Ctrl+A/C/X/V select, copy, cut and paste. **Word-wise movement is
    # not here.** No text surface in burl has it -- not the body
    # editor, which is a full `TextEditor` over multi-paragraph prose
    # -- so binding Ctrl+Left/Right in a seven-character hex field
    # would make the smallest fields in the app more capable than the
    # editor. It is one decision across every surface or none, and it
    # is #258, which also has to answer the theme editor's arrows below
    # before it can bind anything.
    #
    # The bindings themselves are what no render scenario can check:
    # `BURL_UI_SCRIPT` dispatches into `App#build_actions` and never
    # touches raylib's keyboard pipeline, so a wrong chord here is
    # structurally invisible to the harness (#150 says so in its own
    # ticket). The *operations* are named actions precisely so the
    # harness can still reach them; the chords were driven by hand with
    # xdotool against the real binary, which is the only thing that
    # ever could have checked them.
    class App
      # Which field owns the keyboard this frame, or `nil` for a mode
      # that has no hand-built field in it.
      #
      # Deliberately not "the field the mouse is over" or a focus flag:
      # each of these modes exists *because* a field is up, so the mode
      # already answers the question and a second answer could disagree
      # with it. `Mode::EditBody`'s body pane and `Mode::MergeEditor`'s
      # resolution pane are `TextEditor`s and are not fields in this
      # sense -- they have their own richer bindings, and routing them
      # through here would quietly take Ctrl+Z away from them.
      private def focused_field : RaylibWidgets::LineEdit?
        case @mode
        when Mode::Find        then @find_field
        when Mode::Rename      then @rename_field
        when Mode::ThemeEditor then @theme_hex_field
        end
      end

      # The caret and deletion keys, for whichever field has the
      # keyboard. Called from each mode's own `update_*` from inside
      # its "no accelerator held" branch, next to that mode's
      # `GetCharPressed` drain -- a caret motion is not text, and it is
      # not a chord either.
      #
      # `#key_repeated?` rather than `.pressed?` for the four keys a
      # hold is a real gesture on (ticket #32): walking a caret across
      # a title one tap per character is the version of this feature
      # nobody would use, and it is the same reasoning that already
      # gave Backspace its repeat here. Home and End are single
      # destinations, so a repeat would be a no-op after the first.
      #
      # Every one of them dispatches through `@actions` rather than
      # calling the field directly, on `build_actions`' own rule: a
      # binding reachable only by a direct call from here is a binding
      # no render scenario can reach, and so goes unverified.
      private def update_text_field_keys : Nil
        return unless focused_field
        extending = @shift_down.call
        if key_repeated?(Raylib::KeyboardKey::Left)
          @actions[extending ? "field-select-left" : "field-left"].call
        end
        if key_repeated?(Raylib::KeyboardKey::Right)
          @actions[extending ? "field-select-right" : "field-right"].call
        end
        if Raylib::KeyboardKey::Home.pressed?
          @actions[extending ? "field-select-home" : "field-home"].call
        end
        if Raylib::KeyboardKey::End.pressed?
          @actions[extending ? "field-select-end" : "field-end"].call
        end
        @actions["field-backspace"].call if key_repeated?(Raylib::KeyboardKey::Backspace)
        @actions["field-delete"].call if key_repeated?(Raylib::KeyboardKey::Delete)
      end

      # Ctrl/Cmd+A, C, X and V. Called from inside each mode's
      # `@accel_down` branch, which is where that mode's own chords
      # already live.
      #
      # Returns whether it recognised the key, so a caller with chords
      # of its own can tell -- the theme editor has four, and a
      # keystroke belonging to a field should not also move a swatch.
      private def update_text_field_accel : Bool
        return false unless focused_field
        if Raylib::KeyboardKey::A.pressed?
          @actions["field-select-all"].call
        elsif Raylib::KeyboardKey::C.pressed?
          @actions["copy"].call
        elsif Raylib::KeyboardKey::X.pressed?
          @actions["cut"].call
        elsif Raylib::KeyboardKey::V.pressed?
          @actions["paste"].call
        else
          return false
        end
        true
      end

      # --- the verbs the action table names ---------------------------
      #
      # One method per gesture rather than one per field, which is what
      # keeps the table's entries zero-argument *and* stops them
      # multiplying by the number of fields. A mode with no field is a
      # no-op, not an error: a scripted `field-left` in the wrong mode
      # does nothing, exactly as a scripted `"paste"` in the wrong mode
      # already does.

      # A caret motion. Nothing outside the field observes one, so
      # there is nothing to notify -- which is the whole difference
      # between this and `#field_edit` below.
      private def field_move(& : RaylibWidgets::LineEdit -> Nil) : Nil
        return unless field = focused_field
        yield field
      end

      # An edit, and the field's owner has to be told about it. Find
      # re-runs its search on every change to the query -- stated once,
      # here, so that a Delete and a typed character and a cut cannot
      # end up with three different answers about whether the list
      # underneath is still describing the box above it. The theme
      # editor re-applies its hex for the same reason: the swatch and
      # the field are two views of one value.
      #
      # The block answers whether the text actually changed, which is
      # what makes a Backspace at position zero cost nothing.
      private def field_edit(& : RaylibWidgets::LineEdit -> Bool) : Nil
        return unless field = focused_field
        return unless yield field
        case @mode
        when Mode::Find        then refresh_find_results!
        when Mode::ThemeEditor then apply_theme_hex!
        end
      end

      # Ctrl+C / Ctrl+X / Ctrl+A, routed on the mode exactly as
      # `"paste"` is and for the reason that entry's comment gives.
      #
      # The body editor's copy and cut come through here now too. They
      # used to call `TextEditor#copy`/`#cut` directly from
      # `#update_edit_body` while the Ctrl+A and Ctrl+V sitting beside
      # them went through the table -- a split with no argument behind
      # it, which left "copy" as the one clipboard gesture in the app
      # no render scenario could name.
      private def copy_to_clipboard! : Nil
        case @mode
        when Mode::EditBody then @body_editor.copy
        else
          focused_field.try &.copy
        end
      end

      private def cut_to_clipboard! : Nil
        case @mode
        when Mode::EditBody then @body_editor.cut
        else
          field_edit &.cut
        end
      end

      private def select_all_in_focus! : Nil
        case @mode
        when Mode::EditBody then @body_editor.select_all
        else
          focused_field.try &.select_all
        end
      end
    end
  end
end
