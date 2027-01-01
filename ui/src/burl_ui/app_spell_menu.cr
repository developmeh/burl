require "./app"
require "./spell"

module Burl
  module UI
    # The body pane's right-click menu: what to do about a misspelled
    # word (ADR-0022, ticket #115).
    #
    # This is the **second** context menu in burl and the first one
    # anywhere but the tree. It is a separate file, a separate
    # `PopupMenu` and a separate mode rather than a branch inside
    # `app_context_menu.cr`, because the two share nothing but the
    # widget: different pane, different trigger condition (a word, not a
    # row), different entries, and entries that are built per-open from
    # hunspell rather than from a constant table.
    #
    # What it does keep from that file is the rule that file argues for
    # at length, because it is the one that matters:
    #
    #   - **The trigger stays ours.** `App#handle_right_click` decides
    #     when this opens, from the one press per frame burl already
    #     polls, so `BURL_UI_SCRIPT`'s `right-click:x:y` reaches it too.
    #   - **An entry is a name, not a callback.** Every entry's action is
    #     a key in `App#build_actions`, so a scripted step and a click
    #     go through the same code and nothing here is a back door.
    #
    # The suggestion entries are indexed names (`spell-suggest:0` ..),
    # which is exactly what `open-recent:n` already does for a list whose
    # *contents* vary but whose length is bounded. `MAX_SPELL_SUGGESTIONS`
    # of them are registered, always, and the menu shows however many
    # hunspell actually returned.
    @[Part("window")]
    class App
      # How many of hunspell's suggestions are offered. It returns a
      # dozen for a bad enough typo and ranks them, so this is a menu
      # length rather than a quality threshold -- past about five, a
      # person is reading a dictionary rather than picking a word.
      MAX_SPELL_SUGGESTIONS = 5

      # Wider than the tree's menu: these rows hold arbitrary words
      # rather than four known verbs, and "Add to dictionary" is itself
      # wider than "New sibling".
      SPELL_MENU_WIDTH = 190
      SPELL_MENU_ROW_H =  22

      SPELL_MENU_LEARN_LABEL = "Add to dictionary"
      SPELL_MENU_NO_SUGGEST  = "(no suggestions)"

      # Which word the open menu is about: the logical row of the
      # *drawn* buffer and the span within it.
      #
      # Held rather than re-derived when an entry is clicked, and that is
      # deliberate: the menu is open across frames, and re-running the
      # hit test at click time would resolve against wherever the pointer
      # has since moved to -- which is over the menu.
      record SpellTarget, row : Int32, word : Spell::Word

      @spell_menu : RaylibWidgets::PopupMenu = RaylibWidgets::PopupMenu.new(row_height: SPELL_MENU_ROW_H, width: SPELL_MENU_WIDTH)
      @spell_target : SpellTarget? = nil
      @spell_suggestions : Array(String) = [] of String

      # Right-click in the body pane. Opens on a misspelled word and on
      # nothing else.
      #
      # Off a word this deliberately opens nothing at all, rather than a
      # menu of disabled rows -- the same call `#open_context_menu_at`
      # makes for a right-click below the last tree row, and for the same
      # reason: a menu whose every entry is a no-op is worse than no
      # menu. It means a right-click in ordinary prose still does what it
      # did before this existed, which is nothing.
      def open_spell_menu_at(px : Int32, py : Int32) : Nil
        return unless @mode == Mode::EditBody
        return unless speller = @speller
        return unless target = body_misspelling_at(px, py)

        @spell_target = target
        @spell_suggestions = speller.suggest(target.word.text, MAX_SPELL_SUGGESTIONS)
        entries = spell_menu_entries
        # Clamped into the *body* pane and above the footer, the same
        # clamp `#open_context_menu_at` applies to the tree pane and for
        # the identical reason: the render harness fails any frame with
        # ink outside a declared region, and this menu's region is the
        # body. The menu is drawn inside the body's scissor, so a body
        # narrower than `SPELL_MENU_WIDTH` gets a menu as narrow as
        # itself rather than one cut off at its right edge: with the
        # default pane widths that is every window under 830px wide,
        # 160px at 800x450 (`spell-menu-open`). A label too long for the
        # narrower menu is shortened where it is drawn (#342).
        width = {SPELL_MENU_WIDTH, @body_pane_width}.min
        @spell_menu = RaylibWidgets::PopupMenu.new(row_height: SPELL_MENU_ROW_H, width: width)
        x = px.clamp(@body_pane_x, @body_pane_x + @body_pane_width - width)
        y = py.clamp(0, {content_h - entries.size * SPELL_MENU_ROW_H, 0}.max)
        @spell_menu.open_at(x, y, entries)
        @mode = Mode::SpellMenu
      end

      # The misspelled word under a pixel, or nil.
      #
      # Everything here is in the *drawn* buffer's coordinates, which is
      # what `@misspellings_memo` holds and what the squiggle was drawn
      # in (ticket #42): with a `[[link::id]]`'s id hidden, the buffer
      # and the screen disagree about which column a word is in, and a
      # hit test in buffer columns would offer suggestions for whichever
      # word happens to sit an id's width away.
      private def body_misspelling_at(px : Int32, py : Int32) : SpellTarget?
        # `@panes.body.contains?`, not `px >= @body_pane_x && px < @context_pane_x`
        # (#217): the hand-rolled band ran all the way to the CONTEXT
        # column's edge, which claims the gutter between the two that
        # `@panes.body`'s own right edge excludes. Harmless today because
        # this method's only caller (`#open_spell_menu_at`, reached
        # through `App#handle_right_click`) already gates on
        # `@panes.body.contains?(px, py)` before it calls in, but that
        # made this band redundant *and* wrong rather than redundant and
        # right -- asking the same rectangle here ties the two together
        # instead of trusting they stay in step by hand.
        return nil unless @panes.body.contains?(px, py)
        wrapped = body_wrapped_lines
        # The same row question `#body_position_at` asks (plan 185 S2b):
        # a card slot above the pointer moves the visual row off the
        # wrapped index, and a right-click on a slot is on no word.
        rows = body_rows(wrapped)
        wrapped_index = rows.wrapped_at(rows.visual_at(py, @body_scroll.offset, body_text_top)) || return nil
        return nil unless wl = wrapped[wrapped_index]?
        col = wl.start_col + visual_column_for_pixel(wl, px - body_text_x)
        rich = @body_format == "richtext"
        misspellings = body_misspellings(body_layout, rich)
        return nil unless line = misspellings[wl.logical_row]?
        # `end_col` is exclusive, so a click on the space after a word is
        # not a click on the word.
        return nil unless word = line.find { |w| col >= w.start_col && col < w.end_col }
        SpellTarget.new(row: wl.logical_row, word: word)
      end

      # Suggestions first, then the two verbs, rebuilt at each open
      # because the whole list is a function of the word clicked.
      private def spell_menu_entries : Array(RaylibWidgets::PopupMenu::Entry)
        entries = [] of RaylibWidgets::PopupMenu::Entry
        if @spell_suggestions.empty?
          # A heading, not an entry: `PopupMenu` lays a heading out but
          # never hit-tests it, so this row says why the menu looks empty
          # without offering a click that does nothing. hunspell really
          # does return zero suggestions sometimes -- a long enough
          # keyboard mash has no near neighbours.
          entries << RaylibWidgets::PopupMenu::Entry.heading(SPELL_MENU_NO_SUGGEST)
        else
          @spell_suggestions.each_with_index do |word, i|
            entries << RaylibWidgets::PopupMenu::Entry.new(
              label: word, action: App.spell_suggest_action(i))
          end
        end
        entries << RaylibWidgets::PopupMenu::Entry.new(
          label: SPELL_MENU_LEARN_LABEL, action: "spell-learn")
        entries
      end

      # One spelling of the indexed action name, so the entry the menu
      # builds and the entry `#build_actions` registers cannot drift --
      # the same reason `.format_action` next door exists.
      def self.spell_suggest_action(index : Int32) : String
        "spell-suggest:#{index}"
      end

      # One frame of the open menu -- escape, then this frame's press --
      # the same shape `#update_context_menu` uses, deliberately.
      def update_spell_menu : Nil
        escaped = dispatch_keys(Keys::Chain::SpellMenuCommit) do |row|
          close_spell_menu
          traced!(row)
          true
        end
        return if escaped
        return if update_popup_keys

        return unless Raylib::MouseButton::Left.pressed?
        spell_menu_press!(Raylib.get_mouse_x, Raylib.get_mouse_y)
      end

      # A press at (mx, my) while the menu is open: the real press, from
      # `#update_spell_menu`, and a scripted `click:x:y` (`#scripted_click`),
      # so both take one path (MENUROUTE).
      private def spell_menu_press!(mx : Int32, my : Int32) : Nil
        action = @spell_menu.click(mx, my)
        close_spell_menu
        return unless action
        pick_spell_menu_row!(action)
      end

      # A row picked by a click or by Return. The menu closes before the
      # row acts, as `#close_spell_menu` explains; closing an already
      # closed menu does nothing.
      private def pick_spell_menu_row!(action : String) : Nil
        close_spell_menu
        unless act = @actions[action]?
          raise "burl: spell menu entry #{action.inspect} has no matching action"
        end
        typed_action?(action) ? as_typed(history_action?(action)) { act.call } : act.call
      end

      # Back to the editor, not to the tree: this menu is opened from
      # inside `Mode::EditBody` and dismissing it must leave the caret
      # exactly where it was. `#close_context_menu` goes to `Mode::Tree`
      # because that is where *its* menu was opened from.
      # **The target deliberately survives this.** `#update_spell_menu`
      # closes the menu *before* dispatching the entry, the same order
      # `#update_context_menu` uses and for the same reason -- an action
      # that changes mode must not have the close stomp it afterwards.
      # But this menu's actions act on the word the menu was about, so a
      # close that cleared `@spell_target` would make every clicked
      # suggestion a no-op. It did, for about ten minutes.
      #
      # What keeps a stale target from being applied later is not this
      # method but `#replace_word!`'s own check that the buffer still
      # reads the word it is replacing -- which is the right place for
      # it, since a scripted `spell-suggest:0` can arrive at any time.
      def close_spell_menu : Nil
        @spell_menu.close
        @mode = Mode::EditBody
      end

      # Replace the word the menu is about with suggestion `index`.
      #
      # Out of range is a no-op rather than an error, because the actions
      # are registered `MAX_SPELL_SUGGESTIONS` deep unconditionally while
      # the menu only ever shows the ones hunspell returned -- a scripted
      # `spell-suggest:4` against a word with two suggestions is asking
      # for something that was never on screen.
      def apply_spell_suggestion!(index : Int32) : Nil
        target = @spell_target
        replacement = @spell_suggestions[index]?
        # Closed here as well as in `#update_spell_menu`, so that the
        # scripted path and the clicked path end in the same state. A
        # real click closes first and then dispatches (the ordering
        # `#update_context_menu` argues for), which makes this a no-op
        # for it; a `BURL_UI_SCRIPT` step dispatches the action with the
        # menu still up, and without this the golden would photograph a
        # frame no user can be in -- a menu sitting open over text it has
        # already corrected.
        #
        # Gated on the mode so a cold `spell-suggest:0` from `Mode::Tree`
        # does not quietly put the app into the editor.
        close_spell_menu if @mode == Mode::SpellMenu
        return unless target && replacement
        replace_word!(target, replacement)
      end

      # Teach burl the word under the menu, in the open handle and in the
      # file (ADR-0022, tickets #115 and #116).
      #
      # Both halves, in that order, and the order is the one that reads
      # oddly and is right: `Checker#learn` is what stops the squiggle
      # this frame, `Dictionary#learn` is what makes it stay stopped
      # after the window closes. If the row write raised -- a read-only
      # file, a disk that filled -- the squiggle is already gone for this
      # session, which is the friendlier of the two failures.
      #
      # **The autosave is marked only when a row actually appeared.**
      # `Dictionary#learn` is `INSERT OR IGNORE` over a `COLLATE NOCASE`
      # key, so adding a word this file already knows in another case
      # writes nothing -- and `@tail_autosaver.edited` on a no-op would
      # cost a whole-file save (ADR-0011's lean tail is rebuilt from
      # scratch) for a click that changed nothing. It can genuinely
      # happen: a second burl or a `burl-mcp` on the same file may have
      # added it since this session opened.
      #
      # Nothing invalidates the misspelling cache by hand: `#learn` bumps
      # `Checker#generation`, which is part of `@misspellings_memo`'s
      # key, so the next frame recomputes because the key moved. That is
      # the whole reason the counter exists.
      #
      # There is still no "remove from dictionary" beside this, and the
      # reason has not changed: this menu opens on a *misspelled* word,
      # and a word in the dictionary is by construction never misspelled
      # again, so there is nowhere in the editor for the opposite verb to
      # live. #252 built the screen that lists the words instead --
      # `Mode::Dictionary` (`app_dictionary.cr`), reached from the File
      # menu's `Dictionary (n)` row.
      #
      # Worth being exact about what that rejected, because "open this
      # menu on a *known* word too, and offer Remove" is the obvious
      # cheap answer and `Dictionary#knows?` would have made it three
      # lines. It can only ever reach a word that is still in a note
      # somewhere: add `teh` by accident, then fix the sentence, and the
      # word is in the file with no occurrence left to right-click. A
      # verb reachable only from an instance of the thing it removes is
      # the gap in the paragraph above, moved one step along.
      # ## The refusal (#347)
      #
      # `Dictionary#learn` is a write and a write can be refused --
      # `burl-mcp` holding this file's write lock past `busy_timeout` is
      # the ordinary way. Until this rescue existed that refusal went up
      # through `App#update` into `ui.cr`, which has no rescue around its
      # loop deliberately, so clicking "Learn word" while an assistant
      # happened to be writing killed the window with a crash report.
      # That is #313's failure shape on a path #313 did not cover.
      #
      # Routing `#learn` through `Burl::WriteTransaction` does not help
      # here and it is worth being clear about why, because #347's ticket
      # had it backwards: `Burl::WriteRefused` **subclasses**
      # `SQLite3::Exception` on purpose (see its header), so a window
      # turns a poisoned connection into a clean refusal and changes
      # nothing at all about whether an unrescued call site survives one.
      # Two independent bugs; this is the other one.
      #
      # The order is kept as it was. `Checker#learn` is in-memory and is
      # what stops the squiggle this frame, so the word still reads as
      # accepted even when the row does not land, and the footer says the
      # durable half did not happen. Silence would be the worst of the
      # three: the squiggle would go now and come back at the next
      # `#reopen_speller!` with nothing to explain it.
      def learn_spell_word! : Nil
        target = @spell_target
        close_spell_menu if @mode == Mode::SpellMenu
        return unless target
        word = target.word.text
        @speller.try(&.learn(word))
        begin
          @tail_autosaver.edited if @dictionary.learn(word)
          retract_refusal!("learn word")
        rescue ex : SQLite3::Exception
          refuse_write!("learn word", cause: ex)
        end
      end

      # The edit itself, in the buffer's own coordinates.
      #
      # `TextEditor` has no range-replace, so this is the idiom
      # `#insert_link_at_caret!` already uses for the same reason: put
      # the caret at the end of the span, `#delete_backward` its length,
      # insert. `#move_to` collapses every cursor onto one position (it
      # dedupes), which is what keeps a multi-cursor session from
      # inserting the suggestion once per caret.
      #
      # `#sync_rich_spans!` and `@body_autosaver.edited` are called here
      # rather than left to `#update_edit_body`'s before/after compare,
      # exactly as the link insert does: a replacement of a different
      # length moves every span after it, and a bold run silently
      # sliding two characters is the worst failure available here.
      private def replace_word!(target : SpellTarget, replacement : String) : Nil
        # Display columns to buffer columns (ticket #42). The word was
        # found in the drawn buffer; the edit happens in the real one.
        from = buffer_pos(RaylibWidgets::TextEditor::Pos.new(target.row, target.word.start_col))
        to = buffer_pos(RaylibWidgets::TextEditor::Pos.new(target.row, target.word.end_col))
        return unless from.row == to.row && to.col > from.col

        # The word is still there, and is still that word. `@spell_target`
        # outlives the menu (see `#close_spell_menu`), and the buffer can
        # have moved under it -- a scripted step, an autosave reload, a
        # second caret typing. Replacing whatever now sits in those
        # columns would silently corrupt a line, which is a far worse
        # outcome than a suggestion that quietly does nothing.
        line = @body_editor.line(from.row)
        return unless from.col <= line.size && to.col <= line.size
        return unless line[from.col...to.col] == target.word.text

        before = body_text
        @body_editor.move_to(to)
        # **Still two undo entries, and it is #79's defect at range
        # granularity.** The deletions coalesce into one snapshot and
        # `#insert_text` pushes its own, so one gesture undoes to the
        # state between them. `TextEditor#replace_line` fixed the
        # whole-row callers; this is a *range*, and the primitive for it
        # would be a range replace of which `#replace_line` is the
        # whole-row instance. Named on #79 rather than left here.
        (to.col - from.col).times { @body_editor.delete_backward }
        @body_editor.insert_text(replacement)
        after = body_text
        return if after == before
        sync_rich_spans!(before, after)
        @body_autosaver.edited
      end

      def draw_spell_menu : Nil
        draw_popup_menu(@spell_menu)
      end
    end
  end
end
