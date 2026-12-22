require "../terminal_text"

module Burl::MCP
  # How long burl-mcp keeps starting `Database.open` attempts at startup
  # while another process holds the file's write lock (plan 281,
  # OPENBUSY). One attempt can itself wait `Database::BUSY_TIMEOUT_MS`
  # (5 s) twice: at `connect`'s switch to WAL and again at `Migrate`'s
  # write lock, on the first open after a schema bump, which is when lanes
  # are relaunched together (burl-support, C1). So the last attempt can
  # end up to 10 s after this: 15 s keeps the whole wait, with the
  # process's own start, inside the 30 s an MCP client gives a server to
  # connect. `BURL_MCP_OPEN_WAIT_S` replaces it: the spec's shorter
  # budgets, and what is left of it across a #563 relaunch.
  OPEN_WAIT_BUDGET = 15.seconds

  # The budget in force: `BURL_MCP_OPEN_WAIT_S`, or `OPEN_WAIT_BUDGET`.
  def self.open_wait_budget : Time::Span
    if (raw = ENV["BURL_MCP_OPEN_WAIT_S"]?) && (s = raw.to_f?) && s >= 0
      s.seconds
    else
      OPEN_WAIT_BUDGET
    end
  end

  # `Database.open`, waiting out a write lock held elsewhere instead of
  # dying of it. Fleet lanes launched together start their burl-mcp at
  # once, and one held the lock past the 5 s busy timeout while the others
  # opened: each died in `initialize` with an unhandled `OpenBusy`, and
  # those lanes lost their notebook tools (2026-11-17, OPENBUSY). Here an
  # `OpenBusy` is a wait: the attempt is repeated, after a pause that grows
  # from 0.25 s to 2 s, for as long as the budget allows a new attempt to
  # start, and each wait is one line on `log` (stderr: stdout belongs to
  # the protocol). Past the budget the last `OpenBusy` is raised, for the
  # caller to report by name. Any other failure is raised at once.
  #
  # `opener` is `Database.open` itself, replaceable for a spec.
  def self.open_waiting(path : String, budget : Time::Span = open_wait_budget, log : IO = Burl::TerminalText::ERROR,
                        opener : Proc(String, Database) = ->(p : String) { Database.open(p) }) : Database
    started = Time.instant
    pause = 0.25.seconds
    loop do
      begin
        return opener.call(path)
      rescue error : Database::OpenBusy
        waited = Time.instant - started
        raise error if waited >= budget # rule:openbudget
        left = budget - waited
        nap = {pause, left}.min
        log.puts "burl-mcp: #{path} is busy: another process holds its write lock; " \
                 "trying again in #{nap.total_seconds.round(2)} s " \
                 "(#{waited.total_seconds.round(1)} s of a #{budget.total_seconds.round(1)} s wait so far)"
        log.flush
        sleep nap
        pause = {pause * 2, 2.seconds}.min
      end
    end
  end
end
