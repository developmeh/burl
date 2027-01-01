require "./app"
require "./crash_report"

module Burl
  module UI
    # The one place `App` state is read for a crash report (#312).
    #
    # A reopened-class file rather than a block inside `app.cr`, on the
    # same argument every other `app_*.cr` here makes: this is one small
    # thing nothing else owns, and `app.cr` is already 3000 lines. It is
    # also the seam that keeps `crash_report.cr` free of `App` -- that
    # file requires nothing but `./version` and is specced with no
    # window, which is only possible because the reading happens here
    # and the formatting happens there. #563's connection block is
    # translated here for the same reason: `CrashReport::Connection` is
    # declared in that file so it stays free of the *backend* too.
    #
    # **It used to read ivars and nothing else, and #563 is why that
    # stopped being true.** The old rule was one sentence -- no query, no
    # `#save`, no `Database` call -- resting on the ticket's central
    # constraint: the crash may *be* the database (#311 is a
    # `SQLite3::Exception`), so a context that asked SQLite anything
    # could be the second thing to fail on the way out.
    #
    # The constraint is unchanged and the rule was the wrong shape for
    # it. burl crashed once with `database disk image is malformed`,
    # wrote a report holding mode, selected note, frame, save-in-flight
    # and body-unsaved, and **thirteen reproduction arms exist because
    # that report said nothing about the connection.** A rule that keeps
    # the report writable by keeping it uninformative about the one
    # subsystem that broke has paid its cost and bought nothing.
    #
    # So the rule now is the constraint itself: **nothing read here may
    # be able to fail this method.** `Burl::ConnectionState.of` is total
    # -- every read inside it is taken separately, and one that raises
    # leaves its field nil and its name in `#unreadable` -- which is what
    # makes asking SQLite safe here. That is asserted against a closed
    # connection in `backend/spec/connection_state_spec.cr` rather than
    # trusted. The `App` fields below are still plain ivars, refreshed by
    # `#update` on the frame that failed, and `Database#path` is still a
    # `getter` over a `String`.
    #
    # The one cost that is real and is accepted: a `ConnectionState` read
    # can *block*, where an ivar read cannot. `Database#data_version`
    # checks a connection out of the pool, so a peer mid-save can hold it
    # for up to `BUSY_TIMEOUT_MS` before the read gives up and is
    # recorded as unreadable. Five seconds on the way out of a process
    # that has already crashed, in exchange for the fields the crash was
    # unreportable without.
    #
    # Every caller is expected to guard this anyway: `ui.cr` builds the
    # context inside its own `rescue`, so a report with no context at
    # all still gets written. The exception is what somebody is waiting
    # for; the state around it is a bonus.
    @[Part("window")]
    class App
      def crash_context : CrashReport::Context
        CrashReport::Context.new(
          version: VERSION,
          database_path: @db.path,
          in_memory: @db.in_memory?,
          mode: @mode.to_s,
          # The note whose body is loaded in the editor, which is the
          # one the buffer below belongs to -- not `@tree.selected_row`,
          # which can have moved ahead of it within a frame.
          selected_note_id: @body_note_id,
          frame: @frame,
          saving: @saving,
          # The autosaver, not `@mode == Mode::EditBody`: the question is
          # whether there is anything the database has not got yet, and
          # leaving the editor does not by itself answer it. Same
          # distinction `#flush_body!`'s callers make.
          unsaved_body: @body_autosaver.dirty?,
          # The guidance buffer while it is being edited (ADR-0045 8):
          # it is written only on leave and on Ctrl+S, so a crash in
          # between loses exactly what is in it, and this file is the
          # one place those words survive.
          buffer: @mode == Mode::EditGuidance ? @guidance_editor.text : @body_editor.text,
          connection: connection_state,
        )
      end

      # `Burl::ConnectionState` translated into the crash formatter's own
      # record (#563).
      #
      # Field for field and no judgements: every verdict a reader wants
      # -- whether the inode moved, whether a sidecar is gone -- is taken
      # in `crash_report.cr` off these values, so that the part deciding
      # what the file *says* stays the part a spec can drive with no
      # database at all.
      #
      # The `rescue` is the belt on `ConnectionState.of`'s braces. That
      # method is written not to raise and is asserted not to; this is
      # here because a context that cannot be completed must still be a
      # context, and the alternative to a nil `connection` is no crash
      # report at all.
      private def connection_state : CrashReport::Connection?
        state = Burl::ConnectionState.of(@db)
        CrashReport::Connection.new(
          opened_at: state.opened_at,
          open_for: state.open_for,
          external_changes_seen: state.external_changes_seen,
          saves_issued: state.saves_issued,
          compactions_issued: state.compactions_issued,
          migrated_at_open: state.migrated_at_open,
          opened_inode: state.opened_inode,
          current_inode: state.current_inode,
          inode_replaced: state.inode_replaced?,
          data_version: state.data_version,
          page_size: state.page_size,
          page_count: state.page_count,
          freelist_count: state.freelist_count,
          schema_cookie: state.schema_cookie,
          user_version: state.user_version,
          file_bytes: state.file_bytes,
          wal_present: state.wal.present,
          wal_bytes: state.wal.bytes,
          shm_present: state.shm.present,
          shm_bytes: state.shm.bytes,
          freelist_bytes: state.freelist_bytes,
          garbage_bytes: state.garbage_bytes,
          reclaimable_bytes: state.reclaimable_bytes,
          needs_compaction: state.needs_compaction,
          unreadable: state.unreadable,
        )
      rescue
        nil
      end
    end
  end
end
