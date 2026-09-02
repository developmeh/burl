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
    # and the formatting happens there.
    #
    # **Reads ivars and nothing else.** No query, no `#save`, no
    # `Database` call: every field below is already in memory, refreshed
    # by `#update` on the frame that failed. That is not tidiness, it is
    # the ticket's central constraint -- the crash may *be* the database
    # (#311 is a `SQLite3::Exception`), so a context that asked SQLite
    # anything could be the second thing to fail on the way out.
    # `Database#path` is a `getter` over a `String` field and touches no
    # connection.
    #
    # Every caller is expected to guard this anyway: `ui.cr` builds the
    # context inside its own `rescue`, so a report with no context at
    # all still gets written. The exception is what somebody is waiting
    # for; the state around it is a bonus.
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
          buffer: @body_editor.text,
        )
      end
    end
  end
end
