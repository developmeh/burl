require "raylib-cr"
require "./app"
require "./word_list"

module Burl
  module UI
    # The personal dictionary's panel (#252): the words this `.burl` has
    # learned, and the only way to take one back out.
    #
    # Geometry, state, input and drawing in one file, on the pattern
    # `app_find.cr` set and `app_tasks.cr` followed. The raylib-free half
    # is `word_list.cr`.
    #
    # ## Why this surface exists at all
    #
    # #116 shipped "Add to dictionary" and no way to undo it, and the
    # reason was structural rather than an omission: the body pane's
    # right-click menu opens on a *misspelled* word, and a word in the
    # dictionary is by construction never misspelled again, so the
    # opposite verb has nowhere in the editor to live. `Dictionary#forget`
    # has existed and been specced since that ticket; what was missing
    # was a screen. Until this file, the recovery path was ADR-0011's
    # ladder -- `sqlite3 notes.burl "DELETE FROM dictionary ..."` -- which
    # works and asks somebody to know SQL about their own notebook.
    #
    # ## Why a mode, and not one of the three smaller shapes
    #
    # **Not "Remove from dictionary" on the body's right-click menu.**
    # This is the tempting one, because it is nearly free: `#knows?` is
    # already there, the menu could open on a *known* word as well as a
    # misspelled one, and the mistaken add -- one click on a menu whose
    # other entries are corrections -- would be undone in the exact place
    # it happened. It fails on the case the ticket names: it can only
    # reach a word that is still *in a note somewhere*. Add `teh` by
    # accident, then fix the sentence, and the word is in the file
    # forever with no occurrence left to right-click. A verb reachable
    # only from an instance of the thing it removes is the same shape of
    # gap #116 already hit, moved one step along, and it answers nothing
    # about "what did I add?" -- which is the question that makes a
    # mistaken add findable at all.
    #
    # **Not a `burl-backend dictionary list|forget` verb.** Cheapest by a
    # long way and a real fit for ADR-0012's CLI. It asks somebody to
    # leave the app to fix a thing the app did, and -- the part that
    # decides it -- nothing about it is assertable by a render scenario,
    # so the affordance would ship with no frame anybody has looked at.
    #
    # **Not a section of the settings panel.** That panel is a property
    # of the *person* in every row it has; this list is a property of the
    # *file* (ADR-0022 §3 spends a paragraph on exactly that
    # distinction). It is also the panel #256 says has already outgrown
    # its window.
    #
    # So: the `Mode::Find`/`Mode::Tasks` shape. It **replaces the outline
    # column's contents** and floats over nothing, which is what makes it
    # the cheap option rather than the expensive one -- every pixel lands
    # inside the `tree` region `app_manifest.cr` already declares
    # unconditionally, so there is no new region, no entry in
    # `#modal_overlay_bounds`' occlusion switch, and no second surface for
    # the footer's menu button to reason about. The divider, the body
    # pane, the CONTEXT column and the footer are untouched beside it.
    #
    # `Mode::Tasks` is the closer of the two relatives and the comparison
    # is worth making: both are an aggregate of the whole file that is
    # *not a note* and must never become one. The difference is that this
    # one is not a view of anything -- the `dictionary` table is the
    # authority, not a projection of note text -- which is why there is
    # no `refresh` on every keystroke and no vocabulary to derive.
    #
    # ## The door
    #
    # The File menu's `Dictionary (7)` row, present only when the file
    # has words in it (`app_file_menu.cr` argues that, and it is that
    # file's own standing policy rather than a fresh judgement). There is
    # deliberately no chord: Ctrl/Cmd+F and Ctrl/Cmd+T earned theirs by
    # being reached many times in a sitting, and this is a panel somebody
    # opens on the day they mistype something into it.
    @[Part("window")]
    class App
      # The header line (`DICTIONARY - 7`), one row tall, where the
      # tree's first row would be -- the same slot `FIND_HEADER_H` and
      # `TASKS_HEADER_H` occupy, deliberately, so the three occupants of
      # this column start their content at the same y.
      DICTIONARY_HEADER_H = ROW_HEIGHT
      # Air between the header and the first word.
      DICTIONARY_GAP = 6
      # Left inset for everything in the panel, matching the tree rows'
      # own `TEXT_X` so the words sit in the column the outline they
      # replaced did.
      DICTIONARY_TEXT_X = TEXT_X

      private def dictionary_label_color : Raylib::Color
        Chrome.hint
      end

      # An armed row's colour, and it is `CONTEXT_ATTACHMENT_ARMED_COLOR`
      # by name as well as by value: this is the same gesture the
      # CONTEXT column already has ("press it once to ask, again to
      # do it"), and two different reds for one idea would be two ideas.
      DICTIONARY_ARMED = Raylib::RED

      # The panel's four pieces of state (`@dictionary_words`,
      # `@dictionary_selected`, `@dictionary_scroll`,
      # `@dictionary_armed`) are declared in `app.cr`'s `initialize` and
      # cleared in `#reset_to!`, where find's and the task list's are and
      # for the same two reasons: Crystal rejects indirect
      # initialization, and every one of them names rows of whichever
      # `.burl` is open, so a database swap must not carry one across.

      # --- geometry ----------------------------------------------------
      #
      # Methods rather than ivars recomputed in `#update`, for
      # `app_find.cr`'s reason: these are pure functions of `PANEL_Y` and
      # `@panel_h`, so there is no frame in which they can be stale --
      # including the frames before the first `#update` runs at all,
      # which is where `#run_script`'s `click:x:y` steps read them from.

      def dictionary_list_top : Int32
        PANEL_Y + DICTIONARY_HEADER_H + DICTIONARY_GAP
      end

      # How many word rows fit between the header and the bottom of the
      # panel `app_manifest.cr` declares. Bounded by `@panel_h` and not
      # by `content_h`, which is the render harness's rule rather than
      # taste: every drawn row is checked to be inside the panel
      # (`rules.cr`), so a list that ran to the footer's edge would fail
      # every dictionary scenario at once on its last row.
      def dictionary_visible_rows : Int32
        {(PANEL_Y + @panel_h - dictionary_list_top) // ROW_HEIGHT, 1}.max
      end

      # How wide a line in this panel may draw. One method rather than
      # the same subtraction at each of the two places that truncate,
      # because they must agree: the placeholder and the word rows are
      # the same column, and a second copy of this arithmetic is how one
      # of them ends up allowed a few pixels the other is not.
      def dictionary_row_width : Int32
        PANEL_X + @panel_w - DICTIONARY_TEXT_X
      end

      # --- state: one committing path ----------------------------------

      # Entering the mode.
      #
      # Selection and scroll are reset here rather than preserved, on
      # `#open_find!`'s argument: what you were looking at last time is a
      # moment, not a preference, and the list may have changed since --
      # a preserved index would land on an unrelated word.
      private def open_dictionary! : Nil
        @mode = Mode::Dictionary
        @dictionary_selected = 0
        @dictionary_scroll.scroll_to(0)
        refresh_dictionary!
      end

      # Reload the words from the file.
      #
      # Called on the way in, after a removal, and from
      # `#update_after_layout` when another writer has touched the
      # database -- the same three-way treatment `#refresh_find_results!`
      # and `#refresh_tasks!` get, and needed for the same reason: two
      # burls (or a burl and a `burl-mcp`, ADR-0015) may hold this file
      # at once, and a panel listing rows that are no longer there would
      # offer to remove words that have already gone.
      #
      # The selection is **clamped rather than zeroed**, which is where
      # this differs from those two. Their lists are derived from note
      # text and can be rebuilt wholesale by one external edit; this one
      # changes by a row at a time, and throwing the highlight back to
      # the top of an alphabetical list every time somebody else saves
      # would be the panel losing your place for no reason it could
      # name.
      #
      # The arm never survives a refresh. An armed row is a question
      # about *this word at this index*, and the list under it has just
      # moved -- confirming afterwards could remove a different word than
      # the one the question named.
      private def refresh_dictionary! : Nil
        @dictionary_words = @dictionary.words
        @dictionary_selected =
          @dictionary_selected.clamp(0, {@dictionary_words.size - 1, 0}.max)
        disarm_dictionary!
      end

      # Up/Down. Disarms, for `#refresh_dictionary!`'s reason one step
      # smaller: a question left showing on the row you have walked away
      # from is a question about a row that is no longer the one Delete
      # would answer.
      private def move_dictionary_selection(delta : Int32) : Nil
        return if @dictionary_words.empty?
        @dictionary_selected =
          stepped_selection(@dictionary_selected, delta, @dictionary_words.size)
        disarm_dictionary!
      end

      # Public because the one `"escape"` action (`app_actions_modes.cr`)
      # reaches it, which is exactly why `#disarm_attachment!` is public
      # too.
      def disarm_dictionary! : Nil
        @dictionary_armed = nil
      end

      # Delete: ask, then do it. One verb for both halves of the gesture,
      # so a script and a keypress cannot reach one and not the other --
      # `#handle_context_right_click`'s shape, which is where this
      # pattern is already argued.
      #
      # **The `Checker` is reopened rather than told.** hunspell's C API
      # does have `Hunspell_remove`, and `Checker`'s own comment explains
      # why nothing here binds it: a handle is cheap and a stale one is
      # not, so the only way to be sure the live speller knows exactly
      # what the file knows is to build a new one from the rows.
      # `#reopen_speller!` is that, is already the one place a `Checker`
      # is made, and is what `#set_spellcheck!` and `#reset_to!` both
      # use. Without it the squiggle would not come back until the next
      # launch -- the word would be gone from the file and still known
      # to the session, which is the disagreement nobody thinks to check.
      #
      # That also invalidates `@misspellings_memo` without anything
      # invalidating it by hand, and the mechanism is worth stating
      # because it is not obvious: the memo is keyed on
      # `Checker#generation`, which is bumped once per `#learn` and
      # therefore equals the number of words the handle was built from.
      # A handle rebuilt from one fewer row necessarily reports a
      # different number, so the next frame misses the memo and
      # recomputes. Nothing here has to know that a squiggle exists.
      #
      # `@tail_autosaver.edited` only when a row actually went, on
      # `#learn_spell_word!`'s argument in the other direction: ADR-0011's
      # lean tail is rebuilt from scratch on a save, and a whole-file
      # write for a keypress that changed nothing is a real cost.
      # Rescued since #347, for `#learn_spell_word!`'s reason in the other
      # direction: `Dictionary#forget` is a write, `burl-mcp` can be
      # holding the lock, and `ui.cr` has no rescue around its loop -- so
      # the second press of Delete on an armed row took the window down
      # with a crash report rather than saying anything.
      #
      # The refusal is reported *after* `#disarm_dictionary!` has already
      # run, which is deliberate: arming is a question this panel asked
      # the person ("press again to confirm") and they answered it. Making
      # them answer it a second time because the file was busy would read
      # as the first press not having registered. The word is still there,
      # the footer says why, and one press re-arms.
      private def forget_dictionary_word! : Nil
        return unless word = @dictionary_words[@dictionary_selected]?
        unless @dictionary_armed == @dictionary_selected
          @dictionary_armed = @dictionary_selected
          return
        end
        disarm_dictionary!
        begin
          return unless @dictionary.forget(word)
        rescue ex : SQLite3::Exception
          refuse_write!("forget word", cause: ex)
          return
        end
        retract_refusal!("forget word")
        @tail_autosaver.edited
        reopen_speller!
        refresh_dictionary!
      end

      # --- input -------------------------------------------------------

      private def update_dictionary : Nil
        # Escape, and Delete, each ending the frame (DictionaryCommit).
        # Delete is a `Press` row and **not** a `Repeat` one, which is the one
        # place this panel deliberately departs from `#update_find`'s
        # shape. A held arrow that walks the list is a convenience; a
        # held Delete that repeats at 0.04s intervals (HANDOFF.md
        # measures burl's repeat at 0.35s then 0.04s) would arm and
        # confirm and re-arm its way down the alphabet in well under a
        # second. The two-press gesture is what makes one accident
        # harmless, and a repeat turns it back into one press.
        return if dispatch_keys(Keys::Chain::DictionaryCommit) { |row| fire!(row); true }
        # The arrows do repeat, for `#update_find`'s reason: a list is
        # the surface where a missing repeat is most obvious, and
        # `Scrollbar#follow` has to be re-armed on every repeat or a
        # wheel-scrolled list watches its selection walk off the edge.
        dispatch_keys(Keys::Chain::DictionaryKeys) do |row|
          @dictionary_scroll.follow!
          fire!(row)
          true
        end

        mx, my = Raylib.get_mouse_x, Raylib.get_mouse_y
        handle_click(mx, my) if Raylib::MouseButton::Left.pressed?
        wheel = Raylib.get_mouse_wheel_move
        @dictionary_scroll.scroll(-(wheel * 3).to_i) if wheel != 0 && @panes.tree.contains?(mx, my)
      end

      # A click inside the outline column while the panel is up.
      #
      # Reached through `App#handle_click` rather than from
      # `#update_dictionary` directly, so a real press and
      # `#run_script`'s `click:x:y` land in the same place.
      #
      # **A click selects and never removes**, which is not the
      # CONTEXT column's answer to the same gesture and is deliberate.
      # There the arming *is* the mouse gesture (a right-click, twice)
      # because there is no keyboard focus in that column to press a key
      # into; here the keyboard is in the panel, `del` is in the header
      # hint, and a left-click that could destroy the row under it would
      # be a second, silent way to do the thing the visible affordance
      # already does carefully.
      #
      # Off the rows -- the header, the space below the last word -- it
      # disarms rather than doing nothing, so "I did not mean that" is
      # any click at all rather than a gesture somebody has to know.
      def handle_dictionary_click(px : Int32, py : Int32) : Nil
        # Below the last drawable row is the footer, not more list: the
        # rows are virtualised, so a press there must not resolve to a
        # scrolled-past word nobody can see. `footer_y`, where
        # `#handle_find_click` and `#handle_tree_click` ask `content_h`,
        # because the strips between the two (the guidance and shader
        # offers, the search drawer) never reach this method: a strip
        # takes its own press first (`#update_guidance_offer`,
        # `#update_shader_offer`), and `#handle_click` sends only a press
        # inside `@panes.tree`, which ends at `content_h`, to this arm
        # (plan 285's backlog, 656; scenario `dictionary-strip-click`).
        return if py >= footer_y
        disarm_dictionary!
        return if py < dictionary_list_top
        index = @dictionary_scroll.offset + (py - dictionary_list_top) // ROW_HEIGHT
        return unless index >= 0 && index < @dictionary_words.size
        @dictionary_selected = index
      end

      # --- drawing -----------------------------------------------------

      # The outline column, in dictionary mode: the header and the words.
      #
      # Populates `@drawn_rows` exactly as the tree's own row loop does,
      # because for this frame these *are* the rows the outline column
      # drew -- the render manifest's contract is "what was actually
      # drawn", and a dictionary frame reporting the tree's rows would
      # describe a pane that is not on screen.
      private def draw_dictionary_panel : Nil
        @drawn_rows.clear
        draw_dictionary_header
        draw_dictionary_rows
      end

      private def draw_dictionary_header : Nil
        y = PANEL_Y + (DICTIONARY_HEADER_H - MENU_FONT_SIZE) // 2
        draw_text(WordList.header(@dictionary_words.size),
          DICTIONARY_TEXT_X, y, MENU_FONT_SIZE, dictionary_label_color)
        hint_w = measure_text(WordList::HINT, MENU_FONT_SIZE)
        draw_text(WordList::HINT, PANEL_X + @panel_w - hint_w, y, MENU_FONT_SIZE, dictionary_label_color)
      end

      # The words themselves, on the same `ROW_HEIGHT` grid and through
      # the same `RaylibWidgets::Scrollbar` the tree, find and the task
      # list all use.
      private def draw_dictionary_rows : Nil
        words = @dictionary_words
        if words.empty?
          # In the app's fixed chrome size, not the document font: this
          # is a label *about* the list, which is the same call
          # `#draw_find_results` and `#draw_tasks_rows` make about their
          # section headers. It matters more here than there -- nothing
          # clips this column (see `WordList.empty_text`), and a
          # document font somebody has wound up to 28 would otherwise
          # paint the sentence across the divider.
          #
          # Truncated for the same reason and with the same call the
          # word rows below use. It should never fire; a placeholder
          # that quietly could not is how the row rules got written.
          text = Footer.truncate(WordList.empty_text, dictionary_row_width) do |s|
            measure_text(s, MENU_FONT_SIZE)
          end
          draw_text(text, DICTIONARY_TEXT_X, dictionary_list_top,
            MENU_FONT_SIZE, dictionary_label_color)
          return
        end

        each_visible_list_row(words, @dictionary_scroll, dictionary_list_top,
          dictionary_visible_rows, @dictionary_selected) do |word, index, y|
          selected = index == @dictionary_selected
          armed = @dictionary_armed == index
          Raylib.draw_rectangle(PANEL_X, y - 2, @panel_w, ROW_HEIGHT, Chrome.selection) if selected
          # Cut to the column rather than clipped by a scissor, which is
          # `draw_tasks_rows`' choice and for its reason: `rules.cr`
          # checks every drawn row's text box is inside the panel, so
          # what the manifest reports and what reached the framebuffer
          # have to be the same string. A word is short and an armed
          # row's question is not much longer, so this fires almost
          # never -- which is exactly why it has to be here rather than
          # trusted to stay unnecessary.
          label = armed ? WordList.armed_label(word) : word
          label = Footer.truncate(label, dictionary_row_width) do |s|
            measure_text(s, @settings.font_size)
          end
          draw_text(label, DICTIONARY_TEXT_X, y, @settings.font_size,
            armed ? DICTIONARY_ARMED : Chrome.ink)
          @drawn_rows << DrawnRow.new(
            index: index, depth: 0, marker: "", title: label,
            text: label, selected: selected, rendered_as: "text",
            text_x: DICTIONARY_TEXT_X, text_y: y,
            text_w: measure_text(label, @settings.font_size),
            text_h: @settings.font_size,
            band_x: PANEL_X, band_y: y - 2, band_w: @panel_w, band_h: ROW_HEIGHT,
            # A word is a flat row, not a tree node: it has no
            # expansion marker (`marker: ""` above), so it has no slot
            # either. `nil` rather than a zero rect, for the reason the
            # field's comment in `app_draw.cr` gives -- an empty
            # rectangle at the origin is a claim, and a false one.
            # `app_find.cr`'s results and `app_tasks.cr`'s lines take the
            # identical three values for the identical reasons.
            slot: nil,
            # No slot, so nothing painted into one.
            slot_paint: "none",
            # ...and no icon: a row here is a word out of `dictionary`,
            # a table with no note behind it at all, so there is no
            # `notes.icon` to report even in principle.
            icon: nil,
            # ...and no section count: a word out of `dictionary` stands
            # for itself and nothing is filed under it. `nil` rather than
            # `0`, which would claim an empty section (#538).
            section_count: nil)
        end
      end
    end
  end
end
