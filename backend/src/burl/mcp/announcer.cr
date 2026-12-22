require "json"
require "socket"
require "burl-md"
require "./session_socket"
require "./carry"
require "../terminal_text"

module Burl
  module MCP
    # Plan 309, slice 2: tells the Claude session that asked a question
    # (`burl_question_ask`) when the person has answered it in burl.
    #
    # **In memory, and only in this process** (Paul, 2026-10-04: "its all
    # in memory if the mcp process dies there is no announce"). The asks
    # are held here, keyed on `{note_id, stable_id}`, and are gone when the
    # session ends and takes this process with it. The answer is still in
    # the note, and `burl_question_answers` reads it.
    #
    # ## Watching
    #
    # The answer is written by another process, usually burl-ui. So this
    # polls, and **only while an ask is outstanding**: the first `#register`
    # starts one fiber, and the fiber returns once the last ask is
    # announced or dropped. With nothing asked, nothing runs. Each tick
    # reads `Database#data_version`, the counter burl-ui watches for this
    # process's writes, and rereads only the asked notes, and only when it
    # moved -- or when this process wrote (`#wrote`), because the counter
    # never moves for a connection's own commits, and an agent can answer
    # through this same server.
    #
    # **That counter is per connection, and the file-backed pool is not
    # pinned to one** (`Database.open`, unlike `.in_memory`). The pool keeps
    # one connection under this server's sequential pattern, but this fiber
    # runs beside the request loop, so an overlap could hand it a second
    # connection, whose counter means nothing against the first one's. A
    # coincidence of values would then hide an answer. `BACKSTOP` caps
    # that cost: the asked notes are reread at least that often, whatever
    # the counter says.
    #
    # ## When a question is answered, or closed
    #
    # burl-md's text-only state (`BurlMd::Question#answered?`) decides.
    # A `{single}` is announced at the first tick that reads it answered.
    # A `{multi}` answers at its first tick in the text, so here it must
    # also have **settled**: the same answers for `settle`, 10 s by default
    # (Paul, 2026-10-04). The timer is this class's alone. A todo's done
    # state cannot depend on a clock, so burl-md has none. A change of
    # answers restarts the timer. A question that goes back to unanswered,
    # or becomes invalid, stops it. A question closed as stale (plan 1303)
    # is announced once, as closed, and dropped.
    #
    # ## Sending
    #
    # The socket is resolved again just before sending (`SessionSocket`,
    # parent only): the session may have ended since the ask, and then
    # nothing is sent anywhere. One message per ask, never repeated. The
    # ask leaves the registry *before* the send, so a socket that refuses
    # is logged and not retried (coordinator, 2026-10-05), and an answer
    # edited after the announce is not announced again.
    #
    # The wire is cc-uds' inbox protocol, as the coordinator ruled it on
    # 2026-10-05: one connection, one line
    # `{"type":"user","message":{"role":"user","content":...}}`, then
    # close. There is no auth line, so this process never reads
    # `CLAUDE_CODE_MESSAGING_TOKEN`. On Linux the line is optional, and
    # Claude Code verifies an own child by process evidence (code.claude.com
    # docs, "The session's inbox socket"). Being the session's own child is
    # what `SessionSocket` proved.
    #
    # Everything a spec needs to replace is injectable: the resolver, the
    # sender, the clock, the log and the timings
    # (`backend/spec/announcer_spec.cr`).
    class Announcer
      SETTLE   = 10.seconds
      INTERVAL = 1.second
      BACKSTOP = 15.seconds

      alias Resolver = Proc(SessionSocket)
      alias Sender = Proc(String, String, Nil)
      alias Clock = Proc(Time::Instant)

      # One question this process asked and has not yet announced or
      # dropped.
      class Ask
        getter note_id : Int64
        # The heading's line id. Re-bound, not dropped, when a write that
        # re-mints ids leaves the same heading under a new one (`#refind`).
        property stable_id : String
        # The heading's line exactly as last read, for `#refind`; nil when
        # it could not be read at ask time.
        property heading : String? = nil
        # The answers last read for a `{multi}` that is settling, and
        # since when; nil while it is not.
        property answers : Array(String)? = nil
        property since : Time::Instant? = nil

        def initialize(@note_id, @stable_id)
        end
      end

      getter settle : Time::Span

      def initialize(@notes : Notes, @db : Database,
                     @resolver : Resolver = -> { SessionSocket.resolve },
                     @sender : Sender = ->(path : String, line : String) { Announcer.deliver(path, line) },
                     @settle : Time::Span = SETTLE,
                     @interval : Time::Span = INTERVAL,
                     @backstop : Time::Span = BACKSTOP,
                     @clock : Clock = -> { Time.instant },
                     @log : IO = TerminalText::ERROR)
        @asks = {} of {Int64, String} => Ask
        @polling = false
        @seen_version = nil.as(Int64?)
        @last_read = nil.as(Time::Instant?)
        @wrote = false
        @sending = Mutex.new
      end

      # The session socket as it stands now. `burl_question_ask` calls this
      # at ask time and reports it as its `announce`.
      def resolve : SessionSocket
        @resolver.call
      end

      def outstanding : Int32
        @asks.size
      end

      def polling? : Bool
        @polling
      end

      # Holds the ask until it is answered, and starts the poll fiber if
      # it is not running. Asking the same question twice holds it once.
      def register(note_id : Int64, stable_id : String) : Nil
        ask = @asks[{note_id, stable_id}] ||= Ask.new(note_id, stable_id)
        ask.heading ||= begin
          @notes.blocks.of(note_id).find { |b| b.stable_id == stable_id }.try(&.text)
        rescue
          nil
        end
        start
      end

      # This process wrote to the notebook (`Tools#call`, after a mutating
      # tool). `data_version` moves only for *other* connections' commits,
      # so an answer written through this same server -- an agent's
      # `burl_note_set_line` -- is invisible to it, and this is what makes
      # the next tick look anyway.
      def wrote : Nil
        @wrote = true
      end

      # The outstanding asks, for a swap to carry to the build it execs
      # (MCPSELFUPGRADE). A `{multi}`'s answers travel and its settle timer
      # does not: an instant means nothing in another process, so the
      # successor's timer starts again, and an answer settling at the swap
      # is announced up to `settle` later.
      def carried : Array(Carry::Ask)
        @asks.values.map { |a| Carry::Ask.new(a.note_id, a.stable_id, a.heading, a.answers) }
      end

      # Takes back asks an older build carried across a swap.
      def restore(asks : Array(Carry::Ask)) : Nil
        return if asks.empty?
        asks.each do |c|
          ask = @asks[{c.note_id, c.stable_id}] ||= Ask.new(c.note_id, c.stable_id)
          ask.heading ||= c.heading
          if answers = c.answers
            ask.answers = answers
            ask.since = @clock.call
          end
        end
        start
      end

      # Runs the block while no announcement is being sent. An announce
      # drops its ask before it sends, so an exec in the middle of the send
      # would lose the announcement and the ask together.
      def quiet(&) : Nil
        @sending.synchronize { yield }
      end

      # One look at the asked notes. The fiber calls this every
      # `interval`, and a spec calls it directly.
      def tick : Nil
        return if @asks.empty?
        now = @clock.call
        version = @db.data_version
        settling = @asks.each_value.any?(&.since)
        due = @last_read.nil? || now - @last_read.not_nil! >= @backstop
        return if version == @seen_version && !settling && !due && !@wrote
        @seen_version = version
        @last_read = now
        @wrote = false
        @asks.values.group_by(&.note_id).each { |note_id, asks| look(note_id, asks, now) }
      end

      private def start : Nil
        return if @polling
        @polling = true
        spawn(name: "burl-mcp announcer") do
          # The test and the clear below run with no yield between them,
          # on one scheduler (`Burl::Runtime`), so a `#register` cannot land
          # between "nothing outstanding" and "not polling".
          until @asks.empty?
            sleep @interval
            begin
              tick
            rescue ex
              # A save on the other side can leave the file unreadable
              # for a moment (#311). Read again next tick.
              @log.puts "burl-mcp: announce: could not read the asked notes, retrying: #{ex.message}"
            end
          end
          @polling = false
        end
      end

      private def look(note_id : Int64, asks : Array(Ask), now : Time::Instant) : Nil
        note = @notes.find(note_id)
        if note.nil? || note.format != "markdown"
          asks.each { |a| drop(a, "note #{note_id} is #{note ? "no longer markdown" : "gone"}") }
          return
        end
        # An archived note is read-only (#538): its text can no longer
        # change. An unanswered question in it never will be, and holding
        # the ask would poll once a second for the rest of the session
        # (burl-ff, 2026-10-05), so it is dropped. One answered before the
        # archive is still announced, and with no settle, since its ticks
        # cannot move again.
        frozen = note.read_only?
        questions = BurlMd.questions(note.body)
        blocks = @notes.blocks.of(note_id)
        lines = blocks.map(&.stable_id)
        asks.each do |ask|
          line = lines.index(ask.stable_id) || refind(ask, blocks, questions)
          question = line && questions.find { |q| q.line == line }
          ask.heading = blocks[line].text if question && line
          unless question
            drop(ask, "note #{note_id}: the question's heading (#{ask.stable_id}) is gone")
            next
          end
          # Closed as stale (plan 1303): nobody will answer it now, so the
          # asker is told once and the ask dropped. Archiving a note writes
          # the word before it sets the flag, so this arm sees an archived
          # question first.
          if question.state.stale?
            send_once(ask, note, Announcer.closed_text(note.id, ask.stable_id))
            next
          end
          unless question.answered?
            if frozen
              drop(ask, "note #{note_id} is archived, so its question cannot be answered")
              next
            end
            ask.answers = nil
            ask.since = nil
            next
          end
          if question.kind.multi? && !frozen
            answers = question.answers
            if ask.answers != answers
              ask.answers = answers
              ask.since = now
            end
            next if now - ask.since.not_nil! < @settle
          end
          announce(ask, note, question)
        end
      end

      # The heading's line by its exact text, when its id is gone (plan 309
      # backlog, burl-ff): a whole-body write such as a bare `set_body`
      # re-mints every line id, and the question is still there. Only a
      # text that exactly one question heading in the note spells counts;
      # none, or two, and the ask is dropped as before, since guessing
      # between two would announce the wrong question. Found, the ask is
      # re-bound to the line's new id.
      private def refind(ask : Ask, blocks : Array(Blocks::Block), questions : Array(BurlMd::Question)) : Int32?
        heading = ask.heading || return nil
        found = questions.map(&.line).select { |l| blocks[l]?.try(&.text) == heading }
        return nil unless found.size == 1 # rule:refindone
        line = found.first
        fresh = blocks[line].stable_id
        @asks.delete({ask.note_id, ask.stable_id})
        return nil if @asks.has_key?({ask.note_id, fresh})
        ask.stable_id = fresh
        @asks[{ask.note_id, fresh}] = ask
        line
      end

      private def drop(ask : Ask, why : String) : Nil
        @asks.delete({ask.note_id, ask.stable_id})
        @log.puts "burl-mcp: announce: dropped, #{why}"
      end

      private def announce(ask : Ask, note : Note, question : BurlMd::Question) : Nil
        send_once(ask, note, Announcer.text(note.id, ask.stable_id))
      end

      # One message for *ask*, then it is dropped: never repeated, and a
      # socket that refuses is logged and not retried.
      private def send_once(ask : Ask, note : Note, text : String) : Nil
        @sending.synchronize { send_once!(ask, note, text) }
      end

      private def send_once!(ask : Ask, note : Note, text : String) : Nil
        @asks.delete({ask.note_id, ask.stable_id})
        socket = @resolver.call
        unless path = socket.path
          @log.puts "burl-mcp: announce: not sent, note #{note.id} #{ask.stable_id}: none: #{socket.reason}"
          return
        end
        begin
          @sender.call(path, Announcer.line(text))
          @log.puts "burl-mcp: announce: sent, note #{note.id} #{ask.stable_id} to #{path}"
        rescue ex
          @log.puts "burl-mcp: announce: rejected, not retried, note #{note.id} #{ask.stable_id} " \
                    "at #{path}: #{ex.class}: #{ex.message}"
        end
      end

      # What the session reads. It lands there as a user message, so it
      # carries a pointer and none of the notebook's words: an answer, a
      # question or a note title is text anyone who can write to the
      # notebook can choose (security pass 5, L2). The session reads the
      # answer with the tool, where it is tool output. The first line
      # stands alone, because it is what the session shows as the
      # message's preview.
      def self.text(note_id : Int64, stable_id : String) : String
        "burl: question answered in note #{note_id}\n" \
        "(ask stable_id #{stable_id}; read the answer with burl_question_answers note_id #{note_id})"
      end

      # What the session reads when its question is closed as stale (plan
      # 1303). A pointer only, as `.text`'s is: no question title and no
      # note title, which anyone who can write to the notebook chooses
      # (security pass 5, L2). The first line stands alone, as `.text`'s does.
      def self.closed_text(note_id : Int64, stable_id : String) : String
        "burl: question closed as stale in note #{note_id}\n" \
        "Nobody answered it. A reopen is not announced: burl_question_answers shows it.\n" \
        "(ask stable_id #{stable_id}; read the current state with burl_question_answers note_id #{note_id})"
      end

      # The one line the inbox reads: newline-delimited JSON.
      def self.line(text : String) : String
        {type: "user", message: {role: "user", content: text}}.to_json + "\n"
      end

      # Connects, writes the line, closes. Raises on a socket that refuses.
      def self.deliver(path : String, line : String) : Nil
        UNIXSocket.open(path) do |socket|
          socket.write_timeout = 5.seconds
          socket << line
          socket.flush
        end
      end
    end
  end
end
