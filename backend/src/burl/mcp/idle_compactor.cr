require "../database"
require "../serve/compaction"
require "../terminal_text"

module Burl
  module MCP
    # Compacts the served notebook once this server has written to it and
    # then gone quiet (plan 247, COMPACTMCP; burl-coordinator's rulings of
    # 2026-11-27).
    #
    # Before this, `Database#compact!` ran only from burl-ui's close and from
    # `router compact`, never from burl-mcp, which is where the fleet
    # writes. burl.burl reached 1.22 GB, 682 MB of it reclaimable, while
    # `stats` said `needs_compaction: true` and nothing acted on it.
    #
    # ## When it runs
    #
    # A fiber looks every `TICK`. It asks the gate (`Serve::Compaction.run`
    # with `defer_to_others`) only when this server has saved since the
    # last time it asked and no tool call has arrived for `IDLE`. The gate
    # remembers its garbage walk (`Merkle#garbage_bytes`), so asking it
    # again after a write costs what changed, not the store. It does not
    # run at EOF; `src/mcp.cr` says why.
    #
    # `IDLE` was measured against the fleet's writes on a copy of burl.burl
    # on 2026-11-27, from 00:28Z to 10:12Z: 130 gaps between checkpoints,
    # median 22.7 s, 41 of them (32%) longer than 120 s. Those gaps are the
    # whole fleet's, so one server's are longer still.
    #
    # ## What it locks
    #
    # `lock` is the same `Mutex` `Server#run` holds around every request, so
    # a tool call never interleaves with a gate or a compaction. A request
    # that arrives during one waits for it and is then answered: nothing is
    # dropped, and the client sees the freeze as latency.
    #
    # Other processes are `Serve::Compaction`'s two probes (burl-ui has the
    # file, somebody holds the write lock), and `#compact!`'s own flock and
    # compacting lock. A refusal is retried on a later tick.
    class IdleCompactor
      TICK = 30.seconds
      IDLE = 120.seconds

      getter last_outcome : Serve::Compaction::Outcome? = nil
      @last_said : String? = nil
      @stopped = false

      def initialize(@db : Database, @lock : Mutex, @tick : Time::Span = TICK,
                     @idle : Time::Span = IDLE, @log : IO = TerminalText::ERROR,
                     @clock : Proc(Time::Instant) = -> { Time.instant })
        @last_activity = @clock.call
        @saves_asked = @db.saves_issued
      end

      def start : Nil
        spawn(name: "burl-mcp idle compactor") do
          loop do
            sleep @tick
            tick
          end
        end
      end

      # Ends the compactor for good: no later tick asks the gate, so no
      # compaction begins once the server is on its way out (plan 411
      # MCPTERM-SPANS; `Server#run`). One already running holds the lock,
      # and `Server#run` waits for it.
      def stop : Nil
        @stopped = true
      end

      # A request arrived. `Server#run` calls this for every line.
      def touch : Nil
        @last_activity = @clock.call
      end

      # This process saved since its last compaction (MCPSELFUPGRADE: a
      # swap carries it, so the successor still compacts what this
      # process wrote).
      def owed? : Bool
        @db.saves_issued != @saves_asked
      end

      # Owes a compaction whatever this process has saved: the build that
      # handed over had saved since its last one.
      def owe! : Nil
        @saves_asked = @db.saves_issued - 1
      end

      # One look: compacts if this server has saved since it last asked and
      # has been idle for `IDLE`. Answers the outcome, or nil when it did
      # not ask.
      def tick : Serve::Compaction::Outcome?
        return nil if @stopped
        return nil if @db.saves_issued == @saves_asked
        return nil if @clock.call - @last_activity < @idle
        run
      end

      private def run : Serve::Compaction::Outcome?
        outcome = @lock.synchronize do
          saves = @db.saves_issued
          done = Serve::Compaction.run(@db, defer_to_others: true)
          # Asked and answered: nothing more to ask until the next save. A
          # refusal leaves the count alone, so a later tick asks again.
          @saves_asked = saves if done.state.in?(Serve::Compaction::NOTHING, Serve::Compaction::COMPACTED)
          done
        end
        @last_outcome = outcome
        # A compaction is said every time. A refusal is said once until
        # the answer changes: burl-ui open all day would otherwise print
        # one every tick.
        state = outcome.state
        if state == Serve::Compaction::COMPACTED || (state != Serve::Compaction::NOTHING && state != @last_said)
          @log.puts "burl-mcp: #{outcome.sentence(@db.path)}"
          @log.flush
        end
        @last_said = state
        outcome
      rescue ex
        # A bug in the compaction must not end the server mid-session; the
        # writes it serves are durable without it.
        @log.puts "burl-mcp: idle compaction failed: #{ex.class}: #{ex.message}"
        nil
      end
    end
  end
end
