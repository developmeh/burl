require "./keymap"

module Burl
  module Keys
    # The text fields' rows (plan 1501 slice 2c2): the dialogs' shared field
    # router, the four inline fields that open in the reading view, and
    # Search's chip Backspace; and the merge editor's Resolution pane (2c3).
    module DefaultRows
      def self.fields(rows : Array(Binding)) : Nil
        text_field(rows)
        inline_fields(rows)
        search_chip(rows)
        merge_editor(rows)
      end

      # `App#update_text_field_keys` and `#update_text_field_accel`, the
      # router every dialog with a text field calls (`App#focused_field`).
      # The motions ignore Accel: the Tasks view's query field calls them
      # with Accel held as well as up. Shift selects.
      private def self.text_field(rows)
        r = Trigger::Repeat
        p = Trigger::Press
        c = Chain::TextFieldKeys
        row rows, c, 0, Key::Left, "field-left", N, A | L, r
        row rows, c, 0, Key::Left, "field-select-left", S, A | L, r
        row rows, c, 1, Key::Right, "field-right", N, A | L, r
        row rows, c, 1, Key::Right, "field-select-right", S, A | L, r
        row rows, c, 2, Key::Home, "field-home", N, A | L, p
        row rows, c, 2, Key::Home, "field-select-home", S, A | L, p
        row rows, c, 3, Key::End, "field-end", N, A | L, p
        row rows, c, 3, Key::End, "field-select-end", S, A | L, p
        row rows, c, 4, Key::Backspace, "field-backspace", N, ANY, r
        row rows, c, 5, Key::Delete, "field-delete", N, ANY, r

        # Every caller holds Accel. One arm: the first word move ends it, as
        # the old early returns did, and only where the field moves by word
        # (`App#field_word_motion?`; the theme editor's hex field does not).
        c = Chain::TextFieldWord
        row rows, c, 0, Key::Left, "word-left", A, L, r
        row rows, c, 0, Key::Left, "select-word-left", A | S, L, r
        row rows, c, 0, Key::Right, "word-right", A, L, r
        row rows, c, 0, Key::Right, "select-word-right", A | S, L, r

        # The clipboard and select-all, one `elsif`.
        c = Chain::TextFieldClip
        row rows, c, 0, Key::A, "field-select-all", A, S | L
        row rows, c, 0, Key::C, "copy", A, S | L
        row rows, c, 0, Key::X, "cut", A, S | L
        row rows, c, 0, Key::V, "paste", A, S | L
      end

      # The four fields that open inside the reading view: a table cell, a
      # question's short-answer field, a table's filter and a board's lane
      # name. One family of actions, `inline-*`, acting on whichever field
      # has the keys (`App#inline_field`), so the bindings view lists them
      # once. Each field answers only the rows it always did: a lane name
      # has no Home or End, and only a question's field moves by row; the
      # app drops the others before their key is read.
      private def self.inline_fields(rows)
        r = Trigger::Repeat
        p = Trigger::Press

        # With Accel held: paste, a word move (a cell and a question), and
        # a question's Accel+Z and Accel+Y, which are taken and do nothing
        # so the note's own undo does not run under a field. One arm: the
        # first row ends the frame.
        c = Chain::InlineAccel
        row rows, c, 0, Key::V, "inline-paste", A, S | L
        row rows, c, 0, Key::Left, "word-left", A, L, r
        row rows, c, 0, Key::Left, "select-word-left", A | S, L, r
        row rows, c, 0, Key::Right, "word-right", A, L, r
        row rows, c, 0, Key::Right, "select-word-right", A | S, L, r
        row rows, c, 0, Key::Z, "direct-inline-swallow", A, S | L
        row rows, c, 0, Key::Y, "direct-inline-swallow", A, S | L

        # With Accel up, each ending the frame: Escape cancels, Enter commits
        # (a filter closes on either), and Tab steps a table cell.
        c = Chain::InlineCommit
        row rows, c, 0, Key::Escape, "inline-cancel", N, S | L
        row rows, c, 0, Key::Enter, "inline-commit", N, S | L
        row rows, c, 0, Key::Tab, "inline-next", N, L
        row rows, c, 0, Key::Tab, "inline-prev", S, L

        # The motions and deletions, independent `if`s, Shift extending.
        c = Chain::InlineMotion
        row rows, c, 0, Key::Left, "inline-left", N, L, r
        row rows, c, 0, Key::Left, "inline-extend-left", S, L, r
        row rows, c, 1, Key::Right, "inline-right", N, L, r
        row rows, c, 1, Key::Right, "inline-extend-right", S, L, r
        row rows, c, 2, Key::Up, "inline-up", N, L, r
        row rows, c, 2, Key::Up, "inline-extend-up", S, L, r
        row rows, c, 3, Key::Down, "inline-down", N, L, r
        row rows, c, 3, Key::Down, "inline-extend-down", S, L, r
        row rows, c, 4, Key::Home, "inline-home", N, L, p
        row rows, c, 4, Key::Home, "inline-extend-home", S, L, p
        row rows, c, 5, Key::End, "inline-end", N, L, p
        row rows, c, 5, Key::End, "inline-extend-end", S, L, p
        row rows, c, 6, Key::Backspace, "inline-delete-backward", N, S | L, r
        row rows, c, 7, Key::Delete, "inline-delete-forward", N, S | L, r
      end

      # Search, with Accel up: Backspace in an empty scope or filter field
      # removes the last chip or tag instead of a character. When there is
      # none to remove, the row declines and the field router has the key.
      private def self.search_chip(rows)
        row rows, Chain::SearchChip, 0, Key::Backspace, "search-drop-last", N, S | L, Trigger::Repeat
      end

      # The merge editor's Resolution pane (slice 2c3), `App#merge_editor_keys`.
      # Its keys share the editors' names (`editor-*`, `word-left`,
      # `newline`, the clipboard), so the bindings view lists each once;
      # the actions act on the pane in this mode. Where the pane differs
      # from the body editor, the rows say so:
      # - No Alt+Left: Alt is ignored throughout, so Alt+Left moves left.
      # - Every Enter is a newline, Accel+Enter too: nothing here follows.
      # - The motions are independent `if`s, one arm each, polled every
      #   frame whatever is held, as before.
      private def self.merge_editor(rows)
        r = Trigger::Repeat
        p = Trigger::Press
        c = Chain::MergeEditorMotion
        row rows, c, 0, Key::Left, "word-left", A, L, r
        row rows, c, 0, Key::Left, "select-word-left", A | S, L, r
        row rows, c, 0, Key::Left, "editor-left", N, L, r
        row rows, c, 0, Key::Left, "editor-extend-left", S, L, r
        row rows, c, 1, Key::Right, "word-right", A, L, r
        row rows, c, 1, Key::Right, "select-word-right", A | S, L, r
        row rows, c, 1, Key::Right, "editor-right", N, L, r
        row rows, c, 1, Key::Right, "editor-extend-right", S, L, r
        row rows, c, 2, Key::Up, "editor-up", N, A | L, r
        row rows, c, 2, Key::Up, "editor-extend-up", S, A | L, r
        row rows, c, 3, Key::Down, "editor-down", N, A | L, r
        row rows, c, 3, Key::Down, "editor-extend-down", S, A | L, r
        row rows, c, 4, Key::Home, "editor-home", N, A | L, p
        row rows, c, 4, Key::Home, "editor-extend-home", S, A | L, p
        row rows, c, 5, Key::End, "editor-end", N, A | L, p
        row rows, c, 5, Key::End, "editor-extend-end", S, A | L, p
        row rows, c, 6, Key::Enter, "newline", N, ANY, p
        row rows, c, 7, Key::Backspace, "editor-delete-backward", N, ANY, r
        row rows, c, 8, Key::Delete, "editor-delete-forward", N, ANY, r

        # With Accel held, one `elsif`. Only Z reads Shift.
        c = Chain::MergeEditorChords
        row rows, c, 0, Key::Z, "editor-undo", A, L
        row rows, c, 0, Key::Z, "editor-redo", A | S, L
        row rows, c, 0, Key::Y, "editor-redo", A, S | L
        row rows, c, 0, Key::A, "select-all", A, S | L
        row rows, c, 0, Key::C, "copy", A, S | L
        row rows, c, 0, Key::X, "cut", A, S | L
        row rows, c, 0, Key::V, "paste", A, S | L
      end
    end
  end
end
