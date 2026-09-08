require "./platform"
require "./version"

module Burl
  module UI
    # What burl leaves behind when it dies (ticket #312).
    #
    # burl-ui died twice on 2026-09-02 and was only diagnosable because
    # that machine launches it from a `.desktop` file, so systemd caught
    # stderr. Launched from a terminal that output is gone when the
    # terminal closes; launched from a file manager it may go nowhere at
    # all. The app wrote no artifact of its own, so on most paths a
    # crash was unreportable by the person it happened to.
    #
    # ## The artifact *is* the report
    #
    # One self-contained Markdown file and no UI step at all. The
    # description originally proposed a dialog; drawing anything after
    # an unhandled exception in a raylib app means depending on a GL
    # context that may not have survived the fault, so the report would
    # be taken down by the attempt to announce it. Instead: write the
    # file, flush it, print the path to stderr. stderr costs nothing and
    # works everywhere, and where it goes nowhere the file is still on
    # disk with a name a person can find.
    #
    # ## Zero dependencies in the fault path
    #
    # **This file requires nothing but `./version`** -- no raylib, no
    # cmark, no `Burl::Notes`, no database, not even `Burl::UI::App`.
    # That is the rule the whole feature is built around, and #311 is
    # why: the crash it was filed for is a `SQLite3::Exception`, so a
    # report written *through* the database would be reporting via the
    # part that just broke. Every subsystem named above is a candidate
    # for having been the thing that died.
    #
    # It follows that nothing here may ever write to the `.burl` either.
    # A `.burl` is a polyglot (ADR-0011) whose save is not atomic
    # (ADR-0017), so a half-written tail is exactly what a crash must
    # not produce.
    #
    # Markdown rather than HTML for the same reason, and it is not a
    # style preference: `backend/src/burl/html_export.cr` exists and is
    # tempting, but it goes through cmark *and* the note model, which
    # puts two more subsystems into a path that only ever runs after
    # something has already gone wrong. Markdown is legible with no
    # renderer, and a pretty view can be made from it later by something
    # that is allowed to fail.
    #
    # ## Why this module is the testable half
    #
    # Same split `platform.cr` and `footer.cr` already use: the part
    # worth asserting on is the part that decides *what the file says*,
    # and it is asserted under a bare `crystal spec` with no display
    # (`ui/spec/crash_report_spec.cr`). `app_crash.cr` is the thin
    # other half that reads `App`'s ivars into a `Context`, and `ui.cr`
    # is the `at_exit` that connects them.
    module CrashReport
      # The file inside each crash directory. A fixed name so
      # `grep -r … ~/.local/state/burl/crashes` finds them all, and so a
      # later `report.html` (or anything else generated *from* this,
      # outside the fault path) has an obvious place to sit beside it.
      FILENAME = "report.md"

      # The environment variable that redirects the crashes root, on
      # exactly the terms `BURL_UI_SETTINGS` redirects the real config:
      # a test that leaves a genuine-looking crash report in somebody's
      # state directory is worse than no test, because they will read it
      # and believe it.
      DIR_ENV = "BURL_UI_CRASH_DIR"

      # The harness hook (see `.inject_fault!`).
      TEST_ENV = "BURL_UI_CRASH_TEST"

      # The exception `.inject_fault!` raises. Its own class so a spec
      # or a check can assert the report *names the exception it was
      # given* rather than a class it would have printed anyway.
      #
      # One injected class rather than a table mapping names to
      # exception types: this module is not allowed to know what
      # `SQLite3::Exception` is (see the dependency rule above), and a
      # table of classes it *is* allowed to name would only ever
      # contain this one.
      class InjectedFault < Exception
      end

      # Everything the report says about the run, gathered before any of
      # it is formatted.
      #
      # A plain record rather than the `App` itself, because the
      # formatting half must stay constructible in a spec with no window
      # -- and because reading the state and rendering it are two
      # separate things that can fail separately. `App#crash_context`
      # (app_crash.cr) is the only production caller.
      #
      # Every field is nilable or has a default: this is built while
      # something is already going wrong, and a context that cannot be
      # completed must still be a context.
      record Context,
        version : String = VERSION,
        database_path : String? = nil,
        in_memory : Bool = false,
        mode : String? = nil,
        selected_note_id : Int64? = nil,
        frame : Int32? = nil,
        saving : Bool = false,
        unsaved_body : Bool = false,
        buffer : String? = nil

      # Where crash directories are made.
      #
      # `$XDG_STATE_HOME/burl/crashes`, falling back to the spec's own
      # default of `~/.local/state`. State rather than cache or config:
      # this is data the application produced that should survive a
      # reboot and that nobody configured, which is precisely what the
      # XDG state directory is for -- and unlike cache, deleting it
      # loses something.
      #
      # `DIR_ENV` overrides the whole path rather than just the base, so
      # a test names one directory and can assert nothing was written
      # anywhere else.
      # The base is `Platform`'s since #94 -- see `Burl::Paths`, and its
      # note that macOS state maps to `~/Library/Logs` because both of
      # today's callers write logs. This is the other one: a crash report
      # is a log in all but name.
      def self.crashes_dir : String
        if override = ENV[DIR_ENV]?.presence
          return override
        end
        File.join(Platform.state_dir, "crashes")
      end

      # The per-crash directory name: an ISO-ish local timestamp plus the
      # pid.
      #
      # Local rather than UTC because the other record of the same crash
      # is the journal or the terminal scrollback, and those are in the
      # person's own time. Sortable, and the pid keeps two crashes in the
      # same second from colliding -- which is not hypothetical when the
      # thing that crashed burl is a file two burls have open.
      def self.stamp(now : Time = Time.local) : String
        "#{now.to_s("%Y%m%dT%H%M%S")}-#{Process.pid}"
      end

      # Write the report and say where it went, or say why it could not
      # and return nil. **Never raises**: this runs from an `at_exit`
      # handler with an unhandled exception already in flight, and an
      # exception thrown from here would replace the one the person
      # actually needs to see.
      def self.write!(ex : Exception, ctx : Context? = nil, now : Time = Time.local) : String?
        dir = File.join(crashes_dir, stamp(now))
        Dir.mkdir_p(dir)
        path = File.join(dir, FILENAME)
        File.open(path, "w") do |file|
          file.print(render(ex, ctx, now))
          # Flushed explicitly rather than left to `#close`, because the
          # whole point of this file is that the process is about to
          # stop being able to do anything. `fsync` on top is cheap
          # insurance and is allowed to fail on its own -- a filesystem
          # that refuses it (some network mounts) must not lose us the
          # write that already succeeded.
          file.flush
          begin
            file.fsync
          rescue
          end
        end
        # Two lines, and the second is not decoration. The first thing
        # somebody does with a crash report is send it to whoever wrote
        # the program, and this file has their notes in it.
        STDERR.puts "burl: wrote a crash report to #{path}"
        STDERR.puts "burl: it contains the note text that was open. Nothing was sent anywhere."
        path
      rescue error
        STDERR.puts "burl: could not write a crash report: #{error.message}"
        nil
      end

      # The Markdown, as a string. Split from `.write!` so a spec can
      # assert on what it says without touching a filesystem.
      #
      # Section order is the ticket's priority order and is the one
      # design decision in this file. The buffer is first because it is
      # the half a backtrace does not cover and the half the person
      # actually wants back: burl autosaves on a 1.5s debounce, so a
      # crash can lose that much typing plus whatever the editor held
      # unflushed. Diagnostics are second. There is no third.
      def self.render(ex : Exception, ctx : Context? = nil, now : Time = Time.local) : String
        ctx ||= Context.new
        String.build do |io|
          io << "# burl crash report\n\n"
          io << "burl-ui " << ctx.version << " exited on an unhandled exception at "
          io << now.to_s("%Y-%m-%d %H:%M:%S %:z") << ".\n"
          io << "burl wrote this file itself, on the machine it crashed on.\n\n"

          # Above the buffer rather than at the bottom, because a notice
          # nobody reaches is a notice nobody read.
          io << "> **This file is local and was never transmitted.** burl has no\n"
          io << "> telemetry and this file is not the beginning of any. It holds the\n"
          io << "> note text that was open, verbatim, because recovering those words\n"
          io << "> is what it is for -- so read it before sending it anywhere, and\n"
          io << "> delete it when you are done with it.\n\n"

          render_buffer(io, ctx)
          render_fault(io, ex)
          render_state(io, ctx)
        end
      end

      # Priority 1. Verbatim, and labelled with whether burl had gotten
      # it into the database yet -- "unsaved" is the difference between
      # "this is the only copy" and "this is a convenience copy of a
      # note you still have".
      private def self.render_buffer(io : IO, ctx : Context) : Nil
        io << "## The open note's text\n\n"
        buffer = ctx.buffer
        if buffer.nil? || buffer.empty?
          io << "No note body was open in the editor when burl died, so there is\n"
          io << "nothing here to recover.\n\n"
          return
        end
        if ctx.unsaved_body
          io << "**Not yet written to the database.** This is the only copy.\n\n"
        else
          io << "burl had already flushed this to the database; it is here as a\n"
          io << "convenience copy, not as the only one.\n\n"
        end
        fence = fence_for(buffer)
        io << fence << "markdown\n"
        io << buffer
        io << '\n' unless buffer.ends_with?('\n')
        io << fence << "\n\n"
      end

      # Priority 2, first half: what actually failed.
      #
      # The cause chain is walked because Crystal wraps exceptions and
      # the outermost message is regularly the least informative one --
      # class and message only for each link, since the backtrace that
      # matters is the outermost one's.
      private def self.render_fault(io : IO, ex : Exception) : Nil
        io << "## What failed\n\n"
        io << "- Exception: `" << ex.class.name << "`\n"
        io << "- Message: " << inline(ex.message) << "\n"
        cause = ex.cause
        while cause
          io << "- Caused by: `" << cause.class.name << "` -- " << inline(cause.message) << "\n"
          cause = cause.cause
        end
        io << "\n### Backtrace\n\n"
        frames = ex.backtrace? || [] of String
        if frames.empty?
          io << "None recorded.\n\n"
        else
          io << "```\n"
          frames.each { |frame| io << frame << '\n' }
          io << "```\n\n"
        end
      end

      # Priority 2, second half: the run itself. #311 would have been
      # diagnosable from this table alone, with no journal.
      private def self.render_state(io : IO, ctx : Context) : Nil
        io << "## State at the crash\n\n"
        io << "| | |\n|---|---|\n"
        io << "| burl version | " << ctx.version << " |\n"
        path = ctx.database_path
        io << "| database | " << (path ? inline(path) : "none") <<
          (ctx.in_memory ? " (in-memory, never written) |\n" : " |\n")
        io << "| mode | " << inline(ctx.mode) << " |\n"
        io << "| selected note id | " << (ctx.selected_note_id.try(&.to_s) || "none") << " |\n"
        io << "| frame | " << (ctx.frame.try(&.to_s) || "unknown") << " |\n"
        io << "| save in flight | " << (ctx.saving ? "yes" : "no") << " |\n"
        io << "| body unsaved | " << (ctx.unsaved_body ? "yes" : "no") << " |\n"
      end

      # A code fence long enough to survive whatever is inside it.
      # CommonMark ends a fenced block at the first run of *at least* as
      # many backticks as opened it, so a note containing a fenced code
      # block -- which, in a markdown notebook, is most of them -- would
      # otherwise terminate the recovered buffer early and silently.
      private def self.fence_for(text : String) : String
        longest = 0
        run = 0
        text.each_char do |char|
          if char == '`'
            run += 1
            longest = run if run > longest
          else
            run = 0
          end
        end
        "`" * Math.max(3, longest + 1)
      end

      # A value going into a table cell or a list item, where a raw `|`
      # or a newline would break the row it sits in. Deliberately not a
      # general markdown escaper: these are exception messages and
      # filesystem paths, and the two characters that damage the
      # surrounding structure are the two handled here.
      private def self.inline(value : String?) : String
        return "none" if value.nil? || value.empty?
        value.gsub('|', "\\|").gsub(/[\r\n]+/, " ")
      end

      # The harness hook the ticket asked for: an environment variable
      # that raises a chosen exception at a chosen point, so the whole
      # path -- `at_exit`, the context read off a real `App`, the file
      # on disk -- is exercised rather than assumed.
      #
      #     BURL_UI_CRASH_TEST=startup    before the window opens
      #     BURL_UI_CRASH_TEST=frame:12   from the frame loop, once
      #                                   `App#frame` has reached 12
      #
      # `startup` is the point `nix/`'s `burl-crash-artifact` check
      # drives, and it is chosen because it needs no display: the
      # injection lands after the database is open and `App` exists but
      # before `Raylib.init_window`, so a plain `runCommand` can run the
      # real binary and read the real file. `frame:` is the same hook
      # one layer in, for driving a crash by hand with a note actually
      # open (`BURL_UI_SCRIPT` gets you there).
      #
      # A malformed value does nothing rather than raising, on
      # `BURL_UI_WINDOW`'s reasoning in `ui.cr`: this is read on the
      # path a person's real burl also takes, and a typo in an
      # environment variable must not be a way to lose their session.
      def self.inject_fault!(point : String, frame : Int32? = nil) : Nil
        spec = ENV[TEST_ENV]?.presence
        return unless spec
        want, _, arg = spec.partition(':')
        return unless want == point
        if frame
          at = arg.to_i?
          return unless at && frame >= at
        end
        raise InjectedFault.new("#{TEST_ENV}=#{spec} raised a deliberate fault at #{point}")
      end
    end
  end
end
