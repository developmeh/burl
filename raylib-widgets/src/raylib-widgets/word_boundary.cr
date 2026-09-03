module RaylibWidgets
  # Where a word starts and where it ends, for every text surface in
  # burl at once (its ticket #258).
  #
  # ## Why this is a module and not two methods on each editor
  #
  # `TextEditor` already had half of it: `#word_range_at` and its
  # private `#word_char?` are what Ctrl+D's multi-cursor selection
  # (#99) walks, so "which characters make a word" has been written
  # down and specced here since then. `LineEdit` had none of it, and
  # the body editor had no *motion* over the rule it already owned.
  #
  # Giving each of them its own answer is the failure mode worth naming
  # rather than the duplication: two rules that agree today drift the
  # first time somebody teaches one of them about `-` or `.`, and the
  # symptom is Ctrl+Left stopping in a different place in a note title
  # than in the note's body -- which no test either of them has would
  # catch, because each would still be self-consistent. So there is one
  # rule, in one file, and `TextEditor#word_range_at` now reads it too
  # rather than keeping the private copy it was written with.
  #
  # ## The rule, and what it deliberately is not
  #
  # A word character is alphanumeric or `_`. That is the rule Ctrl+D
  # has used since #99 and nothing here changes it -- this file is a
  # motion over an existing rule, and re-litigating what a word is
  # while also introducing four new key bindings would make a
  # regression in either indistinguishable from a decision about the
  # other.
  #
  # What it means in practice, stated because it is the first thing
  # anybody notices: `foo-bar` is two words and `foo_bar` is one, and a
  # run of punctuation between two words is crossed rather than stopped
  # in. Prose and code both read acceptably under that; `snake_case`
  # identifiers stay whole, which is the case burl's own note bodies
  # are full of.
  #
  # ## Which end each direction lands on
  #
  # Left goes to the **start** of a word, Right to its **end**, each
  # skipping whatever non-word run lies in the way first. That pairing
  # is emacs', VS Code's, Sublime's and GTK's, and it is the one that
  # makes the two keys inverses of each other: Ctrl+Right then
  # Ctrl+Left from inside a word returns the caret to where it started
  # only if both stop at the same kind of boundary, and "both stop at
  # the start of a word" does not -- Ctrl+Right would have to overshoot
  # to the next word's start and Ctrl+Left could never come back.
  #
  # Both saturate rather than wrap: a caret already at index 0 stays
  # there. Line and buffer boundaries are the *caller's* business,
  # because a one-line field has neither and a multi-line editor has
  # both -- see `TextEditor#move_word_left` for the crossing rule it
  # adds on top of this.
  module WordBoundary
    def self.word_char?(ch : Char) : Bool
      ch.alphanumeric? || ch == '_'
    end

    # The index of the start of the word at or before `index`.
    def self.left(text : String, index : Int32) : Int32
      i = index.clamp(0, text.size)
      while i > 0 && !word_char?(text[i - 1])
        i -= 1
      end
      while i > 0 && word_char?(text[i - 1])
        i -= 1
      end
      i
    end

    # The index just past the end of the word at or after `index`.
    def self.right(text : String, index : Int32) : Int32
      i = index.clamp(0, text.size)
      while i < text.size && !word_char?(text[i])
        i += 1
      end
      while i < text.size && word_char?(text[i])
        i += 1
      end
      i
    end
  end
end
