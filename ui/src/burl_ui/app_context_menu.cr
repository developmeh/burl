require "./app"

module Burl
  module UI
    # The tree's right-click context menu -- the first thing that makes
    # the D3 editing actions reachable without knowing a keyboard
    # shortcut. Reopens `App` exactly the way `app_draw.cr` and
    # `app_manifest.cr` do, for the same reason: every value it needs
    # (`@mode`, `@tree`, `@actions`, the layout numbers) is `App` state,
    # and `HANDOFF.md` already named `app_context_menu.cr` as the next
    # file to split out rather than growing `app.cr` again.
    #
    # ## Why this is drawn by burl and not by a toolkit
    #
    # It was built on a vendored C toolkit and ported off it in ticket
    # #70, the first step of
    # [ADR-0018](../../../docs/adr/0018-remove-nuklear-two-toolkits-not-three.md).
    # The reasoning worth keeping from that version is the part that was
    # never about the toolkit:
    #
    #   - **The trigger stays ours.** A widget that detects its own
    #     right-click opens *itself*, from its own input snapshot -- a
    #     second input path into the same gesture, and one
    #     `BURL_UI_SCRIPT` could never drive, since a scripted step has
    #     no real X11 button press to offer it. That is the scriptability
    #     bar ADR-0018 states for any future toolkit. `PopupMenu` has no
    #     opinion about input at all: `#open_context_menu_at` decides
    #     when it opens and `#update_context_menu` hands it the one
    #     press per frame burl already polls.
    #   - **An entry is a name, not a callback.** Every entry's `action`
    #     is a key in `App#build_actions`' table -- the same table a
    #     keypress and a scripted step look up -- so an entry here
    #     cannot do anything a keyboard user can't, and nothing is
    #     reimplemented.
    #
    # What the port bought, beyond the font finally matching (ADR-0018's
    # actual complaint): the menu is now a plain state machine plus
    # `#draw_popup_menu`, so its geometry is testable in
    # `raylib-widgets/spec` with no GPU, and its frame is an ordinary
    # mode-gated overlay like every other one rather than something that
    # had to be drawn or explicitly discarded every single frame to keep
    # `nk_begin`'s re-entrancy assert happy.
    class App
      # Entry order follows myBase's own outline menu: create above
      # destroy, sibling before child.
      #
      # `Icon...` (ticket #130) sits between `Rename` and `Delete`, not
      # after it, for the same "create above destroy" reason the pair
      # above is in the order it is in: `Delete` is the one entry here
      # that cannot be undone by repeating it, and it stays at the bottom
      # of the verb block so nothing benign is ever a row below it. It is
      # in this list at all because this is the per-note verb menu,
      # `"icon"` is a per-note verb, and `...` is already this app's
      # spelling for "opens another surface" (`Open database...`,
      # `New database...`).
      #
      # Ctrl+I in `#update_tree` stays, and is not made redundant by
      # this: `Rename` has F2 *and* a row here, for the same reason —
      # a chord is for the person who already knows the verb exists, and
      # a menu row is how anyone finds out.
      #
      # **`Delete` is the last row, and that is the one placement rule
      # this list is built around.** It is the only entry with no prompt
      # in front of it, so nothing may sit below it: a click that
      # overshoots `Delete` downwards has to land on the menu's edge, not
      # on another verb. `Archive` sits directly above it for the same
      # reason in reverse -- the two verbs that take a note out of the
      # tree are kept together, at the bottom, away from everything
      # benign.
      #
      # The rule used to hold by accident and then stopped holding
      # without anybody noticing. Under the flat `Format:` block the row
      # below `Delete` was a heading, which is never hit-tested, so an
      # overshoot cost nothing; `Search in X...` (#499) was then appended
      # after the verbs and became a live row directly under `Delete`.
      # Paul's W5 order (note 81, decided 2026-09-24 alongside the
      # submenus) restores it by construction rather than by luck:
      #
      #     New sibling, New child, Rename, Icon..., Copy reference >,
      #     Format: <current> >, View: <current> >, Search in X...,
      #     Archive, Delete
      #
      # Create above destroy and sibling before child, which is myBase's
      # own outline order. The three `>` rows are the three that open a
      # choice rather than act, so they sit together, and `Search in`
      # follows them because it opens a surface too.
      #
      # `Copy reference`, not `Copy note reference`: the menu is 170px
      # wide (`CONTEXT_MENU_WIDTH`) and draws at `MENU_FONT_SIZE`, and
      # the longer label runs into that border. Every other verb here is
      # unqualified for the same reason `Rename` and `Delete` are -- the
      # menu acts on the row it was opened over, and saying "note" once
      # per entry would be saying it every time.
      #
      # Any row added here moves every golden that photographs this menu
      # open, because the menu is exactly `rows * CONTEXT_MENU_ROW_H`
      # tall and the harness allows zero differing pixels. Re-record them
      # in their own commit, after the change, with the `.rules` checked
      # first: a golden re-recorded in the same commit as the change
      # stops being evidence that the change was intentional (#124).
      #
      # ## Why `Archive` asks and `Delete` does not
      #
      # **CORRECTED.** This comment used to say that `Delete` is undoable
      # and `Archive` is not, because the archive squashes the note's
      # history. That was false, and it is worth saying what was wrong
      # rather than quietly replacing it: `Merkle#squash_note!` deletes
      # `<this note> AND hash NOT IN reachable`, while `Merkle#gc!`
      # deletes `hash NOT IN reachable` -- the same CTE, no filter -- and
      # `Database#compact!` calls `gc!` behind `App#save_or_compact!`.
      # The squash is a strict subset of collection the app already does
      # unasked. An archive's undo restores everything a delete's undo
      # restores.
      #
      # So the arm is **not** here because archiving destroys something
      # `Delete` does not. It is here for what archiving does that has
      # no other gesture behind it:
      #
      # - it **reparents** the note into the `Archive` section, out of
      #   wherever the person had filed it, and
      # - it makes the note **read-only** -- edit, rename and every move
      #   but back out are refused afterwards.
      #
      # That is a change of state the note carries until somebody moves
      # it back, applied by one click on a row one place from `Delete`.
      # `Delete` needs no confirm because its undo is immediate and
      # obvious; `Archive`'s recovery is real but is a *different*
      # gesture in a *different* place -- find it under `Archive`, drag
      # it out -- and a person who clicked the wrong row would not
      # necessarily know that is what happened.
      #
      # The question therefore names the consequence rather than the
      # verb (`Archive "Foo"? it becomes read-only`), which is the one
      # thing a menu row cannot carry: a label long enough to say it
      # would not fit `CONTEXT_MENU_WIDTH`, and `Archive...` says "this
      # opens something", which is a different claim.
      #
      # Three labels here are only the start of what is drawn, and
      # `#context_menu_label` finishes them at each open: the two
      # submenu rows carry the selected note's current value, and
      # `Search in` carries its title. `View:` is dropped entirely for a
      # note that is not todo.txt (`#context_menu_entries`).
      CONTEXT_MENU_ENTRIES = [
        {label: "New sibling", action: "create-sibling"},
        {label: "New child", action: "create-child"},
        {label: "Rename", action: "rename"},
        {label: "Icon...", action: "icon"},
        {label: "Copy reference >", action: CONTEXT_MENU_COPY_REF_ACTION},
        # Under Copy reference because both hand the note to somewhere
        # else (plan 412, frame fork-menu-row).
        {label: "Fork...", action: "fork"},
        {label: CONTEXT_MENU_FORMAT_HEADER, action: CONTEXT_MENU_FORMAT_ACTION},
        {label: CONTEXT_MENU_VIEW_HEADER, action: CONTEXT_MENU_VIEW_ACTION},
        {label: SEARCH_IN_PREFIX, action: "search-in-note"},
        {label: "Archive", action: "archive"},
        {label: "Delete", action: "delete"},
      ]

      # `Copy reference`'s two shapes (#481), and the first submenu this
      # menu had.
      #
      # Paul asked for "either by info or a link so a expanding
      # submenu". One row writes `NoteRef.clipboard_text`, the block a
      # person or an agent reads; the other writes `NoteRef.link`, the
      # URL something follows.
      #
      # `as info` first: it is what the row did before #481, so a person
      # with the old muscle memory who opens the submenu and takes the
      # top row gets what they used to get.
      CONTEXT_MENU_COPY_REF_ACTION = "copy-ref-submenu"

      CONTEXT_MENU_COPY_REF_ENTRIES = [
        {label: "as info", action: "copy-note-ref"},
        {label: "as link", action: "copy-note-ref-link"},
        {label: "as embed", action: CONTEXT_MENU_COPY_EMBED_ACTION},
      ]

      # `as embed` (plan 188 slice 4, Paul 2026-10-06: this submenu
      # only, no File-menu row): the line under the body's reading caret
      # as `![[Title::<line id>|label]]`. Unlike its two siblings it is
      # about a LINE, so it is drawn only when there is one -- the
      # right-clicked note is the open note and the reading caret stands
      # on a line of it (`#caret_line_embed`). Absent rather than greyed,
      # the File menu's rule.
      CONTEXT_MENU_COPY_EMBED_ACTION = "copy-note-ref-embed"

      # `Format:` and `View:` as submenus -- Paul's decision of
      # 2026-09-24, in the shape of note 81's W5 wireframe, and it
      # overrules what this file used to argue.
      #
      # The flat list existed to show which format and which view the
      # note is *in*, and a submenu hides its `[x]` behind a click. That
      # cost was accepted and then mostly bought back: the parent row
      # carries the current value itself (`Format: todotxt >`,
      # `View: matrix >`), so the one fact the flat list was protecting
      # is still on screen the moment the menu opens. What the flat list
      # cost was height -- eighteen rows over a todo.txt note, enough to
      # reach the footer at the harness's 800x450 -- and ten of those
      # rows were a choice the person was not making most of the times
      # they opened the menu.
      #
      # Both rows reuse `CONTEXT_MENU_FORMAT_HEADER`/`_VIEW_HEADER` as
      # their prefix, so the word that named the section names the row.
      CONTEXT_MENU_FORMAT_ACTION = "format-submenu"
      CONTEXT_MENU_VIEW_ACTION   = "view-submenu"

      # The narrowest a submenu is drawn. `Copy reference`'s rows are
      # two words, and its box was sized to them rather than derived from
      # the parent: a submenu that inherited `CONTEXT_MENU_WIDTH` would
      # be a 170px box holding `as info`, drawn over the tree, for no
      # reason but symmetry.
      #
      # A floor rather than the width because `[x] richtext` does not
      # fit in it: `#open_context_submenu!` widens a submenu to its
      # widest label, so each is still sized by what it holds and no
      # second constant has to be kept in step with the format names.
      CONTEXT_SUBMENU_WIDTH = 96

      # The order `notes.format`'s values are offered in, and *only* the
      # order -- ticket #170's distinction, and the reason this is no
      # longer a list of the values themselves.
      #
      # schema.sql's `CHECK (format IN (...))` is the authority on the
      # set (`Notes#set_format` deliberately does no validation of its
      # own for exactly that reason) and `Burl::Note::FORMATS` mirrors
      # it, so what the menu needs from this file is a UI decision -- in
      # which sequence to show them -- not a second census of what
      # exists. Written out as a preference and applied to the canonical
      # list below.
      #
      # `code` last, and not merely because it is newest: the four before
      # it are ways of reading prose and it is the one that says this
      # note is not prose at all. It is also the only entry with a second
      # control behind it -- picking it makes an EXTENSION section appear
      # in the CONTEXT column (`app_code.cr`) -- and putting it at the
      # end keeps the four that are complete in themselves together.
      #
      # `recipe` after it (plan 430 slice 2): also not prose, and a note
      # whose lines are steps burl lints.
      CONTEXT_MENU_FORMAT_ORDER = ["plain", "markdown", "todotxt", "richtext", "code", "recipe"]

      # The menu's format rows: `CONTEXT_MENU_FORMAT_ORDER` applied to
      # `Burl::Note::FORMATS`, which is what makes "missing from the
      # menu" unrepresentable. A format nobody thought to order lands at
      # the end in the canonical list's own order -- visible, clickable,
      # and merely in an unconsidered position -- where before #170 it
      # was simply absent and the only symptom was a note the UI could
      # display but never switch to. The reverse also holds: a value
      # dropped from the schema leaves the menu without anyone editing
      # this file.
      #
      # These are the rows of the `Format:` submenu. The parent row shows
      # the current value and the submenu shows every choice, which is
      # both halves of what the two rejected shapes each lacked: a
      # cycling `Format: markdown >` entry showed the value but never the
      # choices, and the flat list showed both at the price of five rows
      # on every open.
      CONTEXT_MENU_FORMATS =
        CONTEXT_MENU_FORMAT_ORDER.select { |f| Burl::Note::FORMATS.includes?(f) } +
          Burl::Note::FORMATS.reject { |f| CONTEXT_MENU_FORMAT_ORDER.includes?(f) }

      # The parent row's prefix, finished at each open as
      # `Format: <current> >`. It was a non-clickable section heading
      # until the submenu, and the word stayed because it is still the
      # name of the choice.
      CONTEXT_MENU_FORMAT_HEADER = "Format:"

      # --- #374: the views, beside the formats -------------------------
      #
      # **In this menu rather than a third button in the CONTEXT
      # column's lens row** (a section at first, a submenu since
      # 2026-09-24), and the arithmetic decided it before the
      # taste did. That row is `Settings::MIN_CONTEXT_PANE_W - 2 *
      # CONTEXT_PAD` = 158 at the column's narrowest (#451)
      # pixels wide and already carries #296's filter and #325's
      # Matrix/List toggle at `TASKS_FILTER_BTN_W` + `MATRIX_VIEW_BTN_W`
      # + a gap = 130 of them. There is no third 62px button, and
      # shrinking the two that are there would move ten committed
      # goldens to make room for a control that still could not name a
      # fourth view.
      #
      # A submenu here scales the way the `Format:` one does: #325's own
      # consequences name "sorted by priority" and "grouped by
      # +project" as the obvious next producers, and
      # each is one more entry rather than one more button that does not
      # fit. It also shows the *set* -- which is the argument
      # `CONTEXT_MENU_FORMATS`' comment makes against a cycling entry,
      # and it applies with more force to views, because a person who
      # has never seen the calendar cannot press a button towards it.
      #
      # **The lens button is untouched and stays.** It is a fast toggle
      # for the pair somebody flips between all day, this is the full
      # list, and both write the one column -- so there is no second
      # encoding here, only a second gesture reaching the first.
      CONTEXT_MENU_VIEW_HEADER = "View:"

      # The views, in the order they are offered, and the only place
      # that order is written down.
      #
      # `nil` first, because it is the format's own rendering and the
      # thing every other entry is an alternative *to*. The two values
      # come from the files that own them rather than being spelled
      # again, which is `CONTEXT_MENU_FORMATS`' discipline applied to a
      # list that has no schema behind it: `notes.view` deliberately
      # carries no CHECK (ADR-0033 part 7), so there is no
      # `Note::FORMATS` equivalent to derive from and this array is the
      # census. A view whose producer exists and whose entry is missing
      # here is a view nobody can reach.
      CONTEXT_MENU_VIEWS = [nil, MATRIX_VIEW, CALENDAR_VIEW]

      # What `nil` is called on screen. The column stores no value for
      # it, and "list" is what the todo.txt rendering has always been in
      # every sentence anybody has said about it -- including
      # `#matrix_view_label`, which is the button that already says the
      # word.
      CONTEXT_MENU_VIEW_LIST = "list"

      # The action name for "draw the selected note as `view`". One
      # function rather than two spellings, exactly `App.format_action`'s
      # reason: the entry the menu builds and the entry `#build_actions`
      # registers cannot drift apart, and if they ever do,
      # `#update_context_menu`'s `@actions[action]?` guard raises by
      # name instead of silently doing nothing.
      def self.view_action(view : String?) : String
        "set-view-#{view || CONTEXT_MENU_VIEW_LIST}"
      end

      # `[x] matrix` for the view the selected note is in, `[ ] list`
      # for the rest -- `#context_menu_format_label`'s markers, so the
      # two submenus read as one thing.
      #
      # An *unrecognised* value marks `list`, which is not a rounding
      # error: ADR-0033 part 7 says a file written by a build with one
      # more view than this one opens in the format's own rendering, and
      # the marker has to agree with the pane or the menu is lying about
      # what is on screen.
      def context_menu_view_label(view : String?) : String
        marker = view == context_menu_current_view ? CONTEXT_MENU_FORMAT_ON : CONTEXT_MENU_FORMAT_OFF
        marker + (view || CONTEXT_MENU_VIEW_LIST)
      end

      # The selected note's view as this menu names it, with an
      # unrecognised value read as `nil` for the reason above. One
      # method, because the `View: <current> >` row and the `[x]` inside
      # its submenu have to agree about which view is live.
      private def context_menu_current_view : String?
        current = @tree.selected_row.try(&.item.view)
        CONTEXT_MENU_VIEWS.includes?(current) ? current : nil
      end

      # Draw the selected note as `view`, or in its format's own
      # rendering with `nil`. The verb behind `App.view_action`.
      #
      # Gated on the note being a todo.txt one, which is
      # `#build_actions`' "no back door" rule rather than defensive
      # padding: the menu offers this section only for a todotxt note
      # (`#context_menu_entries`), so a named action must not be able to
      # set a `view` on a markdown note that no gesture could. The
      # column would tolerate it -- `#matrix_view?` and
      # `#calendar_view?` both ask the format as well as the value, so
      # it would be inert rather than wrong -- and a stored value no
      # surface can clear is still a thing somebody has to explain.
      def set_note_view!(view : String?) : Nil
        # The lens control applies to a shown reference (note 81 §3,
        # #495): the lens is the handle's, stored on no row because there
        # is none, and the two viewport pins are the same ones a note's
        # view change makes (`#set_selected_view!`).
        if ref = @shown
          return if ref.lens == view
          ref.lens = view
          pin_body_scroll_for_matrix!
          pin_body_scroll_for_calendar!
          return
        end
        return unless @tree.selected_row.try(&.item.format) == Burl::Tasks::FORMAT
        set_selected_view!(view)
      end

      # How the note's current format is marked. ASCII, and deliberately
      # the same `[x]`/`[ ]` pair the todo.txt structural view already
      # draws (`app_todotxt.cr`): the menu is drawn through `#draw_text`
      # in the app's own DejaVu atlas, which bakes only
      # `Fonts::CODEPOINTS`, and a U+2713 checkmark is not in it, so it
      # would draw as `?`. (A bullet, U+2022, is in it now; the pair stays
      # for the reason above.)
      CONTEXT_MENU_FORMAT_ON  = "[x] "
      CONTEXT_MENU_FORMAT_OFF = "[ ] "

      # Row height and width stated rather than defaulted, the same way
      # the File menu states its own: `#open_context_menu_at` has to
      # know how tall the menu will be before it can clamp where its top
      # edge goes. Both are the menu's own fixed chrome rather than
      # anything derived from `@settings.font_size` -- a menu is app
      # chrome and shouldn't balloon with the document's font, which is
      # the same call `MENU_FONT_SIZE` itself makes.
      CONTEXT_MENU_WIDTH = 170
      CONTEXT_MENU_ROW_H =  22

      # The menu itself. Declared here with its default rather than in
      # `App#initialize` because it needs no other constructor argument
      # -- Crystal applies an instance variable's default from whichever
      # reopened body declares it, which is what `@context_menu_x` did
      # before it and what keeps this file self-contained.
      @context_menu : RaylibWidgets::PopupMenu = RaylibWidgets::PopupMenu.new(row_height: CONTEXT_MENU_ROW_H, width: CONTEXT_MENU_WIDTH)

      # The submenu (#481), as a **second `PopupMenu`** rather than a
      # nesting notion added to the widget.
      #
      # `PopupMenu`'s own header states its charter: a pure
      # hit-testing/geometry widget that "decides *which* entry a click
      # landed on, never *what happens* when it does", used for two
      # placements already -- at the cursor for a context menu, below a
      # label for a menu bar -- with "only where it opens differs" as
      # the whole difference between them. A submenu is a third
      # placement: beside a row. Teaching the widget about parents and
      # children would put a tree in the one class whose value is that
      # it holds a flat list, and every consumer's `bounds_for`,
      # `index_at` and drawing loop would gain a case for a row that is
      # not a row.
      #
      # Two instances cost one extra hit test in `#update_context_menu`
      # and one extra draw call, and they cost the widget nothing at
      # all.
      @context_submenu : RaylibWidgets::PopupMenu = RaylibWidgets::PopupMenu.new(row_height: CONTEXT_MENU_ROW_H, width: CONTEXT_SUBMENU_WIDTH)

      # Right-click on a tree row: select it, then open the menu at the
      # pointer. Selecting first is deliberate and matches every other
      # context menu -- the entries all act on "the selected note"
      # (`EditController` has no other notion), so a menu that acted on
      # the row under the pointer while the highlight stayed elsewhere
      # would be lying about what Delete is about to delete. It also has
      # to happen before `#context_menu_entries`, which reads the
      # selected row to decide which format gets the `[x]`.
      #
      # Off a row (empty space below the tree) opens nothing: there is no
      # note for the entries to act on, and a menu whose every item is a
      # no-op is worse than no menu.
      #
      # The single entry point for both real right-clicks
      # (`App#handle_tree_mouse`) and `BURL_UI_SCRIPT`'s
      # `"right-click:x:y"`, the same one-path rule `#handle_click` follows
      # for left clicks.
      def open_context_menu_at(px : Int32, py : Int32) : Nil
        return unless id = tree_item_at(px, py)
        @tree.select_item(id)
        entries = context_menu_entries
        # Clamped into the tree pane and above the footer, which is what
        # keeps the menu's pixels inside the "tree" region
        # `app_manifest.cr` declares -- ink outside a declared region
        # fails every render scenario at once.
        #
        # `content_h`, not `@window_h`: the menu stops at the footer's
        # top edge rather than over it, the same shrink every other
        # surface took when the footer landed.
        #
        # The height is `entries.size * CONTEXT_MENU_ROW_H` -- what
        # `PopupMenu#menu_bounds` will independently compute from the
        # same two numbers, since the widget is sized to exactly fit its
        # rows. Nothing to keep in agreement by hand: the entries are
        # built once, and both the clamp and the widget count the same
        # array.
        x = px.clamp(0, {@tree_pane_width - CONTEXT_MENU_WIDTH, 0}.max)
        y = py.clamp(0, {content_h - entries.size * CONTEXT_MENU_ROW_H, 0}.max)
        @context_menu.open_at(x, y, entries)
        @mode = Mode::ContextMenu
      end

      # The menu's rows, in drawn order, rebuilt at each open rather than
      # held: the format markers are a read of the selected note, so a
      # cached list would show whichever note was selected the first time
      # the menu was ever opened.
      private def context_menu_entries : Array(RaylibWidgets::PopupMenu::Entry)
        entries = context_menu_fixed_entries
        note = @tree.selected_row.try(&.item)
        return entries unless note
        # The Deleted section's rows (app_delete_guard.cr): Restore first
        # on a note at its top, and Empty Deleted above Delete on the
        # section itself.
        entries.unshift(RaylibWidgets::PopupMenu::Entry.new(DeletedWords::RESTORE, "restore-deleted")) if restorable?(note)
        entries.insert(entries.size - 1, RaylibWidgets::PopupMenu::Entry.new(DeletedWords::EMPTY, "empty-deleted")) if Burl::Deleted.section?(note)
        entries
      end

      private def context_menu_fixed_entries : Array(RaylibWidgets::PopupMenu::Entry)
        CONTEXT_MENU_ENTRIES.compact_map do |entry|
          # #374's `View:` row, and **only for a todotxt note**. A view
          # is a rendering of *tasks* -- `#matrix_view?` and
          # `#calendar_view?` both ask the format before the value, and
          # `#structured_body_lines` only consults `notes.view` in the
          # todotxt arm -- so offering it over a markdown note would be
          # offering a choice with no effect.
          next if entry[:action] == CONTEXT_MENU_VIEW_ACTION && !selected_todotxt?
          RaylibWidgets::PopupMenu::Entry.new(context_menu_label(entry[:label], entry[:action]), entry[:action])
        end
      end

      private def selected_todotxt? : Bool
        @tree.selected_row.try(&.item.format) == Burl::Tasks::FORMAT
      end

      # A row's label as drawn: `CONTEXT_MENU_ENTRIES`' own for every
      # fixed verb, finished for the three that describe the note.
      private def context_menu_label(label : String, action : String) : String
        case action
        when CONTEXT_MENU_FORMAT_ACTION
          "#{label} #{@tree.selected_row.try(&.item.format)} >"
        when CONTEXT_MENU_VIEW_ACTION
          "#{label} #{context_menu_current_view || CONTEXT_MENU_VIEW_LIST} >"
        when "search-in-note"
          search_in_label
        else
          label
        end
      end

      # `Search in X...` (#499): scope by pointing. A plain entry, not a
      # submenu -- it takes an action and displays no current value --
      # and an include only: exclusion is a chip's right-click in the
      # drawer and never a row here (Paul, 2026-09-07). The title is
      # cut to the menu's width with `..`, so a long name is ink inside
      # the menu's region rather than over its edge.
      SEARCH_IN_PREFIX = "Search in "
      SEARCH_IN_SUFFIX = "..."

      # The entry's label for the selected row, fitted to the menu.
      def search_in_label : String
        title = @tree.selected_row.try(&.item.title) || ""
        room = CONTEXT_MENU_WIDTH - 2 * TEXT_X -
               measure_text(SEARCH_IN_PREFIX + SEARCH_IN_SUFFIX, MENU_FONT_SIZE)
        cut = Footer.truncate(title, room) { |s| measure_text(s, MENU_FONT_SIZE) }
        SEARCH_IN_PREFIX + cut + SEARCH_IN_SUFFIX
      end

      # The action name for "make the selected note `format`". One
      # function rather than two spellings, so the entry the menu builds
      # and the entry `#build_actions` registers cannot drift apart --
      # and if they ever do, `#update_context_menu`'s existing
      # `@actions[action]?` guard raises by name instead of silently
      # doing nothing.
      def self.format_action(format : String) : String
        "set-format-#{format}"
      end

      # `[x] markdown` for the selected note's own format, `[ ] plain`
      # for the rest. The marker is what makes this a *state* display and
      # not just four buttons -- a menu that offered four formats without
      # saying which one is live would leave the user's only way of
      # finding out being to look at how the body pane renders.
      def context_menu_format_label(format : String) : String
        current = @tree.selected_row.try(&.item.format)
        (format == current ? CONTEXT_MENU_FORMAT_ON : CONTEXT_MENU_FORMAT_OFF) + format
      end

      # One frame of the open menu: escape, then this frame's press, in
      # that order so escape costs no hit test at all.
      #
      # The same shape `#update_settings` and `#update_file_menu` use,
      # and deliberately so -- three overlays resolving a press through
      # one widget and one action table is the reason `PopupMenu` exists
      # as a shared thing. `PopupMenu#click` answers both halves at once
      # -- the action, or `nil` for a press that hit nothing.
      def update_context_menu : Nil
        # With a submenu open, Escape closes only the submenu, as Left does,
        # and a second Escape closes the menu (Paul, 2026-10-17, plan 285
        # menu review item 3). With none open, `popup-left`'s guard
        # declines and Escape goes on to the close row.
        escaped = dispatch_keys(Keys::Chain::ContextMenuCommit) do |row|
          if row.action == "popup-left"
            next false unless @context_submenu.open?
            fire!(row)
          else
            close_context_menu
            traced!(row)
          end
          true
        end
        return if escaped
        return if update_popup_keys

        return unless Raylib::MouseButton::Left.pressed?
        context_menu_press!(Raylib.get_mouse_x, Raylib.get_mouse_y)
      end

      # A press at (mx, my) while the menu is open: the real press, from
      # `#update_context_menu`, and a scripted `click:x:y` in
      # `Mode::ContextMenu` (`#scripted_click`), so both take one path.
      private def context_menu_press!(mx : Int32, my : Int32) : Nil
        # **The submenu is asked first, because it is drawn on top.**
        # The two menus overlap wherever the submenu covers its parent's
        # rows, and a press in that overlap belongs to whatever the
        # person can see. Asking the parent first would dispatch the row
        # *underneath* the submenu, which is a verb the person never
        # pointed at.
        #
        # A press that hits the submenu's box but no live row falls
        # through to the parent below by design: `PopupMenu#click`
        # cannot distinguish "outside my box" from "inside it and on
        # nothing", and there is nothing in this submenu that is not a
        # live row, so the case is unreachable rather than handled.
        if @context_submenu.open?
          if action = @context_submenu.click(mx, my)
            pick_context_menu_row!(action, submenu: true)
            return
          end
          # Anything else closes the submenu, and the parent's rows below
          # decide the rest. A press on another row that opens a submenu
          # opens that one and leaves the parent open; a press on any other
          # parent row picks it; a press anywhere else closes the parent
          # too, because `PopupMenu#click` closes on a miss. `#close` on
          # the widget rather than `#close_context_menu`, which would close
          # the parent before its rows are asked.
          @context_submenu.close
        end

        # **Peeked with `#index_at`, not asked with `#click`, and that
        # distinction is the whole of a bug this shipped with for one
        # commit.** `PopupMenu#click` calls `#close` *unconditionally*
        # -- on a hit, on a miss, on a heading -- because for every
        # other row in this menu pressing one is leaving the menu. So
        # asking it about the submenu row dismissed the parent, and
        # the opener's `return unless @context_menu.open?`
        # then found a closed menu and opened nothing. A real click on
        # `Copy reference >` did exactly nothing.
        #
        # **No scenario could see it when it shipped.**
        # `context-menu-copy-ref-submenu` drives the named
        # `copy-ref-submenu` action -- deliberately, on #464 -- and that
        # path never reaches `#click`. A scripted `click:x:y` then went to
        # `App#handle_click`, and a press on this menu was read only off
        # `Raylib::MouseButton::Left.pressed?`, which `BURL_UI_SCRIPT`
        # cannot simulate. It was found with a real `xdotool` press on a
        # real display. A scenario that pressed the row was written then
        # and deleted, because it asserted the same `mode` and tree rows
        # whether the submenu opened or not (#205's "a scenario that
        # asserts nothing"). The `context_submenu` manifest field is what
        # makes the submenu's rows assertable.
        #
        # Since plan 285's Q18 scenario, a scripted `click:x:y` in
        # `Mode::ContextMenu` comes here too (`#scripted_click`), so this
        # path is reachable from the harness; a scenario that clicks a
        # submenu row must still assert `context_submenu`, not only the
        # mode, for #205's reason.
        #
        # The submenu rows are therefore the rows whose press is resolved
        # before the menu is consulted about it, because they are the
        # rows that do not mean "I am done with this menu". All three go
        # through the same check, so the fix above cannot be made for one
        # of them and missed for the others.
        if index = @context_menu.index_at(mx, my)
          if CONTEXT_SUBMENU_ACTIONS.includes?(row_action = @context_menu.entries[index].action)
            # A click names its own row, so a highlight the keys left on
            # another row would stand beside the submenu for nothing, and
            # Left would go back to it.
            @context_menu.clear_highlight
            open_context_submenu!(row_action)
            return
          end
        end

        action = @context_menu.click(mx, my)

        # Closed either way, and *before* dispatching: "rename" puts the
        # app into `Mode::Rename`, and closing afterwards would stomp
        # that back to `Mode::Tree` and silently swallow the rename.
        #
        # `nil` is a click-away. Either dismisses with no side effect,
        # deliberately not routed on to the tree the way
        # `#update_edit_body`'s click-away is. Leaving a menu is its own
        # gesture; a click that also reselected a row would make
        # dismissing one destructive by accident.
        close_context_menu
        return unless action
        dispatch_context_menu_action(action)
      end

      # A row picked from the menu or its submenu, by a click or by Return.
      # A parent row that opens a submenu opens it; only Return reaches
      # that branch, since a click on such a row is resolved above. Any
      # other row closes the menu first and then acts, for the reason
      # `#update_context_menu` gives (an action that changes mode must not
      # be stomped).
      private def pick_context_menu_row!(action : String, submenu : Bool) : Nil
        if !submenu && CONTEXT_SUBMENU_ACTIONS.includes?(action)
          open_context_submenu_from_keys!(action)
          return
        end
        close_context_menu
        dispatch_context_menu_action(action)
      end

      # Shared by the parent menu and the submenu, so a row added to
      # either cannot reach the app by a path that skips the check
      # below. The raise is #481's reason for extracting this: two
      # dispatch sites are two places for a submenu row to be silently
      # dropped, and a menu entry naming an action that does not exist
      # is a typo the compiler cannot see.
      private def dispatch_context_menu_action(action : String) : Nil
        unless act = @actions[action]?
          raise "burl: context menu entry #{action.inspect} has no matching action"
        end
        with_action_input("menu:context") { act.call }
      end

      # The parent rows that open a submenu rather than act, each named
      # by the action a script uses to open it.
      CONTEXT_SUBMENU_ACTIONS = [CONTEXT_MENU_COPY_REF_ACTION, CONTEXT_MENU_FORMAT_ACTION, CONTEXT_MENU_VIEW_ACTION]

      # What each submenu holds, built at each open for the reason
      # `#context_menu_entries` is: two of the three carry `[x]` markers
      # read off the selected note.
      private def context_submenu_entries(action : String) : Array(RaylibWidgets::PopupMenu::Entry)
        case action
        when CONTEXT_MENU_FORMAT_ACTION
          CONTEXT_MENU_FORMATS.map do |format|
            RaylibWidgets::PopupMenu::Entry.new(context_menu_format_label(format), App.format_action(format))
          end
        when CONTEXT_MENU_VIEW_ACTION
          CONTEXT_MENU_VIEWS.map do |view|
            RaylibWidgets::PopupMenu::Entry.new(context_menu_view_label(view), App.view_action(view))
          end
        else
          CONTEXT_MENU_COPY_REF_ENTRIES.compact_map do |entry|
            next if entry[:action] == CONTEXT_MENU_COPY_EMBED_ACTION && caret_line_embed.nil?
            RaylibWidgets::PopupMenu::Entry.new(entry[:label], entry[:action])
          end
        end
      end

      # Open the submenu whose row is `action`, beside that row (#481).
      #
      # The single entry point for both the click in
      # `#update_context_menu` and the scripted `"copy-ref-submenu"`,
      # `"format-submenu"` and `"view-submenu"` actions, on
      # `#open_context_menu_at`'s rule -- a scenario that reached this by
      # clicking a literal pixel would be #464's bug, where a coordinate
      # silently stops naming the thing it was aimed at.
      #
      # **The row is looked up in the menu as opened, not in
      # `CONTEXT_MENU_ENTRIES`**, because the two stop agreeing the moment
      # a row is dropped: `View:` is absent over every note that is not
      # todo.txt, so a position read off the constant would place the
      # submenu one row out -- and a scripted `"view-submenu"` over a
      # markdown note finds no row and opens nothing, which is the "no
      # back door" rule `#set_note_view!` states.
      #
      # **It is as wide as its widest label, and never narrower than
      # `CONTEXT_SUBMENU_WIDTH`.** A `PopupMenu` is built with its width,
      # so a submenu of a different width is a new widget rather than
      # the old one resized; they hold no state between opens, so
      # nothing is lost by building one.
      #
      # **It flips to the parent's left when the right will not fit.**
      # The parent is already clamped into the tree pane because ink
      # outside the declared `tree` region fails every render scenario
      # at once, and a submenu hanging off its right edge is the same
      # failure one box over -- the clamp cannot be inherited, because
      # what fits is a question about a different width at a different
      # x. Flipping rather than clamping-to-fit: a submenu shoved left
      # until it fits would sit *over* its parent's labels, and the one
      # thing a person needs while choosing a branch is to see which
      # branch they came from.
      def open_context_submenu!(action : String) : Nil
        return unless @context_menu.open?
        return unless index = @context_menu.entries.index { |e| e.action == action }

        row = @context_menu.bounds_for(index)
        entries = context_submenu_entries(action)
        width = entries.max_of { |e| measure_text(e.label, MENU_FONT_SIZE) + 2 * TEXT_X }
        width = {width, CONTEXT_SUBMENU_WIDTH}.max

        right = row.x + CONTEXT_MENU_WIDTH
        x = if right + width <= @tree_pane_width
              right
            else
              row.x - width
            end
        # Still clamped after the flip: a tree pane narrower than the
        # submenu has no side that fits, and 0 is the only honest answer
        # left. `#menu_overflow` and the region rules are what would
        # catch it if that ever stopped being true.
        x = x.clamp(0, {@tree_pane_width - width, 0}.max)
        y = row.y.clamp(0, {content_h - entries.size * CONTEXT_MENU_ROW_H, 0}.max)

        @context_submenu = RaylibWidgets::PopupMenu.new(row_height: CONTEXT_MENU_ROW_H, width: width)
        @context_submenu.open_at(x, y, entries)
      end

      # Ticket #2: switch the selected note's format.
      #
      # The only caller is the four `"set-format-*"` entries in
      # `#build_actions`, which the menu entries above and a scripted
      # step both dispatch through -- this method is deliberately not
      # called from the click handler directly, the same "no back door"
      # rule every other entry in that table follows.
      #
      # Nothing here rewrites `body`. A format is how the same text is
      # *interpreted* -- markdown source is legal todo.txt and legal
      # plain text -- so switching is a change to one column and to
      # nothing else, and switching back gets the note the user had.
      # Anything that converted the text on the way (adding `- ` markers,
      # stripping `#`) would make the round trip lossy and would be a
      # much bigger promise than a menu entry should make.
      def set_selected_format!(format : String) : Nil
        return unless row = @tree.selected_row
        id = row.item.id
        # A no-op on the format the note already has, so clicking the
        # `[x]` row costs nothing -- notably not an `updated_at` bump via
        # schema.sql's `notes_set_updated_at`, which an unconditional
        # UPDATE would hand every note whose menu was opened and closed.
        return if row.item.format == format

        # Land any unsaved body edits *before* the column changes, under
        # the format they were typed in: `#flush_body!` decides what to
        # write from `@body_format`, so flushing afterwards would apply
        # the new format's rules to the old format's edit. Gated on
        # `dirty?` rather than on the mode for the reason
        # `#open_database!` had to be fixed to -- a flush that is not
        # needed still rewrites `body`, re-derives its links and touches
        # `updated_at`.
        # Plan 285 (lane-busywrites): refused under a held lock, it says so.
        return unless refusing("change the format") do
                        flush_body! if id == @body_note_id && @body_autosaver.dirty?
                        @notes.set_format(id, format)
                      end

        # `rich_spans` is deliberately left exactly as it is, in both
        # directions, and this is the decision this feature had to make
        # rather than fall into:
        #
        #   richtext -> anything else keeps the column. Spans are
        #   character offsets over `body`, and `body` is not being
        #   rewritten, so the styling still describes this note exactly
        #   -- it is simply not being drawn. Clearing it would make
        #   "switch to plain to see the raw text, switch back" an
        #   unrecoverable loss of every bold run the user made, with no
        #   warning and no undo (format changes are not on
        #   `EditController`'s stack). Keeping it makes the switch
        #   reversible, which is the only honest behaviour for a control
        #   that looks like a toggle.
        #
        #   anything else -> richtext gets whatever the column already
        #   held: NULL for every note that has never been styled, which
        #   `RichText.parse` already reads as "no styling", and its own
        #   previous runs for a note coming back. So switching to
        #   richtext never invents formatting either.
        #
        # `#flush_body!` is what keeps that true rather than merely
        # tidy while the styling is dormant -- see the note there. So
        # there is deliberately no `Notes#set_rich_spans` call anywhere
        # in this method, in either direction.

        # `Note` is an immutable struct and the tree holds a snapshot of
        # them, so the row this method was handed still says the old
        # format -- and the next open of this menu reads its marker from
        # exactly that row. Same re-snapshot `#flush_body!` does after a
        # body write, and for the same reason.
        @tree.replace_items(@notes.all)
        # `#sync_body_to_selection!` will not fix `@body_format` for us:
        # it returns early when the selected id has not changed, which is
        # exactly this case. The body pane reads `@body_format` (not the
        # row) to decide how to draw, deliberately, so this is the one
        # piece of state a format switch has to correct by hand.
        @body_format = format if id == @body_note_id
        # The `.burl` on disk now disagrees with SQLite about this note,
        # same as every other structural edit -- announce it to the
        # tail autosaver rather than waiting for the next body edit.
        @tail_autosaver.edited
      end

      # Ticket #154: put a description of the selected note on the
      # system clipboard, so it can be pasted into a chat with an
      # assistant holding `burl-mcp` tools.
      #
      # The one caller is the `"copy-note-ref"` entry in
      # `#build_actions`, on the same "no back door" rule
      # `#set_selected_format!` follows: the menu names an action, the
      # table owns the verb, and a scripted step reaches exactly the
      # same code a click does.
      #
      # `RaylibWidgets::Clipboard.write`, never `Raylib.set_clipboard_text`
      # -- that seam is process-wide state a render scenario can read
      # back through a `paste`, which is the only way this feature is
      # testable at all (there is no manifest field for the clipboard,
      # and a golden of a menu row proves nothing about what it wrote).
      #
      # Reads the tree's own snapshot rather than re-querying: the row
      # holds a whole `Note`, `id`/`stable_id`/`title` included, and the
      # tree is re-snapshotted after every write that could change them.
      # A read of `@notes` here would be a second source for values the
      # user is looking at on screen.
      #
      # Nothing is marked dirty and nothing is saved. Copying is a pure
      # read of the database -- deliberately not an `updated_at` bump,
      # for the reason `#set_selected_format!`'s no-op guard states.
      def copy_selected_note_ref! : Nil
        return unless row = @tree.selected_row
        note = row.item
        RaylibWidgets::Clipboard.write(NoteRef.clipboard_text(
          db_path: @db.path, id: note.id, stable_id: note.stable_id, title: note.title))
        # The clipboard leaves no mark on screen, so without this the
        # entry is indistinguishable from one that does nothing. Same
        # two ivars `#announce_new_links!` sets, and the same
        # `LINK_STATUS_FRAMES` window.
        @link_status = Footer.copied_note_ref(note.id, note.title)
        @link_status_frame = @frame
      end

      # `Copy reference > as link` (#481): the same note as a `burl://`
      # URL rather than as the readable block above.
      #
      # A sibling of `#copy_selected_note_ref!` rather than a flag on
      # it, matching `Footer.copied_note_link` next to
      # `.copied_note_ref` and the two menu rows themselves: every
      # entry in `@actions` is zero-argument, so "copy it as info" and
      # "copy it as a link" are two verbs here for the same reason the
      # five format entries are five verbs and not one with a parameter.
      #
      # `note.stable_id` and nothing else -- see `NoteRef.link` for why
      # the integer id and the database path are deliberately not in the
      # URL, and #482 for the question that would add a path to it.
      def copy_selected_note_link! : Nil
        return unless row = @tree.selected_row
        note = row.item
        RaylibWidgets::Clipboard.write(NoteRef.link(note.stable_id))
        @link_status = Footer.copied_note_link(note.id, note.title)
        @link_status_frame = @frame
      end

      # `Copy reference > as embed` and nav-mode Ctrl+Shift+C (plan 188
      # slice 4): the line under the reading caret, as an embed. One verb
      # behind both doors, so the chord and the row cannot disagree about
      # which line or what text.
      #
      # A no-op when `#caret_line_embed` has nothing, which is what keeps
      # a scripted `copy-note-ref-embed` with no caret from writing
      # anything the absent row would not have.
      def copy_caret_line_ref! : Nil
        return unless text = caret_line_embed
        return unless row = @tree.selected_row
        note = row.item
        RaylibWidgets::Clipboard.write(text)
        @link_status = Footer.copied_line_ref(note.id, note.title)
        @link_status_frame = @frame
      end

      # The embed for the line under the reading caret, or nil when there
      # is no such line to name.
      #
      # **The selected note must be the open note.** The right-click
      # selects the row it lands on before the menu is built, and the
      # body follows the selection only later, so over another note
      # `@body_note_id` and the caret are still the previous note's -- a
      # row offered there would copy a line of a note the menu is not
      # about (frame S4-4's callout: absent over any note but the open
      # one).
      #
      # Nil too when the line has no stable id yet (typed and not
      # flushed) or draws no text of its own (a blank line, a line that
      # is itself an embed): there is nothing a card could show.
      private def caret_line_embed : String?
        return nil unless row = @tree.selected_row
        return nil unless row.item.id == @body_note_id
        return nil unless line = read_caret_line
        NoteRef.embed(row.item.title, line[0], line[1])
      end

      # No flush, no save, nothing else: this menu never touches body or
      # text state, so dismissing it is purely a mode change (unlike
      # `"escape"` out of `EditBody`, which has an unsaved buffer to
      # land). Kept off the `"escape"` action for that reason -- it would
      # otherwise have to grow a fourth mode's worth of special-casing.
      #
      # `#close` on the widget too, and unconditionally: `PopupMenu#click`
      # has already closed it on the press path, but the escape path has
      # not, and a menu left `open?` would keep answering hit tests for
      # rows nothing is drawing any more.
      # The submenu closes with its parent and never outlives it (#481).
      # Unconditional for the same reason the parent's `#close` is: a
      # widget left `open?` keeps answering hit tests for rows nothing
      # draws, and `#update_context_menu` asks the submenu *first*, so a
      # stale-open submenu would swallow presses aimed at the tree.
      private def close_context_menu : Nil
        @context_submenu.close
        @context_menu.close
        @mode = Mode::Tree
      end

      # The same one call `#draw_file_menu` is, and gated on the mode by
      # its caller like every other overlay: nothing here is owed a
      # per-frame teardown, so the mode is the whole answer.
      #
      # Submenu last, so it is drawn over its parent -- the same order
      # `#update_context_menu` hit-tests in, and the two have to agree
      # or a person would be clicking one menu and hitting another.
      # `PopupMenu#menu_bounds` on a closed widget is not consulted:
      # `draw_popup_menu` is only reached through this guard.
      def draw_context_menu : Nil
        draw_popup_menu(@context_menu)
        draw_popup_menu(@context_submenu) if @context_submenu.open?
      end
    end
  end
end
