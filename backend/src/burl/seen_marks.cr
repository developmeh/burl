require "./device_id"
require "./merkle"
require "./write_transaction"

module Burl
  # What one agent session has seen of a note's margin and questions
  # (plan 185, SLICE MEMO). `burl_note_read` counts against these marks
  # to say how many remarks and answers are new to the session reading.
  #
  # Paul ruled the reader (2026-11-16, *"Yes, per Claude session"*): the
  # Claude session, by `CLAUDE_CODE_SESSION_ID`, or the agent's author
  # when there is none. The marks live in the notebook, so they outlast
  # a burl-mcp restart.
  #
  # **They are rows in `note_seen`, not a table of their own**
  # (burl-coordinator, 2026-11-16, store S1): a new table is a schema
  # step, and a step makes every older holder of the file refuse to
  # write. A row is keyed by `(note_stable_id, device)`. Here
  # `note_stable_id` is the remark's stable_id, or the question
  # heading line's stable_id, and `device` is the reader key.
  # `seen_hash` is empty for a remark, and for a question it is the
  # digest of the answer that was read.
  #
  # `Seen` reads `note_seen` only under its own device id, so it never
  # sees these rows. That holds because a reader key can never be a
  # device id, which `.reader?` checks and `#initialize` and
  # `Seen#initialize` enforce in opposite directions.
  #
  # Outside the merkle hash and merged by no drain, as `Seen`'s rows
  # are. A remark that arrives by a drain is unmarked for every reader,
  # so it is new to each of them whatever its `at`.
  class SeenMarks
    SESSION_PREFIX = "session:"
    AGENT_PREFIX   = "agent:"
    # The person at this machine (plan 369, REVIEW 1522 item 2): which
    # remarks they have read, keyed by the device so it stays this
    # machine's, as `Seen`'s looks are. burl-coordinator's ruling: a
    # reader prefix of their own, never colliding with an agent's.
    PERSON_PREFIX = "person:"

    # The person's reader key on device `device`.
    def self.person(device : String = DeviceId.current) : String
      "#{PERSON_PREFIX}#{device}"
    end

    # The reader this process marks as: its Claude session, or failing
    # that the agent's author.
    def self.reader(author : String, session_id : String? = ENV["CLAUDE_CODE_SESSION_ID"]?) : String
      id = session_id.try(&.strip)
      id && !id.empty? ? "#{SESSION_PREFIX}#{id}" : "#{AGENT_PREFIX}#{author}"
    end

    # Whether `key` is a reader key: one of the three prefixes, and not
    # shaped like a device id. Both prefixes carry a colon, which no
    # hex digit is, so the second test can only fail if a prefix is
    # changed.
    def self.reader?(key : String) : Bool
      (key.starts_with?(SESSION_PREFIX) || key.starts_with?(AGENT_PREFIX) || key.starts_with?(PERSON_PREFIX)) &&
        !DeviceId.shaped?(key)
    end

    # What a mark call did. `marked` is false when the marks could not
    # be written (a held file, a newer one); `wrote` is true only when
    # a row changed.
    record Outcome, marked : Bool, wrote : Bool

    # The mark a question's answer gets: a digest of its ticked items'
    # text, so an answer that changes is new again.
    def self.answer_digest(answers : Array(String)) : Bytes
      Merkle.bin(Merkle.digest(answers.join("\n")))
    end

    # A remark's mark: one zero byte. Not `Bytes.empty`, which the
    # driver binds as NULL, and `seen_hash` is NOT NULL.
    REMARK = Bytes[0]

    # Whether `ex` is one of the refusals `#mark!` reports as
    # `marked: false`. Tested class by class: a union of these in a
    # `rescue` is folded into their common parent, `SQLite3::Exception`,
    # and so catches every SQL error (measured).
    #
    # Also "could not write here" by result code (burl-support, F1): a
    # full disk, an I/O error and a read-only file. On a full disk every
    # session's first list would otherwise fail, which reads as a broken
    # tool. A constraint error is still not one, and still raises.
    def self.refusal?(ex : Exception) : Bool
      return true if ex.is_a?(WriteRefused) || ex.is_a?(HeldElsewhereRefused) ||
                     ex.is_a?(NewerFileRefused) || ex.is_a?(UnknownSchemaRefused) ||
                     ex.is_a?(ReplacedRefused) || ex.is_a?(PathEmptyRefused)
      ex.is_a?(SQLite3::Exception) && UNWRITABLE_CODES.includes?(ex.code.to_i & 0xff)
    end

    # SQLITE_READONLY, SQLITE_IOERR and SQLITE_FULL, by primary code.
    private UNWRITABLE_CODES = {8, 10, 13}

    getter reader : String

    def initialize(@db : Merkle::Session, @reader : String)
      raise ArgumentError.new("#{@reader.inspect} is not a reader key") unless SeenMarks.reader?(@reader)
    end

    # The mark this reader holds for each id, for the ids that have one.
    def marks(ids : Enumerable(String)) : Hash(String, Bytes)
      found = {} of String => Bytes
      ids.each_slice(500) do |slice|
        next if slice.empty?
        marks = slice.map { "?" }.join(", ")
        args = [@reader] of DB::Any
        slice.each { |id| args << id }
        @db.query_each("SELECT note_stable_id, seen_hash FROM note_seen " \
                       "WHERE device = ? AND note_stable_id IN (#{marks})", args: args) do |rs|
          found[rs.read(String)] = rs.read(Bytes)
        end
      end
      found
    end

    # Mark each `{id, mark}`, writing only rows that are missing or hold
    # another mark. A re-read of a seen note writes nothing and opens
    # no transaction (burl-coordinator's ruling).
    #
    # **Best-effort, and it says so.** A mark is bookkeeping beside a
    # read, so a refusal must not fail the read. Each refusal
    # `WriteTransaction.open` raises (busy or held, a newer file, an
    # unknown schema, a replaced or emptied path) comes back as
    # `marked: false`, so the caller can report it. Only those: an
    # SQL error in the marks themselves still raises. A wider rescue
    # here once hid a constraint failure as a held file.
    def mark!(items : Array({String, Bytes})) : Outcome
      held = marks(items.map(&.[0]))
      due = items.reject { |(id, mark)| held[id]? == mark }
      return Outcome.new(marked: true, wrote: false) if due.empty?
      WriteTransaction.open(@db) do |conn|
        due.each do |(id, mark)|
          conn.exec(<<-SQL, id, @reader, mark)
            INSERT INTO note_seen (note_stable_id, device, seen_hash) VALUES (?, ?, ?)
            ON CONFLICT(note_stable_id, device)
              DO UPDATE SET seen_hash = excluded.seen_hash,
                            seen_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now')
              WHERE seen_hash != excluded.seen_hash
            SQL
        end
      end
      Outcome.new(marked: true, wrote: true)
    rescue ex : SQLite3::Exception
      raise ex unless SeenMarks.refusal?(ex)
      Outcome.new(marked: false, wrote: false)
    end
  end
end
