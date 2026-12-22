require "../database"
require "../terminal_text"

module Burl
  module MCP
    # Notices, without waiting for a tool call, that the served notebook
    # was replaced on disk, so its final save runs (plan 285, A1b;
    # burl-fb's ruling on burl-ff's pass, 2026-10-17).
    #
    # `Database#replaced?` is what empties the WAL into the original
    # before the replacement's first opener can read it as its own, and
    # in burl-mcp nothing else asks it except a tool call. A server idle
    # between an agent's turns would otherwise hold its unsaved frames in
    # `<path>-wal` until the next call. So a fiber asks once an interval
    # until the replacement is seen and the final save is decided, then
    # stops.
    #
    # The fiber can run inside a tool call, wherever the call yields: a
    # write to the stdout pipe, or the announcer's socket, including the
    # gap between a tool's commit and its #save. What holds is that the
    # final save checks that no connection is checked out before it
    # writes (`Database#save_original!`), whichever fiber calls it.
    class ReplacementWatch
      INTERVAL = 1.second

      def initialize(@db : Database, @interval : Time::Span = INTERVAL, @log : IO = TerminalText::ERROR)
      end

      @failure_logged = false

      def start : Nil
        spawn(name: "burl-mcp replacement watch") do
          until tick
            sleep @interval
          end
        end
      end

      # One look. True once the replacement is seen and the final save
      # is decided, which ends the watch.
      #
      # A failure is logged once, not every interval: whatever raised is
      # likely to raise again on every look until the server restarts,
      # and the watch keeps looking.
      def tick : Bool
        return false unless outcome = ask
        @log.puts "burl-mcp: #{@db.path} was replaced on disk by another file; no write " \
                  "is allowed until this server is restarted (final save: #{outcome})"
        true
      rescue ex
        unless @failure_logged
          @failure_logged = true
          @log.puts "burl-mcp: replacement watch: #{ex.message}"
        end
        false
      end

      # The final save's outcome once the replacement is seen and the save
      # is decided, or nil until then.
      protected def ask : Database::FinalSave?
        @db.replaced?(save: true) ? @db.final_save : nil
      end
    end
  end
end
