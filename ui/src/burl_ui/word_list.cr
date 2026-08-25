require "./find"

module Burl
  module UI
    # The strings the personal dictionary's panel draws (#252), and
    # nothing that knows what a pixel is.
    #
    # The raylib-free half of `app_dictionary.cr`, on the pattern
    # `find.cr` and `task_list.cr` set: the part that decides *what the
    # words say* is plain functions with a spec beside them, and only
    # the part that places them lives in the file that draws. It is
    # smaller than either of those two because this panel is smaller
    # than either -- there is no query to run and no vocabulary to
    # derive, since `Burl::Dictionary#words` already returns the list
    # sorted for a reader. What is left is four labels, and every one of
    # them is a sentence a person reads and can therefore be wrong in a
    # way a golden would photograph without objecting.
    #
    # ASCII throughout, for `Footer`'s reason: `Fonts.load` rasterises
    # raylib's default ~95 glyphs and anything else draws as a tofu box.
    module WordList
      # `esc  del`, in the shape `find.cr` and `task_list.cr` both use --
      # the way out first, then the verb this panel is for.
      #
      # `del` rather than `delete`: the two gestures the panel has are
      # Escape and Delete, and the header hint is a reminder for
      # somebody already looking at the list, not a tutorial.
      HINT = "esc  del"

      # `DICTIONARY - 7`, the column header where OUTLINE normally is.
      # `Find::SEPARATOR`, so the three panels that take this column
      # cannot drift apart in how they punctuate their own headers.
      def self.header(count : Int32) : String
        "DICTIONARY#{Find::SEPARATOR}#{count}"
      end

      # What the column says when the file has learned nothing.
      #
      # Reachable, and not only by a script: the File menu's row is
      # hidden while the dictionary is empty (`app_file_menu.cr`), but
      # a panel left open while the last word is removed lands here on
      # the very next frame, which is the ordinary way to see it.
      #
      # It names the gesture that fills the list rather than merely
      # reporting the emptiness, because this is the one screen where
      # somebody may not know there *is* a gesture -- the words arrive
      # from a right-click in the body pane, which is nowhere near here.
      #
      # **Short because the column is narrower than it looks and nothing
      # clips it.** The outline column is 372px, and the three modes
      # that replace its contents draw *outside* `app_draw.cr`'s scissor
      # -- that clip belongs to the tree's own branch of the same
      # `if`. So a line too long for the column paints across the
      # divider and into the body pane, which the render harness reads
      # as ink outside a declared region and fails the whole frame for.
      # `#draw_dictionary_rows` truncates this as well, which is the
      # belt to this brace; the length is what keeps the belt from ever
      # having to fire, so the sentence arrives whole.
      def self.empty_text : String
        "no words yet - right-click a misspelling"
      end

      # An armed row's text, in `armed_attachment_label`'s shape and for
      # its reason: the verb goes **first** so that a truncation eats the
      # word rather than the question. This column is narrower than it
      # looks -- `Footer.truncate` is what cuts a row that will not fit
      # -- and `forget some-very-long-w..` still says what the next
      # Delete will do, where the word with the verb cut off would not.
      #
      # `forget`, not `remove`, and the two are not interchangeable here:
      # `remove` is already the CONTEXT column's word for deleting an
      # attachment's bytes, and this deletes a row that anybody can put
      # back with one right-click. The verb is also `Dictionary#forget`'s
      # own name, so the sentence on screen and the method that runs are
      # spelled the same.
      def self.armed_label(word : String) : String
        "forget #{word}?"
      end
    end
  end
end
