require "./app"

module Burl
  module UI
    # One rescue around every named action (plan 285, "Decision: rescue at
    # the action boundary?"). Paul ruled it on 2026-10-30: *"Rescue per
    # action ... An unexpected error is logged to stderr with its
    # backtrace, a footer line says the action failed, and the notebook
    # stays open."* What it buys is that one bug in one action cannot take
    # down the window and any unsaved typing. What it costs, in his words,
    # is that *"a real invariant break is survived instead of stopping"*,
    # which is why `#fatal_in_action?` keeps some errors fatal.
    #
    # It lives in the kit table's `guard`, not at the 263 call sites that
    # say `@actions[...].call`. Every one of those, every script step and
    # every menu entry reaches its verb through the wrapper
    # `ActionTable#register` builds, so one guard covers them all,
    # including a call site written next year.
    #
    # Only the outermost dispatch rescues. A verb that dispatches another
    # verb lets the inner failure reach the outer one, so a failed step
    # stops the whole gesture rather than letting the outer verb carry on
    # past it.
    #
    # Outside an action nothing changed. An error raised by `#update`'s own
    # work (layout, drawing, polling) still reaches ui.cr's `at_exit`,
    # which writes the crash report and ends the process.
    @[Part("window")]
    class App
      # The refusals ui.cr's frame loop and `run_scripted` answer, each with
      # its own footer line. The guard passes them through untouched so
      # those arms keep answering them. `action_rescue_spec.cr` reads both
      # files and fails when the two lists disagree, so a class added to
      # one is not silently caught by the other.
      #
      # A `case` rather than a union alias in a `rescue` arm: Crystal merges
      # a union of classes that share an ancestor into that ancestor, so an
      # alias of these eight read as `Exception+` and matched everything.
      private def loop_refusal?(ex : Exception) : Bool
        case ex
        # `KeptInLog` is a `NewerFileRefused` and named too, because the
        # frame loop answers it in its own arm (WLOG-8).
        when Burl::Queued, Burl::KeptInLog, Burl::NewerFileRefused, Burl::UnknownSchemaRefused, Burl::ReadOnly::Refused,
             Burl::HeldElsewhereRefused, Burl::ReplacedRefused,
             Burl::Notes::TitleFoldsEmptyError,
             Burl::WriteRefused, Burl::PathEmptyRefused,
             Burl::Database::CheckpointBusy
          true
        else
          false
        end
      end

      # SQLite primary result codes after which burl must not carry on:
      # the file is damaged (CORRUPT 11, NOTADB 26), or the disk under it
      # failed partway through and SQLite cannot say what reached it
      # (IOERR 10). Writing more to such a file risks adding to the damage.
      # Ending the process instead hands the error to `at_exit`, whose
      # crash report keeps the note text that was open.
      # `Burl::MainFile::Error` is the same failed disk on the tail
      # rewrite's own writes, and is an `IO::Error` rather than a SQLite
      # error, so `#fatal_in_action?` names it separately.
      FATAL_SQLITE_CODES = {10, 11, 26}

      # How many dispatches are running, so only the outermost rescues.
      @action_depth = 0

      # True from the moment a notebook switch starts letting go of the old
      # notebook until `#reset_to!` has finished building the new one. In
      # between, `@db` can belong to one notebook while `@tree`, `@ctl` and
      # the body editor still belong to the other, whose connection is
      # closed. Typing then would save the old note's text into the new
      # file under an id that means another note there. So an error in that
      # window ends the process, as it did before the rescue (the support
      # seat's R1).
      @notebook_swap_unfinished = false

      # Where a failed action's line and backtrace go. Only a spec changes
      # it; see `#action_failure_io=`.
      @action_failure_io : IO = STDERR

      # The verb the `action-fails:<verb>` script step armed, if any. Its
      # next dispatch raises `ActionFault` after the verb has run.
      @action_fault : String? = nil

      # What `action-fails:<verb>` raises: a class no rescue arm lists, which
      # is exactly the case this rescue is for.
      class ActionFault < Exception
      end

      # Test hook: the next dispatch of `verb` raises `ActionFault` after the
      # verb has run, so whatever the verb committed stays committed. A
      # script step, not an action, so no person can arm it.
      def arm_action_fault!(verb : String) : Nil
        @action_fault = verb
      end

      # For a spec that reads the stderr line.
      def action_failure_io=(io : IO) : IO
        @action_failure_io = io
      end

      # Called just before the old notebook's connection is closed, and at
      # the top of `#reset_to!` for the callers that close nothing. Work in
      # progress ends here, while that connection is open: asked of a closed
      # one, the pool makes a new connection that nothing closes.
      private def begin_notebook_swap! : Nil
        # A get still waiting for its code is for the window it was asked in.
        forget_get!
        recipe_abandon_work!
        stop_recipe_counts!
        @notebook_swap_unfinished = true
      end

      # The last line of `#reset_to!`: every piece of state names the new
      # notebook again.
      private def end_notebook_swap! : Nil
        @notebook_swap_unfinished = false
        forget_save_failure!
      end

      # The table's guard. See the class comment above.
      private def dispatch_guarded(name : String, verb : Proc(Nil)) : Nil
        return run_armed(name, verb) if @action_depth > 0
        @action_depth += 1
        begin
          run_armed(name, verb)
        rescue ex
          raise ex if loop_refusal?(ex) || fatal_in_action?(ex)
          action_failed!(name, ex)
        ensure
          @action_depth -= 1
        end
      end

      private def run_armed(name : String, verb : Proc(Nil)) : Nil
        verb.call
        if @action_fault == name
          @action_fault = nil
          raise ActionFault.new("injected by the action-fails:#{name} script step")
        end
      end

      private def fatal_in_action?(ex : Exception) : Bool
        return true if @notebook_swap_unfinished
        return true if ex.is_a?(Burl::MainFile::Error)
        ex.is_a?(SQLite3::Exception) && FATAL_SQLITE_CODES.includes?(ex.code & 0xff)
      end

      # One line naming the action and the error, then the backtrace, then
      # the footer line. Writing to stderr must not raise out of here: a
      # launcher can close it, and an error in the rescue would end the
      # process this exists to keep.
      private def action_failed!(name : String, ex : Exception) : Nil
        begin
          io = @action_failure_io
          io.puts "burl: action #{name.inspect} failed and burl kept running: #{ex.message} (#{ex.class})"
          ex.backtrace?.try &.each { |frame| io.puts "  from #{frame}" }
          io.flush
        rescue IO::Error
        end
        say_refusal!(action_failed_line(name, ex))
      end

      # A note burl cannot read is named with the sentence its selection
      # shows (plan 280, lane-unreadactions): resolving its conflicts or
      # accepting its guidance reaches its damaged object. Anything else
      # points at stderr.
      private def action_failed_line(name : String, ex : Exception) : String
        return Footer.action_failed(name, ex.sentence) if ex.is_a?(Burl::Merkle::UnreadableNote)
        Footer.action_failed(name)
      end
    end
  end
end
