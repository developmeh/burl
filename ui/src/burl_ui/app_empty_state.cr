require "./app"
require "./footer"
require "./version"

module Burl
  module UI
    # The empty state: what burl draws when there is not a single note
    # (docs/design/mockups.html rev 2, frame 6 — "Empty state, first
    # launch"). Two blocks of text and a predicate, kept together in
    # their own reopened-class file on the pattern `app_footer.cr` set,
    # rather than dropped into `app_draw.cr`: that file is the frame's
    # *composition* now, and this is one surface's own state, drawing and
    # manifest support.
    #
    # ## Why this screen was unreachable before, and what made it reachable
    #
    # `ui.cr` used to open exactly two ways, and neither could produce it:
    # a path that exists is opened, and a path that does not (including
    # the default, when no argument was given at all) is `Database.create`d
    # *and demo-seeded*. So a first-time user's very first launch showed
    # six notes about burl rather than their own empty database, and
    # `Footer::NO_FILE` / `unsaved -- never written` — both written and
    # specced when the footer landed — were states no run could reach.
    #
    # What made it reachable is `Burl::Database.in_memory` (backend) plus
    # `ui.cr` using it for the no-argument launch. The demo seed stays
    # exactly where it was for an explicitly-named path that does not
    # exist yet, which is not merely inertia: `ui/spec/render/harness.sh`
    # hands every scenario a fresh nonexistent `.burl` and the demo tree
    # *is* the fixture every committed golden was recorded against.
    #
    # ## ASCII only, deliberately
    #
    # The mockup writes these with real typography: `⏎ new note`,
    # `⏎ first note`, `☰ menu`. None of those can be drawn: the atlas
    # bakes only `Fonts::CODEPOINTS`, which has neither `⏎` nor `☰`, so
    # each would draw as `?`. Spelling the key out (`Enter`, `F10`) is the
    # same substitution `Burl::UI::Footer` makes for `·`/`…`/`—`/`→`, and
    # its comment carries the full reasoning. Naming the key rather than
    # drawing its glyph also happens to be the more honest thing on a
    # screen whose entire job is telling a first-time user which key to
    # press.
    class App
      # What a never-written database is *called*, and where it would go
      # if it were saved.
      #
      # `Burl::Database#path` stays a plain `String` even for an
      # in-memory database (see its own comment), which means this is a
      # real answer to a real question rather than a placeholder: it is
      # the directory File > Open database starts browsing in, and it is
      # the path a future File > Save would default to. The working
      # directory, because that is the one location a process can name
      # about its user's intent without guessing -- burl was launched
      # from somewhere.
      #
      # The directory burl was launched FROM, not the current one
      # (plan 285, UNTITLEDOUT). Under BURL_UI_SCREENSHOT, ui.cr chdirs
      # into the screenshot's directory, which is the OUT_DIR every
      # render scenario shares. So a session a script step made after
      # that (`new-empty-database`, `new-database`) resolved untitled.burl
      # there. That chdir goes through `chdir_keeping_launch_dir!`, which
      # remembers the launch directory first. Nothing else changes the
      # working directory, so outside the harness `@@launch_dir` stays
      # nil and this is the working directory, as it always was.
      UNTITLED_NAME = "untitled.burl"

      @@launch_dir : String? = nil

      def self.remember_launch_dir! : Nil
        @@launch_dir ||= Dir.current
      end

      def self.chdir_keeping_launch_dir!(dir : String) : Nil
        remember_launch_dir!
        Dir.cd(dir)
      end

      def self.untitled_path : String
        File.join(@@launch_dir || Dir.current, UNTITLED_NAME)
      end

      # Is there nothing at all to show in the outline?
      #
      # Asked of the tree's own projection rather than of `@note_count`
      # (the footer's per-frame `COUNT(*)`), because "the outline has no
      # rows" is exactly the condition the outline's placeholder replaces
      # — one question, asked of the thing that answers it. The two agree
      # for a root-level projection anyway; if they ever stop agreeing,
      # the projection is what is on screen.
      #
      # Public, and read in three places that must not be allowed to
      # disagree: `#draw` (which draws the placeholders), `#write_manifest`
      # (which declares the region they are drawn into), and the body
      # pane's own `@body_note_id` gate. Ink drawn without a declared
      # region fails every render scenario at once.
      def empty_tree? : Bool
        @tree.visible_rows.empty? && !tree_filtering?
      end

      # Where the editor pane's placeholder is drawn — the body pane's
      # rectangle, which is otherwise unclaimed when no note is selected
      # (`app_manifest.cr` declares "body" only when one is). Declared
      # under its own name rather than as "body" because the rules keyed
      # to that name are about a *text editor* (`body_lines > 0`), and an
      # empty state has no editor in it to report lines from.
      def empty_state_bounds : Tuple(Int32, Int32, Int32, Int32)
        {@body_pane_x, 0, @body_pane_width, content_h}
      end

      # Padding from a pane's edges, and the gap between one line of the
      # placeholder and the next. Chrome-sized, not `ROW_HEIGHT`-sized:
      # none of this is the document's row grid.
      EMPTY_PAD      = 12
      EMPTY_LINE_GAP =  8
      # The wordmark, then everything else. Two sizes, not three: the
      # mockup distinguishes the product name from the prose from the
      # hints, but it does that with colour as much as size and a third
      # size at this scale is a distinction nobody reads.
      EMPTY_TITLE_SIZE = MENU_FONT_SIZE
      EMPTY_TEXT_SIZE  = 14

      private def empty_title_color : Raylib::Color
        Chrome.ink
      end

      private def empty_text_color : Raylib::Color
        Chrome.text
      end

      private def empty_hint_color : Raylib::Color
        Chrome.hint
      end

      # The outline column, with nothing in it. The mockup's own two
      # lines, less the `⏎`.
      EMPTY_OUTLINE_TITLE = "no notes yet"
      EMPTY_OUTLINE_HINT  = "Enter  new note"

      # The editor pane's placeholder. `a tree of notes, and the links
      # between them` is the mockup's line, kept verbatim: it describes
      # the product, not the storage engine, so unlike the mockup's
      # neighbouring "Postgres runs inside burl with no server at all" it
      # did not go stale when ADR-0011 superseded ADR-0010 the same day.
      # There is no SQLite-flavoured replacement for that second line and
      # this deliberately does not invent one — "burl uses SQLite" is not
      # something a first-time user opening a note-taking app needs told.
      EMPTY_BODY_TITLE   = "burl"
      EMPTY_BODY_TAGLINE = "a tree of notes, and the links between them"

      # `⏎ first note   Ctrl-O open   ☰ menu` in the mockup.
      #
      # Every hint names a key that works on this screen, because the
      # empty state is read by someone with no other way to find out.
      # `Ctrl-O` is `#update_tree`'s open-database chord, behind
      # `@accel_down`. `ACCEL` prints `Cmd` on darwin, where `@accel_down`
      # accepts Cmd as well as Ctrl.
      #
      # "Enter  new" is shorter than the mockup's "first note", and the
      # row still overflows the body pane of the default 800x450 window,
      # where `Footer.truncate` ends it "F10..". Paul accepted that cut
      # over two lines of hints (2026-10-16).
      EMPTY_BODY_HINTS = ["Enter  new", "#{ACCEL}-O  open", "F10  menu"]
      # Gap between two hints on the hint row.
      EMPTY_HINT_GAP = 24

      # Both placeholders, drawn from `#draw` when `#empty_tree?`.
      #
      # Horizontally centred in their own pane, like the mockup's, and
      # clamped so the text can never start left of the pane it belongs
      # to: the window resizes down to 500x300 (`ui.cr`), where the body
      # pane is narrower than this prose, and a line that overhung its
      # pane would be ink outside a declared region — which the render
      # harness fails outright, and rightly, since it would be drawn over
      # the divider.
      private def draw_empty_state : Nil
        draw_empty_outline
        draw_empty_body
      end

      private def draw_empty_outline : Nil
        # Vertically centred in the pane the same way the body's block is,
        # so the two read as one screen rather than two paragraphs that
        # happen to share a window.
        h = EMPTY_TITLE_SIZE + EMPTY_LINE_GAP + EMPTY_TEXT_SIZE
        y = (content_h - h) // 2
        w = @tree_pane_width
        y = draw_empty_line(EMPTY_OUTLINE_TITLE, 0, w, y, EMPTY_TITLE_SIZE, empty_text_color)
        draw_empty_line(EMPTY_OUTLINE_HINT, 0, w, y, EMPTY_TEXT_SIZE, empty_hint_color)
      end

      private def draw_empty_body : Nil
        @empty_recent_rows.clear
        @empty_get_rect = nil
        @get_type_rect = nil unless get_panel?
        return draw_link_search if @link_search && @db.in_memory?
        recent = empty_recent_entries
        recent = recent.first(App.empty_recent_fit(content_h, recent.size))
        x, _, w, _ = empty_state_bounds
        hints = EMPTY_BODY_HINTS.join(" " * 4)
        h = EMPTY_TITLE_SIZE + EMPTY_LINE_GAP + EMPTY_TEXT_SIZE +
            2 * EMPTY_LINE_GAP + EMPTY_TEXT_SIZE
        # The list takes the place of the recent rows and the button.
        listing = get_page_listing?
        recent.clear if listing
        if recent.empty?
          h += EMPTY_RECENT_GAP + EMPTY_RECENT_BELOW
        else
          h += App.empty_recent_extra(recent.size)
        end
        y = listing ? content_h // 4 : (content_h - h) // 2
        y = draw_empty_line(EMPTY_BODY_TITLE, x, w, y, EMPTY_TITLE_SIZE, empty_title_color)
        y = draw_empty_line(EMPTY_BODY_TAGLINE, x, w, y, EMPTY_TEXT_SIZE, empty_text_color)
        # One extra gap before the hints: they are a different kind of
        # thing from the sentence above them (what this is vs. what to
        # press), and the mockup separates them the same way.
        y = draw_empty_line(hints, x, w, y + EMPTY_LINE_GAP, EMPTY_TEXT_SIZE, empty_hint_color)
        y = draw_empty_recent(recent, x, w, y)
        return unless @db.in_memory?
        return draw_get_page(x, w, y + EMPTY_RECENT_GAP) if listing
        draw_empty_get(x, w, y + EMPTY_RECENT_GAP)
      end

      # One centred, width-clamped line; returns the `y` the next one
      # starts at.
      #
      # `Footer.truncate` rather than a character budget, for the reason
      # it was written with one: the UI font is proportional, so the only
      # honest way to fit text into a pixel width is to measure the text
      # that will actually be drawn. It lives next to the footer's own
      # strings but is a general text utility with no footer state in it,
      # and reusing it here is strictly better than a second copy of the
      # same loop.
      private def draw_empty_line(text : String, pane_x : Int32, pane_w : Int32,
                                  y : Int32, size : Int32, color : Raylib::Color) : Int32
        max_w = {pane_w - 2 * EMPTY_PAD, 0}.max
        text = Footer.truncate(text, max_w) { |s| measure_text(s, size) }
        unless text.empty?
          x = pane_x + (pane_w - measure_text(text, size)) // 2
          draw_text(text, {x, pane_x + EMPTY_PAD}.max, y, size, color)
        end
        y + size + EMPTY_LINE_GAP
      end
    end
  end
end
