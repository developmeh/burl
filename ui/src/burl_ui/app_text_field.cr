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
    # Ctrl+A/C/X/V select, copy, cut and paste.
    #
    # **Ctrl+Left/Right are here since #258**, and they were not
    # before. What kept them out was never that a field does not want
    # them: it was that no text surface in burl had word movement at
    # all, so binding it in a seven-character hex field first would
    # have made the smallest fields more capable than the body editor.
    # #258 bound it everywhere at once over one
    # `RaylibWidgets::WordBoundary`, which is what makes it a binding
    # here rather than a promotion of these three fields --
    # `#move_word!` below is the router, and `#field_word_motion?` is
    # the one exception it kept.
    #
    # The bindings themselves are what no render scenario can check:
    # `BURL_UI_SCRIPT` dispatches into `App#build_actions` and never
    # touches raylib's keyboard pipeline, so a wrong chord here is
    # structurally invisible to the harness (#150 says so in its own
    # ticket). The *operations* are named actions precisely so the
    # harness can still reach them; the chords were driven by hand with
    # xdotool against the real binary, which is the only thing that
    # ever could have checked them.
    @[Part("window")]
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
        # Ctrl+F's bar has the keyboard over whichever mode it opened in
        # (plan 410 slice 2).
        return @note_find_field if note_find_open?
        # A verb note's VALUES field, in the RUN panel over the tree or the
        # editor (plan 430 slice 4b).
        return @verb_value_field if recipe_verb_value_focused?
        case @mode
        when Mode::Find        then @find_field
        when Mode::Search      then search_focused_field
        when Mode::Rename      then @rename_field
        when Mode::ShaderEdit  then @shader_name_focused ? @shader_name_field : nil
        when Mode::ThemeEditor then @theme_hex_field
        when Mode::KeyBindings then @kb_filter
          # The sender's name box in the proposal pane (MR-TRUST 2b), while
          # Name... is open.
        when Mode::Proposals then @proposal_naming ? @proposal_name_field : nil
          # The fifth (#285): the todo PAIRS editor's field, which is the
          # first field to open *inside* a mode that already has a text
          # surface. `EditBody`'s body pane keeps its own richer bindings
          # (the paragraph above is why), and while the pairs panel is
          # open the field has the keyboard and the body does not --
          # `#update_edit_body` returns before its own key block on the
          # same predicate, so the two cannot both answer a key.
        when Mode::EditBody
          todo_pairs_panel_open? ? @todo_pairs_field : nil
          # The seventh (#507): a saved view's query field in CONTEXT.
          # Conditional for the arm above's reason one step over --
          # `Mode::Tasks` mostly has no field at all, and has one only
          # while a *kept* view is shown and its query row has been
          # clicked into. The transient's query is the drawer's and has
          # no row here.
        when Mode::Tasks
          view_query_focused? ? @view_query_field : nil
          # The fourth caller (#248), and the one this seam was named for.
          # Conditional where the other three are not, because
          # `Mode::FileBrowser` is not one panel's worth of mode: three of
          # its eight purposes pick a file that already exists and have no
          # name to be told, so this is a mode that sometimes has a field
          # and sometimes does not.
          #
          # `nil` for those three is the right answer rather than a
          # convenient one. It is what stops `#update_text_field_keys`
          # claiming Backspace in a panel where Backspace means nothing,
          # and what makes the manifest's `text_field` report a caret of
          # `-1` on an "Open database" frame -- the same "it was not
          # there" convention every other field-shaped key in that object
          # keeps.
        when Mode::FileBrowser
          # Export HTML's Base URL is this mode's second field, and its
          # Links choice a stop with no field (#583, app_export_links.cr).
          if !@browse_purpose.destination? || @browse_focus == BROWSE_FOCUS_LINKS
            nil
          elsif @browse_focus == BROWSE_FOCUS_BASE
            @export_base_field
          else
            @browse_name_field
          end
          # The sixth (#434), and the first to have *two* fields in one
          # mode. A host is an address and a code; neither is guessable
          # from the other, so the router picks by `@pull_focus` and Tab
          # moves it. Every other arm here answers "which field does
          # this mode have"; this one answers "which of this mode's
          # fields has the keyboard", which is the same question one
          # step down and needs no second mechanism.
        when Mode::Serve
          # An open Accept… (PAIRCHECK c5) takes the keyboard for its
          # passphrase, and Pair's check (plan 2583 PF9) for home's word.
          pair_unlock_field || pair_word_field || (@pull_focus == "code" ? @pull_code_field : @pull_url_field)
          # The eighth (#563 S6b), and the second two-field mode, picked
          # by `@tracing_focus` on exactly `Mode::Serve`'s terms above.
          # An address and a filesystem path are as unguessable from each
          # other as an address and a code are.
        when Mode::Tracing
          @tracing_focus == "ca" ? @tracing_ca_field : @tracing_endpoint_field
          # Plan 411 ID1-ROOT: the passphrase on step 1, the name on the last.
        when Mode::Identity
          identity_focused_field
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
      #
      # The rows are `Keys::DefaultRows.text_field`'s TextFieldKeys.
      private def update_text_field_keys : Nil
        return unless focused_field
        dispatch_keys(Keys::Chain::TextFieldKeys) { |row| fire!(row); true }
      end

      # Whether Ctrl+Left/Right in this mode is a word motion in the
      # field, or belongs to whatever else the mode has bound them to
      # (#258).
      #
      # **The theme editor's hex field is the one exception, and it is
      # the field where word movement is worth least.** `#rrggbb` is
      # seven characters with exactly one word in it, so Ctrl+Left there
      # would land on index 1 and Ctrl+Right on 7 -- Home and End, under
      # a second name. The swatch grid's Ctrl+arrows (#188) are the
      # other claimant and they are worth a great deal: seventeen
      # destinations, in a geometry the bare arrows had to give up so
      # this field could have a caret at all.
      #
      # So #258's "one decision across every surface" is honoured in the
      # place it means something -- the body editor, the merge editor's
      # resolution pane, a table cell, the find query, a note title and
      # #248's filename field all move by words -- and the exception is
      # written here rather than left as an absence somebody reads as an
      # oversight. #259 is what it costs: the grid's chord is still
      # undiscoverable, and it is now permanent rather than temporary.
      private def field_word_motion? : Bool
        !!focused_field && @mode != Mode::ThemeEditor
      end

      # Ctrl/Cmd+A, C, X and V, plus Ctrl+Left/Right (#258). Called
      # from inside each mode's `@accel_down` branch, which is where
      # that mode's own chords already live.
      #
      # Returns whether it recognised the key, so a caller with chords
      # of its own can tell -- the theme editor has four, and a
      # keystroke belonging to a field should not also move a swatch.
      #
      # The arrows are `#key_repeated?` while the letters are
      # `.pressed?`, the same split `#update_text_field_keys` makes and
      # for the identical reason: holding Ctrl+Right across a sentence
      # is the gesture, and holding Ctrl+V to paste twenty-five times a
      # second is not.
      #
      # The rows are `Keys::DefaultRows.text_field`'s TextFieldWord and
      # TextFieldClip.
      private def update_text_field_accel : Bool
        if field_word_motion?
          return true if dispatch_keys(Keys::Chain::TextFieldWord) { |row| fire!(row); true }
        end
        return false unless focused_field
        dispatch_keys(Keys::Chain::TextFieldClip) { |row| fire!(row); true }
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
        return note_find_changed! if note_find_open?
        return recipe_verb_value_changed! if recipe_verb_value_focused?
        case @mode
        when Mode::Find        then refresh_find_results!
        when Mode::ThemeEditor then apply_theme_hex!
          # The pairs editor's refusal is about the text that was refused
          # (#285), and this is an edit to that text.
        when Mode::EditBody then @todo_pairs_error = nil
          # #563 S6b, on the theme editor's reasoning exactly: the field
          # and `settings.json` are two views of one value, and the
          # checkbox validates the *setting*. A Backspace that left the
          # setting holding the old path would make the panel's refusal
          # describe a CA file nobody is pointing at any more.
        when Mode::Tracing then commit_tracing_fields!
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
      #
      # The `EditBody` arms ask `#todo_pairs_panel_open?` first (#285):
      # with the pairs editor open the keyboard is in its field, and a
      # Ctrl+A that selected the whole note behind a nine-character
      # field would be the two surfaces answering one key.
      # ## The `Mode::MergeEditor` arms (#455)
      #
      # `#paste_from_clipboard!` has had one since #215 and these three
      # did not, so three of the four clipboard gestures fell through to
      # `focused_field` -- nil in that mode -- and did nothing. Nobody
      # noticed because the chords were not bound in the merge editor
      # either, so the missing arms and the missing binding hid each
      # other: wiring one without the other would have been half a fix
      # that looked whole.
      #
      # **Only the Resolution pane, and that is the stated decision #455
      # asks for rather than an accident of which one got wired.** Mine
      # and Theirs are references -- they are what the person is choosing
      # *between*, they carry no caret, they never call
      # `Scrollbar#follow`, and an edit to one would be an edit to the
      # record of what a side said rather than to the answer. A *copy*
      # out of them would be defensible and is deliberately not offered:
      # it would need a focus notion those two panes do not have, and
      # their text already reaches the answer by the route the pane is
      # built on, which is that the answer is seeded from them.
      private def copy_to_clipboard! : Nil
        if note_find_open?
          @note_find_field.copy
          return
        end
        if recipe_verb_value_focused?
          @verb_value_field.copy
          return
        end
        case @mode
        when Mode::Tree
          # #476: the reading view's selection, as source -- and otherwise
          # whatever field has focus, which is what `Tree` answered before.
          if text = read_selection_source
            RaylibWidgets::Clipboard.write(text)
          else
            focused_field.try &.copy
          end
        when Mode::EditBody
          todo_pairs_panel_open? ? focused_field.try(&.copy) : @body_editor.copy
        when Mode::EditGuidance
          @guidance_editor.copy
        when Mode::EditRemark
          @remark_editor.copy
        when Mode::ShaderEdit
          @shader_name_focused ? @shader_name_field.copy : @shader_editor.copy
        when Mode::MergeEditor
          @merge_editor.try &.resolution.copy
        else
          focused_field.try &.copy
        end
      end

      private def cut_to_clipboard! : Nil
        return field_edit(&.cut) if note_find_open? || recipe_verb_value_focused?
        case @mode
        when Mode::EditBody
          todo_pairs_panel_open? ? field_edit(&.cut) : @body_editor.cut
        when Mode::EditGuidance
          @guidance_editor.cut
        when Mode::EditRemark
          @remark_editor.cut
        when Mode::ShaderEdit
          @shader_name_focused ? field_edit(&.cut) : @shader_editor.cut
        when Mode::MergeEditor
          @merge_editor.try &.resolution.cut
        else
          field_edit &.cut
        end
      end

      private def select_all_in_focus! : Nil
        return @note_find_field.select_all if note_find_open?
        return @verb_value_field.select_all if recipe_verb_value_focused?
        case @mode
        when Mode::EditBody
          todo_pairs_panel_open? ? focused_field.try(&.select_all) : @body_editor.select_all
        when Mode::EditGuidance
          @guidance_editor.select_all
        when Mode::EditRemark
          @remark_editor.select_all
        when Mode::ShaderEdit
          @shader_name_focused ? @shader_name_field.select_all : @shader_editor.select_all
        when Mode::MergeEditor
          @merge_editor.try &.resolution.select_all
        else
          focused_field.try &.select_all
        end
      end

      # Ctrl+Left / Ctrl+Right and their extending halves (#258),
      # wherever the caret is.
      #
      # Routed on the mode rather than bound per surface, which is the
      # shape `#type_char` (app_body.cr) and `#paste_from_clipboard!`
      # already have and for the reason both give: a gesture whose only
      # variable is which surface owns the caret is one verb. It matters
      # more here than for either of those, because #258's whole
      # complaint was that word movement existed nowhere -- six
      # surfaces, and a per-surface binding is six chances for one of
      # them to be forgotten.
      #
      # `Mode::Tree` is the arm that looks wrong and is not:
      # `@table_cell_editor` is non-nil exactly when a table cell holds
      # the caret (#213), and it is nil the rest of the time, so what
      # this says is the same thing `#type_char`'s `Mode::Tree` arm
      # says -- the keyboard goes to the cell when there is one and
      # nowhere otherwise. The tree itself has no caret to move.
      #
      # The five modes with neither a field nor an editor fall through
      # to nothing, exactly as a scripted `"paste"` in the wrong mode
      # already does.
      private def move_word!(left : Bool, extending : Bool) : Nil
        case @mode
        when Mode::EditBody
          if todo_pairs_panel_open?
            field_move { |f| left ? f.move_word_left(extending) : f.move_word_right(extending) }
          else
            left ? @body_editor.move_word_left(extending) : @body_editor.move_word_right(extending)
          end
        when Mode::EditGuidance
          left ? @guidance_editor.move_word_left(extending) : @guidance_editor.move_word_right(extending)
        when Mode::EditRemark
          left ? @remark_editor.move_word_left(extending) : @remark_editor.move_word_right(extending)
        when Mode::ShaderEdit
          if @shader_name_focused
            field_move { |f| left ? f.move_word_left(extending) : f.move_word_right(extending) }
          else
            left ? @shader_editor.move_word_left(extending) : @shader_editor.move_word_right(extending)
          end
        when Mode::MergeEditor
          if res = @merge_editor.try &.resolution
            left ? res.move_word_left(extending) : res.move_word_right(extending)
          end
        when Mode::Tree
          # A table cell, or a question's short-answer field, whichever has
          # the keys (`#update_tree` asks the cell first).
          if cell = @table_cell_editor
            left ? cell.move_word_left(extending) : cell.move_word_right(extending)
          elsif @question_field && (field = @question_field_editor)
            left ? field.move_word_left(extending) : field.move_word_right(extending)
          end
        else
          field_move { |f| left ? f.move_word_left(extending) : f.move_word_right(extending) }
        end
      end
    end
  end
end
