require "./device_id"
require "./file_settings"
require "./merkle"
require "./notes"
require "./seen_marks"
require "./write_transaction"

module Burl
  # "What changed since you looked" (ADR-0053, plan 409 slice 4): what this
  # machine last looked at in each note, and the lines that differ from it
  # now.
  #
  # Off unless the file's `changes_enable` setting is "true" (Paul,
  # 2026-10-14: opt-in, per `.burl`). With it off nothing is recorded and
  # nothing is answered, so a file that never turns it on is untouched.
  #
  # The record is a `note_seen` row per note per device: the note's content
  # hash when the selection left it (Q1), keyed by `DeviceId.current`, which
  # is the stand-in machine id Paul ruled. Outside the merkle hash and
  # merged by no drain, as `guidance_acceptance` is.
  class Seen
    KEY = "changes_enable"

    # The `note_seen` row that says this device has caught up with REVIEW
    # 1135 item 4's rule (Paul, 2026-11-05): a note with no row is one
    # created since you looked, with every line added. Before it, a device
    # keeps the old rule -- no row, no baseline -- because the notes made
    # before this build have no row either, and listing them all (436 on
    # burl.burl) is what Paul ruled out.
    #
    # A row rather than a schema step (burl-coordinator, 2026-11-05): a
    # step would refuse every running holder of the file. It cannot be
    # taken for a note: stable ids are 32 hex digits, and this is not.
    # Every query that reads rows as notes joins them to `notes`, which
    # this never matches.
    CATCH_UP_MARK = "~seen-catch-up-1 (not a note)"

    enum Kind
      Added
      Changed
      Removed
    end

    # One line that differs. `stable_id` and `text` are the line as it is
    # now for an added or changed line, and as it was for a removed one;
    # `after` is, for a removed line, the id of the current line it now
    # sits after (nil at the top), which is where a removal is marked.
    # `before` is, for a changed line, its text when you looked: the
    # changes view draws it struck over the new one (frame F4b).
    record Change, kind : Kind, stable_id : String, text : String, after : String? = nil, before : String? = nil

    # A diff is a function of the two versions it compares, so it is kept
    # by them: `{note id, current hash, looked-at hash}`. Content hashes
    # never name different content, so an entry cannot go stale while both
    # versions exist. burl-ff measured the uncached cost on burl.burl at
    # about 1.6 ms a changed note, paid again on every refresh -- every
    # autosave, on the UI thread -- and burl-fb ruled the cache.
    #
    # One exception, which is the caller's to handle: a compaction can
    # free the looked-at version, after which `#changes` answers nil
    # (ADR-0053 §7) where a kept entry would still answer the old diff. So
    # the owner calls `#clear!` after one. `#sweep!` drops what the last
    # refresh did not ask for, so the memo holds one entry per changed
    # note, not one per version an autosave ever wrote.
    class Memo
      @diffs = {} of {Int64, String, String} => Array(Change)?
      @asked = Set({Int64, String, String}).new

      def fetch(key : {Int64, String, String}, & : -> Array(Change)?) : Array(Change)?
        @asked << key
        return @diffs[key] if @diffs.has_key?(key)
        @diffs[key] = yield
      end

      def sweep! : Nil
        @diffs.select! { |key, _| @asked.includes?(key) }
        @asked.clear
      end

      def clear! : Nil
        @diffs.clear
        @asked.clear
      end

      def size : Int32
        @diffs.size
      end
    end

    # Refuses a reader key for `device`. `note_seen` also holds agent
    # sessions' marks (`SeenMarks`), and every query here reads it by
    # `device` alone, so a `Seen` keyed by a reader would read those
    # marks as this machine's looks.
    def initialize(@db : Merkle::Session, @notes : Notes, @device : String = DeviceId.current,
                   *, @memo : Memo? = nil)
      raise ArgumentError.new("#{@device.inspect} is a reader key, not a device id") if SeenMarks.reader?(@device)
    end

    def enabled? : Bool
      @db.query_one?("SELECT value FROM file_settings WHERE key = ?", KEY, as: String) == "true"
    rescue SQLite3::Exception
      false
    end

    # Everything the answers here read besides the notes, as one string:
    # this device's rows, its baseline and the switch's row. It differs
    # whenever any of them has been written since it was last read, so a
    # caller holding the last one can skip a refresh that would find
    # nothing new. The rows are spelled out by their hashes, in row order,
    # rather than summarized by `seen_at`: a look rewritten within the same
    # millisecond, or after the wall clock stepped back, leaves the latest
    # `seen_at` where it was (burl-support, C1). A rewrite keeps its row,
    # so its hash changes in place, and a rewrite with the same hash
    # changes nothing a refresh would show. Each hash's first 8 bytes stand
    # for it, which halves the read: 0.2 ms against 0.35 ms for every
    # hash in full, over 590 rows of burl.burl (sqlite3, 2026-10-30).
    # The rows carry no note ids, which is safe only because no two notes
    # share a hash: each note's hash serializes its own stable id first
    # (`Merkle.serialize_note`, merkle.cr). Were that to change, two notes
    # swapping hashes would leave this unchanged, and the ids would have
    # to join the digest.
    # Raises on a read that fails, so a caller never takes a failed read
    # for an unchanged one.
    def clock : String
      @db.query_one(<<-SQL, @device, @device, KEY, as: String)
        SELECT (SELECT count(*) || ' ' || ifnull(group_concat(hex(substr(seen_hash, 1, 8)), ''), '')
                  FROM (SELECT seen_hash FROM note_seen WHERE device = ? ORDER BY rowid))
          || '|' || ifnull((SELECT switch FROM note_seen_baseline WHERE device = ?), '')
          || '|' || ifnull((SELECT value || ' ' || updated_at || ' ' || device
                              FROM file_settings WHERE key = ?), '')
        SQL
    end

    # Turns the switch on for this file, and records every note as seen,
    # now, on this machine (Paul, 2026-10-14, Q6 (b)): every change after
    # this moment shows here. Rows from an earlier time it was on are
    # replaced, since "now" is the baseline Paul chose. Another machine has
    # no rows under its own id, and starts from its own first look.
    #
    # One transaction, the setting and the snapshot together (burl-fb's
    # ruling on burl-ff's F1). They were two, and the comment here said a
    # crash between them "degrades to no marks": false on a machine that
    # had the switch on before, whose old rows then mark every change
    # since that earlier look (measured).
    def enable! : Nil
      WriteTransaction.open(@db) do |conn|
        FileSettings.new(@db, Merkle.new(@db)).set!(KEY, "true", on: conn)
        snapshot!(conn)
      end
    end

    # A switch that arrived on rather than being turned on here -- by a
    # drain, an import, a checkout -- is adopted as Q6 (b) adopts one turned
    # on here: every note recorded as seen, now (Paul's Q11 (b)). Without
    # this, the rows from an earlier time this machine had it on marked
    # every change since that look, though nothing was recorded while off
    # (burl-ff's F1, measured). Which switch-on the rows belong to is
    # `note_seen_baseline`'s, compared for equality with the setting's row
    # as it is now -- never ordered, so neither machine's clock decides it
    # (burl-fb). True when it took a snapshot. The refresh calls it before
    # it asks for any change.
    def adopt! : Bool
      return false unless enabled?
      return false if adopted?(@db)
      WriteTransaction.open(@db) do |conn|
        # Asked again inside the write: the answer outside it was a read.
        next false if switch_on(conn).nil? || adopted?(conn)
        snapshot!(conn)
        true
      end
    end

    # The setting's row while it is on, as one string: when and by which
    # device it was written. A switch-on elsewhere writes another.
    #
    # Equality holds only while every writer leaves an unchanged row's
    # stamps alone (burl-ff). Today nothing drains or imports
    # `file_settings`; a whole-file copy carries the row verbatim. A future
    # drain must not re-stamp a row whose value it keeps, and
    # `Checkout.restore_settings`, which re-stamps every row, would re-baseline
    # every note on a revert -- unreachable while `revert_to!` has no caller.
    private def switch_on(session : DB::Database | DB::Connection) : String?
      session.query_one?(<<-SQL, KEY, as: String)
        SELECT updated_at || ' ' || device FROM file_settings WHERE key = ? AND value = 'true'
        SQL
    end

    private def adopted?(session : DB::Database | DB::Connection) : Bool
      recorded = session.query_one?("SELECT switch FROM note_seen_baseline WHERE device = ?", @device, as: String)
      !recorded.nil? && recorded == switch_on(session)
    end

    # REVIEW 1135 item 4's first run, once per device: every note this
    # device has no row for is recorded as seen, now, as switch-on records
    # every note, and the mark goes down. From then on a note with no row
    # is new. True when it ran.
    #
    # Rows are only ever added, never moved. An older build's switch-on
    # drops the mark with every other row, so this can run again after
    # it; by then the rows it finds are looks made since, and moving one
    # would hide a change (burl-coordinator's condition on the mark).
    def catch_up! : Bool
      return false if !enabled? || !adopted?(@db) || caught_up?(@db)
      WriteTransaction.open(@db) do |conn|
        next false if !adopted?(conn) || caught_up?(conn)
        Merkle.settle(conn)
        conn.exec(<<-SQL, @device, @device)
          INSERT INTO note_seen (note_stable_id, device, seen_hash)
          SELECT n.stable_id, ?, h.hash FROM notes n JOIN note_hashes h ON h.note_id = n.id
          WHERE NOT EXISTS (SELECT 1 FROM note_seen s WHERE s.note_stable_id = n.stable_id AND s.device = ?)
          SQL
        put_catch_up_mark!(conn)
        true
      end
    end

    private def caught_up?(session : DB::Database | DB::Connection) : Bool
      !session.query_one?("SELECT 1 FROM note_seen WHERE note_stable_id = ? AND device = ?",
        CATCH_UP_MARK, @device, as: Int64).nil?
    end

    # The mark's hash is empty: no note hashes to it, so `#clock` reads it
    # as one more row and nothing diffs against it.
    private def put_catch_up_mark!(conn : DB::Connection) : Nil
      conn.exec(<<-SQL, CATCH_UP_MARK, @device)
        INSERT INTO note_seen (note_stable_id, device, seen_hash) VALUES (?, ?, x'')
        ON CONFLICT(note_stable_id, device) DO NOTHING
        SQL
    end

    # Every note recorded as seen, now, on this machine, and the switch-on
    # that baseline belongs to. Rows are replaced, not merged: a note with
    # no hash row yet would otherwise keep a row from an earlier time
    # (burl-ff's edge, read on 56b1b075). A snapshot covers every note, so
    # it is item 4's catch-up too, and puts its mark down.
    private def snapshot!(conn : DB::Connection) : Nil
      Merkle.settle(conn)
      conn.exec("DELETE FROM note_seen WHERE device = ?", @device)
      conn.exec(<<-SQL, @device)
        INSERT INTO note_seen (note_stable_id, device, seen_hash)
        SELECT n.stable_id, ?, h.hash FROM notes n JOIN note_hashes h ON h.note_id = n.id
        SQL
      put_catch_up_mark!(conn)
      switch = switch_on(conn) || return
      conn.exec(<<-SQL, @device, switch)
        INSERT INTO note_seen_baseline (device, switch) VALUES (?, ?)
        ON CONFLICT(device) DO UPDATE SET switch = excluded.switch
        SQL
    end

    # Turns the switch off. The rows stay, so turning it on again (which
    # re-records every note) starts from now, as switching on always does.
    def disable! : Nil
      FileSettings.new(@db, Merkle.new(@db)).set!(KEY, "false")
    end

    # Records that this machine has looked at the note as it is now: the
    # selection is leaving it (Q1). Only while the switch is on; true when
    # a row was written.
    def mark!(note_id : Int64) : Bool
      return false unless enabled?
      note, hash = @notes.find_with_hash(note_id) || return false
      hash || return false
      WriteTransaction.open(@db) do |conn|
        conn.exec(<<-SQL, note.stable_id, @device, Merkle.bin(hash))
          INSERT INTO note_seen (note_stable_id, device, seen_hash)
          VALUES (?, ?, ?)
          ON CONFLICT(note_stable_id, device)
            DO UPDATE SET seen_hash = excluded.seen_hash,
                          seen_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now')
          SQL
      end
      true
    end

    # This machine's stored mark for the note, raw, or nil for none: what
    # Clear all keeps aside so its undo can put the mark back exactly,
    # absence included (REVIEW 1522 S4).
    def raw_mark(note_stable_id : String) : Bytes?
      @db.query_one?("SELECT seen_hash FROM note_seen WHERE note_stable_id = ? AND device = ?",
        note_stable_id, @device, as: Bytes)
    end

    # Puts marks `#raw_mark` read back, on `conn`, inside the caller's one
    # write: the row as it was, or no row.
    def restore_marks_on(conn : DB::Connection, marks : Array({String, Bytes?})) : Nil
      marks.each do |(stable_id, mark)|
        if mark
          conn.exec(<<-SQL, stable_id, @device, mark)
            INSERT INTO note_seen (note_stable_id, device, seen_hash) VALUES (?, ?, ?)
            ON CONFLICT(note_stable_id, device) DO UPDATE SET seen_hash = excluded.seen_hash
            SQL
        else
          conn.exec("DELETE FROM note_seen WHERE note_stable_id = ? AND device = ?", stable_id, @device)
        end
      end
    end

    # `#mark!` on `conn`, inside the caller's one write: the note as it is
    # now, `hash` being its hash, read before the write opened.
    def mark_on(conn : DB::Connection, note_stable_id : String, hash : String) : Nil
      conn.exec(<<-SQL, note_stable_id, @device, Merkle.bin(hash))
        INSERT INTO note_seen (note_stable_id, device, seen_hash)
        VALUES (?, ?, ?)
        ON CONFLICT(note_stable_id, device)
          DO UPDATE SET seen_hash = excluded.seen_hash,
                        seen_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now')
        SQL
    end

    # The hash this machine last looked at for the note, or nil. Nil for
    # the catch-up mark too, which is not a note.
    def seen_hash(note_stable_id : String) : String?
      return nil if note_stable_id == CATCH_UP_MARK
      Merkle.hex?(@db.query_one?(
        "SELECT seen_hash FROM note_seen WHERE note_stable_id = ? AND device = ?",
        note_stable_id, @device, as: Bytes))
    end

    # The lines that differ from what this machine last looked at, in the
    # note's current order with each removal after the line it now follows.
    # **nil means draw no marks**, for one of four reasons: the switch is
    # off; this device has not adopted the switch-on now in force (§5) --
    # an `#adopt!` refused because the file is held elsewhere, newer, or
    # busy, which the next refresh retries (burl-ff's N1, burl-fb's ruling:
    # the rows then belong to an earlier look, and no marks is the safe
    # failure); there is no baseline yet, on a device that has not caught
    # up with item 4 (`#catch_up!`); or the version last looked at has
    # been freed by a compaction (§7). An empty array means the note is as
    # you left it. A note with no row, once caught up, was created since
    # you looked: every line is added (REVIEW 1135 item 4).
    def changes(note_id : Int64) : Array(Change)?
      return nil unless enabled? && adopted?(@db)
      note, hash = @notes.find_with_hash(note_id) || return nil
      base_hash = baseline_for(note.stable_id)
      return (caught_up?(@db) ? diff_between(note_id, hash, NEW) : nil) unless base_hash
      return [] of Change if hash == base_hash
      diff_between(note_id, hash, base_hash)
    end

    # A new note's lines, every one added. A note whose lines are all
    # blank (an empty body is one blank line) has nothing to read, so it
    # is as you left it rather than an update.
    private def added_whole(blocks : Array(Blocks::Block)) : Array(Change)
      return [] of Change if blocks.all? { |block| block.text.blank? }
      Seen.diff([] of Blocks::Block, blocks)
    end

    # The "looked-at version" of a note created since you looked: none,
    # so every line it has is added. Never a content hash, which is hex,
    # so it keys the memo apart from every real version.
    private NEW = ""

    # The diff of the note against one old version of it, through the memo
    # when there is one and the note has a hash to key it by.
    private def diff_between(note_id : Int64, hash : String?, base_hash : String) : Array(Change)?
      memo = @memo
      return diff_now(note_id, base_hash) unless memo && hash
      memo.fetch({note_id, hash, base_hash}) { diff_now(note_id, base_hash) }
    end

    private def diff_now(note_id : Int64, base_hash : String) : Array(Change)?
      return added_whole(@notes.blocks.of(note_id)) if base_hash == NEW
      base = begin
        @notes.blocks_at(note_id, base_hash)
      rescue Notes::BaseMismatch
        nil
      end
      return nil unless base
      Seen.diff(base, @notes.blocks.of(note_id))
    end

    # Whether the note has lines that differ from what this machine last
    # looked at: the tree's bold title. By line, so a rename alone is not
    # a change (ADR-0053, Consequences).
    def unseen?(note_id : Int64) : Bool
      changes(note_id).try { |found| !found.empty? } || false
    end

    # Every note with lines that differ from what this machine last
    # looked at: the set the tree draws bold (F1 option b). Empty while
    # the switch is off.
    #
    # One query narrows it to notes whose hash moved since their row was
    # written, which with Q6 (b)'s snapshot is only what changed after
    # switch-on; each of those is then diffed, because a rename moves the
    # hash and changes no line (`#unseen?`). A note with no row is a
    # candidate once this device has caught up (REVIEW 1135 item 4): it
    # was created since you looked. Before that it has no baseline
    # (ADR-0053 §5), and is not.
    def unseen_ids : Array(Int64)
      Merkle.settle(@db)
      return [] of Int64 unless enabled? && adopted?(@db)
      moved = @db.query_all(<<-SQL, @device, as: {Int64, Bytes, Bytes})
        SELECT n.id, h.hash, s.seen_hash FROM notes n
        JOIN note_hashes h ON h.note_id = n.id
        JOIN note_seen s ON s.note_stable_id = n.stable_id AND s.device = ?
        WHERE s.seen_hash != h.hash
        SQL
      # The two hashes come with the id, so a memoised note costs no query.
      found = moved.compact_map do |(id, hash, seen)|
        changed = diff_between(id, Merkle.hex(hash), Merkle.hex(seen))
        id if changed && !changed.empty?
      end
      return found unless caught_up?(@db)
      created = @db.query_all(<<-SQL, @device, as: {Int64, Bytes})
        SELECT n.id, h.hash FROM notes n
        JOIN note_hashes h ON h.note_id = n.id
        WHERE NOT EXISTS (SELECT 1 FROM note_seen s WHERE s.note_stable_id = n.stable_id AND s.device = ?)
        SQL
      # A new note with no line has nothing to call added.
      found + created.compact_map do |(id, hash)|
        changed = diff_between(id, Merkle.hex(hash), NEW)
        id if changed && !changed.empty?
      end
    end

    # ADR-0053 §5: the version to diff against. Q6 (b) puts a row under
    # this device for every note at switch-on (`#enable!`, or `#adopt!` for
    # one that arrived on, Q11 (b)). A note with no row was created since;
    # `#changes` and `#unseen_ids` decide what that means (item 4).
    private def baseline_for(note_stable_id : String) : String?
      seen_hash(note_stable_id)
    end

    # The diff: by line identity first (ADR-0053 §4), and by text where
    # identity cannot say.
    #
    # A line whose id is in both versions is the same line, changed if its
    # text moved. Those lines are the anchors, and between two of them sit
    # the lines whose ids are in one version only: the base's filed after
    # the anchor before them in the base, the current note's after the
    # anchor before them now, so a gap is "what sat after this line, then
    # and now".
    #
    # Inside a gap the lines are matched by TEXT, and a line matched by
    # text is unchanged. A whole-body writer (`Notes#set_body`, an agent's
    # `burl_note_set_body`) re-mints every id, and pairing re-minted lines
    # by position alone read one line inserted at the top as every line
    # below it changed (burl-ff, measured 2026-10-14; the fallback is
    # burl-fb's ruling). What is left between two text matches is paired by
    # slot -- `Blocks#merge_buffer`'s successor rule, so a removal and an
    # addition in the same place still read as one line changed -- and the
    # rest are added or removed. Each removal is reported after the current
    # line it now follows, nil at the top.
    def self.diff(base : Array(Blocks::Block), current : Array(Blocks::Block)) : Array(Change)
      base_ids = base.map(&.stable_id).to_set
      current_ids = current.map(&.stable_id).to_set
      base_text = base.to_h { |block| {block.stable_id, block.text} }

      was_after = {} of String? => Array(Blocks::Block)
      anchor = nil.as(String?)
      base.each do |block|
        if current_ids.includes?(block.stable_id)
          anchor = block.stable_id
        else
          (was_after[anchor] ||= [] of Blocks::Block) << block
        end
      end

      found = [] of Change
      now = [] of Blocks::Block
      anchor = nil
      current.each do |line|
        if base_ids.includes?(line.stable_id)
          diff_gap(was_after[anchor]? || [] of Blocks::Block, now, anchor, found)
          now = [] of Blocks::Block
          anchor = line.stable_id
          found << Change.new(Kind::Changed, line.stable_id, line.text, before: base_text[line.stable_id]) if base_text[line.stable_id] != line.text
        else
          now << line
        end
      end
      diff_gap(was_after[anchor]? || [] of Blocks::Block, now, anchor, found)
      found
    end

    # One gap, appended to `found` in the current note's order: the text
    # matches split it into runs, and each run is paired by slot.
    private def self.diff_gap(was : Array(Blocks::Block), now : Array(Blocks::Block),
                              anchor : String?, found : Array(Change)) : Nil
      return if was.empty? && now.empty?
      after = anchor
      i = j = 0
      (text_matches(was.map(&.text), now.map(&.text)) + [{was.size, now.size}]).each do |(match_i, match_j)|
        (0...{match_i - i, match_j - j}.max).each do |k|
          old_line = was[i + k] if i + k < match_i
          new_line = now[j + k] if j + k < match_j
          if new_line
            found << Change.new(old_line ? Kind::Changed : Kind::Added, new_line.stable_id, new_line.text,
              before: old_line.try(&.text))
            after = new_line.stable_id
          elsif old_line
            found << Change.new(Kind::Removed, old_line.stable_id, old_line.text, after)
          end
        end
        after = now[match_j].stable_id if match_j < now.size
        i, j = match_i + 1, match_j + 1
      end
    end

    # Index pairs of lines with equal text, increasing in both, and as many
    # as there can be: a longest common subsequence.
    #
    # **Myers' O(ND) diff, with no size cap** (burl-ff measured, burl-fb
    # ruled). This was a table LCS capped at 250,000 cells, past which a
    # gap was paired by slot. A long note rewritten whole with one line
    # added at each end leaves a gap the common ends cannot shrink, and at
    # 600 lines that read as 602 changes. Myers costs time in proportion to
    # how many lines differ, D, not to the size of the note, so a few edits
    # anywhere in a long note are cheap; it is linear in memory.
    #
    # Public for its spec, which holds it to a brute-force LCS's length.
    def self.text_matches(a : Array(String), b : Array(String)) : Array({Int32, Int32})
      found = [] of {Int32, Int32}
      myers(a, b, 0, a.size, 0, b.size, found)
      found
    end

    # `a[a0...a1]` against `b[b0...b1]`, its pairs appended in order: the
    # common ends taken off, the rest split at its middle snake and each
    # half done the same way. diff-match-patch's `diff_main`/`diff_bisect`,
    # transcribed for arrays of lines.
    private def self.myers(a : Array(String), b : Array(String), a0 : Int32, a1 : Int32,
                           b0 : Int32, b1 : Int32, found : Array({Int32, Int32})) : Nil
      while a0 < a1 && b0 < b1 && a[a0] == b[b0]
        found << {a0, b0}
        a0 += 1
        b0 += 1
      end
      tail = 0
      while a0 < a1 - tail && b0 < b1 - tail && a[a1 - 1 - tail] == b[b1 - 1 - tail]
        tail += 1
      end
      a1 -= tail
      b1 -= tail
      if a0 < a1 && b0 < b1 && (split = bisect(a, b, a0, a1, b0, b1))
        x, y = split
        myers(a, b, a0, x, b0, y, found)
        myers(a, b, x, a1, y, b1, found)
      end
      tail.times { |k| found << {a1 + k, b1 + k} }
    end

    # Where the forward and backward searches meet (the middle snake), as
    # a split point in `a` and `b`; nil when the two have no line in
    # common.
    private def self.bisect(a : Array(String), b : Array(String), a0 : Int32, a1 : Int32,
                            b0 : Int32, b1 : Int32) : {Int32, Int32}?
      Bisect.new(a, b, a0, a1, b0, b1).run
    end

    # `diff_bisect`'s state and its two passes, with its windowed `k`
    # bounds: `v1`/`v2` hold the furthest x reached on each diagonal going
    # forward and backward.
    private class Bisect
      @n : Int32
      @m : Int32
      @max_d : Int32
      @size : Int32
      @v1 : Array(Int32)
      @v2 : Array(Int32)
      @delta : Int32
      @front : Bool
      @k1start = 0
      @k1end = 0
      @k2start = 0
      @k2end = 0

      def initialize(@a : Array(String), @b : Array(String), @a0 : Int32, @a1 : Int32,
                     @b0 : Int32, @b1 : Int32)
        @n = @a1 - @a0
        @m = @b1 - @b0
        @max_d = (@n + @m + 1) // 2
        # Two more than diff-match-patch's `2 * max_d`: its `diff_main` never
        # bisects a pair this small (it answers one-line and empty cases
        # first), and `max_d + 1` is past the end when `max_d` is 1. The
        # extra slots start at -1, as the rest do, so no comparison changes.
        @size = 2 * @max_d + 2
        @v1 = Array(Int32).new(@size, -1)
        @v2 = Array(Int32).new(@size, -1)
        @v1[@max_d + 1] = 0
        @v2[@max_d + 1] = 0
        @delta = @n - @m
        @front = @delta.odd?
      end

      def run : {Int32, Int32}?
        @max_d.times do |d|
          if found = forward(d)
            return found
          end
          if found = backward(d)
            return found
          end
        end
        nil
      end

      private def forward(d : Int32) : {Int32, Int32}?
        k1 = -d + @k1start
        while k1 <= d - @k1end
          i1 = @max_d + k1
          x1 = k1 == -d || (k1 != d && @v1[i1 - 1] < @v1[i1 + 1]) ? @v1[i1 + 1] : @v1[i1 - 1] + 1
          y1 = x1 - k1
          while x1 < @n && y1 < @m && @a[@a0 + x1] == @b[@b0 + y1]
            x1 += 1
            y1 += 1
          end
          @v1[i1] = x1
          if x1 > @n
            @k1end += 2
          elsif y1 > @m
            @k1start += 2
          elsif @front
            i2 = @max_d + @delta - k1
            if i2 >= 0 && i2 < @size && @v2[i2] != -1 && x1 >= @n - @v2[i2]
              return {@a0 + x1, @b0 + y1}
            end
          end
          k1 += 2
        end
        nil
      end

      private def backward(d : Int32) : {Int32, Int32}?
        k2 = -d + @k2start
        while k2 <= d - @k2end
          i2 = @max_d + k2
          x2 = k2 == -d || (k2 != d && @v2[i2 - 1] < @v2[i2 + 1]) ? @v2[i2 + 1] : @v2[i2 - 1] + 1
          y2 = x2 - k2
          while x2 < @n && y2 < @m && @a[@a1 - 1 - x2] == @b[@b1 - 1 - y2]
            x2 += 1
            y2 += 1
          end
          @v2[i2] = x2
          if x2 > @n
            @k2end += 2
          elsif y2 > @m
            @k2start += 2
          elsif !@front
            i1 = @max_d + @delta - k2
            if i1 >= 0 && i1 < @size && @v1[i1] != -1
              x1 = @v1[i1]
              y1 = @max_d + x1 - i1
              return {@a0 + x1, @b0 + y1} if x1 >= @n - x2
            end
          end
          k2 += 2
        end
        nil
      end
    end
  end
end
