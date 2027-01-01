require "./app"
require "./recovered"

module Burl
  module UI
    # **A notebook replaced on disk while it is open: read-only until a
    # reopen, and any text not yet written kept in a plain file** (plan
    # 285, A1; Paul's rulings on plan 285's replaced-notebook footer
    # review, 2026-10-17).
    #
    # The refusal is the backend's: `Database#replaced?` and
    # `Burl::ReplacedRefused`, on every connection. This is the half a
    # person sees, and it follows the held file's pattern
    # (`app_held_open.cr`): the `read-only` chip, the editor's doors shut
    # by `#editor_refused?`, and a refused gesture ignored silently, with
    # the footer as the whole explanation.
    @[Part("window")]
    class App
      # **Every write to these ivars is in this file** (`checks.burl-seams`).
      #
      # Whether this app has seen its notebook replaced and acted on it.
      # Sticky, as `Database#replaced?` is, until `#reset_to!` swaps in
      # another database.
      @replaced_on_disk = false
      # The file the unwritten text went to, or nil when there was none.
      @recovered_path : String? = nil
      # The frame the replacement was seen, so the footer repaints then.
      @replaced_frame = -1_000_000

      # Whether the last `#keep_unwritten_edits!` had text and no file took
      # it (a full disk, say). The Replaced arm reads it to leave an editor
      # open (`#keep_open_for_retry?`), and a quit reads it
      # to refuse once (`#refuse_quit_once!`).
      @keep_failed = false
      # Whether a keep ran in the quit being decided. `@keep_failed` outlives
      # its keep, so a quit reads it only when this is set.
      @keep_ran = false
      # What the last refused quit said it could not keep. A later quit that
      # fails to keep exactly this goes through; one that fails to keep
      # anything else is refused afresh. Forgotten when a write lands.
      @refused_lost = [] of Recovered::Entry
      # What the last failed keep tried to write, kept so the next keep
      # writes it too when its editor has closed in between. Forgotten when
      # a write lands.
      @failed_entries = [] of Recovered::Entry

      def replaced_on_disk? : Bool
        @replaced_on_disk
      end

      # Plan 285, NEWERQUITLOSS-R1: a rename, guidance edit or body edit
      # whose keep failed stays open. A rename's and a guidance edit's text
      # is read from the open mode (`#unwritten_entries`), so closing one
      # would drop the only copy the quit could retry. The body is named
      # too, measured in the render harness: once the editor closed, the
      # frames after it adopted the replacement's text over the typed
      # words, and the quit then found nothing to keep.
      def keep_open_for_retry? : Bool
        @keep_failed && @mode.in?(Mode::Rename, Mode::EditGuidance, Mode::EditBody)
      end

      # A switch to another notebook while this one is replaced on disk
      # (plan 285 backlog, burl-droid 2026-11-20). The switch's
      # `#reset_to!` drops a rename or guidance edit, which nothing flushes
      # before it, and forgets a failed keep. So the open text is kept
      # first, as a quit keeps it. When that write fails, the switch is
      # refused, and the window keeps its notebook and the text. The footer
      # reuses the replaced line until Paul words its own (REVIEW 1604).
      private def refuse_switch_while_replaced! : Bool
        return false unless replaced_on_disk?
        keep_unwritten_edits! # rule:switchkeep
        return false unless @keep_failed
        say_refusal!(Footer::REPLACED_ON_DISK)
        true
      end

      # Plan 285, NEWERQUITLOSS-R2 (Paul: "Refuse the quit once, say so,
      # and keep the window open"): a quit that could not keep *lost* (the
      # text no keep could write, drafts included) is taken back, and says
      # so. Both ways of asking to quit are cleared, so the loop in `ui.cr`
      # stops asking each frame and a second quit is a new ask. True when
      # it refused. A quit that fails to keep exactly what the last refusal
      # named goes through, and loses it, which is the cost Paul accepted;
      # a quit with other text lost is refused afresh. One refusal per
      # quit, however many things failed (burl-support's D3). A quit from a
      # closing session (logout, kill) never gets here at all.
      private def refuse_quit_once!(lost : Array(Recovered::Entry)) : Bool
        return false if lost.empty? || lost == @refused_lost
        @refused_lost = lost
        withdraw_quit_request!
        withdraw_window_close!
        say_refusal!(Footer::QUIT_NOT_KEPT)
        true
      end

      # A quit's keep starts: no keep has run in it yet.
      private def quit_keep_began! : Nil
        @keep_ran = false
      end

      # What a quit could not keep: the last keep's text if it failed in
      # this quit, and every remark draft whose write failed.
      private def lost_at_quit(drafts_kept : Bool) : Array(Recovered::Entry)
        lost = [] of Recovered::Entry
        lost.concat(@failed_entries) if @keep_ran && @keep_failed
        lost.concat(remark_draft_entries) unless drafts_kept
        lost
      end

      def recovered_path : String?
        @recovered_path
      end

      # From `#reset_to!`: these describe the file being closed.
      private def reset_replaced_state! : Nil
        @replaced_on_disk = false
        @recovered_path = nil
        @replaced_frame = -1_000_000
        @read_only_recovered_path = nil
        @read_only_kept = [] of Recovered::Entry
        @keep_failed = false
        @keep_ran = false
        forget_away_file!
      end

      # Once a frame, from `#update`, before anything in the frame reads
      # or writes, so the whole frame agrees. One `stat` of the path a
      # frame until another file is found there.
      private def poll_replaced_on_disk! : Nil
        return if @replaced_on_disk
        return unless @db.replaced?
        @replaced_on_disk = true
        @replaced_frame = @frame
        @recovered_path = keep_unwritten_edits!
      end

      # The text no write has reached yet: the four edits
      # `#keep_edits_for_quit` writes at quit (a title being typed, a
      # guidance edit, a table cell, the body). Written to a file in
      # `Recovered.dir`, and the body dropped from the window once that
      # file holds it, so nothing retries a write that would be refused;
      # `#update_in_frame` closes the editor in the same frame. When the
      # file could not be written the body stays in the window, and so does
      # a rename or guidance edit (`#keep_open_for_retry?`), for the quit to
      # try again. Nil when nothing was unwritten or the file could not be
      # written; `@keep_failed` tells the two apart.
      private def keep_unwritten_edits!(why : Recovered::Why = Recovered::Why::Replaced) : String?
        commit_table_cell!(flush: false) if table_cell_focused?
        entries = unwritten_entries
        # Away, the remark drafts go in the same file (`#keep_remark_drafts!`
        # leaves them to this one, so a quit while away writes one file).
        entries += remark_draft_entries + stranded_entries if why.away?
        into = why.newer? ? @read_only_recovered_path : @away_recovered_path
        @keep_ran = true
        if entries.empty? && @failed_entries.empty?
          @keep_failed = false
          drop_kept_body!
          return nil
        end
        # What an earlier keep could not write is tried again with the
        # new text, even if its editor has closed since, so closing an
        # editor never costs the text (burl-support's Q2).
        base = @failed_entries.empty? ? @read_only_kept : @failed_entries
        entries = merge_kept(base, entries) if why.newer? || !@failed_entries.empty?
        path = Recovered.write!(@db.path, entries, into: into, why: why)
        @keep_failed = path.nil?
        @failed_entries = path ? [] of Recovered::Entry : entries
        # The window lets go of the text only once a file holds it (plan 285,
        # NEWERQUITLOSS): a write that failed, a full disk, leaves it typed.
        return nil unless path
        drop_kept_body!
        @read_only_kept = entries if why.newer?
        path
      end

      private def drop_kept_body! : Nil
        @body_autosaver.saved
        reload_body_from_tree!
      end

      # What `#keep_unwritten_edits!` keeps, read without changing anything.
      private def unwritten_entries : Array(Recovered::Entry)
        entries = [] of Recovered::Entry
        selected = @tree.selected_row.try(&.item)
        case @mode
        when Mode::Rename
          title = rename_text
          if selected && title.strip != selected.title
            entries << Recovered::Entry.new(%(The new title being typed for "#{selected.title}"), title)
          end
        when Mode::EditGuidance
          # The note the box was opened on, not the selection (plan 285,
          # GUIDEHIDESTRAND); gone from the file counts as different.
          note_id = @guidance_note_sid.try { |sid| @notes.resolve_stable_id(sid) rescue nil }
          if @guidance_note_sid && (note_id.nil? || guidance_differs?(note_id))
            entries << Recovered::Entry.new(%(The guidance being edited on "#{@guidance_note_title}"), @guidance_editor.text)
          end
        end
        if @body_autosaver.dirty? && (id = @body_note_id)
          title = selected.try { |note| note.id == id ? note.title : nil } || "note #{id}"
          entries << Recovered::Entry.new(%(The text of "#{title}"), @body_editor.text)
        end
        entries
      end

      # Quitting while nothing is at the notebook's path, moved away or
      # deleted (lane-awaysave, BUG note 666's backlog): no write can land
      # until the file is back, and it may never be, so the window does not
      # wait for it. The unwritten text goes to the recovered folder, as a
      # replacement's does (burl-fb's ruling, following Paul's (b) for A1b
      # on 2026-10-17). True: there is nothing left for the quit to wait on.
      private def keep_unwritten_at_quit! : Bool
        @recovered_path = keep_unwritten_edits!(Recovered::Why::Away)
        true
      end

      # Quitting with text ssh-agent would not sign (plan 411, F2 residual):
      # the agent may never answer, so the window does not wait for it, and
      # the text goes to the recovered folder as an absence's does. True:
      # there is nothing left for the quit to wait on.
      private def keep_unsigned_at_quit! : Bool
        @recovered_path = keep_unwritten_edits!(Recovered::Why::Unsigned)
        true
      end

      # The file a read-only notebook's quit kept its text in, so a second
      # keep (the `keep-open-edits` step, then `#shutdown!`'s) overwrites it
      # rather than writing another: a rename stays `Mode::Rename` once it
      # is kept, and is read again.
      @read_only_recovered_path : String? = nil

      # What that file holds. The first keep drops its text from the
      # window, so a second keep rewrites the file with these first and the
      # new text after them. An entry already here (a rename stays open once
      # kept) is not added twice.
      @read_only_kept = [] of Recovered::Entry

      # Quitting a notebook open read-only because a newer burl wrote it, or
      # because its schema is one this build does not know (plan 285, BUG
      # NEWERQUITLOSS; Paul, REVIEW 1083). No write to it can land, so the
      # unwritten text goes to the recovered folder, as an absence's does.
      # It used to be dropped, with nothing said. True: there is nothing
      # left for the quit to wait on.
      private def keep_read_only_at_quit! : Bool
        # Upgraded under this session rather than newer at open (BUG
        # STALEUI, plan 284) gets its own sentence: it was not opened
        # read-only.
        why = Burl::SchemaKnowledge.refused_while_open?(@db.db) ? Recovered::Why::Upgraded : Recovered::Why::Newer
        if path = keep_unwritten_edits!(why)
          @recovered_path = @read_only_recovered_path = path
        end
        true
      end

      # The Replaced arm's quit: the keep made when the replacement was seen
      # is done, unless it failed, and then it is tried again (the disk may
      # have room now); `#keep_edits_for_quit` refuses the quit once if it fails again (plan 285,
      # NEWERQUITLOSS-R2). True: nothing is left for the quit to wait on.
      private def keep_replaced_at_quit! : Bool
        if @keep_failed
          if path = keep_unwritten_edits!
            @recovered_path = path
          end
          return true
        end
        true
      end

      # What a later keep adds to the label of a new text under a label
      # already kept.
      KEPT_AGAIN = " (kept again)"

      private def unmarked_label(label : String) : String
        while label.ends_with?(KEPT_AGAIN)
          label = label.chomp(KEPT_AGAIN)
        end
        label
      end

      # The first keep's entries, then the new ones. An entry already kept is
      # not repeated; a new text under a label already kept is added, its
      # label marked, so the file shows both and which came later.
      private def merge_kept(base : Array(Recovered::Entry), entries : Array(Recovered::Entry)) : Array(Recovered::Entry)
        merged = base.dup
        entries.each do |entry|
          # A kept entry's label may carry marks, so compare it without them
          # (plan 285, NEWERQUITLOSS third keep).
          next if merged.any? { |kept| kept.text == entry.text && unmarked_label(kept.label) == entry.label }
          label = entry.label
          while merged.any? { |kept| kept.label == label }
            label += KEPT_AGAIN
          end
          merged << Recovered::Entry.new(label, entry.text)
        end
        merged
      end

      # The recovered file an absence is being kept in, and what was last
      # written to it. Nil while the notebook is at its path.
      @away_recovered_path : String? = nil
      @away_kept : Array(Recovered::Entry)? = nil

      # A flush refused because nothing is at the notebook's path (burl-ff's
      # pass on lane-awaysave, W2), and likewise a refused rename or
      # guidance write (`#note_refused_write!`, `#write_guidance!`; plan
      # 285, BUG KEEPEDITS), which leaves the body clean and would otherwise
      # be kept only at quit. The edits stay in the window for the
      # retry, and are also written to a recovered file, so a crash or a
      # kill before the file is back loses none of them. Later refusals
      # overwrite the same file when the text has changed, and the quit
      # refreshes it (`#keep_unwritten_at_quit!`). Nothing is dropped from
      # the window, unlike `#keep_unwritten_edits!`.
      #
      # A table cell being typed is not read: committing it would close
      # the cell under the person's hands. It is in the file at quit.
      private def keep_away_edits!(why : Recovered::Why = Recovered::Why::Away) : Nil
        kept_offers # read before this window marks a copy of its own
        entries = unwritten_entries + remark_draft_entries + stranded_entries
        return if entries.empty? || entries == @away_kept
        if path = Recovered.write!(@db.path, entries, into: @away_recovered_path, why: why)
          @away_recovered_path = path
          @away_kept = entries
          @away_keeps += 1
          ask_about_kept!(path) if why.failed?
        end
      end

      # Whether the recovered folder holds the unwritten text as it is now.
      private def away_copy_current? : Bool
        unwritten_entries + remark_draft_entries + stranded_entries == @away_kept
      end

      # How many times `#keep_away_edits!` wrote the recovered file this
      # run, for the render manifest: the keep that saves the text from a
      # crash or a kill, which the quit's own keep would otherwise hide
      # (a scenario always ends in a quit, and the quit keeps it too).
      @away_keeps = 0

      # A write landed, so the notebook is back, and whatever an earlier keep
      # or refused quit remembered belongs to an episode that is over
      # (burl-support's D1 and D2). A later absence starts a new file
      # rather than overwriting this one.
      private def forget_away_file! : Nil
        @away_recovered_path = nil
        @away_kept = nil
        @away_stranded = nil
        @failed_entries = [] of Recovered::Entry
        @refused_lost = [] of Recovered::Entry
        @keep_failed = false
      end

      # What the last `#poll_away!` found: nothing at the notebook's path.
      # The footer says so while it lasts (`Footer::NOT_AT_PATH`), and the
      # frame the file is back it stops.
      @notebook_away = false

      def notebook_away? : Bool
        @notebook_away
      end

      # The frame `#notebook_away?` last changed, for `#away_repaint_hint?`.
      @away_changed_frame = -1_000_000

      # Once a frame (`#notice_replaced_on_disk!`), one `stat`: is the notebook
      # away? The first frame that finds it so keeps everything at once,
      # edits committed before the move included (`#stranded_entries`), so a
      # crash or a kill before any write is refused loses nothing. After
      # that, only a remark draft can change without a refused write to
      # say so, so the file is refreshed while one exists.
      private def poll_away! : Nil
        away = @db.path_empty?
        @away_changed_frame = @frame if away != @notebook_away
        @notebook_away = away
        unless @notebook_away
          @away_stranded = nil
          return
        end
        keep_away_edits! if @away_stranded.nil? || remark_drafts?
      end

      # Edits committed before the notebook moved and not yet saved into it
      # (BUG A1-A3's backlog; BUG KEEPEDITS, note 804). They are in the WAL
      # at the old path, which the moved file never reads, and `#close`
      # does not checkpoint a moved database, so a notebook that never
      # comes back has lost them. The window's own connection still reads
      # that WAL, so the notes that changed since the last save are read
      # through it: `Merkle::Diff` from `Database#saved_root` to the live
      # root, about 2 ms on this repo's 752-note notebook with one note
      # changed. Read once per absence.
      @away_stranded : Array(Recovered::Entry)? = nil

      # None while the window is held (`Database#held?`): it cannot commit,
      # so anything in the WAL is the other program's, not its own. Not
      # cached, so a window that upgrades while away reads its own next.
      private def stranded_entries : Array(Recovered::Entry)
        return [] of Recovered::Entry if @db.held?
        @away_stranded ||= read_stranded_entries
      end

      private def read_stranded_entries : Array(Recovered::Entry)
        stranded_text_entries + stranded_attachment_entries
      end

      private def stranded_text_entries : Array(Recovered::Entry)
        merkle = @db.merkle
        base = @db.saved_root || return [] of Recovered::Entry
        live = merkle.stored_root_hash || return [] of Recovered::Entry
        changes = Burl::Merkle::Diff.between_roots(merkle, base, merkle, live)
        entries = changes.flat_map { |change| stranded_entries_for(merkle, change) }
        # What the diff finds and this file cannot carry: where a note sits,
        # whether it is archived, and how it is formatted (BUG
        # STRANDATTACH). Named, so a notebook that never comes back has
        # not lost them silently.
        unkept = changes.compact_map { |change| unkept_line(change) }
        entries << Recovered::Entry.new("Changes before the move that this file does not keep", unkept.join("\n")) unless unkept.empty?
        entries
      rescue ex : Burl::Merkle::Error | SQLite3::Exception
        # Another process's compaction can collect the saved root's
        # objects. The away file still names the WAL that holds them.
        STDERR.puts "burl: could not read the edits made before the move: #{ex.message}"
        [] of Recovered::Entry
      end

      # Attachments are in a note's hash but not in `Merkle::Diff`'s
      # fields, so the diff cannot name one: they are read from the
      # attachment tables through the connection that still reads the old
      # WAL, by `Database#saved_at` (BUG STRANDATTACH). Named, not kept:
      # their bytes stay in that WAL.
      private def stranded_attachment_entries : Array(Recovered::Entry)
        at = @db.saved_at || return [] of Recovered::Entry
        lines = Burl::Attachments.new(@db.db).added_since(at).map do |attachment|
          title = @notes.find(attachment.note_id).try(&.title) || "note #{attachment.note_id}"
          shortcut = attachment.external_path.try { |path| " (a shortcut to #{path})" } || ""
          %("#{title}": #{attachment.filename}#{shortcut})
        end
        return [] of Recovered::Entry if lines.empty?
        [Recovered::Entry.new("Attachments added before the move, whose bytes are only in #{@db.path}-wal", lines.join("\n"))]
      rescue ex : SQLite3::Exception
        STDERR.puts "burl: could not read the attachments added before the move: #{ex.message}"
        [] of Recovered::Entry
      end

      # One note's changes this file does not keep, as `"<title>": moved,
      # archived`, or nil when it has none. A note added or removed since
      # the save has nothing here: its text is kept, or it is still in
      # the moved file.
      private def unkept_line(change : Burl::Merkle::Diff::Change) : String?
        return nil unless change.kind.modified?
        note = change.other || return nil
        fields = change.fields
        words = [] of String
        words << "moved" if fields.includes?("parent")
        words << "reordered" if fields.includes?("sort_key") && !fields.includes?("parent")
        words << "format changed" if fields.includes?("format")
        words << "extension changed" if fields.includes?("extension")
        words << "icon changed" if fields.includes?("icon")
        words << "formatting changed" if fields.includes?("rich_spans")
        words << (note.archived ? "archived" : "unarchived") if fields.includes?("archived")
        words.empty? ? nil : %("#{note.title}": #{words.join(", ")})
      end

      # A deleted note is still in the moved file, so a removal keeps
      # nothing. A moved or re-sorted one has no text to lose.
      private def stranded_entries_for(merkle : Burl::Merkle, change : Burl::Merkle::Diff::Change) : Array(Recovered::Entry)
        entries = [] of Recovered::Entry
        note = change.other || return entries
        added = change.kind.added?
        title = note.title
        if !added && change.fields.includes?("title")
          entries << Recovered::Entry.new(%(The title "#{title}", written before the move (it was "#{change.base.try(&.title)}")), title)
        end
        if added || change.fields.includes?("body")
          body = merkle.body_of(note)
          # The Archive section, as archiving creates it: a container with
          # no text of its own (BUG STRANDATTACH). A note somebody emptied
          # is a change, and is still kept.
          unless added && note.stable_id == Burl::Archive::SECTION_STABLE_ID && body.empty?
            entries << Recovered::Entry.new(%(The text of "#{title}", written before the move), body)
          end
        end
        id = @notes.resolve_stable_id(note.stable_id)
        if id && (added || change.fields.includes?("guidance"))
          lines = Burl::Guidance.new(@db.db).of(id).map(&.text)
          entries << Recovered::Entry.new(%(The guidance on "#{title}", written before the move), lines.join("\n")) unless lines.empty?
        end
        if id && (added || change.fields.includes?("annotations"))
          remarks = @notes.annotations(id).map { |remark| "> #{remark.line_text}\n\n#{remark.text}" }
          entries << Recovered::Entry.new(%(The remarks on "#{title}", written before the move), remarks.join("\n\n")) unless remarks.empty?
        end
        entries
      end

      # Is the guidance in the editor different from what is stored? A
      # read, and a read is safe on a replaced notebook. A read that fails
      # counts as different: keeping text nobody needed costs a file, and
      # dropping text somebody typed costs the text.
      private def guidance_differs?(note_id : Int64) : Bool
        lines = @guidance_editor.text.split('\n')
        while lines.last?.try(&.blank?)
          lines.pop
        end
        Burl::Guidance.new(@db.db).of(note_id).map(&.text) != lines
      rescue SQLite3::Exception
        true
      end

      # The save zone's line while replaced, ahead of everything else
      # there (`#footer_save_state`).
      private def replaced_save_text : String
        @recovered_path ? Footer.replaced_kept(Recovered.dir_for_footer) : Footer::REPLACED_ON_DISK
      end

      # Draws refused because the notebook was replaced on disk or was not
      # at its path, and the frame the last one was.
      @draws_refused = 0
      @draw_refused_frame = -1_000_000

      def draws_refused : Int32
        @draws_refused
      end

      # `#draw`, for the frame loop (`ui.cr`), which has no rescue around
      # the draw as it has around `#update`. A read during the draw can be
      # refused once the notebook is replaced: the pool refuses a new
      # connection, which would open the replacement. That frame's draw
      # stops where the read was (burl-ff's pass, F3). So does a read that
      # needs a new connection while nothing is at the path
      # (`PathEmptyRefused`, F4 on BUG note 666), until the file is back.
      #
      # What it leaves behind is undone here (burl-ff's re-pass): the body
      # and context panes' scissor and shader modes have no `ensure`, so a
      # raise inside one leaves the frame clipped, and an idle window would
      # keep showing that partial frame. So
      # the modes are ended and the next frame is not idle
      # (`#replaced_repaint_hint?`). If every draw is refused at the same
      # read, every frame stops there, and the footer may not be drawn.
      #
      # It also brackets the redraw for `AnimationGate`, whose records are
      # what this redraw painted with a shader. A refused draw ends the
      # bracket too: what it painted before stopping is what is on screen.
      def draw_guarded : Nil
        # Plan 1509 IDLECPU: the sites drawn below state their deadlines again.
        begin_redraw_due!
        @animation_gate.begin_draw!
        begin
          @frame_trace.time(:draw) { draw }
          # CARETBOUNCE's test hook, off unless BURL_UI_CARET_TRACE is set.
          trace_caret!
        rescue Burl::ReplacedRefused | Burl::PathEmptyRefused
          @draws_refused += 1
          @draw_refused_frame = @frame
          reset_draw_modes!
        rescue ex : SQLite3::Exception
          # A failed read outside the panes, which `#draw_kit_surface`
          # survives one at a time (`app_damaged.cr`): this frame stops
          # where it was, and a run of them marks the notebook read only.
          raise ex unless survive_damage?(ex)
          reset_draw_modes!
        end
        # `animation-fixture`: every redraw records the animated draw a
        # bound shader would have, since each one replaces the last's.
        @animation_gate.record!("diamond", "tree", 0.3, true) if @animation_fixture
        @animation_gate.end_draw!(@elapsed)
        recipe_frame_drawn!
      end

      @animation_fixture = false

      def animation_fixture! : Nil
        @animation_fixture = true
      end

      # Both are harmless when the mode is already off (burl-ff's re-pass).
      private def reset_draw_modes! : Nil
        Raylib.end_scissor_mode
        Raylib.end_shader_mode
      end

      # For `#repaint_hint?`: the frame the replacement was seen is not
      # input, so without this a composited idle window would show the
      # footer up to `Composite::FLOOR_SECONDS` late. A refused draw
      # likewise, so its partial frame is drawn over rather than kept.
      private def replaced_repaint_hint? : Bool
        @frame - @replaced_frame < 2 || @frame - @draw_refused_frame < 2
      end

      # For `#repaint_hint?`, on `#replaced_repaint_hint?`'s reasoning: the
      # away line appears and goes on a `stat`, not on input, so without this
      # an idle composited window drew either change up to
      # `Composite::FLOOR_SECONDS` late (burl-ff's pass on BUG KEEPEDITS).
      private def away_repaint_hint? : Bool
        @frame - @away_changed_frame < 2
      end
    end
  end
end
