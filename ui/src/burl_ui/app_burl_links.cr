require "./app"
require "./note_ref"
require "./app_nav_place"

module Burl
  module UI
    # Following a `burl://` address (#458): resolve it against this
    # database and move the caret to what it names.
    #
    # `NoteRef` owns the *spelling* -- what a link says and how to read
    # it -- and it is deliberately raylib-free so the grammar is specced
    # without a window. This file owns the other half: turning a parsed
    # address into a note, a line and a caret, which needs the tree, the
    # body editor and the mode, none of which a pure module should know
    # about.
    #
    # ## This is the in-app half, and it is the whole of what burl can
    # ## promise today
    #
    # A link followed *inside* burl needs no operating system involved:
    # the note is in the database already open, so resolving it is two
    # queries and a caret move. A link followed from outside -- a
    # terminal, a browser, the MCP's output pasted somewhere else -- is
    # #520, and it is why nothing here calls `Platform.open_url`. It was
    # filed as #482; #520 absorbed that, and the pointer is updated here
    # rather than left to send the next reader to a ticket the work has
    # moved off.
    #
    # ## What is registered, and what still is not
    #
    # **Linux registration landed in `63209d89`**: `assets/burl.desktop`
    # carries `x-scheme-handler/burl` in its `MimeType=` and `Exec=%u`,
    # and `ui.cr` parses `burl://open/<path>` out of `ARGV[0]` before
    # expanding it. So a `burl://` link from outside **does** reach burl
    # on Linux, from a cold start.
    #
    # macOS does not: `assets/Info.plist` declares
    # `UTExportedTypeDeclarations` only -- no `CFBundleURLTypes`, and
    # `CFBundleDocumentTypes` deliberately absent per #111.
    #
    # ## The paragraph that used to be here was FALSE WHEN IT WAS WRITTEN
    #
    # It said *"`assets/burl.desktop` carries `MimeType=` and no
    # `x-scheme-handler`"*, anchored **"still true as of `e10dc0ea`,
    # confirmed rather than assumed"** -- and `e10dc0ea` is the **parent**
    # of the commit that wrote the sentence. The same commit,
    # `63209d89`, added `x-scheme-handler/burl` to that file. The claim
    # was true of the tree its author read and false of the tree they
    # shipped.
    #
    # Kept as a note rather than quietly deleted, because it is a
    # **third** member of this repo's expired-premise family and the
    # cheapest one to miss. The others *become* false as the world moves,
    # or are invented wrong at birth. This one was verified, correctly,
    # against a tree that the act of verifying it was about to change --
    # **and the sha is what makes it look rigorous.** An anchored claim
    # reads as the careful kind. Anchor to the commit you are *writing*,
    # not the one you are reading, or state the change instead of the
    # state.
    #
    # **Never `Platform.open_url`, and not merely because it would
    # fail.** Its `URL_SCHEMES` allowlist is `{"http", "https"}` and its
    # comment argues at length against growing it, because handing a
    # scheme to the desktop means handing it to whatever application
    # registered that scheme -- an open set burl cannot enumerate. A
    # `burl://` link is the one case that needs none of that: burl
    # resolves it itself, against its own open file, and the allowlist
    # stays two entries long.
    @[Part("window")]
    class App
      # Follow `url` if it is one of ours. Returns whether it was.
      #
      # A boolean rather than a raise or a footer message, because the
      # caller is a hit test: `#follow_burl_link_at?` asks "was this
      # click a burl link" of every click that lands on body text, and
      # "no" is the ordinary answer.
      #
      # **Every failure below is a `false`, not a partial jump.** A link
      # naming a note that is not in this file, or a line that no longer
      # exists, moves nothing -- because the alternative is landing
      # somewhere plausible and wrong, which reads exactly like a link
      # that worked. `NoteRef.parse` takes the same position about
      # spelling and this takes it about resolution.
      def follow_burl_link!(url : String) : Bool
        return false unless target = NoteRef.parse(url)
        return false unless note_id = resolve_burl_note(target)
        # The guidance box is left before the jump, and a refused leave
        # keeps it with its line (plan 285, GUIDEHIDESTRAND). True, as a
        # link that was this window's to take, so a caller does not hand
        # it to another burl.
        return true unless guidance_editor_left?(arrival: true)
        line = target.line? ? resolve_burl_line(target, note_id) : nil
        follow_to_line!(note_id, line, line_gone: target.line? && line.nil?)
      end

      MISSING_NOTE = "This copy does not have the linked note yet."
      MISSING_SYNC = " Sync may bring it."

      # The link this window is waiting on a sync for, and the notebook it
      # was asked of.
      @awaited_link : {String, Burl::Database}? = nil

      # A link that names this notebook, to a note it does not have: the
      # footer says so, and a sync that brings the note goes to it.
      def arrive_missing_note_link!(url : String) : Nil
        @open_log.puts "burl: #{url.inspect}"
        @open_log.puts "  #{MISSING_NOTE}"
        @awaited_link = {url, @db}
        say_status!(sync_label ? MISSING_NOTE + MISSING_SYNC : MISSING_NOTE)
      end

      private def follow_awaited_link! : Nil
        return unless awaited = @awaited_link
        url, db = awaited
        return unless db.same?(@db)
        @awaited_link = nil if follow_burl_link!(url)
      end

      # The footer's word for an address whose line is gone (`line_gone`
      # below). Neutral, because a link and a bell row both say it.
      LINE_GONE = "That line is no longer in this note."

      # Select `note_id` and, given a `line`, enter the editor with the
      # caret at that line's start. The jump a `burl://` link with a line
      # makes, and an embed card's header (plan 188, slice 3) makes the
      # same one rather than a second, so both push the same Alt+Left
      # history through `#navigate_to!`. A nil `line`, a note-level link,
      # stops at the note in whatever mode the reader was in.
      #
      # `line_gone` is an address that named a line the note no longer
      # has. It stops at the note the same way, scrolled to the top, and
      # the footer says so: landing silently reads like the line was found
      # (BELLCARET; the coordinator ruled the notice for links as well as
      # the bell, 2026-11-18).
      def follow_to_line!(note_id : Int64, line : Int32?, line_gone : Bool = false) : Bool
        # A follow within the open note moves the reader without changing
        # notes, so `#navigate_to!` pushes nothing for it; the place it
        # leaves is pushed below instead, once it is known to land (plan
        # 188's backlog (b), app_nav_place.cr). A note-level link into the
        # open note moves nothing and pushes nothing.
        place = nav_place if note_id == @body_note_id && (line || line_gone)
        navigate_to!(note_id)
        # Unconditional, exactly as `#open_selected_task!` does it and
        # for its reason: `#navigate_to!` returns early when the pane is
        # already showing this note, and a link *into the note you are
        # reading* is a normal thing to follow. Without this a scripted
        # step -- which all run before the first frame -- would move the
        # caret in an editor still holding the previous note's text.
        sync_body_to_selection!
        return false unless @tree.selected_row
        push_nav_place!(note_id, place) if place

        if line_gone
          # In the editor the draw follows the caret, so the caret goes to
          # the top too or the next frame scrolls back to wherever it was
          # (burl-support, on b60976a1).
          @body_editor.move_to(RaylibWidgets::TextEditor::Pos.new(0, 0)) if editing_body?
          @body_scroll.scroll_to(0)
          say_status!(LINE_GONE)
          return true
        end

        # A note-level link stops here, in whatever mode the reader was
        # in. Entering the editor for `burl://note/<id>` would be an
        # opinion the address did not express: it named a note, not a
        # position in one, and dropping somebody into edit mode is a
        # gesture they did not make. A link *with* a line has expressed
        # that opinion, and there is no caret to see outside the editor
        # -- which is #476's complaint about nav mode, one surface over.
        return true unless line
        # A read-only note -- archived (#538), or in a file another process
        # holds (Open 360) -- does not open for editing by a follow either:
        # it lands on the note in nav mode, with its read-only chip and no
        # caret, exactly as selecting it from the tree does. The tree's
        # refusal (`#sync_body_to_selection!`) runs when the selection
        # CHANGES, and this branch set EditBody after it, so before this
        # guard a `burl://` link with a line opened an archived note for
        # editing and the edit was SAVED (burl-ff's A1, plan 188; on master
        # too), and a held file's edit would have been dropped at the
        # flush. A card's header made both one click. The coordinator
        # ruled the fix here, through the tree's own predicate.
        #
        # It still gets a caret: the READING one, on the line and scrolled
        # into view, by Ctrl+G `:n`'s jump (`#jump_to_line!`), which moves
        # no text. Before BELLCARET this branch returned with no caret
        # anywhere, so a link naming a line in an archived note landed on
        # nothing (ruling (A), coordinator, 2026-11-18).
        #
        # Clamped for `#open_selected_task!`'s reason: resolving the
        # line and moving the caret are two moments, and a note that
        # lost lines in between should land at the end rather than
        # raise.
        edit_at_line!(line)
        true
      end

      # The open note's editor, its caret at the start of 0-based `line`;
      # for a note the editor refuses, the reading caret there instead. A
      # burl link with a line lands here, and so does following one of a
      # recipe's own verbs (`#follow_verb!`, REVIEW 2114 item 1).
      def edit_at_line!(line : Int32) : Nil
        line = line.clamp(0, {@body_editor.line_count - 1, 0}.max)
        if editor_refused?
          jump_to_line!(line + 1)
          return
        end
        @mode = Mode::EditBody
        @body_editor.move_to(RaylibWidgets::TextEditor::Pos.new(line, 0))
      end

      # The note half. `nil` when this database does not hold it, which
      # is the ordinary outcome for a link that came from somebody
      # else's file -- and the reason the address carries no path is
      # that burl has no way to open theirs (#482).
      #
      # `NoteRef.note_id_in` owns it, so the handoff vet (#520) and this
      # follow answer "is it here" the same way. The integer id is checked
      # there rather than trusted: `#navigate_to!` on an id this file does
      # not have would reveal nothing and leave the caret move below acting
      # on the previous note.
      private def resolve_burl_note(target : NoteRef::Target) : Int64?
        NoteRef.note_id_in(target, @db.db)
      end

      # The line half. A thin adapter: it fetches this note's block
      # identities in ordinal order and hands them to
      # `NoteRef.line_index`, which owns the arithmetic.
      #
      # The split is not tidiness. A block `stable_id` is *generated*,
      # so no render scenario can contain one -- the demo fixture's
      # note identities are literal exactly so goldens can name them and
      # there is no equivalent for blocks. Keeping the resolution in
      # `App`, which needs a window and cannot be unit-tested, would
      # have left the hash spelling of #458's line address with no
      # execution coverage anywhere: a parser spec proving the string
      # parses, and nothing proving it finds a line. `NoteRef` is
      # raylib-free, so `note_ref_spec.cr` resolves against identities a
      # real `Blocks` generated.
      #
      # It is also the whole argument for preferring the hash over the
      # number. A line number names a position, so inserting a line
      # above it silently moves what it points at; a block `stable_id`
      # names the line itself and survives. The MCP's task tools warn
      # about the same asymmetry in the same words.
      private def resolve_burl_line(target : NoteRef::Target, note_id : Int64) : Int32?
        return nil unless target.line?
        ids = Burl::Blocks.new(@db.db).of(note_id).map(&.stable_id)
        NoteRef.line_index(target, ids)
      end
    end
  end
end
