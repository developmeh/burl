require "./app"
require "./browser_mark"
require "./tasks_feature"
require "./help_text"
require "./app_fork"
require "./app_popup_chords"
require "./app_notices"

module Burl
  module UI
    # The system menu (mockup rev 2, frame 2: new/open/save/save a
    # copy/settings/export/quit) and the file browser four of those
    # entries lead to -- reopening `App` the way `app_draw.cr` and
    # `app_manifest.cr` do, for the same reason: every value here
    # (`@mode`, `@file_menu`, `@db`, the window size `#update` just
    # recomputed) is `App`'s own state, and `app.cr` was already the size
    # HANDOFF.md said to split at rather than grow.
    #
    # ## Why F10 opens it, and not a clickable "File" label
    #
    # The two candidates were a always-visible "File" label in the tree
    # pane's top-left corner (click to open) and a key. F10 won, and the
    # reason is worth writing down because "more discoverable" argues the
    # other way:
    #
    #   * F10 is *the* conventional menu-bar key on Linux and Windows
    #     (GTK, Qt and Windows' own common controls all use it), so it is
    #     the thing a user who is hunting for a menu already tries. It is
    #     also unbound here -- F2/rename is the only F-key burl uses.
    #   * It needs no chord. Ctrl/Alt combinations race when sent
    #     atomically by `xdotool` (HANDOFF.md's own note on this), and
    #     more importantly Alt-as-a-menu-key means holding a modifier that
    #     the body editor also wants.
    #   * A visible label costs a row of the tree pane, which every
    #     existing render golden and every `click:x:y` render scenario
    #     measures from `PANEL_Y`. Moving that origin to make room for a
    #     menu bar is a real layout change and belongs with one -- not
    #     smuggled in under a file menu, and especially not while other
    #     work is landing against the same coordinates in parallel.
    #
    #     **The hit tests no longer measure from `PANEL_Y`, and the
    #     warning above has already been collected on once (#508).**
    #     #507 put a saved-views band above the tree and moved the
    #     origin to `PANEL_Y + views_band_h` -- in parallel with other
    #     work, which is the case this paragraph names. Three of the
    #     four places that needed the new term got it; `#draw_drag_target`
    #     computed its own `y` from `TEXT_TOP` and did not, so the drop
    #     line drew a band-height above the row it described while the
    #     drop itself landed correctly.
    #
    #     So the conclusion here stands and the reasoning under it is
    #     stronger than when it was written: the cost of moving that
    #     origin is not hypothetical, it is one silent visual defect per
    #     expression of the placement rule that nobody updated. What is
    #     no longer true is the premise that there is a single origin to
    #     move. Anything adding a row above the tree now owes the
    #     enumeration in #508's ticket rather than a search for
    #     `PANEL_Y`.
    #
    # The honest cost: F10 is not discoverable by looking at the window.
    # The follow-up that fixes it properly is a real menu bar row above
    # the tree (a "File" label the mouse can hit), at which point
    # `"file-menu"` gets a second caller and nothing else here changes --
    # the dropdown itself is already position-independent
    # (`PopupMenu#open_at`).
    class App
      # The width the File menu takes while Alt is held and its chord
      # column shows; without Alt it is `FILE_MENU_WIDTH`. Set when the
      # menu opens (`#open_menu_with`), applied every frame it is up.
      # Written in this file only, initializer included.
      @file_menu_chord_width = FILE_MENU_WIDTH

      # What confirming the file browser is going to *do*. One browser,
      # one mode (`Mode::FileBrowser`), one modal panel -- six verbs.
      #
      # A purpose rather than six modes because the panel is genuinely
      # the same panel: same listing, same navigation, same Escape, same
      # geometry, same declared region. What differs is its title, the
      # label on its confirm button, and the one line of code that runs
      # when that button is pressed. Six modes would be six copies of
      # `#update_file_browser` kept in step by hand, which is the shape
      # of bug this codebase keeps finding by reading (`app_draw.cr`'s
      # `== Mode::Tree` check that stopped being true once three more
      # modes existed).
      enum BrowsePurpose
        OpenDatabase
        NewDatabase
        ExportSql
        ExportMarkdown

        # D8 (ticket #6): the whole tree as a small linked static site
        # (`Burl::HtmlExport`). A destination purpose like the two
        # exports above it, and for the same reason -- it writes a
        # directory burl names rather than a file the list can point
        # at.
        ExportHtml
        # D5: pick a file anywhere on the filesystem and attach it to the
        # selected note (`app_attachments.cr`). Extending this enum
        # rather than building a second browser-opening mechanism is the
        # whole reason this enum exists -- and it is the case that turned
        # `FileBrowser`'s listing filter from a `Bool` into a three-state
        # enum, because "any file" is neither of the two answers the
        # previous five purposes needed.
        AttachFile

        # Plan 1857 S1d, frame pic-2-choose (Paul, 2026-11-27: "Yes, as drawn"):
        # the stamp panel's "+ picture" tile. Lists folders and pictures
        # only, and a choice becomes a sticker's picture: attached to the
        # note (a still as its scaled copy) and chosen in the panel, which
        # stays open (`app_stamp_pictures.cr`).
        PictureSticker

        # "Save as...": write the session here *and keep working in it*.
        # An in-memory session (launched with no path) had no way to
        # become a file-backed one before this existed, so Ctrl+S
        # silently did nothing.
        #
        # **`SaveCopy` used to sit beside this** and the two differed
        # only in which file you were editing afterwards -- a distinction
        # worth a menu row in a menu that had not outgrown its window
        # (#191), and worth deleting in one that has (#196). The verb is
        # the desktop one now: after *Save as...*, you are editing the
        # file you just named, and the path you came from is left as it
        # was. `Database#save_copy_to` is still the library call a backup
        # wants; it just no longer has a row of its own.
        SaveAs

        # #149: pick a published copy of *this* database and drain its
        # changes back in. A file-picking purpose, so it lists databases
        # exactly as `OpenDatabase` does -- and the resemblance stops
        # there, which is worth saying because the two rows end up inches
        # apart in the menu. Opening *replaces* the session; importing
        # keeps it and writes into it.
        #
        # Nothing here validates the pick, and nothing here should:
        # `Burl::Import`'s preconditions are the authority on what may be
        # drained (a file that is not a copy of this lineage, a copy
        # already consumed at this exact state, a source from a newer
        # schema), they refuse by name, and the refusal lands in the
        # panel's hint line with the browser still open on the list the
        # user is already looking at. A second, weaker check here could
        # only ever disagree with them.
        ImportCopy

        # #520 S3: Browse, from the import picker -- choose the notebook
        # an import link should land in. Lists databases like
        # `OpenDatabase`, and choosing one opens it the same way, then
        # hands the link to `#start_link_pull!`. Esc goes back to the
        # picker rather than out of the import.
        ImportTarget

        # #336, ADR-0037: a `.burl` that keeps every attachment's handle
        # and leaves its bytes -- `Database#publish_stripped_snapshot_to`,
        # which until this row existed only `burl-backend snapshot
        # --without-attachments=true` could reach.
        #
        # **A destination purpose, and the session stays where it is.**
        # That is the shape `ExportSql` and its two siblings already
        # have, and here it is a safety property rather than a
        # convention: following the copy would drop the user into a
        # database whose attachments they cannot open, which is correct
        # behaviour for that file and a terrible thing to do to somebody
        # by surprise. `SaveAs` is the one destination purpose that moves
        # the session, and it moves it into a file that lost nothing.
        #
        # Deliberately **not** a flag on `SaveAs`, for the reason
        # `Database#publish_stripped_snapshot_to` gives one layer down
        # about not being a flag on `#publish_snapshot_to`: a boolean
        # that turns the verb somebody reaches for when they want a
        # backup into the verb that writes a lesser copy is one typo
        # from the worst outcome this feature has.
        ExportStripped

        # Fork a note (plan 412, F1): a `.burl` holding one note and the
        # notes chosen with it, written from the context menu's *Fork...*
        # row with the box section `app_fork.cr` draws above the list.
        Fork

        # Plan 411 ID1-ROOT: "Import a key file..." in the identity
        # walkthrough's step 1. The key is used where it is, through
        # ssh-agent like a key in ~/.ssh (Paul, REVIEW 1163 item 8: "Use the
        # key where it is: a file picker, signed through ssh-agent").
        IdentityKey

        # "Get notebook..." in the window a link opened: where the linked
        # notebook is to be saved (`app_get_notebook.cr`).
        GetNotebook

        # Which files this purpose's browser lists. Exhaustive, so a
        # ninth purpose fails to compile here rather than silently
        # inheriting whichever branch an `else` happened to be.
        def listing : RaylibWidgets::FileBrowser::Listing
          case self
          in OpenDatabase, ImportCopy, ImportTarget then RaylibWidgets::FileBrowser::Listing::Databases
          in AttachFile, IdentityKey                then RaylibWidgets::FileBrowser::Listing::AnyFile
          in PictureSticker                         then RaylibWidgets::FileBrowser::Listing::Pictures
          in NewDatabase, SaveAs, ExportSql, ExportMarkdown, ExportHtml,
             ExportStripped, Fork, GetNotebook
            RaylibWidgets::FileBrowser::Listing::Directories
          end
        end

        # True for every purpose that *writes* somewhere the user picks,
        # as opposed to opening something that is already there. The
        # whole behavioural split hangs off this one predicate: a
        # destination browser's confirm button writes a file burl names
        # rather than one the list can point at.
        #
        # Derived from `#listing` rather than listed a second time,
        # because they are one fact: a destination browser is exactly the
        # one that lists directories only, and the reason is the same in
        # both directions -- a purpose that names its own output file has
        # nothing for a file row to mean, and a purpose that picks an
        # existing file has nothing for a typed name to mean.
        #
        # **It also decides whether the panel has a filename field**
        # (#248), and that is the same question rather than a second
        # one: the five purposes that write are the five that have to be
        # told what to call it. What this comment used to say, and was
        # right to say until #248, is that there was "no filename field
        # anywhere in this app to type a destination into" -- which is
        # the whole of the ticket.
        def destination? : Bool
          listing.directories?
        end
      end

      # Which of the five the open browser is serving. Declared here with
      # its default rather than in `app.cr`'s `initialize` (Crystal
      # accepts a declaration-with-default from any file reopening the
      # class, which is how `@file_browser_scroll` below is already
      # declared) -- it belongs beside the enum it names.
      @browse_purpose : BrowsePurpose = BrowsePurpose::OpenDatabase

      # The directory the browser opened in, kept so the harness can draw
      # a pinned name for it (`#browse_path_text`).
      @browse_root_dir : String = ""

      # What a copy of the open database carries, counted when the
      # browser opens (#420, #433): its open conflicts, both queues, and
      # the shortcuts that stay on this machine.
      @browse_conflicts : Int32 = 0
      @browse_shortcuts : Int32 = 0

      # What a destination purpose is going to call the thing it writes
      # (#248), and the proposal it was seeded with.
      #
      # **The pair is the model, and the second half is what stops this
      # needing a flag.** Whether the name is *derived* or *chosen*
      # decides two different things -- a derived name that collides
      # takes the `-2` suffix it always did, a chosen one is refused --
      # so the app has to be able to tell them apart. The obvious way is
      # a `@browse_name_edited` boolean set from every door text can
      # enter by, which is three doors today (typing, paste, and the
      # deletions routed through `#field_edit`) and four the moment
      # somebody adds one. A comparison against the proposal has one
      # writer, cannot be forgotten, and gets one case right that a flag
      # gets wrong: typing over the proposal and then deleting back to
      # it leaves the name derived again, which is what it is.
      #
      # 200 characters rather than 255: the field holds the *stem* and
      # burl appends `.burl` or `-markdown` to it, so the cap has to
      # leave room for the longest of those inside a filesystem's own
      # 255-byte limit.
      BROWSE_NAME_MAX_CHARS = 200
      @browse_name_field : RaylibWidgets::LineEdit = RaylibWidgets::LineEdit.new(max_chars: BROWSE_NAME_MAX_CHARS)
      @browse_name_proposed : String = ""

      FILE_BROWSER_TITLE = "Open database"
      # The browser is centred and clamped rather than fixed: the window
      # is resizable down to 500x300 (`ui.cr`), and a fixed 480x300 panel
      # would hang off the edge there -- and, worse, would draw outside
      # the region `app_manifest.cr` declares for it, which is the render
      # harness's definition of a bug.
      FILE_BROWSER_MAX_W  = 480
      FILE_BROWSER_MAX_H  = 300
      FILE_BROWSER_MARGIN =  30

      # The panel's own layout, in the order it stacks: a title bar, the
      # scrolling list, the hint line, the button row. Every one of these
      # is read by both `#update_file_browser` (which hit-tests them) and
      # `#draw_file_browser` (which paints them), through the
      # `#file_browser_*_bounds` helpers below -- the same
      # one-source-of-geometry rule `#file_browser_bounds` itself follows
      # for the panel as a whole, and for the same reason: a hit test and
      # a drawing that each did their own arithmetic would agree right up
      # until one of these numbers changed.
      FILE_BROWSER_PAD        =  8
      FILE_BROWSER_TITLE_H    = 26
      FILE_BROWSER_HINT_H     = 22
      FILE_BROWSER_BUTTON_H   = 28
      FILE_BROWSER_BUTTON_GAP =  8
      # The filename row (#248), drawn for a destination purpose and for
      # nothing else -- a browser picking a file that already exists has
      # no name to be told.
      #
      # **The room comes off the list**, exactly as a wrapped refusal's
      # extra lines do (`#file_browser_chrome_h`), and for the reason
      # that comment gives: the other two ways to fit a row are to clip
      # it, which is the bug, or to grow the panel, which moves the
      # buttons out from under a cursor on its way to them. The panel is
      # also clamped to a 500x300 window (`#file_browser_bounds`), so
      # growing it is not a thing this panel can do at the size where it
      # would matter.
      FILE_BROWSER_NAME_H = 26
      # The box the name is typed into, inside that row.
      FILE_BROWSER_FIELD_H    = 22
      FILE_BROWSER_NAME_LABEL = "Name"
      # How many lines a hint may take before it starts truncating again.
      # A hint that can grow without limit is a message that eats the
      # list it is telling you to pick from, so there is a cap (#197).
      #
      # **Three, not two.** Two was sized against the refusals that
      # existed when this was written, and #195's replaced them with
      # longer ones that hit the cap and lost their second half —
      # exactly the failure this wrap was built to end, caught by the
      # `import-refusal-wrapped` frame. Those refusals are short enough
      # again now, and the third line is the headroom that keeps the
      # next one from re-opening the bug: every refusal is prefixed with
      # `could not use <basename>: `, and a basename is as long as
      # somebody's filename.
      HINT_MAX_LINES = 3

      # Title bar + the button row + the hint, i.e. everything in the
      # panel that is not the scrolling list, used to be the constant
      # `FILE_BROWSER_CHROME_H` here. It is `#file_browser_chrome_h` now,
      # for the reason the old comment gave for summing the parts rather
      # than stating a number: the list's height is `h - chrome`, so a
      # chrome that drifted from what is drawn would silently overlap the
      # buttons or leave a band of nothing above them. The hint's height
      # became a per-frame question when a refusal was allowed to wrap,
      # and a constant cannot answer one.

      # The panel's border and its ordinary hint text. `DARKGRAY` for
      # both, the same pair the settings panel outlines itself with --
      # this is chrome around the app's own paper colour, not a second
      # toolkit's grey box over it (ADR-0018).
      private def file_browser_border_color : Raylib::Color
        Chrome.border
      end

      private def file_browser_label_color : Raylib::Color
        Chrome.text
      end

      # An error in the hint line, in the same red
      # `CONTEXT_ATTACHMENT_ARMED_COLOR` uses for the other place in this
      # app where a line of text has to say "this did not go well".
      FILE_BROWSER_ERROR = Raylib::RED
      # What the list says for a directory with nothing in it this
      # purpose can list. Not an empty box: ".." is always present
      # (unless the browser is at the filesystem root), so a genuinely
      # empty list is rare enough that a blank panel would read as a
      # failure to draw rather than as an answer.
      FILE_BROWSER_EMPTY = "(nothing here)"

      # What the list says when nothing has gone wrong, for the two
      # purposes that pick an existing file. A constant shape rather than
      # an empty line so the panel's layout doesn't jump the moment an
      # error appears, and the confirm button's own verb rather than a
      # hardcoded "Open" so that the "Attach file" panel does not tell
      # the user to press a button that is not there.
      def self.file_browser_hint(verb : String) : String
        "Double-click, Enter or #{verb} to choose, Esc to cancel"
      end

      # The list's scroll position (ticket #71). The same
      # `RaylibWidgets::Scrollbar` the tree, the body pane, the find
      # results and the wikilink dropdown all use, driven through the
      # same `#each_visible_list_row` -- which is what makes the browser
      # keep the selection on screen without this file owning a single
      # line of scroll arithmetic.
      #
      # It replaces a per-frame lifecycle flag that used to live here,
      # and the replacement is worth naming: every file that reopens
      # `App` shares one namespace of instance variables, so two of these
      # files declaring the "same" private bookkeeping field got one
      # field between them rather than two, and one overlay consumed the
      # other's (HANDOFF.md records the crash that came of it). A
      # `Scrollbar` is state that belongs to a widget, not bookkeeping
      # anyone has to remember to reset.
      @file_browser_scroll : RaylibWidgets::Scrollbar = RaylibWidgets::Scrollbar.new

      # This panel used to carry a `@file_browser_follow` boolean beside
      # that scrollbar -- "the wheel has taken the view, stop chasing the
      # selection", the fix ticket #71 needed for a wheel to work here at
      # all. It lives in `Scrollbar#follow` now (ticket #75), because the
      # tree, the find panel and the wikilink dropdown all had the
      # identical dead wheel and a fourth copy of one boolean is not a
      # mechanism. Nothing in this file states the rule any more; it
      # just passes `browser.selected` and the widget arbitrates.

      # The system menu's entries (docs/design/mockups.html rev 2,
      # frame 2). Every one is a key in `@actions` (`build_actions`,
      # app.cr) -- "Settings" is literally the same `"settings"` entry
      # Ctrl+, dispatches to, and "Save" is the same `"save"` Ctrl+S
      # does, with no menu-specific logic anywhere in this file.
      #
      # Order follows the mockup: create/open, then save, then the views
      # (find, settings), then export, then quit. What the mockup has and
      # this does not:
      #
      #   * **Separators.** `PopupMenu` draws a flat list of labelled
      #     rows and has no separator entry; adding one would mean an
      #     `Entry` that is not clickable, which is a change to a shared
      #     widget (two consumers) for a hairline. The grouping survives
      #     as ordering.
      #   * **Shortcut hints** (`Ctrl-S` etc. right-aligned in the row).
      #     Same reason -- `PopupMenu::Entry` is a label and an action,
      #     and a second column is a widget change. The bindings are all
      #     real (see `#update_tree`); only the reminder is missing.
      #   * **"Import myBase .nyf..."**, deliberately absent rather than
      #     present and disabled: it is a proprietary binary format
      #     parser and its own initiative, and a greyed row promising it
      #     would be a claim this build cannot keep.
      #
      # "Open recent >" (ticket #11) is here now that there is a
      # persisted list behind it (`Settings#recent_paths`), and it is
      # drawn *only* when that list has something openable in it -- the
      # same policy that keeps the `.nyf` import out entirely rather than
      # in and greyed: a row that leads nowhere is a claim this build
      # cannot keep. It was for a long time the one entry whose presence
      # depends on state, which is why it is appended rather than sitting
      # in the literal.
      #
      # ## "Resolve conflicts (n)" (#230), and why it is conditional too
      #
      # `#open_conflicts!` existed with no way to reach it: `#import_copy!`
      # was its only caller, so the resolver opened on the frame a
      # conflicted drain landed and never again. Quit without answering,
      # or press Escape, and the rows stayed in `merge_conflicts` with
      # every side still pinned and no surface able to show them.
      #
      # The row is **absent when the queue is empty, not present and
      # greyed**, which is this menu's own standing policy rather than a
      # fresh judgement: the two paragraphs above already decided it
      # twice, once for `.nyf` and once for "Open recent >", in the same
      # words both times -- a row that leads nowhere is a claim this
      # build cannot keep.
      #
      # Worth being exact about, because the machinery for the other
      # answer does exist and this is not "the widget cannot":
      # `PopupMenu::Entry.heading` builds a non-clickable row and
      # `#draw_popup_entries` already greys one. It is for section
      # headers and separators -- things that must occupy a slot to keep
      # the rows under them from laying out on top of each other -- and a
      # permanently-greyed verb is a different claim wearing that
      # mechanism. It also costs something measurable rather than only
      # something arguable: `#open_menu_with` documents that this menu is
      # already twelve rows on its own and thirteen with "Open recent >",
      # against the 280px a 500x300 window leaves above the footer, so
      # the top rows are *already* tucked under the clamp there. A
      # fourteenth row that is inert in almost every session makes that
      # worse permanently, for everyone, to advertise a feature; a
      # conditional one makes it worse only in the sessions that have
      # something to resolve.
      #
      # What that costs is discoverability -- an entry nobody ever sees
      # teaches nobody the feature exists -- and the footer is where that
      # is paid rather than here. A database with rows queued now says
      # `notes.burl - 12.0 KB - 8 notes - 3 conflicts` in its file zone
      # (`Footer.file_details`), which is the thing that was actually
      # missing: #230's complaint is that a stranded queue looked
      # identical to no queue, and the unreachable resolver is only how it
      # stayed stranded. The footer says there is something; the menu is
      # where it gets answered.
      #
      # **The count is in the label**, `Resolve conflicts (3)`, because a
      # row that says only "Resolve conflicts" makes the user open a modal
      # to find out how much work it is. It comes from `@queued_conflicts`
      # -- refreshed at the top of this method, so the number is read the
      # moment the menu is built rather than inherited from whenever the
      # last frame ran.
      #
      # Bare, with neither `...` nor `>`, on "Find"'s argument below:
      # every `...` in this menu opens the **file browser** and `>` means
      # "this menu with other rows in it". This opens a modal panel over
      # the tree that Escape comes back from, which is exactly what
      # "Settings" does, and "Settings" is bare.
      #
      # Directly under "Import from a copy...", for that row's own reason
      # for being directly under "Save as...": this is where that row
      # lands whenever there is anything to decide, and the two being
      # adjacent is what makes the pair legible as one path.
      private def file_menu_entries : Array(RaylibWidgets::PopupMenu::Entry)
        # Between frames, deliberately. `run_script` replays an entire
        # `BURL_UI_SCRIPT` before the first `#update`, so the per-frame
        # refresh in `#update_after_layout` has not run yet for a scripted
        # `import-copy,escape,file-menu` -- and a menu built from a stale
        # zero would leave the render harness photographing a menu the
        # real app does not draw. Same fix, same shape, as
        # `#refresh_db_file_size`'s direct call from `#reset_to!`.
        refresh_queued_conflicts
        entries = [
          RaylibWidgets::PopupMenu::Entry.new("New database...", "new-database"),
          RaylibWidgets::PopupMenu::Entry.new("Open database...", "open-database"),
        ]
        # `>` rather than `...`: every `...` in this menu opens the file
        # browser, and this one replaces the menu with a list of its
        # own. The difference is worth one character.
        unless @settings.existing_recent_paths.empty?
          entries << RaylibWidgets::PopupMenu::Entry.new("Open recent >", "open-recent")
        end
        entries.concat([
          RaylibWidgets::PopupMenu::Entry.new("Save", "save"),
          RaylibWidgets::PopupMenu::Entry.new("Save as...", "save-as"),
          # Reintegration (#149), directly under the row that produces
          # the thing it consumes. "Save as..." writes a `.burl` stamped
          # with this database's lineage and fork point; this drains one
          # of those back in.
          #
          # It is *directly* under it now that there is one copy-out
          # rather than two (#196), which matters more than tidiness:
          # before #195 the row above wrote a file this row would always
          # refuse, and the two sitting together made that read as a
          # broken feature rather than a missing stamp.
          #
          # **`...` and not the `Import >` the ticket names.** `>` in
          # this menu means one specific thing -- the row replaces the
          # menu with a list of its own, which is what "Open recent >"
          # does -- and `...` means it opens the file browser. This opens
          # the file browser. A `>` here would promise a submenu, and the
          # submenu would today hold exactly one row, so the suffix would
          # be describing a surface built to justify the punctuation. If
          # a second import source ever lands (the git merge driver
          # #149 sketches is the obvious one) this becomes `Import >` and
          # the two sources become its rows; until then the honest
          # spelling is the one that says where the click goes.
          RaylibWidgets::PopupMenu::Entry.new("Import from a copy...", "import-copy"),
        ])
        # #230, and the second entry here whose presence depends on state
        # -- see the header for why absent-when-empty rather than greyed,
        # and why the count is in the label.
        # MR-PANE (note 1068): while a copy's arrival is open its items are
        # answered in the proposal pane (REVIEW 1045, the footer frame's
        # item 1: "also F10 > Proposals"), so that row takes this one's
        # place rather than adding a row past the 500x300 budget. The
        # resolver stays for a queued row no open proposal holds.
        if open_proposal_count > 0
          entries << RaylibWidgets::PopupMenu::Entry.new("Proposals", "open-proposals")
        elsif @queued_conflicts > 0
          entries << RaylibWidgets::PopupMenu::Entry.new(
            "Resolve conflicts (#{@queued_conflicts})", "resolve-conflicts")
        end
        entries.concat([
          # "Find" (ticket #151), beside "Settings" rather than in a block
          # of its own, because it is the same *kind* of row: both leave
          # this menu for a mode (`Mode::Find`, `Mode::Settings`) that
          # Escape returns from. Before find had a row, a chord was the
          # only way to know it existed at all -- and a feature with no
          # visible affordance is one most people never learn they have.
          #
          # No `...` and no `>`, and both omissions are the same
          # decision. Every `...` in this menu opens the **file browser**
          # specifically, and `Open recent >` earned its `>` by replacing
          # the menu with a list of its own; find does neither -- it takes
          # over the outline column. Borrowing either suffix would be
          # promising a surface that is not the one that appears. Bare,
          # it matches "Settings" exactly, which is the row it is most
          # like and the only other one that opens a view.
          #
          # The chord is deliberately *not* right-aligned in the row: no
          # entry here shows one, `PopupMenu::Entry` is a label and an
          # action, and a second column is a change to a widget with two
          # consumers. Left where the rest of the menu left it.
          RaylibWidgets::PopupMenu::Entry.new("Find", "find"),
          # "Search" (#496): the drawer, beside "Find" because it is the
          # same kind of row -- it leaves this menu for a surface Escape
          # comes back from -- and after it because Find is the quick jump
          # and this is the long form.
          RaylibWidgets::PopupMenu::Entry.new("Search", "search"),
        ])
        # Plan 2052 S1: the row goes while `TasksFeature` is off (REVIEW
        # 2055 item 8). Its comment below is kept for the day it returns.
        if TasksFeature.on?
          # "Tasks" (#180), beside "Find" because it is the same kind of
          # row for the same reason that one is: both leave this menu for
          # a mode that takes over the outline column and that Escape
          # comes back from. Bare, with neither `...` nor `>`, on "Find"'s
          # own argument -- every `...` here opens the file browser, `>`
          # means "this menu with other rows in it", and this is neither.
          #
          # This row is what keeps Ctrl+T from being the only way to know
          # the feature exists, which #150 named as the condition for a
          # chord not being a feature's whole affordance. It costs one
          # entry of the menu's upward height budget
          # (`#open_recent_menu!` does that arithmetic): the menu has
          # seventeen fixed rows (counting "Help", #352, and "Show note
          # ids", #354), which is 374px against the 280 a 500x300 window
          # leaves above the footer. #149's paging absorbs any total past
          # what fits, and the goldens that show it are the
          # `file-menu-small-window`/`-more` pair. A fixed-row comment
          # rather than a computed constant on purpose: the number is
          # meant to be checked by a person adding the next row.
          entries << RaylibWidgets::PopupMenu::Entry.new("Tasks", "tasks")
        end
        # "Dictionary (7)" (#252) -- the personal dictionary's word list,
        # and the only place a word can be taken back out of it.
        #
        # Beside "Find" and "Tasks" because it is the third row of that
        # kind: it leaves this menu for a mode that takes over the
        # outline column and that Escape comes back from. Bare, with
        # neither `...` nor `>`, on "Find"'s own argument.
        #
        # **Present only when the file has words in it**, which is this
        # menu's own standing policy applied rather than a fresh
        # judgement -- the header argues absent-when-empty over
        # permanently-greyed at length, and the argument it makes lands
        # harder here than it did for "Resolve conflicts". That row is
        # inert on most days; this one is inert in most *files*, because
        # a `.burl` learns its first word the day somebody right-clicks a
        # misspelling and never before. A permanent fourteenth row
        # advertising a panel that would open empty is exactly the "a row
        # that leads nowhere is a claim this build cannot keep" case.
        #
        # What that would ordinarily cost is discoverability, and here it
        # costs none: the only way to have a word to remove is to have
        # added one, and the menu entry that adds it (#115's "Add to
        # dictionary") is where anybody learns the dictionary exists at
        # all. The row cannot be wanted before it appears.
        #
        # **The count is in the label**, on "Resolve conflicts (3)"'s
        # reason: a row saying only "Dictionary" makes somebody open a
        # panel to find out whether there is anything in it. It is read
        # here rather than kept in an ivar refreshed per frame -- unlike
        # `@queued_conflicts`, which the footer also draws -- because
        # nothing else in the app wants this number, and one `COUNT(*)`
        # over a table of tens of short rows at menu-open time is not a
        # thing to cache.
        #
        # The height budget `#open_menu_with` does the arithmetic for:
        # seventeen fixed rows is 374px against the 280 a 500x300 window
        # leaves above the footer, and this is the *third* conditional
        # row, so a file that is diverged, remembered and word-learning
        # at once reaches twenty and 440. The clamp there turns that
        # into the bottom rows tucking under the footer rather than the
        # top ones being drawn off-screen; it is still #191's complaint
        # and this row does not fix it, but it does not pay it in the
        # sessions that have nothing to pay it for.
        if (learned = @dictionary.size) > 0
          entries << RaylibWidgets::PopupMenu::Entry.new(
            "Dictionary (#{learned})", "dictionary")
        end
        # "Serve" (#394, ADR-0034 §6's 2026-09-06 amendment): opens the
        # panel that starts `Burl::Serve::Host` and shows the passphrase
        # a person on another machine types in. Bare, on "Find"/"Tasks"/
        # "Dictionary"'s own argument -- it opens a mode the tree replaces
        # nothing for and Escape returns from, and it is neither of this
        # menu's two decorated shapes: it does not open the file browser
        # (`...`) and it does not replace this menu with a list of its
        # own (`>`).
        #
        # **The label carries the state**, on "Resolve conflicts (n)"'s
        # and "Dictionary (n)"'s own reasoning: a session that is
        # currently serving is a fact the menu should say out loud rather
        # than make somebody open the panel to discover, and closing the
        # panel does not stop the server (`Mode::Serve`'s own comment) --
        # so without this the one place that could still say "this
        # database is reachable from the network right now" would be the
        # panel nobody has open.
        entries << RaylibWidgets::PopupMenu::Entry.new(
          @serve_host ? "Serving..." : "Serve", "serve")
        # Plan 280, ORPHANFORKS (REVIEW 1589; Paul, 2026-11-22: "B. But call it
        # Held Forks", spelled "Held forks..." like the other rows that open a
        # dialog): the forks this notebook holds for a phone, with a Forget
        # each. Always shown, so it is found without opening Serve.
        entries << RaylibWidgets::PopupMenu::Entry.new("Held forks...", "held-forks")
        entries.concat([
          RaylibWidgets::PopupMenu::Entry.new("Settings", "settings"),
          # "Decorate" (plan 186 slice 12 AC 1; REVIEW 1814, Paul 2026-11-25:
          # "After Settings, as DM1 drew it", "Decorate", bare, "No key").
          # It runs the same `decorate` action a script does, so the menu
          # and the script enter one mode. Bare because the dots in this menu
          # mean a dialog and this opens a mode Escape leaves, like Settings
          # above it. No chord: the Alt-held column shows an empty cell here.
          RaylibWidgets::PopupMenu::Entry.new("Decorate", "decorate"),
          # The view toggles, behind one row (Paul, REVIEW 1532 Q6, 2026-11-18:
          # "Option 2: a Show > row in place of Show note ids, opening both
          # toggles"), so a new toggle never pushes Help and Quit behind
          # More >. It opens the way "Open recent >" does (`#show_menu_entries`).
          RaylibWidgets::PopupMenu::Entry.new("Show >", "show-menu"),
          RaylibWidgets::PopupMenu::Entry.new("Export SQL...", "export-sql"),
          RaylibWidgets::PopupMenu::Entry.new("Export Markdown...", "export-markdown"),
          # #336, ADR-0037. The wording is the whole of this row, so both
          # halves of it are argued rather than chosen.
          #
          # ## "Without attachments...", and the 160 pixels that decided
          # it
          #
          # ADR-0037 names the missing entry as *File > Export without
          # attachments...* and that was the label here first. It does
          # not fit. `FILE_MENU_WIDTH` is 160px, nothing anywhere
          # truncated a menu label, and "Export without attachments..."
          # measures 196px at `MENU_FONT_SIZE` -- so it drew 36px of
          # itself onto the tree pane, outside its own bordered box. The
          # render harness could not see it: the menu is inside the
          # `tree` region either way, so "nothing is drawn outside the
          # declared regions" is satisfied by the spill. Measured off
          # the golden, not eyeballed. "Export no attachments..." is 24
          # characters and still two pixels over; 22 is the budget.
          #
          # So the choice was between shortening this row and widening
          # the menu, and the widening is a real change with its own
          # questions -- `Settings.recent_labels` truncates against that
          # same 160, and a wider panel at x=0 reaches past a tree pane
          # the splitter can drag to 200. That belongs in a ticket
          # (filed), not smuggled in under a menu row, which is the
          # argument this file's own header makes about the "File" label
          # costing a row of the tree pane.
          #
          # **#342 fixed the half of that which was not about this row.**
          # `App#draw_popup_entries` truncates against `PopupMenu#width`
          # now, so a label that outgrows its menu is shortened rather
          # than painted over the pane behind it, and the manifest's
          # `menu_overflow` fails the render suite on any frame where it
          # had to.
          #
          # **The ticket the paragraph above says is filed was #342, and
          # it is closed by this.** Widening was one of the three answers
          # it listed and is the one not taken -- not deferred to some
          # other ticket, so do not go looking for one. The ticket's own
          # verdict is "not urgent, the menu fits today", and what made
          # it urgent-sounding was that nothing would have noticed if it
          # stopped fitting. Something notices now. If the menu really
          # does outgrow 160 the way #191 found it had outgrown its
          # height, that is a fresh question with `Settings.recent_labels`
          # and the 200px splitter attached to it, and it should be filed
          # then rather than kept open on spec.
          #
          # It also corrects "22 is the budget" three paragraphs up,
          # which is a **character count standing in for a pixel one**
          # and is wrong in both directions on a proportional font.
          # Measured against the new check rather than argued:
          # "Withoutt attachments..." is 23 characters and fits;
          # "Export no attachments..." is 24 and does not. The budget is
          # 153px -- `FILE_MENU_WIDTH` less the 6px label inset and the
          # box's own 1px border -- and no label anywhere needs to know
          # that, which is the point of measuring it. Do not restore a
          # character count here: it is the thing that was written down
          # twice, in two files, and believed.
          #
          # Of the labels that fit, this one and "Export light copy..."
          # were the finalists, and the tie went the way it did because
          # of which misreading costs something:
          #
          #   * **"copy" is the backup word.** It is what "Save as..."
          #     produces and what "Import from a copy..." consumes, so
          #     "a light copy" invites exactly the reading this whole
          #     row exists to prevent -- somebody who thinks they
          #     understand, does not open the panel, and keeps a file
          #     that is not a backup. "light" is also a word only
          #     ADR-0037's reader can decode.
          #   * **This row makes you look.** It says the one thing that
          #     cannot be guessed and does not pretend to be the whole
          #     sentence, and the panel it opens is titled "Export
          #     without attachments" with a hint that says "not a
          #     backup" before anything is written. A label that invites
          #     a click is safer here than one that licenses an
          #     assumption, because the click costs nothing and the
          #     assumption costs attachments.
          #
          # The verb it drops is supplied by position: this row sits
          # directly under "Export SQL..." and "Export Markdown...", and
          # reads as the third of them. "Publish HTML..." goes below it,
          # not above: with Publish directly above, this row would read
          # "Publish without attachments" (burl-coordinator, 2026-11-18,
          # following Paul's rename on REVIEW 1519).
          #
          # `...` because it opens the file browser, which is this
          # menu's own convention and is stated by five rows above.
          #
          # ## Under the exports, not beside "Save as..."
          #
          # #336 poses this as the open question: it writes a `.burl`,
          # which argues for the save block, and it is lossy, which
          # argues for the export block. Both placements teach something
          # false, so the tie goes to the one whose failure is
          # survivable.
          #
          # Beside "Save as..." the row sits inside the block a person
          # reaches for when they want a backup, one row from "Import
          # from a copy...", and a mis-click there produces a file that
          # *looks* like a complete copy of everything -- opens,
          # renders, drains back -- and is not. That is the mistake this
          # feature has to make hard, because its cost is somebody
          # deleting the original.
          #
          # Under the exports, its neighbours are three rows that are
          # all understood to write a lossy derivative, and a mis-click
          # produces `notes-html/` instead. What the placement gets
          # wrong is that a stripped `.burl` *is* reintegrable (ADR-0037
          # §Context: it names every merkle root its source names, so it
          # drains back on the terms every other copy gets), which the
          # other three exports are not. That is a feature somebody
          # fails to discover, not data they lose.
          #
          # Last of the exports rather than first, because the ordering
          # inside the block is how much of a `.burl` comes out the
          # other end -- SQL, then markdown, then a file that is still a
          # `.burl`. "Publish HTML..." follows the block: since Paul's
          # rename it is publishing rather than export. It also keeps "Quit" where every
          # existing golden had it, one row from the bottom -- "Help"
          # (#352) becomes the new one-from-the-bottom row and "Quit"
          # stays last, so that invariant survives unchanged even though
          # every golden showing this menu open needed re-recording for
          # the row it added.
          RaylibWidgets::PopupMenu::Entry.new("Without attachments...", "export-stripped"),
          # Paul, REVIEW 1519: export is the notebook as raw files; turning
          # it into a site that looks like burl is publishing.
          RaylibWidgets::PopupMenu::Entry.new("Publish HTML...", "export-html"),
        ])
        # Absent-when-empty like "Dictionary (N)" and "Resolve conflicts
        # (N)" above, on this menu's own standing policy -- a row that
        # opens a panel with nothing in it is a claim this build cannot
        # keep. `HelpText.available?` is false only when a build's
        # `generated/burl-ui-help.txt` went missing (`app_help.cr`), on
        # `fonts.cr`'s "degrade, don't crash" terms; every packaged build
        # anyone actually runs has it.
        #
        # Bare, on "Find"/"Tasks"/"Settings"'s argument: it leaves this
        # menu for a mode (`Mode::Help`) that Escape returns from, and
        # every `...` here means "opens the file browser" while every
        # `>` means "this menu with other rows in it" -- this is
        # neither. Last of the modes-that-Escape-returns-from rather
        # than beside "Settings", because it is about the app rather
        # than the file open in it, which is also why it is the one
        # row here that opens the same panel however many files this
        # session has open. See `app_help.cr`.
        # The history of the footer's notices, beside Help: both are about
        # the app, not the file open in it (plan 285 SLICE 4, ruled
        # 2026-11-24, REVIEW 1751). See `app_notices.cr`.
        entries << RaylibWidgets::PopupMenu::Entry.new("Notices", "notices")
        if HelpText.available?
          entries << RaylibWidgets::PopupMenu::Entry.new("Help", "help")
        end
        entries << RaylibWidgets::PopupMenu::Entry.new("Quit", "quit")
        entries
      end

      # --- "Open recent" (ticket #11) ----------------------------------
      #
      # ## Why this is the same panel, with different rows in it
      #
      # Three shapes were possible: the recent paths inlined into the
      # system menu, a second `PopupMenu` floating beside it, or this --
      # `"open-recent"` reopens the *same* `@file_menu` with the recent
      # list as its entries, the way a drill-down menu works on a small
      # screen.
      #
      # Inlining loses on arithmetic before taste gets a say: the menu
      # opens *upward* from the footer, so its top edge is
      # `footer_y - entries.size * 22`, and eleven fixed entries plus
      # eight recents is 418px in a window whose minimum height is 300.
      # (Ten and 396px when this was written; the "Find" row of #151 made
      # the arithmetic worse, not different.)
      #
      # A second panel loses on everything it drags in behind it. A new
      # `Mode` for its input (and every `case @mode` that would then have
      # to learn about it -- the exact trap HANDOFF.md records twice), a
      # second `update_*`/`draw_*` pair, a second entry in
      # `#modal_overlay_bounds`' occlusion switch, and a second surface
      # for the footer's `☰` toggle to reason about. This shape needs
      # none of it: the mode is still `FileMenu`, the panel is still
      # `@file_menu`, the drawing is still `#draw_file_menu`, Escape and
      # click-away still leave by the one `"escape"` action, and the
      # footer's trigger still closes it. The whole feature is entries.
      #
      # What it costs is a "back" gesture -- Escape leaves the menu
      # entirely rather than returning to the first page. That is the
      # same "exactly one way back from every state"
      # (docs/design/0003-ui-patterns.md) every other overlay here
      # offers, and F10 is one keystroke.
      # ## The height budget, and the `More >` row (#191)
      #
      # Opening upward means the menu's *bottom* edge is the footer's top
      # edge, so the y it opens at is that minus its own height. Both
      # pages of the menu land here, so there is still exactly one place
      # that decides where this menu appears -- and now exactly one place
      # that decides how many rows there is room for.
      #
      # What used to be here was `{footer_y - entries.size * 22, 0}.max`
      # and a long comment saying that the clamp was not a fix. It was
      # not: the window's minimum is 500x300, of which 280px is content,
      # so twelve rows (264px) is the ceiling; the fixed menu is twelve
      # rows on its own, thirteen with "Open recent >" -- which is
      # *always*, because opening a database records it as a recent --
      # and fourteen with #149's "Import from a copy...". The subtraction
      # went negative, the clamp turned "invisible rows at the top" into
      # "the bottom rows tuck under the footer", and either way some row
      # was unreachable at the smallest size burl can be. The row it hid
      # was `Quit`.
      #
      # So the menu pages instead. `Overlay::Budget#rows` says how many
      # fit, and if the entries do not, the last visible row becomes
      # `More >` and the rest go behind it. **That is the same
      # drill-down `Open recent >` already is** -- the same
      # `@file_menu`, the same `Mode::FileMenu`, the same
      # `#draw_file_menu`, the same click-away and the same Escape --
      # which is the whole reason it is the shape chosen over a scrolling
      # `PopupMenu`. A scroll offset would be a change to the widget every
      # popup menu here shares, *and* two more inputs: a wheel, which
      # `BURL_UI_SCRIPT` is structurally blind to, and a keyboard
      # highlight that would have to scroll its row into view. An entry
      # is an entry.
      #
      # `>` and not `...` is this menu's own convention, stated by two
      # rows above: every `...` here opens the file browser, and `>`
      # means "this menu, with other rows in it". This is the second one.
      #
      # The recursion is deliberate and is what makes the ceiling go
      # away rather than move: the overflow is opened through this same
      # method, so a menu three pages long pages three times. Nothing in
      # burl is close to that -- at 500x300 a thirteen-row menu is eleven
      # rows and `More >`, and every window anybody actually uses fits
      # the lot -- but "the next feature hits the ceiling again" was the
      # objection to grouping the export rows, and this is what answers
      # it.
      #
      # `#file_menu_page` is where the arithmetic lives; this method
      # keeps its one job, which is where the panel goes.
      private def open_menu_with(entries : Array(RaylibWidgets::PopupMenu::Entry), keep_width : Bool = false) : Nil
        remember_note_view! # N3: the view the file menu covers
        @mode = Mode::FileMenu
        shown = with_chords(file_menu_page(entries))
        @file_menu_chord_width = file_menu_width(shown, keep_width)
        sync_file_menu_width!
        height = shown.size * FILE_MENU_ROW_H
        top = overlay_budget.top_for(footer_y - height, height)
        @file_menu.open_at(FILE_MENU_X, top, shown)
      end

      # The width the File menu takes while its chord column shows:
      # `FILE_MENU_WIDTH`, widened only as far as the widest row that
      # carries a chord needs (its label, the gap, the chord, and the
      # row's insets). `keep_width` is page two of a paged menu, which
      # must not be narrower than page one, or the menu jumps when
      # `More >` is pressed with Alt held.
      private def file_menu_width(rows : Array(RaylibWidgets::PopupMenu::Entry), keep_width : Bool) : Int32
        need = rows.max_of? do |e|
          c = e.chord
          c ? MENU_LABEL_PAD + measure_text(e.label, MENU_FONT_SIZE) + MENU_CHORD_GAP + measure_text(c, MENU_FONT_SIZE) + MENU_LABEL_PAD + 1 : 0
        end || 0
        widest = {FILE_MENU_WIDTH, need}.max
        keep_width ? {widest, @file_menu_chord_width}.max : widest
      end

      # Whether the chord column shows: only while Alt is held (Paul,
      # 2026-11-25), so the menu a person opens is the width it was before
      # chords existed. Holding Alt alone is bound to nothing; Alt is a
      # modifier in the body's Alt+Up/Alt+Left chords, which the menu,
      # being modal, never reaches.
      private def file_menu_chords_shown? : Bool
        @alt_down.call
      end

      # The width for this frame: wide enough for the chords while they
      # show, the plain `FILE_MENU_WIDTH` otherwise. Run when the menu
      # opens and on every frame it is up, so pressing or releasing Alt
      # with it open widens or narrows it at once.
      private def sync_file_menu_width! : Nil
        @file_menu.width = file_menu_chords_shown? ? @file_menu_chord_width : FILE_MENU_WIDTH
      end

      # Each row whose action the live keymap binds gets that key's
      # chord, in the platform's name for it (#189). It reads `@keymap`,
      # so a key you rebound shows its new chord, and a row with two
      # keys shows the first one in the table. A row nothing binds is
      # left as it was.
      private def with_chords(entries : Array(RaylibWidgets::PopupMenu::Entry)) : Array(RaylibWidgets::PopupMenu::Entry)
        entries.map do |entry|
          row = entry.clickable ? @keymap.rows.find { |r| r.action == entry.action } : nil
          row ? entry.copy_with(chord: KeyBindings.chord_text(row.chord)) : entry
        end
      end

      # The rows of `entries` there is room for, with `More >` in the
      # last slot when there are more, and `@file_menu_overflow` left
      # holding whatever did not make it.
      #
      # The aliasing is worth stating rather than leaving the next reader
      # to check, because it is not obvious that there is any: `More >`
      # hands `@file_menu_overflow` straight back in, so on page two the
      # argument and the field are the *same array*. It is safe because
      # `#first` and `#[]` each build a new array before the field is
      # rebound, and rebinding is the only write to that field anywhere
      # -- nothing here mutates a list the caller is still holding.
      #
      # `capacity < 2` leaves the entries alone: paging needs a slot for
      # the `More >` row *and* a slot for something to be more than, and
      # a window that short cannot be reached (`ui.cr` sets a 300px
      # minimum, which is twelve rows). Clamping rather than looping is
      # the honest answer to a state nothing can produce.
      private def file_menu_page(entries : Array(RaylibWidgets::PopupMenu::Entry)) : Array(RaylibWidgets::PopupMenu::Entry)
        capacity = overlay_budget.rows(FILE_MENU_ROW_H)
        if capacity < 2 || entries.size <= capacity
          @file_menu_overflow = [] of RaylibWidgets::PopupMenu::Entry
          return entries
        end
        shown = entries.first(capacity - 1)
        @file_menu_overflow = entries[(capacity - 1)..]
        shown << RaylibWidgets::PopupMenu::Entry.new("More >", "file-menu-more")
        shown
      end

      # What `More >` dispatches: the rows the last page could not show,
      # through the one method that decides where this menu opens -- so
      # page two is paged by the same rule page one was.
      private def open_menu_overflow! : Nil
        entries = @file_menu_overflow
        # Nothing to show is not reachable from the row (it is only
        # drawn when the overflow is non-empty) but is reachable from a
        # script, and `#open_recent_menu!` already decided what that
        # means: an empty list is no list. Dismissed by hand for the
        # same reason that method gives -- `@actions` is still being
        # assigned when the proc reaching here is type-checked.
        if entries.empty?
          @file_menu.close
          @mode = Mode::Tree
          return
        end
        open_menu_with(entries, keep_width: true)
      end

      # The recent list as menu rows. Row *n* is `open-recent:n`, with
      # nothing else in the list -- no "Back" row, no header -- so that
      # the index a user clicks and the index the action opens are the
      # same number by construction rather than by an offset somebody
      # has to remember.
      #
      # Bounded by `Settings#existing_recent_paths`, which trims to
      # `MAX_RECENT_PATHS` on read as well as on write: `#update_file_menu`
      # *raises* on an entry naming an action `@actions` does not have,
      # and `build_actions` registers exactly `MAX_RECENT_PATHS` of these.
      # Labelled from the whole list at once rather than path by path
      # (ticket #22): two remembered databases both called `notes.burl`
      # drew two identical rows, and telling them apart needs to know
      # what the *other* rows are called. `Settings.recent_labels`
      # returns one label per path in order, so the index a row carries
      # is still its index in `existing_recent_paths`.
      private def recent_menu_entries : Array(RaylibWidgets::PopupMenu::Entry)
        paths = @settings.existing_recent_paths
        Settings.recent_labels(paths).map_with_index do |label, i|
          RaylibWidgets::PopupMenu::Entry.new(label, "open-recent:#{i}")
        end
      end

      # Turns the system menu into the recent list.
      #
      # An empty list dismisses the menu rather than showing an empty
      # panel: `PopupMenu#menu_bounds` is sized from `entries.size`, so
      # zero rows is a zero-height box that would still own every
      # keystroke until Escape -- a mode with nothing in it. Only a
      # script or the failure path in `#open_recent!` can get here with
      # nothing to show (the entry that leads here is not drawn
      # otherwise), and for both of those "the list is empty, so there
      # is no list" is the honest outcome.
      private def open_recent_menu! : Nil
        entries = recent_menu_entries
        if entries.empty?
          # Closed by hand rather than through `@actions["escape"]`,
          # which is the router every other exit in this file uses.
          # This method is reachable from a proc `#build_actions`
          # constructs, and Crystal type-checks a proc literal's body --
          # and every method it calls -- at the point the literal is
          # created, which for that table is *while* `@actions` is
          # still being assigned: one `@actions` reference down this
          # path makes the field itself nilable and the compiler says
          # so ("used before it was initialized"). Nothing is lost by
          # it. Escape's remaining work here (flushing the body,
          # cancelling a drag, disarming a queued removal) is all
          # no-op with a menu on screen.
          @file_menu.close
          @mode = Mode::Tree
          return
        end
        open_menu_with(entries)
      end

      # A document or link the operating system handed this running burl
      # (#111 under #520: macOS delivers these to the app delegate, and
      # `MacOpen` queues them for `ui.cr` to pass here once per frame).
      #
      # One dispatch for the three things that can arrive, so a Mac and a
      # Linux argv end in the same places. An import link goes where it
      # goes on Linux: to `#start_link_pull!` when this burl has a file
      # open (S2), and to `#arrive_cold_import_link!` -- the picker --
      # when it has none, which on a Mac is what a link that LAUNCHED
      # burl looks like, since it arrives here rather than in argv (S3).
      # A `burl://open/` link or a plain path or `file://` URL opens that
      # database the way File > Open does, and anything else is refused
      # rather than guessed at. UNVERIFIED ON macOS -- see `mac_open.cr`.
      #
      # A `burl://note/` link (#520 N4, also UNVERIFIED ON macOS, written
      # blind): see `#receive_note_link!`.
      # An import link that reached this running burl, from the handoff
      # socket or from macOS: pulled into the open notebook (S2), or, with
      # no notebook open, the "Import into which notebook?" picker (S3) --
      # which is also where a second link lands while that picker is up
      # (N4), replacing the first.
      #
      # While the open notebook is away there is a notebook, so not the
      # picker, and nothing to pull into, so not the pull: both would end
      # at the switch or the write the away state refuses. It says so.
      # `@db_file_size` alone cannot tell, since it is nil while away too.
      def receive_import_link!(url : String) : Nil
        # Plan 1509 IDLECPU: handed in by another process, not a key.
        async_changed!
        if notebook_away?
          say_refusal!(Footer::IMPORT_LINK_AWAY)
          return
        end
        # Left first, as a click-away is (plan 285, GUIDEHIDESTRAND).
        return unless guidance_editor_left?(arrival: true)
        @db_file_size.nil? ? arrive_cold_import_link!(url) : start_link_pull!(url)
      end

      # A `burl://note/` link macOS handed this burl (#520 N4). UNVERIFIED
      # ON macOS: written blind on Paul's instruction, compiled for darwin,
      # never run on a Mac.
      #
      # On a Mac every link reaches the one running app, so Paul's order
      # (2026-09-25) is applied here rather than across processes:
      #
      #   1. this notebook holds it: go to it;
      #   2. no notebook open (a link that LAUNCHED burl arrives here, not
      #      in argv): open the recent notebook that holds it, at the note,
      #      or say that none does -- the Linux cold start, in-process;
      #   3. another notebook open: start a NEW burl process with the link,
      #      which then does the Linux walk itself (this burl declines it
      #      over the socket). An open window is never switched to
      #      another file.
      private def receive_note_link!(url : String, target : NoteRef::Target) : Nil
        return if follow_burl_link!(url)
        if NoteRef.home_of?(url, @db.db, synced_notebook_ids)
          arrive_missing_note_link!(url)
          return
        end
        # A notebook is open, on disk or away from its path: step 3. While
        # away `@db_file_size` is nil, which read as step 2's "no notebook"
        # and switched this window, a switch the away state refuses (plan
        # 285, BUG AWAYREADERS).
        if !@db_file_size.nil? || notebook_away?
          spawn_burl_for!(url)
          return
        end
        if (stable_id = target.note_stable_id) &&
           (found = NoteLocator.find(@settings.existing_recent_paths, stable_id))
          return if ask_before_new? { receive_note_link!(url, target) }
          begin
            open_database!(found)
          rescue ex
            # On screen as well as on stderr (plan note 284, slice 4): the
            # window this link arrived in is the only place a desktop
            # launch's person is looking.
            @open_log.puts "burl: #{url.inspect}: #{ex.class}: #{ex.message}"
            say_status!(open_failure_text(found, ex))
            return
          end
          follow_burl_link!(url)
        elsif (hint = target.notebook_hint) &&
              (home = NoteLocator.find_notebook(@settings.existing_recent_paths, hint, sync_record))
          begin
            open_database!(home)
          rescue ex
            @open_log.puts "burl: #{url.inspect}: #{ex.class}: #{ex.message}"
            say_status!(open_failure_text(home, ex))
            return
          end
          arrive_missing_note_link!(url)
        else
          arrive_unheld_note_link!(url)
        end
      rescue ex
        @open_log.puts "burl: #{url.inspect}: #{ex.class}: #{ex.message}"
      end

      # Is this failed open only a file somebody else is writing, which a
      # later try will open? Distinct from every other failure, which
      # means the file is not one burl can read.
      private def open_busy?(ex : Exception) : Bool
        ex.is_a?(Burl::Database::HeldBehind) || ex.is_a?(Burl::Database::OpenBusy)
      end

      # What the footer says when an open made from inside this window
      # fails. A busy file gets `Footer.write_refused`'s sentence -- the
      # words of the approved frame P2 on plan note 284, which Paul's P1
      # ruling gives the one held file that cannot be held (older than
      # this build). Anything else names the file, with the reason on
      # stderr beside it, because a full path and an exception's text do
      # not fit a footer.
      private def open_failure_text(path : String, ex : Exception) : String
        name = File.basename(path)
        open_busy?(ex) ? Footer.write_refused("open #{name}") : "could not open #{name}"
      end

      # Start another burl with `url` as its argument, through the launcher,
      # so the render harness records the request and starts nothing.
      private def spawn_burl_for!(url : String) : Nil
        return unless exe = Process.executable_path
        Platform.start(exe, [url])
      end

      # What the desktop handed over. A failure is an action's: said in the
      # footer, logged, and the window stays.
      def receive_os_open!(entry : String) : Nil
        # Plan 1509 IDLECPU: handed in by the OS, not a key.
        async_changed!
        dispatch_guarded("open-link", -> { open_os_entry!(entry) })
      end

      private def open_os_entry!(entry : String) : Nil
        if entry.starts_with?(BurlUrl::SCHEME + BurlUrl::IMPORT_VERB)
          receive_import_link!(entry)
          return
        end
        request = BurlUrl.parse(entry)
        if request.is_a?(BurlUrl::OpenNote)
          receive_note_link!(entry, request.target)
          return
        end
        path = case request
               when BurlUrl::OpenDatabase
                 File.expand_path(request.path.starts_with?('/') ? request.path : "/#{request.path}")
               when nil
                 entry.starts_with?(BurlUrl::SCHEME) ? nil : BurlUrl.strip_file_scheme(entry)
               end
        unless path && File.exists?(path) && Burl::Database.database_file?(path)
          reason = entry.starts_with?(BurlUrl::SCHEME) ? PULL_UNREADABLE_LINK : "not a burl database, so it was not opened"
          @open_log.puts "burl: #{entry.inspect}: #{reason}"
          say_status!(path ? "#{File.basename(path)}#{Footer::SEPARATOR}#{reason}" : reason)
          return
        end
        begin
          open_database!(path)
        rescue ex
          @open_log.puts "burl: could not open #{path.inspect}: #{ex.class}: #{ex.message}"
          say_status!(open_failure_text(path, ex))
        end
      end

      # Opens the `index`th *existing* recent database -- the row drawn
      # at that position by `#recent_menu_entries`.
      #
      # The list is recomputed here rather than snapshotted when the menu
      # opened, so there is one definition of "the recent databases" and
      # one place it is filtered. The window that leaves open is a file
      # deleted between the frame that drew the row and the click that
      # chose it, in which case the indexes shift by one and the wrong
      # (or no) database opens; the `rescue` below is what keeps even
      # that from being worse than an error message.
      #
      # A failed open is the one thing that earns `#forget_recent!` --
      # see `Settings#existing_recent_paths` for why a merely *missing*
      # path does not. `Database.open` raising here means the path is
      # there and is not a database burl can open, which no amount of
      # waiting for a volume to be mounted will fix. The list is then
      # shown again, minus the row that failed, which is also the
      # feedback: the row the user clicked is visibly gone.
      #
      # **Except a file that is only busy** (plan note 284, slice 4). A
      # file another program is writing is not "not a database": it opens
      # read-only now, and the one busy case left (`#open_busy?`) says so
      # in the footer and keeps its row. Forgetting it was measured
      # dropping a notebook from the list for being in use.
      private def open_recent!(index : Int32) : Nil
        return unless path = @settings.existing_recent_paths[index]?
        @file_menu.close
        begin
          open_database!(path)
          # A reopen lands in the tree through `#reset_to!`, and a show of
          # the notebook already open or a switch waiting for exports does
          # not, so the menu this closed is put back to the tree here.
          @mode = Mode::Tree
        rescue ex
          # The exception's class as well as its message: what comes back
          # from pointing `Database.open` at a file that is not one is a
          # `SQLite3::Exception` whose `message` is empty, and "could not
          # open X: " with nothing after the colon reads like burl lost
          # the reason rather than like there wasn't one. Verified by
          # doing it, not assumed.
          STDERR.puts "burl: could not open recent database #{path}: #{ex.class}: #{ex.message}"
          if open_busy?(ex)
            # Nothing opened, so nothing put the tree back either; the
            # menu closed above would leave `Mode::FileMenu` owning every
            # key with nothing drawn.
            @mode = Mode::Tree
            say_status!(open_failure_text(path, ex))
            return
          end
          @settings.forget_recent!(path)
          @settings.save
          open_recent_menu!
        end
      end

      # Keyboard and mouse both dispatch through `@actions`, the same
      # shape (and the same click-away dismissal) `#update_settings` uses
      # -- see its comment for why a mis-typed action string raises here
      # rather than silently doing nothing.
      private def update_file_menu : Nil
        sync_file_menu_width!
        return if dispatch_keys(Keys::Chain::FileMenuCommit) { |row| fire!(row); true }
        dispatch_keys(Keys::Chain::FileMenuKeys) { |row| fire!(row); true }

        return unless Raylib::MouseButton::Left.pressed?
        file_menu_press!(Raylib.get_mouse_x, Raylib.get_mouse_y)
      end

      # A press at (mx, my) while the menu is open: the real press, from
      # `#update_file_menu`, and a scripted `click:x:y` (`#scripted_click`),
      # so both take one path (FILEROUTE).
      private def file_menu_press!(mx : Int32, my : Int32) : Nil
        # The footer's own trigger is not a click-away. raygui's button
        # fires on *release* (see `FooterSurface#draw` and
        # `App#footer_menu_pressed`), so
        # without this a click on it while the menu is open would close
        # the menu here on the press and reopen it there on the release
        # -- a toggle that visibly does nothing. Left to the button,
        # which closes it properly.
        return if in_footer_menu?(mx, my)
        idx = @file_menu.index_at(mx, my)
        dispatch_file_menu_entry(idx ? @file_menu.entries[idx].action : "escape") # click-away dismisses
      end

      # Return on the highlighted row runs it exactly as a click on that
      # row would. With no row highlighted it does nothing and the menu
      # stays open: Return is not a way to dismiss it, Escape is.
      private def activate_file_menu_highlight! : Nil
        return unless action = @file_menu.highlighted_action
        dispatch_file_menu_entry(action)
      end

      private def dispatch_file_menu_entry(action : String) : Nil
        unless act = @actions[action]?
          raise "burl: file menu entry #{action.inspect} has no matching action"
        end
        # Closed before dispatching, not after: "Settings" hands over to a
        # different mode with its own panel, and a File menu still marked
        # open underneath it would draw on the next frame.
        @file_menu.close
        # `#enter_decorate!` takes the mode only from the tree, the body
        # editor or the Search drawer, and the menu is `FileMenu`, so
        # without this it returns and the row does nothing. The menu has
        # just closed, so the keys are the tree's again (the line below
        # does the same for rows that open nothing); Esc lands on the tree.
        @mode = Mode::Tree if action == "decorate" && @mode == Mode::FileMenu
        act.call
        file_menu_keys_to_tree!
      end

      # A row that opens no mode and no menu of its own ("Save", "Show
      # note ids") would leave the keys with a menu that is no longer
      # drawn, so they go back to the tree (#354). Ctrl+Q calls this too:
      # it runs "quit" without the dispatch above, and the window stays up
      # while the close waits for the lock or for an export.
      private def file_menu_keys_to_tree! : Nil
        @mode = Mode::Tree if @mode == Mode::FileMenu && !@file_menu.open?
      end

      private def draw_file_menu : Nil
        draw_popup_menu(@file_menu)
        # The menu's own region, so ink the Alt-held chord column draws
        # past the tree pane is declared rather than borrowed from `tree`.
        b = @file_menu.menu_bounds
        record_region("menu", b.x, b.y, b.w, b.h)
      end

      # --- the file browser: open, create, copy, export ----------------

      private def open_file_browser!(purpose : BrowsePurpose = BrowsePurpose::OpenDatabase,
                                     start_dir : String? = nil) : Nil
        prepare_file_browser_state!(purpose, start_dir)
        remember_note_view! # N3: the view the file browser covers
        @mode = Mode::FileBrowser
        sync_browse_name!
      end

      # Plan 186 slice 9b: the panel Decorate mode freezes, set up as
      # `#open_file_browser!` sets it up for opening a database, with no
      # mode. `#close_file_browser!` undoes it when the panel is unfrozen.
      def prepare_frozen_file_browser! : Nil
        prepare_file_browser_state!(BrowsePurpose::OpenDatabase, nil)
        sync_browse_name!
      end

      private def prepare_file_browser_state!(purpose : BrowsePurpose, start_dir : String?) : Nil
        @browse_error = nil
        @browse_notice = nil
        @browse_purpose = purpose
        # Counted once per opening for `#browse_hint`, and from the
        # database rather than from the footer's `@queued_conflicts` and
        # `@queued_write_conflicts`: the second is set only by
        # `#refresh_body_conflicts!`, so what the hint says would depend
        # on when a body was last built.
        @browse_conflicts = @db.pending_conflict_count + @db.write_conflict_count
        @browse_shortcuts = Burl::Strip.shortcut_count(@db.db)
        # Starts in the directory the current database lives in, which is
        # overwhelmingly where the next one is too -- and it is the one
        # directory this app can name without guessing at the user's
        # habits. That reasoning is weakest for `AttachFile` (the file
        # being attached is as likely to be in ~/Downloads as beside the
        # `.burl`), and it is still the honest default: burl has no
        # last-used-directory memory yet, and inventing a hardcoded
        # ~/Documents would be guessing rather than knowing.
        #
        # `start_dir` is the one caller that knows better (#520 S3):
        # the import picker's Browse, whose session has no file yet, so
        # "where the current database lives" names nothing useful.
        @file_browser = RaylibWidgets::FileBrowser.new(start_dir || File.dirname(File.expand_path(@db.path)),
          listing: purpose.listing)
        @browse_root_dir = @file_browser.not_nil!.directory
        # A fresh scrollbar per opening, not a cleared one: the offset it
        # is holding is an index into the *previous* browser's listing,
        # and reopening the picker somewhere else with a mid-list offset
        # would show a directory scrolled to a row nobody chose.
        @file_browser_scroll = RaylibWidgets::Scrollbar.new
        # #248: cleared rather than left holding the last browser's
        # name, and cleared to `""` rather than to the proposal --
        # `#sync_browse_name!` computes that against the directory this
        # browser actually opened in, and it can only tell an untouched
        # field from a typed one if both halves start equal.
        @browse_name_proposed = ""
        @browse_name_field.clear
        forget_export_links!
      end

      # The panel's error line, from a purpose's own file (app_fork.cr):
      # `@browse_error` is this file's to write.
      private def browse_failed!(message : String?) : Nil
        @browse_error = message
      end

      private def close_file_browser! : Nil
        @file_browser = nil
        @browse_error = nil
        @browse_notice = nil
      end

      # The panel's own title: a string that gets drawn in a title bar,
      # and nothing else. It used to double as a toolkit window
      # identifier, so the five purposes below were five windows rather
      # than one panel with five titles (ADR-0018) -- an invisible
      # contract this no longer has to keep.
      private def browse_title : String
        case @browse_purpose
        in BrowsePurpose::ImportCopy     then "Import from a copy"
        in BrowsePurpose::ImportTarget   then IMPORT_PICK_TITLE
        in BrowsePurpose::OpenDatabase   then FILE_BROWSER_TITLE
        in BrowsePurpose::NewDatabase    then "New database"
        in BrowsePurpose::SaveAs         then "Save as"
        in BrowsePurpose::ExportSql      then "Export SQL"
        in BrowsePurpose::ExportMarkdown then "Export Markdown"
        in BrowsePurpose::ExportHtml     then "Publish HTML"
        in BrowsePurpose::AttachFile     then "Attach file"
        in BrowsePurpose::PictureSticker then "Add a picture"
        in BrowsePurpose::IdentityKey    then "Use a key file"
        in BrowsePurpose::GetNotebook    then GET_TITLE
          # The panel's title says the whole verb rather than the menu
          # row's shorter one. It is the last surface before the write,
          # and a title bar reading "Export" would have dropped the only
          # words that say what this export leaves out.
        in BrowsePurpose::ExportStripped then "Export without attachments"
        in BrowsePurpose::Fork           then fork_title
        end
      end

      # The verb on the confirm button. Exhaustive `case ... in` here and
      # in every other per-purpose method: a sixth purpose added later
      # should fail to compile, not silently render a blank button.
      private def browse_confirm_label : String
        case @browse_purpose
        in BrowsePurpose::ImportCopy     then "Import"
        in BrowsePurpose::ImportTarget   then "Open"
        in BrowsePurpose::OpenDatabase   then "Open"
        in BrowsePurpose::NewDatabase    then "Create"
        in BrowsePurpose::SaveAs         then "Save as"
        in BrowsePurpose::ExportSql      then "Export"
        in BrowsePurpose::ExportMarkdown then "Export"
        in BrowsePurpose::ExportHtml     then "Publish"
        in BrowsePurpose::AttachFile     then "Attach"
        in BrowsePurpose::PictureSticker then "Add"
        in BrowsePurpose::IdentityKey    then "Use"
        in BrowsePurpose::GetNotebook    then GET_TITLE
          # "Export", like its two siblings: the button says which
          # kind of gesture this is, and the panel's title above it has
          # already said which export. Publish HTML's button says
          # "Publish", the gesture its own menu row and title name since
          # Paul's rename (REVIEW 1519). A button reading "Export without
          # attachments" would be the only one here wider than its own
          # row.
        in BrowsePurpose::ExportStripped then "Export"
        in BrowsePurpose::Fork           then "Fork"
        end
      end

      # What a destination purpose *proposes* to write, in the directory
      # the browser is currently showing: `{stem, extension}`, before
      # the collision check below.
      #
      # Derived from the open database's own name, which until #248 was
      # the whole story because there was nowhere to ask. It is now the
      # opening offer: `#sync_browse_name!` loads the stem into
      # `@browse_name_field`, and what actually gets written is whatever
      # is in that field when the button is pressed.
      private def destination_name : Tuple(String, String)?
        base = File.basename(@db.path, RaylibWidgets::FileBrowser::EXTENSION)
        case @browse_purpose
        # The three purposes that pick a file that already exists write
        # nothing and so name nothing.
        in BrowsePurpose::ImportCopy     then nil
        in BrowsePurpose::ImportTarget   then nil
        in BrowsePurpose::OpenDatabase   then nil
        in BrowsePurpose::AttachFile     then nil
        in BrowsePurpose::PictureSticker then nil
        in BrowsePurpose::IdentityKey    then nil
        in BrowsePurpose::GetNotebook    then {get_stem, RaylibWidgets::FileBrowser::EXTENSION}
        in BrowsePurpose::NewDatabase    then {"untitled", RaylibWidgets::FileBrowser::EXTENSION}
          # No `-copy` suffix -- `SaveCopy`, which proposed one, is gone
          # (#196). This is the session getting its real name, and for the
          # case that
          # motivates it (a never-saved session, whose `@db.path` is
          # `$PWD/untitled.burl` -- `App.untitled_path`) `base` is already
          # exactly the right proposal, "untitled".
        in BrowsePurpose::SaveAs    then {base, RaylibWidgets::FileBrowser::EXTENSION}
        in BrowsePurpose::ExportSql then {base, ".sql"}
          # A directory, not a file: "Export Markdown" writes one `.md`
          # per note (`Database#export_markdown`), so the thing being
          # named here is the folder they go in.
        in BrowsePurpose::ExportMarkdown then {"#{base}-markdown", ""}
          # Also a directory, for the same reason: "Export HTML" writes
          # an `index.html` plus one page per note
          # (`Database#export_html`).
        in BrowsePurpose::ExportHtml then {"#{base}-html", ""}
          # A `.burl` again, and `-light` rather than no suffix at all
          # (#336). ADR-0037's own framing is that a stripped file has
          # to look **light, not corrupt**, and the proposed filename is
          # the first place anybody meets that word -- before the hint
          # line, before the footer, and in the one string that outlives
          # the session and turns up in a directory listing months
          # later.
          #
          # It also removes a wrong claim rather than only adding a
          # right one. With no suffix the proposal is `base`, which
          # collides with the open database in the directory the
          # browser opens on, so `#uniquified_stem` counts past it and
          # offers `notes-2.burl`. That name says "my second copy of
          # notes" -- a backup -- which is exactly the reading this
          # whole row is written to prevent.
        in BrowsePurpose::ExportStripped then {"#{base}-light", RaylibWidgets::FileBrowser::EXTENSION}
        in BrowsePurpose::Fork           then {fork_stem, RaylibWidgets::FileBrowser::EXTENSION}
        end
      end

      # The stem this purpose proposes for `dir`, with the collision
      # already counted out: `untitled`, then `untitled-2`, and so on.
      #
      # **This loop is where it always was, one method over.** Until
      # #248 it lived in `#destination_path` and ran on every frame the
      # hint line was drawn, which is what made it track the directory
      # the browser navigated to. It now runs when the field is seeded
      # -- at open, and again on every directory change while the name
      # is still untouched (`#sync_browse_name!`) -- which tracks the
      # same thing, and additionally puts the answer somewhere the user
      # can see and overrule.
      #
      # Note for #263, which is measuring exactly this loop: the
      # nondeterminism it is investigating has not moved anywhere. Which
      # name comes out still depends on what is in the directory at that
      # instant; the instant is now "when the browser opened" rather
      # than "this frame", and for a scenario that opens the browser
      # once those are the same instant.
      #
      # A Save As copy still waiting for exports to land counts as taken
      # (burl-3a's W4, the coordinator's ruling): its file is not on disk
      # yet, and without this a second Save As in the same wait proposed
      # the same name.
      private def uniquified_stem(dir : String, stem : String, extension : String) : String
        taken = ->(name : String) { path = File.join(dir, name); File.exists?(path) || queued_copy?(path) }
        return stem unless taken.call("#{stem}#{extension}")
        suffix = 2
        while taken.call("#{stem}-#{suffix}#{extension}")
          suffix += 1
        end
        "#{stem}-#{suffix}"
      end

      # Load the proposal into the field, if the user has not made the
      # name their own.
      #
      # Called once per frame from `#update_file_browser` rather than
      # only when the browser opens, because a destination browser is a
      # list of folders to walk into and the proposal is about the
      # folder it is currently showing: navigating from a directory
      # holding `untitled.burl` to one that does not should stop
      # proposing `untitled-2`. Comparing against `@browse_name_proposed`
      # is what keeps that from throwing away a name somebody typed
      # before navigating -- see the ivar for why that comparison rather
      # than a flag.
      private def sync_browse_name! : Nil
        return unless browser = @file_browser
        return unless @browse_purpose.destination?
        return unless name = destination_name
        return unless @browse_name_field.text == @browse_name_proposed
        stem, extension = name
        proposed = uniquified_stem(browser.directory, stem, extension)
        return if proposed == @browse_name_proposed
        @browse_name_proposed = proposed
        # `select_all`, which is what every Save As dialog does and what
        # the rename row already does here (#188): the proposal is a
        # guess, and the first character typed should replace it rather
        # than land in the middle of it.
        @browse_name_field.set(proposed, select_all: true)
      end

      # Whether the name in the field is the user's rather than burl's.
      # The distinction #248 is about: a derived name that collides
      # takes a suffix, a chosen one is refused.
      private def browse_name_chosen? : Bool
        @browse_name_field.text != @browse_name_proposed
      end

      # The full path a destination purpose would write right now, or nil
      # for "Open database" (which writes nothing) and for a field that
      # cannot name a file.
      #
      # **It can now be an existing path**, which it never used to be,
      # and that is #248's real change rather than the field itself.
      # Every write path behind this refuses to overwrite
      # (`Database#save_copy_to`/`#export_sql`/`#export_markdown`, and
      # `Database.create` before all of them), so nothing is at risk
      # either way; what differs is who gets told. A *derived* collision
      # is burl's own proposal landing on a file burl also named, and
      # counting past it is the right answer and the one this has always
      # given. A *chosen* collision is somebody typing the name of a
      # file that is already there, and silently writing `notes-2.burl`
      # answers a question they did not ask. So the path comes back as
      # typed and `#confirm_browse_destination` refuses it, with
      # `#browse_hint` saying so before the button is ever pressed.
      #
      # `nil` for an empty field or for `.`/`..`, which are the two
      # strings that are neither a filename nor something to explain: a
      # separator cannot get in here at all, because `#browse_type_char`
      # and `#browse_paste!` filter it at the two doors the way
      # `#theme_type_char` filters a non-hex character.
      def destination_path : String?
        return nil unless browser = @file_browser
        return nil unless name = destination_name
        _stem, extension = name
        typed = @browse_name_field.text.strip
        return nil if typed.empty? || typed == "." || typed == ".."
        File.join(browser.directory, "#{typed}#{extension}")
      end

      # A chosen name that is already taken. Not an error the app has
      # hit -- it is a state the panel is *in*, recomputed per frame,
      # which is why it is a predicate here rather than a string in
      # `@browse_error`: navigating to a different folder should clear
      # it without anything having to remember to.
      private def browse_name_taken? : Bool
        return false unless @browse_purpose.destination?
        return false unless browse_name_chosen?
        return false unless path = destination_path
        File.exists?(path)
      end

      # The line under the list: a successful no-op, whatever went
      # wrong, or what this panel is about to do -- in that order. ASCII
      # only, like every other string this app draws -- `footer.cr` says
      # why, and why an en dash stays out even though the atlas
      # (`Fonts::CODEPOINTS`) carries one now.
      private def browse_hint : String
        return @browse_notice.not_nil! if @browse_notice
        return @browse_error.not_nil! if @browse_error
        hint = App.file_browser_hint(browse_confirm_label)
        return hint unless @browse_purpose.destination?
        return get_where_hint(destination_path) if @browse_purpose.get_notebook?
        # #248's two refusals, said *before* the button is pressed,
        # which is the entire difference between a prompt and an error
        # message. Recomputed per frame like the "writes X here" line
        # below it has always been, so typing a different name or
        # navigating to a different folder clears them with nothing
        # having to remember to -- which is why neither of these is a
        # `@browse_error`.
        if browse_name_taken? && (taken = destination_path)
          return "#{File.basename(taken)} is already here; type another name"
        end
        return "type a name for what to write here" unless path = destination_path
        # #336 made the stripped export the first purpose here whose hint
        # says what the write *costs* rather than only where it lands;
        # #420 and #433 extend that to every copy (plan 285, frames
        # 420-433 sheets 1-4 as Paul approved them, 2026-10-15). What a
        # copy carries is said before the button: open conflicts travel
        # with it, shortcuts stay behind.
        #
        # This is the sentence the whole row exists for. ADR-0037 §4
        # argues that what decides whether a stripped file reads as
        # *light* or as *corrupt* is whether its absences are named, and
        # the menu is where somebody first learns which kind of copy
        # they are about to make. "not a backup" is the half that cannot
        # be inferred from "without attachments": a person who has never
        # met git-annex reads a smaller copy of their notes as a smaller
        # copy of their notes.
        #
        # **Said here, before the button, rather than in a confirmation
        # after it.** burl has no are-you-sure dialog and this is not the
        # feature to invent one for: nothing is discarded, the source
        # keeps every byte (`#publish_stripped_snapshot_to` never opens
        # it for writing), and the worst a mistaken click costs is a file
        # on disk that is smaller than expected. A modal over a
        # non-destructive write is how people learn to click through
        # modals. What a person does need is the numbers *afterwards*,
        # and `Footer.stripped_export` is where those go -- measured,
        # rather than guessed at from a dry run this has no way to make.
        #
        # It replaces the navigation half rather than joining it: the
        # hint wraps to three lines and then truncates (`HINT_MAX_LINES`),
        # an invariant of the render harness is that it must never
        # truncate, and both sentences together are four lines at the
        # 500x300 the panel clamps to. Between "here is what this costs"
        # and "double-click opens a folder", the first is the one that
        # cannot be learned any other way. Paul chose the same trade for
        # all five copies (285: "Replace it, as Export without
        # attachments already does"). The file name goes too: it is in
        # the Name field above, and with it the worst counts (1,248
        # conflicts, 37 shortcuts, a 45-character name) did not fit
        # three lines at 500x300.
        #
        # Deleted notes kept as history are not named. They do travel in
        # a Save As or SQL copy, and Paul ruled to leave that unannounced
        # (285, 2026-10-15).
        carries = Footer.copy_carries(@browse_conflicts, @browse_shortcuts)
        case @browse_purpose
        when .save_as?, .export_sql?
          return "copies the whole notebook#{carries}"
        when .export_stripped?
          return "copies the notebook without attachment bytes, not a backup#{carries}"
        when .export_markdown?, .export_html?
          return "writes the notes as they are now"
        when .fork?
          return fork_hint || FORK_IMPORT_HINT
        else
          # New database: an empty file, which carries nothing.
        end
        # "Double-click" first and "Enter" second, now that both work:
        # the mouse is what someone looking at a list of folders reaches
        # for, and a hint that names only the keyboard is why the
        # keyboard was the only way in for as long as it was.
        "writes #{File.basename(path)} here; double-click or Enter opens a folder"
      end

      # Confirms whatever the browser has selected: a directory just
      # navigates (the picker stays open), a file is acted on for real.
      #
      # In a destination purpose there are no file rows at all, so this
      # is navigation and nothing else -- the write is
      # `#confirm_browse_destination` below, on its own button.
      #
      # The `rescue` is deliberately broad, and covers both file-picking
      # purposes for the same reason. Every failure mode of pointing
      # `Database.open` at an arbitrary file the user picked -- deleted
      # between listing and clicking, unreadable, not actually SQLite,
      # a database from a newer schema -- surfaces as a different
      # exception class from a different library, and none of them are a
      # reason to take the whole app down with a note still open in it.
      # Attaching has the same shape plus one failure the schema raises
      # itself (a note cannot hold two attachments of the same name --
      # `sqlar`'s primary key, deliberately left to SQLite by
      # `Burl::Attachments#add`), and it is the case that makes the panel
      # staying open with a message load-bearing rather than tidy: "you
      # already attached a file called that" is something the user can
      # act on by picking a different file, right there in the list they
      # are still looking at.
      private def activate_browser_selection : Nil
        return unless browser = @file_browser
        return unless path = browser.activate
        begin
          case @browse_purpose
          in BrowsePurpose::OpenDatabase
            open_database!(path)
            close_file_browser!
            # As for attaching below: a show of the notebook already open,
            # or a switch waiting for exports, does not pass through
            # `#reset_to!`. Without this the mode stays FileBrowser with
            # no browser until `#update_file_browser`'s escape a frame on.
            @mode = Mode::Tree
          in BrowsePurpose::ImportCopy
            # The one arm here that decides for itself whether the panel
            # closes. A drain with nothing to do leaves the browser open
            # with the reason in its hint line, because the next move is
            # almost certainly to pick a different file out of the list
            # already on screen. See `#import_copy!`.
            import_copy_picked(path)
          in BrowsePurpose::ImportTarget
            import_into!(path)
          in BrowsePurpose::AttachFile
            attached = attach_file!(path)
            close_file_browser!
            # Attaching leaves the app exactly where it was, so this puts
            # the mode back itself, as the OpenDatabase arm above does.
            @mode = Mode::Tree
            # Plan 418 slice 1b: an SVG naming local pictures offers them.
            attached.try { |svg| offer_svg_pictures!(svg, path) }
          in BrowsePurpose::PictureSticker
            # The panel stays open with the picture chosen, or the footer
            # says why it was not added (frames pic-3 and pic-4).
            close_file_browser!
            @mode = Mode::Tree
            add_stamp_picture!(path)
          in BrowsePurpose::IdentityKey
            # Back into the walkthrough, or the panel stays open with the
            # reason when the file is not a key burl can use.
            if refusal = identity_take_key_file!(path)
              @browse_error = refusal
            else
              close_file_browser!
            end
          in BrowsePurpose::NewDatabase,
             BrowsePurpose::SaveAs,
             BrowsePurpose::ExportSql, BrowsePurpose::ExportMarkdown,
             BrowsePurpose::ExportHtml, BrowsePurpose::ExportStripped,
             BrowsePurpose::Fork, BrowsePurpose::GetNotebook
            return
          end
        rescue ex
          @browse_error = could_not_use_text(path, ex)
        end
      end

      # The line a file the person picked was refused with, said in the
      # panel they are looking at: the File menu's browser, and the Serve
      # panel's Pull for the copy it fetched (`#pull_handoff?`). A busy
      # file says what the approved frame P2 says (plan note 284). A drain
      # refused for a note here that burl cannot read names it with the
      # selection's sentence, without the parse's reason (plan 280,
      # lane-unreadactions).
      private def could_not_use_text(path : String, ex : Exception) : String
        return open_failure_text(path, ex) if open_busy?(ex)
        cause = ex.is_a?(Burl::Merkle::UnreadableNote) ? ex.sentence : ex.message
        "could not use #{File.basename(path)}: #{cause}"
      end

      # Performs a destination purpose against the directory on screen:
      # create the new database, write the copy, write the export.
      #
      # `flush_body!` first, and gated on the *body autosaver* rather
      # than on `@mode == Mode::EditBody` the way `#open_database!` and
      # `#shutdown!` gate theirs. That is not a style difference: by the
      # time this runs the mode is `FileBrowser`, two mode changes past
      # the editor, so a mode check here would never fire and every one
      # of these four operations would read a database missing whatever
      # the user typed just before opening the menu. `Autosaver#dirty?`
      # is the direct question -- "is there an edit in the buffer that
      # SQLite has not seen" -- and it is true exactly when there is
      # something to flush, in any mode.
      #
      # Broad `rescue`, same reasoning as `#activate_browser_selection`:
      # a full disk, a read-only directory or a path that vanished
      # between listing and clicking are all ordinary, and none of them
      # is a reason to lose the session. The panel stays open with the
      # message in it.
      private def confirm_browse_destination : Nil
        return unless @browse_purpose.destination?
        # #248's two refusals: a field that names nothing, and a chosen
        # name that is already taken.
        #
        # Neither sets `@browse_error`, and that is deliberate rather
        # than an omission. `#browse_hint` is already saying both of
        # them, in red, on every frame -- so the panel has been refusing
        # since before the button was pressed, which is what makes this
        # a prompt rather than an error message. A copy in
        # `@browse_error` would be a second statement of the same fact
        # that nothing clears: typing a different name would fix the
        # live hint and leave the stale sentence sitting on top of it.
        return unless path = destination_path
        return if browse_name_taken?
        begin
          flush_body! if @body_autosaver.dirty?
          case @browse_purpose
          in BrowsePurpose::ImportCopy   then return
          in BrowsePurpose::ImportTarget then return
          in BrowsePurpose::OpenDatabase then return
          in BrowsePurpose::NewDatabase  then new_database!(path)
          in BrowsePurpose::SaveAs       then save_as!(path)
            # Off the frame (plan 196 S3): the panel closes now, and the
            # footer's save zone narrates the export until it lands
            # (`app_export_jobs.cr`). HTML is the whole tree:
            # `Database#export_html` also takes a `root_id` for a subtree,
            # which nothing in the UI reaches yet. The stripped export
            # still narrates in the file zone afterwards (#336).
          in BrowsePurpose::ExportSql, BrowsePurpose::ExportMarkdown,
             BrowsePurpose::ExportHtml, BrowsePurpose::ExportStripped
            start_export!(@browse_purpose, path)
          in BrowsePurpose::Fork        then return unless fork_to!(path)
          in BrowsePurpose::GetNotebook then return get_where_confirmed!(path)
            # Guarded out by the `destination?` check above; spelled here
            # so the `in` stays exhaustive.
          in BrowsePurpose::AttachFile, BrowsePurpose::IdentityKey, BrowsePurpose::PictureSticker then return
          end
          close_file_browser!
          @mode = Mode::Tree
        rescue ex
          @browse_error = "could not write #{File.basename(path)}: #{ex.message}"
        end
      end

      # Writes the stripped `.burl` and narrates what it cost (#336,
      # ADR-0037).
      #
      # **The session does not follow the copy**, which is the whole of
      # `BrowsePurpose::ExportStripped`'s comment and is why this sits
      # beside `@db.export_sql(path)` rather than beside `#save_as!`.
      # `#publish_stripped_snapshot_to` never opens `@db.path` for
      # writing -- it is a `VACUUM INTO` out of a read transaction, with
      # the strip happening on the temporary -- so the open database is
      # exactly as it was, attachments included.
      #
      # `#refresh_db_file_size` first, and it is not defensive.
      # `@db_file_size` is refreshed from `#update`, and `run_script`
      # replays an entire `BURL_UI_SCRIPT` *before* the first `#update`
      # runs -- so a scripted `export-stripped,browse-confirm` would read
      # a `nil` here and photograph a footer with no "before" size in it,
      # which is a message no person ever sees. Same trap, same fix, as
      # `#file_menu_entries`' direct call to `#refresh_queued_conflicts`.
      #
      # No rescue of its own: the caller's `rescue` already leaves the
      # panel open with `could not write <name>: <reason>` in the hint
      # line, which is the right answer for a full disk or a read-only
      # directory and is the same answer the other four destination
      # purposes get.
      private def export_stripped!(path : String) : Nil
        refresh_db_file_size
        was = @db_file_size
        report = @db.publish_stripped_snapshot_to(path)
        @link_status = Footer.stripped_export(File.basename(path),
          attachments: report.attachments, named_bytes: report.raw_bytes,
          collapsed: report.collapsed, was_bytes: was, now_bytes: File.size(path), renamed: report.renamed)
        @link_status_frame = @frame
      end

      # Where the browser panel sits: centred, clamped to the window.
      # Read by three places that must agree exactly -- `#draw_file_browser`
      # below (and every hit test in `#update_file_browser`, all of which
      # derive from it), the "panel.file_browser" region `app_regions.cr`
      # declares, and `app_draw.cr`'s occlusion test for tree rows hidden
      # behind it -- so it is computed once here rather than three times.
      # Centred in the *content* area rather than the window, now that
      # the bottom `FOOTER_H` pixels are the footer: a panel centred on
      # the whole window would sit over the save-state indicator, and
      # this one is modal precisely while a database swap is being
      # decided -- which is when that indicator matters most.
      def file_browser_bounds : Tuple(Int32, Int32, Int32, Int32)
        w = {@browse_purpose.fork? ? FORK_PANEL_W : FILE_BROWSER_MAX_W, @window_w - 2 * FILE_BROWSER_MARGIN}.min
        # Export HTML's Links rows (app_export_links.cr) grow the panel
        # rather than the list shrinking for them (frames E2, E3), and
        # Fork's box section does the same (fork-dialog).
        h = {FILE_BROWSER_MAX_H + export_links_h + fork_section_h, content_h - 2 * FILE_BROWSER_MARGIN}.min
        {(@window_w - w) // 2, (content_h - h) // 2, w, h}
      end

      # The list's rectangle inside the panel: everything between the
      # title bar and the hint line. `#update_file_browser` hit-tests
      # clicks against it and `#draw_file_browser` paints rows into it,
      # both from here, so a click always resolves against the pixels the
      # user was actually looking at.
      private def file_browser_list_bounds : Tuple(Int32, Int32, Int32, Int32)
        x, y, w, h = file_browser_bounds
        {x + FILE_BROWSER_PAD, y + FILE_BROWSER_TITLE_H + browse_header_h + fork_section_h,
         w - 2 * FILE_BROWSER_PAD, {h - file_browser_chrome_h, 0}.max}
      end

      # The "from HOST:PORT" line under the title while the browser is
      # choosing where an import link lands (#520 S3, the approved
      # frame), and nothing for every other purpose.
      private def browse_source_line : String?
        return nil unless @browse_purpose.import_target?
        import_link_address.try { |address| "from #{address}" }
      end

      # The directory the browser is showing, for its own line under the
      # title (#248, plan 1607; Paul chose "its own line under the title,
      # home as ~, long paths elided from the start").
      #
      # Home is written `~`. A path too wide for the panel loses whole
      # leading folders behind `...`, because the folder you are in is the
      # part that matters, and only when the last folder alone is too wide
      # does it lose characters. ASCII, like every string here: the atlas
      # bakes `Fonts::CODEPOINTS` and nothing outside it.
      #
      # Under `BURL_UI_CLOCK` the harness's temp directory is replaced by
      # the fixed `~/notes/work`, with whatever lies below the opening
      # directory kept, so the goldens do not depend on where the run's
      # temp folder was. Only the drawing is pinned; the browser still
      # lists the real directory.
      private def browse_path_text : String
        return "" unless browser = @file_browser
        _, _, w, _ = file_browser_bounds
        BrowsePath.fit(display_directory(browser.directory), w - 2 * FILE_BROWSER_PAD) { |s| measure_text(s, MENU_FONT_SIZE) }
      end

      HARNESS_BROWSE_ROOT = "~/notes/work"

      private def display_directory(dir : String) : String
        if CLOCK_OVERRIDE
          return HARNESS_BROWSE_ROOT if dir == @browse_root_dir
          return HARNESS_BROWSE_ROOT + dir.lchop(@browse_root_dir) if dir.starts_with?(@browse_root_dir + "/")
        end
        home = ENV["HOME"]?.presence
        return "~" if home && dir == home
        return "~" + dir.lchop(home) if home && dir.starts_with?(home + "/")
        dir
      end

      private def browse_source_h : Int32
        browse_source_line ? FILE_BROWSER_HINT_H : 0
      end

      # Everything between the title rule and the list: the directory line
      # (every purpose, #248) and the import picker's "from" line.
      private def browse_header_h : Int32
        browse_path_h + browse_source_h
      end

      private def browse_path_h : Int32
        FILE_BROWSER_HINT_H
      end

      # Everything in the panel that is not the scrolling list, for this
      # frame. A method rather than `FILE_BROWSER_CHROME_H` because the
      # hint is no longer one line tall (#197): a refusal wraps to as
      # many as it needs, and the list gives up exactly that much room.
      #
      # The list shrinking is the point, not a side effect. The other two
      # ways to fit a long refusal are to clip it -- which is the bug --
      # or to grow the panel, which moves the buttons out from under the
      # cursor that is on its way to them.
      private def file_browser_chrome_h : Int32
        FILE_BROWSER_TITLE_H + browse_header_h + browse_hint_lines.size * FILE_BROWSER_HINT_H +
          FILE_BROWSER_BUTTON_H + 2 * FILE_BROWSER_PAD +
          (@browse_purpose.destination? ? FILE_BROWSER_NAME_H : 0) + export_links_h + fork_section_h + import_stop_h
      end

      # The filename row's band (#248), between the list and the hint.
      #
      # Stacked upward from the hint the way the hint stacks upward from
      # the buttons, and for the same reason that comment gives: the
      # hint grows a line when a refusal wraps, and a name row anchored
      # to the top of the chrome would slide under it.
      #
      # A method rather than arithmetic in `#draw_file_browser_name`
      # because two things read it -- the drawing and
      # `#file_browser_name_field_bounds` below, which the caret has to
      # agree with to the pixel.
      def file_browser_name_bounds : Tuple(Int32, Int32, Int32, Int32)
        x, _, w, _ = file_browser_bounds
        _, hint_top, _, _ = file_browser_hint_bounds
        {x + FILE_BROWSER_PAD, hint_top - FILE_BROWSER_NAME_H,
         w - 2 * FILE_BROWSER_PAD, FILE_BROWSER_NAME_H}
      end

      # The box inside that row: everything right of the label.
      private def file_browser_name_field_bounds : Tuple(Int32, Int32, Int32, Int32)
        nx, ny, nw, _ = file_browser_name_bounds
        label_w = measure_text(FILE_BROWSER_NAME_LABEL, MENU_FONT_SIZE) + FILE_BROWSER_PAD
        {nx + label_w, ny + (FILE_BROWSER_NAME_H - FILE_BROWSER_FIELD_H) // 2,
         {nw - label_w, 0}.max, FILE_BROWSER_FIELD_H}
      end

      # The hint, wrapped to the panel's width.
      #
      # Ordinary hints are short and come back as one line, so nothing
      # about the common case changes. A refusal is the case this exists
      # for: `#activate_browser_selection` deliberately leaves the
      # browser *open* on a refusal because the message says what to do
      # instead, and a message clipped at "not a published copy.." says
      # the opposite of what it knows.
      #
      # Capped at `HINT_MAX_LINES`, and the last line still truncates.
      # An unbounded hint would be a message that can eat the list it is
      # describing -- and the refusals worth reading are two lines.
      #
      # The wrap itself moved to `Footer.wrap` with #378, unchanged: the
      # conflict resolver's refusal is the second panel here with a
      # sentence that has to be read whole, and the greedy loop this used
      # to hold inline is the thing both of them need. The cap, the
      # width and the font stay this panel's decisions.
      private def browse_hint_lines : Array(String)
        _, _, w, _ = file_browser_bounds
        avail = w - 2 * FILE_BROWSER_PAD
        # `break_words`: a refusal naming a long path used to run past the
        # panel's right edge (plan note 284, slice 4, frame O1).
        Footer.wrap(browse_hint, avail, HINT_MAX_LINES, break_words: true) do |s|
          measure_text(s, MENU_FONT_SIZE)
        end
      end

      # How many rows fit. Recomputed per frame rather than fixed: the
      # window is resizable down to 500x300 (`ui.cr`) and the panel is
      # clamped to it, so the number of rows genuinely changes under the
      # user -- which is exactly the case `Scrollbar#update` exists to
      # re-clamp for.
      private def file_browser_visible_rows : Int32
        file_browser_list_bounds[3] // ROW_HEIGHT
      end

      # The two buttons on the bottom row, left to right: confirm (index
      # 0) then Cancel (index 1). A `Raylib::Rectangle` rather than the
      # four-tuple its neighbours return, because raygui takes one -- see
      # `#draw_file_browser`.
      private def file_browser_button_bounds(index : Int32) : Raylib::Rectangle
        x, y, w, h = file_browser_bounds
        inner = w - 2 * FILE_BROWSER_PAD
        bw = (inner - FILE_BROWSER_BUTTON_GAP) // 2
        Raylib::Rectangle.new(
          x: (x + FILE_BROWSER_PAD + index * (bw + FILE_BROWSER_BUTTON_GAP)).to_f32,
          y: (y + h - FILE_BROWSER_PAD - FILE_BROWSER_BUTTON_H).to_f32,
          width: bw.to_f32, height: FILE_BROWSER_BUTTON_H.to_f32)
      end

      # Which entry is under (`px`, `py`), or nil for a pixel outside the
      # list.
      #
      # Resolved against `@file_browser_scroll.offset` as
      # `#draw_file_browser` left it, which is last frame's -- the same
      # contract `#link_picker_row_at` keeps and for the same reason: the
      # frame the user clicked on is the one that has already been drawn,
      # and re-deriving the offset here would be a second copy of the
      # virtualisation to keep in step with `#each_visible_list_row`.
      private def file_browser_row_at(px : Int32, py : Int32) : Int32?
        return nil unless browser = @file_browser
        lx, ly, lw, lh = file_browser_list_bounds
        return nil unless px >= lx && px < lx + lw && py >= ly && py < ly + lh
        row = (py - ly) // ROW_HEIGHT
        return nil if row >= file_browser_visible_rows
        index = @file_browser_scroll.offset + row
        return nil unless browser.entries[index]?
        index
      end

      # One frame of the file browser's input: the keys it owns, the
      # wheel, and a click on a row.
      #
      # Nothing here draws, and nothing here reads a widget's opinion of
      # what was clicked -- which is the whole difference from what this
      # method was before ADR-0018, when the update pass and the layout
      # pass were one thing because only the toolkit knew where its own
      # rows had ended up. Now the geometry is `#file_browser_bounds` and
      # the helpers above, the hit test is arithmetic over it, and
      # `#draw_file_browser` paints from the same numbers.
      private def update_file_browser : Nil
        # No browser: refuse to sit in a mode that would render nothing
        # and swallow every keystroke.
        unless browser = @file_browser
          @actions["escape"].call
          return
        end

        # The proposal follows the directory the browser is showing, for
        # as long as nobody has typed over it. First, because everything
        # below reads the field or the path derived from it.
        sync_browse_name!

        # `#browse_escape!`'s two outcomes, as two rows.
        escaped = dispatch_keys(Keys::Chain::FileBrowserCommit) do |row|
          if row.action == "escape"
            next false if @browse_purpose.import_target?
            fire!(row)
          else
            browse_escape!
            traced!(row)
          end
          true
        end
        return if escaped
        update_export_links

        # The keyboard, split on whether this panel has a field in it
        # (#248).
        #
        # **The `else` branch is what this whole block used to be**, and
        # its reasoning is unchanged and still load-bearing for the
        # three file-picking purposes: raylib queues typed characters
        # until *someone* reads them, so a letter pressed over a browser
        # with nothing to type into would sit in the queue and land in
        # the body editor on the first frame after the panel closed,
        # minutes later. `#open_find!` documents the same trap from the
        # other side. Until ADR-0018's port the drain happened by
        # accident, inside a toolkit call that consumed the queue
        # without being asked to.
        #
        # A destination browser now has somewhere for those characters
        # to go, so it reads the queue instead of throwing it away --
        # which is the same drain, one line different, and not a new
        # input path.
        #
        # `#update_text_field_keys` claims Left/Right/Home/End,
        # Backspace and Delete; Up, Down and Enter are untouched and
        # still belong to the list, which is what keeps the two halves
        # of this panel usable at once. Enter descends into a folder and
        # Ctrl+Enter writes, exactly as before -- a filename field does
        # not change what Enter means here, and the comment below says
        # why it must not.
        if @browse_purpose.destination?
          if key_input.mods.accel?
            update_text_field_accel
          else
            update_text_field_keys
            while (ch = Raylib.get_char_pressed) != 0
              type_char(ch.chr)
            end
          end
        else
          while Raylib.get_char_pressed != 0
          end
        end
        # Every key below moves or activates the selection, so any of them
        # hands the view back to it (`Scrollbar#follow!`), before its
        # action runs, because activating can replace the browser.
        #
        # `Scrollbar` re-arms itself whenever the followed index actually
        # changes, so this is only load-bearing for the presses that
        # leave it alone: Down on the last row, Up on the first. Without
        # it, an arrow at either end of a wheel-scrolled list would look
        # like a key that did nothing.
        # The arrows are `#key_repeated?` (ticket #32): a directory of
        # thirty entries is a list you hold Down on, and one row per tap
        # is the complaint that ticket is about. Enter deliberately stays
        # `.pressed?` -- it walks *into* the selected folder, and a key
        # that repeats would descend a whole path while it was held.
        #
        # Because the arrows repeat, `follow!` is re-asked on every
        # repeat rather than once on the press: a held Down on a
        # wheel-scrolled list would otherwise re-arm on frame one and
        # then let the selection run past the bottom of the window.
        #
        # Enter is navigation, always -- go into the selected folder, or
        # (for "Open database") open the selected file. Ctrl+Enter is what
        # commits a destination, because plain Enter cannot be both: a
        # destination browser is a list of folders to walk *into*, and a
        # picker where Enter sometimes descends and sometimes writes a
        # file would be one keystroke away from writing in the wrong
        # place. Anywhere else, Ctrl+Enter's guard declines and the key
        # goes on to `browse-open`.
        entered = false
        dispatch_keys(Keys::Chain::FileBrowserKeys) do |row|
          next false if row.action == "browse-confirm" && !@browse_purpose.destination?
          @file_browser_scroll.follow!
          fire!(row)
          entered = true unless row.action.in?("browse-up", "browse-down")
          true
        end
        # Opening (or creating) a database leaves `Mode::Tree` behind it
        # (see `#reset_to!`), and doing anything else to a browser that is
        # already gone would be acting on the tree underneath.
        return if entered && @mode != Mode::FileBrowser

        # The wheel moves the view without moving the selection, the same
        # split every other scrolling surface here claims (`#update_find`,
        # `#update_tree`, the body pane): arrows choose, the wheel looks.
        # Unconditional on position because the panel is modal -- there
        # is nothing else on screen a wheel event could belong to.
        # `Scrollbar#scroll` is what makes it stick: turning the wheel is
        # also what stops the draw pass pinning the view back onto the
        # selection (ticket #75).
        wheel = Raylib.get_mouse_wheel_move
        @file_browser_scroll.scroll(-(wheel * 3).to_i) if wheel != 0

        # A click selects; a *double* click activates. Deliberately no
        # click-away dismissal, unlike the two `PopupMenu` surfaces: this
        # panel is modal over a decision (which database, where to write)
        # and a stray click outside it should not silently answer
        # "neither". Escape and Cancel are the two ways out, and the
        # footer's own menu button is inert in this mode for the same
        # reason (`App#footer_menu_pressed`).
        return unless Raylib::MouseButton::Left.pressed?
        return unless index = file_browser_row_at(Raylib.get_mouse_x, Raylib.get_mouse_y)
        browser.select_index(index)
        # Double-click does what Enter does -- enter the directory, or
        # act on the file. Keyboard-only activation was the gap: the list
        # looks exactly like every file dialog the user has ever
        # double-clicked in, and Enter is not discoverable from looking
        # at one.
        #
        # *Deferred* to the end of this method rather than called on the
        # spot, and that is not tidiness. Activating navigates, which
        # replaces `browser.entries` wholesale -- so anything still
        # holding a position in the old listing (the selection just
        # committed above) would be describing a directory that is no
        # longer open. The hazard survives the port, because
        # `#activate_browser_selection` can also swap the whole
        # database out from under `browser` (`#reset_to!`) and clear
        # `@file_browser` behind this local. One statement, last, with
        # nothing after it to be invalidated.
        return unless double_click?("browse:#{index}")
        # `"browse-open"`, not `#activate_browser_selection` directly, so
        # this lands on the same action the Enter key and a scripted step
        # already go through -- the one-router rule the rest of this file
        # follows.
        @actions["browse-open"].call
      end

      # A character typed into the filename field (#248).
      #
      # **The path separator is filtered here rather than refused
      # later**, which is the shape `#theme_type_char` already uses for
      # a non-hex character and is the right one for the same reason: a
      # field that cannot hold an illegal value never has to explain
      # one. `/` in the stem would make `#destination_path` name a file
      # in some other directory than the one on screen -- silently, and
      # in the one panel whose entire job is to say where a file is
      # going.
      #
      # `\` goes with it. It is a legal character in a Linux filename
      # and burl claims no other platform (`meta.platforms`), so this is
      # not portability: it is that a name containing one reads as a
      # path to every person and every tool that later sees it, which
      # makes it the same trap one step removed.
      #
      # `LineEdit` has already dropped control characters and anything
      # past the first newline by the time it stores this, so those are
      # not repeated here.
      def browse_type_char(ch : Char) : Nil
        return unless @browse_purpose.destination?
        return @export_base_field.insert_char(ch) if @browse_focus == BROWSE_FOCUS_BASE
        return if ch == '/' || ch == '\\'
        @browse_name_field.insert_char(ch)
      end

      # Ctrl+V into the filename field. The same filter as above, over
      # a whole string: a pasted path contributes its characters and
      # none of its separators, rather than being refused outright --
      # pasting `~/notes/project.burl` and getting `~notesproject.burl`
      # is visible and fixable, while a paste that does nothing is
      # indistinguishable from a clipboard that was empty.
      #
      # `#clipboard_single_line` first, like the rename field's paste
      # (#16): the first line of a multi-line clipboard is what a
      # one-line field can hold, and `LineEdit` would truncate there
      # anyway.
      def browse_paste! : Nil
        return unless @browse_purpose.destination?
        return @export_base_field.insert(clipboard_single_line) if @browse_focus == BROWSE_FOCUS_BASE
        text = clipboard_single_line.gsub('/', "").gsub('\\', "")
        return if text.empty?
        @browse_name_field.insert(text)
      end

      # A trailing "/" marks a directory apart from a file at a glance,
      # the `ls -F` convention. ".." is left alone -- ".." already reads
      # as "up", and "../" reads as a typo.
      #
      # **Kept after #249 gave every row a drawn mark**, rather than
      # retired as the redundancy it now is. `ls -F` and `ls --color`
      # coexist for the same reason: the slash is in the *string*, so it
      # survives being read out of a manifest, copied out of a bug
      # report, or looked at by someone who cannot tell two small black
      # shapes apart. The mark says what the row is; this still says it
      # in words.
      private def entry_label(entry : RaylibWidgets::FileBrowser::Entry) : String
        entry.directory && entry.name != RaylibWidgets::FileBrowser::PARENT_NAME ? "#{entry.name}/" : entry.name
      end

      # The mark in front of the name (#249). `BrowserMark` decides
      # *which* one and what it costs the label; this draws it.
      #
      # ## Geometry, not a glyph, and that is not a style choice
      #
      # The atlas bakes only `Fonts::CODEPOINTS`: there is no folder
      # glyph in it, and a Unicode symbol outside it draws as `?`, which
      # is the trap `Footer`'s header records, #187 found for tab and
      # `#browse_hint` found for the en dash (which the atlas has carried
      # since). So a mark in this panel is either ASCII or it is drawn,
      # and four ASCII sigils in front of four filenames is a second
      # column of text, not a mark.
      #
      # Filled shapes only: HANDOFF.md records that hardware and
      # llvmpipe agree to the byte on fills and text and *disagree* on
      # thin 1px primitives (`draw_line`, `draw_rectangle_lines` --
      # ~122 pixels apart on the drag visual). A hollow page is
      # therefore two fills, the inner one in whatever is behind the
      # row, rather than an outline.
      #
      # The up triangle is the one edge here that is not axis-aligned,
      # so it is also the one whose rasterisation is a fact about a
      # driver rather than about burl. That costs nothing today because
      # the goldens have been pinned to llvmpipe since #74 and the
      # recorder and the check both go through it -- but it is why a
      # golden re-recorded against a real `DISPLAY` would be the wrong
      # golden, which HANDOFF.md already says and this shape makes
      # slightly easier to trip over.
      #
      # It is also the **only** exemption in
      # `ui/gl-primitive-check.sh`'s allowlist (#349), which refuses
      # every other primitive whose coverage a device-space tie-break
      # decides. That allowlist counts rather than only names, so a
      # second triangle in this file fails the check instead of
      # inheriting this paragraph -- the argument above is about this
      # mark, and nothing else gets it for free by being next to it.
      #
      # ## The vocabulary
      #
      #   * `..`     -- an up triangle. It is the way out, not a place.
      #   * folder   -- a squat wide body with a tab on its shoulder.
      #   * `.burl`  -- a solid page.
      #   * any file -- the same page, hollow.
      #
      # The last two share a silhouette on purpose: they *are* both
      # files, and what differs is whether burl knows what to do with
      # it. Solid is the one burl claims.
      #
      # ## Colour
      #
      # None of its own, deliberately. The mark draws in the same
      # `Chrome.ink` the row's own name draws in, so this adds no
      # seventeenth stock chrome colour to the pile #171 is filed
      # against, and nothing here has to be revisited when that ticket
      # gives the furniture a themed palette -- the mark will follow the
      # label, which is what it should do. `Palette` is not the answer
      # either: its own scope section draws the line at "ink that forms
      # a glyph in a note's own content", and a filesystem entry is
      # chrome by that definition.
      #
      # The one colour it does read is the row's *background*, for the
      # hollow page's inside: `HIGHLIGHT` under the selected row and
      # `Palette.background` everywhere else, both already named in the
      # method that calls this. That is what keeps "hollow" reading as
      # hollow when the selection band is under it instead of paper --
      # a fixed paper-coloured hole would sit on a blue row as a second,
      # brighter shape and stop meaning anything.
      private def draw_browser_mark(kind : BrowserMark::Kind, x : Int32,
                                    row_top : Int32, selected : Bool) : Nil
        ink = Chrome.ink
        behind = selected ? HIGHLIGHT : Palette.background
        my = BrowserMark.mark_top(row_top, ROW_HEIGHT)
        case kind
        in BrowserMark::Kind::Parent
          # Vertices apex-first and then left-to-right along the base:
          # raylib culls a triangle wound the other way and draws
          # nothing at all, with no error anywhere to say so.
          Raylib.draw_triangle(
            Raylib::Vector2.new(x: (x + BrowserMark::MARK_W // 2).to_f32, y: (my + 1).to_f32),
            Raylib::Vector2.new(x: (x + 1).to_f32, y: (my + 12).to_f32),
            Raylib::Vector2.new(x: (x + BrowserMark::MARK_W - 1).to_f32, y: (my + 12).to_f32),
            ink)
        in BrowserMark::Kind::Directory
          Raylib.draw_rectangle(x, my + 1, 5, 2, ink)
          Raylib.draw_rectangle(x, my + 3, BrowserMark::MARK_W, 9, ink)
        in BrowserMark::Kind::Database
          Raylib.draw_rectangle(x + 2, my, 9, BrowserMark::MARK_H, ink)
        in BrowserMark::Kind::File
          Raylib.draw_rectangle(x + 2, my, 9, BrowserMark::MARK_H, ink)
          Raylib.draw_rectangle(x + 4, my + 2, 5, BrowserMark::MARK_H - 4, behind)
        end
      end

      # The panel itself, drawn last of everything in `#draw` so it sits
      # over both panes and the footer's own chrome.
      #
      # ## Why this is hand-drawn and not `GuiListView`
      #
      # raygui is linked, themed (`Fonts.load` calls `GuiSetFont`) and
      # ships a list view, so it was the obvious candidate and is not the
      # one used. Three reasons, in the order they mattered:
      #
      #   * `GuiListView` owns its own scroll state through an
      #     `int *scrollIndex` it mutates from inside the draw call, and
      #     detects its own clicks there too -- which is the second input
      #     path ADR-0018's own bar rules out, and the reason
      #     `#draw_find_field` gives for not being a `Raygui.text_box`.
      #     Every activation here has to stay a named `@actions` entry or
      #     `BURL_UI_SCRIPT` cannot reach it.
      #   * It takes its rows as one `;`-separated C string, so an entry
      #     called `a;b` -- a legal filename -- would list as two.
      #   * `Scrollbar` + `#each_visible_list_row` is already this exact
      #     virtualised, selectable, keep-the-selection-visible list in
      #     `app_find.cr` and `app_link_picker.cr`, and it is plain
      #     Crystal over plain values, so the arithmetic stays checkable
      #     with a bare `crystal spec`.
      #
      # The two *buttons* are `Raygui.button`, which is the split
      # ADR-0018 actually asks for: raygui for stock form controls,
      # burl's own drawing for anything with burl-specific behaviour. A
      # confirm/cancel pair is as stock as a control gets, it is its own
      # hit test (fires on release, inside the bounds), and there is
      # precedent in `App#footer_menu_pressed`.
      # Whether the browser is on screen: its own mode, or frozen by
      # Decorate mode's "panels >" list (plan 186 slice 9b; the draw used
      # to gate on `@mode` alone, coordinator 2026-10-07).
      private def file_browser_drawn? : Bool
        @mode == Mode::FileBrowser || decorate_frozen == "panel.file_browser"
      end

      private def draw_file_browser : Nil
        return unless file_browser_drawn?
        return unless browser = @file_browser
        x, y, w, h = file_browser_bounds

        # Filled first: this floats over the tree and the body text, and
        # a transparent panel would be unreadable against them.
        # `Palette.background`, not a panel grey -- the whole point of the port
        # is that this is the app's own paper with the app's own font on
        # it, rather than a second toolkit's idea of a window.
        Raylib.draw_rectangle(x, y, w, h, Palette.background)
        draw_thin_outline(x, y, w, h, file_browser_border_color)
        record_thin_outline("panel.file_browser.border", x, y, w, h)

        # The title bar: the purpose's own name, and a rule under it.
        # `MENU_FONT_SIZE`, like every other piece of chrome in this app
        # -- a title that grew with the *document* font would push the
        # list around every time the reading size changed.
        draw_text(browse_title, x + FILE_BROWSER_PAD,
          y + (FILE_BROWSER_TITLE_H - MENU_FONT_SIZE) // 2, MENU_FONT_SIZE, Chrome.ink)
        draw_hrule(x + 1, y + FILE_BROWSER_TITLE_H, w - 2, file_browser_border_color)
        draw_text(browse_path_text, x + FILE_BROWSER_PAD, y + FILE_BROWSER_TITLE_H + 2,
          MENU_FONT_SIZE, Palette.muted)
        if source = browse_source_line
          draw_text(source, x + FILE_BROWSER_PAD, y + FILE_BROWSER_TITLE_H + browse_path_h + 2,
            MENU_FONT_SIZE, Palette.muted)
        end

        draw_fork_section
        draw_file_browser_list(browser)
        draw_file_browser_name
        draw_file_browser_hint
        draw_export_links
        draw_import_stop

        # raygui sizes its own text from a global style property rather
        # than from the font it was handed, and that default is 10px --
        # the same trap the settings panel and the footer's menu button
        # both document. Set per draw because those two set it to
        # different values on any frame they draw.
        Raygui.set_style(Raygui::Control::Default.value,
          Raygui::DefaultProperty::TextSize.value, MENU_FONT_SIZE)
        # Both drawn before either is dispatched: a confirm that opens a
        # database returns to `Mode::Tree` and clears `@file_browser`, and
        # a Cancel button drawn after that would be painting a panel that
        # no longer exists.
        # Fork is greyed while home's guidance cannot go and its box is
        # ticked (fork-dialog-guidance-refused, mark 3).
        Raygui.lock if fork_refused?
        confirm_clicked = Raygui.button(file_browser_button_bounds(0), browse_confirm_label) != 0
        Raygui.unlock if fork_refused?
        cancel_clicked = Raygui.button(file_browser_button_bounds(1), "Cancel") != 0
        unsigned_clicked = import_unsigned_clicked?

        # Both buttons dispatch through `@actions`, same as the keyboard
        # and the double-click above: a click here and a scripted
        # `"browse-open"`/`"browse-confirm"` are one code path.
        if cancel_clicked
          browse_escape!
        elsif confirm_clicked
          @actions[@browse_purpose.destination? ? "browse-confirm" : "browse-open"].call
        elsif unsigned_clicked
          @actions["import-unsigned"].call
        end
      end

      # The rows. Virtualised through the same `#each_visible_list_row`
      # the find panel and the wikilink dropdown use, following the
      # *selection* rather than the top of the list -- which is what
      # makes Down past the bottom edge scroll at all. Handed
      # unconditionally: whether the wheel is currently driving instead
      # is `Scrollbar`'s business, not this panel's (ticket #75).
      #
      # The directory is not drawn here: it has its own line under the
      # title (`#browse_path_text`), and under the harness a pinned name
      # stands for the run's temp folder -- a substituted display root
      # rather than a fixture tree, which would change what
      # `#uniquified_stem` counts past (#263).
      private def draw_file_browser_list(browser : RaylibWidgets::FileBrowser) : Nil
        lx, ly, lw, lh = file_browser_list_bounds
        return if lh <= 0
        if browser.entries.empty?
          draw_text(FILE_BROWSER_EMPTY, lx + FILE_BROWSER_PAD, ly + 2,
            @settings.font_size, file_browser_label_color)
          return
        end
        # The mark sits where the first glyph used to (#249): the
        # panel's `FILE_BROWSER_PAD` inset is unchanged and the name
        # moves right by `SLOT_W`, which comes off the truncation budget
        # in the same breath. Both numbers derived from the one constant
        # rather than each written out, because a label that moved
        # without its budget moving is a name that runs past the panel's
        # border, which is the render rule below.
        text_x = lx + FILE_BROWSER_PAD + BrowserMark::SLOT_W
        text_w = lw - 2 * FILE_BROWSER_PAD - BrowserMark::SLOT_W
        each_visible_list_row(browser.entries, @file_browser_scroll, ly + 2,
          file_browser_visible_rows, browser.selected) do |entry, i, row_y|
          selected = i == browser.selected
          Raylib.draw_rectangle(lx, row_y - 2, lw, ROW_HEIGHT, HIGHLIGHT) if selected
          draw_browser_mark(BrowserMark.for(entry), lx + FILE_BROWSER_PAD, row_y - 2, selected)
          # Truncated rather than clipped: a long name cut mid-glyph by a
          # scissor would be ink running to the panel's own edge, and
          # "nothing is drawn outside the declared regions" is the render
          # rule that would then be one pixel from failing. `Footer.truncate`
          # measures with the same `#measure_text` that draws it.
          label = Footer.truncate(entry_label(entry), text_w) { |s| measure_text(s, @settings.font_size) }
          draw_text(label, text_x, row_y, @settings.font_size, Chrome.ink)
        end
      end

      # The filename row (#248): a label, and the box the name is typed
      # into.
      #
      # Drawn the way the other three hand-built fields are, from their
      # constants and through `#draw_line_edit`, rather than as a
      # `Raygui.text_box`. The reason is `app_text_field.cr`'s and is
      # sharper here than anywhere: raygui's box reads the keyboard
      # inside its own draw call, every `BURL_UI_SCRIPT` step runs
      # before the first frame, and this panel is the one surface in the
      # app whose *whole* new behaviour is what a scenario needs to
      # photograph. A raygui field here would have been alive under
      # fingers and invisible to every golden.
      #
      # No extension is drawn beside the box, though the field holds
      # only the stem. The hint line one row down already says the whole
      # filename -- "writes project-notes.burl here" -- and it says it
      # for the two purposes whose extension is a *directory suffix*
      # (`-markdown`, `-html`) as correctly as for the three with a real
      # one. A grey `.burl` pinned to the right of the box would be a
      # second, worse copy of that sentence, and wrong on two of the
      # five purposes.
      private def draw_file_browser_name : Nil
        return unless @browse_purpose.destination?
        nx, ny, _, _ = file_browser_name_bounds
        fx, fy, fw, fh = file_browser_name_field_bounds
        return if fw <= 0
        draw_text(FILE_BROWSER_NAME_LABEL, nx,
          ny + (FILE_BROWSER_NAME_H - MENU_FONT_SIZE) // 2, MENU_FONT_SIZE,
          file_browser_label_color)
        Raylib.draw_rectangle(fx, fy, fw, fh, RENAME_FIELD_BG)
        draw_thin_outline(fx, fy, fw, fh, find_border_color)
        draw_boxed_line_edit(@browse_name_field, "panel.file_browser.name_field", {fx, fy, fw, fh},
          fx + 4, fy + (fh - MENU_FONT_SIZE) // 2, MENU_FONT_SIZE, caret: @browse_focus == BROWSE_FOCUS_NAME)
      end

      # The band the hint's lines occupy, however many there are.
      #
      # Anchored to the button row and stacked *upward*, so the last
      # line sits where the only line used to and a two-line refusal
      # grows into the room `#file_browser_chrome_h` just took off the
      # list. Anchoring at the top instead would leave a one-line hint
      # floating a line above the buttons.
      #
      # A method for the reason `#file_browser_bounds` is one: two
      # places need these numbers and they must not each derive them.
      # `#draw_file_browser_hint` below paints into it, and
      # `app_manifest.cr` reports it for the render rule that asks
      # whether anything reached those pixels (#200) -- a rule doing its
      # own arithmetic would agree with the drawing right up until one
      # of these constants moved, and then assert ink in a band nothing
      # draws into.
      def file_browser_hint_bounds : Tuple(Int32, Int32, Int32, Int32)
        x, y, w, h = file_browser_bounds
        count = browse_hint_lines.size
        {x + FILE_BROWSER_PAD,
         y + h - FILE_BROWSER_PAD - FILE_BROWSER_BUTTON_H - export_links_h - import_stop_h - count * FILE_BROWSER_HINT_H,
         w - 2 * FILE_BROWSER_PAD,
         count * FILE_BROWSER_HINT_H}
      end

      # The line under the list: an error in red, or what this panel is
      # about to do -- a successful no-op included -- in the chrome
      # grey. Whether the hint line is currently saying that something
      # is wrong, rather than what the panel is about to do or already
      # did without incident.
      #
      # `@browse_error` was the whole of this until #248: a refusal that
      # had already happened, held in a string. The two the filename
      # field adds have not happened and will not -- they are a state
      # the panel is in, recomputed per frame -- and they still have to
      # be red, because a refusal drawn in the same grey as "writes
      # notes.burl here" is a refusal nobody reads.
      #
      # `@browse_notice` is deliberately checked *first* and never
      # counts as an error (#453): "import successful, no changes" is
      # not a refusal wearing a gentler sentence, it is the outcome of
      # an import that ran and found nothing to move, and drawing it in
      # `FILE_BROWSER_ERROR` was the actual defect -- the report Paul
      # read twice as "the feature is broken" was correct in every word
      # and wrong in every pixel.
      private def browse_hint_error? : Bool
        return false if @browse_notice
        return true if @browse_error
        return false unless @browse_purpose.destination?
        browse_name_taken? || destination_path.nil? || fork_hint_error?
      end

      private def draw_file_browser_hint : Nil
        hx, top, _, _ = file_browser_hint_bounds
        colour = browse_hint_error? ? FILE_BROWSER_ERROR : file_browser_label_color
        browse_hint_lines.each_with_index do |line, i|
          draw_text(line, hx,
            top + i * FILE_BROWSER_HINT_H + (FILE_BROWSER_HINT_H - MENU_FONT_SIZE) // 2,
            MENU_FONT_SIZE, colour)
        end
      end

      # ## #520 S3: an import link that no running burl took
      #
      # The transitions live here, beside the file browser they hand off
      # to and in the file that already owns `@mode`'s browser writes; the
      # picker's own drawing and keys are `app_import_pick.cr`.

      IMPORT_PICK_TITLE = "Import into which notebook?"

      # The footer's save slot while this session has no file (Paul's
      # approved wording, 2026-09-23). The refusal is F2's: a same-machine
      # link at cold start opens the empty window and says so here,
      # because a refusal on stderr after a browser click is read by
      # nobody.
      IMPORT_LINK_REFUSED = "Import link rejected: it points at this machine"
      IMPORT_LINK_UNUSED  = "import link not used; nothing was fetched"

      # #520: a `burl://note/` link that no running burl and no recent
      # notebook holds opens an empty window, which says so in its middle
      # (`#draw_link_search`, Paul's drawings of 2026-12-23). This is what the
      # log says.
      NOTE_LINK_UNHELD = "no recent notebook holds this note"

      # The link being placed, from arrival until it is handed to
      # `#start_link_pull!` or cancelled.
      @import_link : String? = nil
      # Where a link or a file the desktop handed over is reported, the link
      # and its path as `inspect` shows them.
      property open_log : IO = STDERR
      # What the footer says about a link this session did not use.
      @link_notice : String? = nil
      # The recent notebooks as they were when the picker opened, so a
      # row index keeps meaning one file while the picker is up.
      @import_pick_rows = [] of String
      # A notebook from the list that failed to open, said in the
      # picker's hint line rather than lost.
      @import_pick_error : String? = nil

      getter link_notice : String?

      # A `burl://note/` link nothing held (#520): the empty window says so,
      # and looks for its notebook, until a notebook is opened.
      def arrive_unheld_note_link!(url : String) : Nil
        @open_log.puts "burl: #{url.inspect}"
        @open_log.puts "  #{NOTE_LINK_UNHELD}"
        @link_notice = nil
        begin_link_search!(url)
      end

      # Whether this is the empty window a link nothing held opened, which
      # takes the next such link too.
      def takes_unheld_links? : Bool
        @db.in_memory? && !@link_search.nil?
      end

      # "host:port" of the link being placed, or nil.
      private def import_link_address : String?
        return nil unless link = @import_link
        return nil unless source = BurlUrl.import_source(link)
        "#{source.host}:#{source.port || Burl::Serve::Host::DEFAULT_PORT}"
      end

      # What `ui.cr` does with an import link no running burl took: the
      # picker (Paul's ruling 1, "launch, then let the person pick"), or,
      # for a link naming this machine, the empty window with the
      # refusal in the footer (his F2). The scripted step
      # `cold-import-link:` calls exactly this.
      def arrive_cold_import_link!(url : String) : Nil
        @link_notice = nil
        @import_pick_error = nil
        return unless source = BurlUrl.import_source(url)
        if BurlUrl::SELF_HOSTS.includes?(source.host) || LocalAddress.this_machine?(source.host)
          @open_log.puts "burl: #{url.inspect}"
          @open_log.puts "  #{PULL_SAME_MACHINE}"
          @link_notice = IMPORT_LINK_REFUSED
          return
        end
        @import_link = url
        @import_pick_rows = @settings.existing_recent_paths.dup
        reset_import_pick_selection!
        @mode = Mode::ImportPick
      end

      # A row of the picker was chosen: its notebook, or Browse.
      private def import_pick_choose!(index : Int32) : Nil
        if path = @import_pick_rows[index]?
          begin
            import_into!(path)
          rescue ex
            @import_pick_error = "could not open #{File.basename(path)}: #{ex.message}"
          end
        else
          import_pick_browse!
        end
      end

      # Browse: the Open database browser, carrying the picker's title
      # and source line, starting beside the most recent notebook or in
      # the home directory when there is none (the approved frame (C)).
      # Plan 418 slice 1b's offer panel (`app_svg_offer.cr`) enters and
      # leaves its mode here, with the attach it follows: `@mode` is app
      # state, and `checks.burl-seams` keeps its writers to the files that
      # already have them.
      private def enter_svg_offer_mode! : Nil
        @mode = Mode::SvgOffer
      end

      private def leave_svg_offer_mode!(back : Mode) : Nil
        @mode = back
      end

      # Plan 1591's full-size diagram (`app_puml.cr`): the same pair, for
      # the same `checks.burl-seams` reason.
      private def enter_puml_view_mode! : Nil
        @mode = Mode::PumlView
      end

      private def leave_puml_view_mode!(back : Mode) : Nil
        @mode = back
      end

      # Plan 280, ORPHANFORKS (`app_held_forks.cr`): the same pair, for the
      # same `checks.burl-seams` reason.
      private def enter_held_forks_mode! : Nil
        @mode = Mode::HeldForks
      end

      private def leave_held_forks_mode!(back : Mode) : Nil
        @mode = back
      end

      private def import_pick_browse! : Nil
        start = @import_pick_rows.first?.try { |path| File.dirname(path) } || Path.home.to_s
        open_file_browser!(BrowsePurpose::ImportTarget, start_dir: start)
      end

      # Cancel on the picker is the only way out of the import. The token
      # was never presented, so it is still unspent on the serving side.
      private def import_pick_cancel! : Nil
        @import_link = nil
        @import_pick_error = nil
        @link_notice = IMPORT_LINK_UNUSED
        @mode = Mode::Tree
      end

      # Esc or Cancel in the browser: back to the picker when it is
      # choosing an import target (frame (C)), the ordinary close
      # otherwise.
      private def browse_escape! : Nil
        if @browse_purpose.import_target?
          close_file_browser!
          @mode = Mode::ImportPick
        else
          @actions["escape"].call
        end
      end

      # Open `path` as File > Open does, then hand the link to S2's path.
      private def import_into!(path : String) : Nil
        return unless link = @import_link
        # The whole import waits for running exports, not only its open:
        # the pull after it must run against the notebook it opens.
        if switch_waits_for_exports?(path) { import_into!(path) }
          close_file_browser!
          return
        end
        return if ask_before_new? { import_into!(path) }
        open_database!(path)
        close_file_browser!
        @import_link = nil
        @link_notice = nil
        @import_pick_error = nil
        start_link_pull!(link)
      end
    end
  end
end

module Burl
  module UI
    class App
      # The composition view (plan 186, REVIEW 1532 RV4, `app_composition.cr`),
      # opened here beside the other panels this file opens, because this
      # file is already where `@mode` is set for them.
      protected def open_composition! : Nil
        @mode = Mode::Composition
      end
    end
  end
end
