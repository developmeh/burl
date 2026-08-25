require "raylib-widgets/file_browser"

module Burl
  module UI
    # What kind of thing a file browser row *is*, and how much room the
    # panel leaves in front of the name to say so (ticket #249).
    #
    # Before this, `App#entry_label` was the entire type affordance in
    # that panel: a trailing `/` on directories, the `ls -F` convention,
    # and nothing else. Every file -- the `.burl` you meant to open, a
    # `.sql` export, a JPEG you are about to attach -- drew as identical
    # black text. In `BrowsePurpose::AttachFile`, where the listing is
    # unfiltered *by design* because burl has no opinion about what can
    # be attached, that is a column of names carrying no signal at all.
    #
    # ## This is not `notes.icon`
    #
    # ADR-0023's icons are shader-backed, per-note, stored in the `.burl`
    # and chosen by the user. A browser row is a filesystem entry the
    # database has never heard of, and `BrowsePurpose::OpenDatabase` runs
    # when there may be no database open to read a shader out of. So the
    # mark here is a property of *what the row is*, decided by burl,
    # resolved from the entry, and drawn out of plain geometry. The two
    # mechanisms share a word and nothing else; nothing in this file
    # reaches for the shader machinery, and nothing should.
    #
    # ## Its own raylib-free module, like `TreeHit` and `Footer`
    #
    # `checks.burl-ui-spec` runs `crystal spec` with no raylib-cr
    # vendored, no GPU and no display, so the *classification* below --
    # the half that can actually be wrong -- is covered by an ordinary
    # spec rather than only by a photograph of a window. The drawing
    # stays in `app_file_menu.cr`, where the rest of the panel's pixels
    # live; this module owns the decision and the budget it costs.
    #
    # `raylib-widgets/file_browser` is a raylib-free require (that class
    # is deliberately free of every `Raylib` reference), and it is where
    # `PARENT_NAME` and `EXTENSION` already live. Reading them from
    # there rather than restating them is the point: the day `..` or
    # `.burl` changes, the listing and the mark change together or not
    # at all.
    module BrowserMark
      # Four marks, and the ticket says not to exceed four without a
      # reason. The vocabulary is the smallest one that answers the
      # questions this panel is actually asked:
      #
      #   * `Parent` -- `..`, which is not a directory you are choosing
      #     but the way back out of this one.
      #   * `Directory` -- somewhere to go into.
      #   * `Database` -- a `.burl`. It earns a mark of its own because
      #     three of the seven `BrowsePurpose`s (`OpenDatabase`,
      #     `ImportCopy`, and `AttachFile` when what you are attaching
      #     happens to be one) are looking for exactly this, and the
      #     panel currently makes that a suffix-reading exercise for the
      #     human.
      #   * `File` -- anything else. Burl has no opinion about it, and
      #     saying so is more useful than guessing at a MIME type from
      #     an extension.
      #
      # A closed set an exhaustive `case ... in` can cover, so a fifth
      # mark is a compile error in the drawing rather than a silently
      # unmarked row -- the same argument `FileBrowser::Listing` makes
      # for being an enum instead of a `Bool`.
      enum Kind
        Parent
        Directory
        Database
        File
      end

      # The mark's own box, and the gap between it and the name.
      #
      # `SLOT_W` is what the label costs: `#draw_file_browser_list`
      # moves the name right by exactly this and takes exactly this off
      # `Footer.truncate`'s budget, so a long filename still stops
      # inside the panel rather than running at its border. The panel's
      # own `FILE_BROWSER_PAD` inset is unchanged -- the mark sits where
      # the first glyph used to, and only the name moves.
      #
      # 12x13 against a 22px `ROW_HEIGHT` and an 18px default font: tall
      # enough to read beside the text, short enough that the two marks
      # sharing a page silhouette stay distinguishable, and small enough
      # to leave room for the 4px of vertical centring `#mark_top`
      # gives it.
      MARK_W   = 12
      MARK_H   = 13
      MARK_GAP =  6
      SLOT_W   = MARK_W + MARK_GAP

      # Which mark a row wears. The order matters and is the whole
      # method: `..` is reported by `FileBrowser` as a directory (it is
      # one), so the parent case has to be asked first, and a directory
      # named `notes.burl` is a directory rather than a database.
      def self.for(name : String, directory : Bool) : Kind
        return Kind::Parent if name == RaylibWidgets::FileBrowser::PARENT_NAME
        return Kind::Directory if directory
        return Kind::Database if name.ends_with?(RaylibWidgets::FileBrowser::EXTENSION)
        Kind::File
      end

      def self.for(entry : RaylibWidgets::FileBrowser::Entry) : Kind
        self.for(entry.name, entry.directory)
      end

      # Where the mark's box starts, given the top of the row's
      # selection band and the band's height. Centred rather than
      # top-aligned, because the band is taller than both the mark and
      # the text in it and a mark hanging off the top of a highlighted
      # row reads as a drawing bug.
      def self.mark_top(row_top : Int32, row_height : Int32) : Int32
        row_top + (row_height - MARK_H) // 2
      end
    end
  end
end
