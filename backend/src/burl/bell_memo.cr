require "./bell"
require "./database"

module Burl
  class Bell
    # The bell's last answer, reused while nothing it reads can have changed
    # (plan 1509 item (i), approved by burl-coordinator 2026-11-20). A refresh
    # runs on every note load, leave, flush and outside write; most change
    # nothing the bell counts, and computing it costs 5-13 ms
    # (`open_questions` and `RemarkNews` each scan `notes` for `archived`,
    # measured on 1509).
    #
    # **The key is everything that can move what the summary reads**, all
    # of it rows in this file:
    #
    # - `Database#commits` -- every commit through this handle, counted by
    #   the commit hook on each pooled connection: the app's own flushes,
    #   seen marks and remarks, and a drain its Serve panel receives. It only
    #   grows, and counts a let-through commit that then failed, which errs
    #   toward computing again. (Not `total_changes()`: per connection, and
    #   a reading on one pooled connection can go backwards. See
    #   `ContextLinksKey` in burl-ui.)
    # - `Database#observed_version` -- `data_version` plus this process's
    #   drains: every other connection's commits, burl-mcp's above all. The
    #   commit hook above never sees those.
    # - `Bell#absorbed` -- the off-frame scan landing (`#absorb`), which
    #   changes the engine's own memo of open questions with no commit.
    #
    # Read before the summary is computed, so a commit that lands while it
    # computes moves the key and the next call computes again.
    #
    # An in-memory notebook runs no commit hook (`commits` stays 0), so
    # there it always computes.
    class Memo
      alias Key = {Int64, Int64, Int32}

      @last : {Key, Summary}? = nil
      getter computed = 0

      def initialize(@database : Database, @bell : Bell)
      end

      def summary(seen : Seen, unseen : Array(Int64)? = nil, budget : Int32? = nil,
                  news : RemarkNews? = nil) : Summary
        return compute(seen, unseen, budget, news) if @database.in_memory?
        key = {@database.commits, @database.observed_version, @bell.absorbed} # rule:bellkey
        if (last = @last) && last[0] == key
          return last[1]
        end
        answer = compute(seen, unseen, budget, news)
        @last = {key, answer}
        answer
      end

      private def compute(seen, unseen, budget, news) : Summary
        @computed += 1
        @bell.summary(seen, unseen, budget, news)
      end
    end
  end
end
