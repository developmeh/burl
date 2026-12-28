require "./terminal_text"

module Burl
  # Who wrote each guidance text, and whether a signature puts it in force
  # without a press (plan 411, REVIEW 2187, GUIDE-SIGN).
  #
  # Every guidance save from a handle with a writer leaves one
  # `guidance_writes` row naming the text's hash, as `Attribution` does for
  # a body's lines. A person's save from the app or the CLI is signed by
  # this machine's root once identity is on for the file, and an agent
  # started with `--as` signs with its alias key. Anything else, an agent
  # with no `--as` say, is recorded unsigned, so the accept bar can still
  # name it ("burl-mcp on lenovo changed ...").
  #
  # Guidance is in force without a press when its exact text carries a
  # signature that verifies and whose key counts here (Paul, REVIEW 2187
  # item 2): this machine's root, a machine linked with it, a person
  # trusted at `trusted`, or an agent alias ticked at `guidance`. A press
  # still works as it always did (`Guidance#accepted?`).
  #
  # **The latest signed write is the one in force, by a count, never a
  # clock** (format v45; Paul, REVIEW 2559 item 7). Each signed row carries
  # a `counter` one above the highest this machine reads for the note when
  # it is written, and the counter is in what the key signs. Of the rows
  # that count, only those at the highest counter can put a text in force,
  # and only when they all name the text the note holds now. So a text a
  # key signed earlier is not in force again because somebody saved it
  # again, and two machines that each changed the text while apart put
  # neither in force: it waits for a press, as a merged text does. The
  # answer is read from the set of rows, so every copy holding the same
  # rows agrees, whichever arrived first.
  #
  # A row signed before v45 has counter 0 and no place in that order. While
  # a note has no counted row, any counter-0 row for its text that counts
  # puts it in force, as before v45, so guidance in force at the update
  # stays in force until the note's guidance is next signed.
  #
  # Removing a note's guidance is a write like any other (Paul, REVIEW
  # 2561): its row names `REMOVED` in place of a text's hash.
  #
  # An unsigned row never puts anything in force; it only names who
  # changed it.
  module GuidanceWrites
    # The first field of what a row with counter 0 signs.
    TAG = "burl guidance v1"
    # The first field of what a row with a counter of 1 or more signs.
    TAG_COUNTED = "burl guidance v2"

    # What a removal's row holds where a save's holds the text's hash. A
    # guidance object's bytes begin with its own tag, so no text hashes to
    # this.
    REMOVED = OpenSSL::Digest.new("SHA256").update("burl guidance removed v1").final.hexstring

    # A signature that puts a text in force: who signed, as the bar and
    # `burl_guidance_read` name them, and why the key counts here.
    record Signed, name : String, fingerprint : String, how : String

    # This machine's own press for a note, as `.in_force` and `.removal`
    # read it: the hash it named, and the note's highest counter when it
    # was made, nil for a press from before v45.
    record Press, hash : String, at_counter : Int64?

    # What a row with counter 0 signs: the note, the text's hash and the
    # row's other columns but the time, as SSH wire strings.
    def self.statement(note_stable_id : String, guidance_hash : Bytes, author : String,
                       client : String, host : String, fingerprint : String) : Bytes
      SshAgent::Writer.build do |w|
        w.string(TAG)
        w.string(note_stable_id)
        w.string(guidance_hash)
        w.string(author)
        w.string(client)
        w.string(host)
        w.string(fingerprint)
      end
    end

    # What a row with a counter signs: the notebook (`notebook_identity`'s
    # id, as a trust record carries it), then the note, the hash, the
    # counter as decimal text and the row's other columns but the time. A
    # fork carries home's notebook id, so its rows verify at home.
    def self.statement(notebook : String, note_stable_id : String, guidance_hash : Bytes, counter : Int64,
                       author : String, client : String, host : String, fingerprint : String) : Bytes
      SshAgent::Writer.build do |w|
        w.string(TAG_COUNTED)
        w.string(notebook)
        w.string(note_stable_id)
        w.string(guidance_hash)
        w.string(counter.to_s)
        w.string(author)
        w.string(client)
        w.string(host)
        w.string(fingerprint)
      end
    end

    # Records `writer` as having written the guidance text `guidance_hash`
    # (hex, or `REMOVED`) of note `note_stable_id`, on the save's own
    # connection so the row commits or rolls back with the lines. A refused
    # signature raises `Identity::SignRefused` here, inside the window, and
    # nothing is saved, as `Attribution.record_lines!` does.
    #
    # A signed row takes the next counter for the note. A file with no
    # notebook id cannot be named in what a key signs, so its row is
    # unsigned.
    def self.record!(conn : DB::Connection, writer : Attribution::Writer, note_stable_id : String,
                     guidance_hash : String) : Nil
      hash = Merkle.bin(guidance_hash)
      notebook = Identity::Link.notebook_of(conn)
      if notebook && (root = Attribution.signing_root(conn, writer))
        counter = next_counter(conn, note_stable_id)
        signature = sign(Attribution.device_signer || Attribution.identity.not_nil!.signer(root),
          statement(notebook, note_stable_id, hash, counter, root.name, writer.client, writer.host, root.fingerprint))
        Identity.record_root!(conn, root)
        insert!(conn, note_stable_id, hash, root.name, writer, root.fingerprint, signature, counter)
      elsif notebook && writer.aliased && (store = Attribution.identity) &&
            (signer = Attribution.alias_signer(conn, store, writer))
        fingerprint = signer.root.fingerprint
        counter = next_counter(conn, note_stable_id)
        signature = sign(signer, statement(notebook, note_stable_id, hash, counter, writer.author, writer.client,
          writer.host, fingerprint))
        insert!(conn, note_stable_id, hash, writer.author, writer, fingerprint, signature, counter)
      else
        # Unsigned is the columns' defaults: an empty `Bytes` would bind
        # as NULL, which the table refuses.
        conn.exec(<<-SQL, note_stable_id, hash, writer.author, writer.client, writer.host)
          INSERT OR IGNORE INTO guidance_writes (note_stable_id, guidance_hash, author, client, host)
          VALUES (?, ?, ?, ?, ?)
          SQL
      end
    end

    private def self.sign(signer : Identity::Signs, bytes : Bytes) : Bytes
      signer.sign(bytes)
    rescue ex : Identity::SignRefused
      TerminalText::ERROR.puts "burl: not saved: #{ex.message}"
      raise ex
    end

    private def self.insert!(conn : DB::Connection, note_stable_id : String, hash : Bytes, author : String,
                             writer : Attribution::Writer, fingerprint : String, signature : Bytes,
                             counter : Int64) : Nil
      conn.exec(<<-SQL, note_stable_id, hash, author, writer.client, writer.host, fingerprint, signature, counter)
        INSERT OR IGNORE INTO guidance_writes
          (note_stable_id, guidance_hash, author, client, host, key_fingerprint, signature, counter)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?)
        SQL
    end

    # The counter a new signed row takes: one above the note's highest. A
    # signer chooses its own counter, so the highest can be the largest
    # Int64; the new row then takes that value too, and two rows at the
    # highest counter that name different texts put neither in force.
    private def self.next_counter(db : DB::Database | DB::Connection, note_stable_id : String) : Int64
      highest = top_counter(db, note_stable_id)
      highest == Int64::MAX ? highest : highest + 1
    end

    # One signed row this machine reads: it verifies, and its key counts
    # here (`how`, one of `HOW`) or counted before and no longer does (nil).
    private record Read, hash : String, counter : Int64, name : String, fingerprint : String, how : String?

    # The note's highest counter among the rows this machine reads, 0 when
    # none is counted. A press records it (`Guidance#accept!`).
    def self.top_counter(db : DB::Database | DB::Connection, note_stable_id : String) : Int64
      reads(db, note_stable_id).max_of?(&.counter) || 0_i64
    end

    # The signature that puts this exact text in force here, or nil. Of
    # several, this machine's own first, then a linked machine, a trusted
    # person, a ticked agent; the earliest row within each.
    #
    # `press` is this machine's press for the note, if it made one. A press
    # is this machine's own word, so one made when the note's highest
    # counter was what it is now, for another text, is later than every
    # signature here: no signature puts a text in force over it.
    def self.in_force(db : DB::Database | DB::Connection, note_stable_id : String,
                      guidance_hash : String, press : Press? = nil) : Signed?
      rows = reads(db, note_stable_id)
      top = rows.max_of?(&.counter) || return nil
      return nil if pressed_since?(press, top, guidance_hash) # rule:guidancepressorder
      found = if top > 0
                at_top = rows.select { |row| row.counter == top }
                # Every row at the top, or none: rule:guidancetop
                return nil unless at_top.all? { |row| row.hash == guidance_hash && row.how }
                at_top
              else
                rows.select { |row| row.hash == guidance_hash && row.how }
              end
      found.min_by? { |row| HOW.index!(row.how.not_nil!) }.try do |row|
        Signed.new(row.name, row.fingerprint, row.how.not_nil!)
      end
    end

    # The text last in force for a note on this machine, whatever the note
    # holds now, or nil when that cannot be told (note 2912, GUIDANCESYNC).
    #
    # The later of two writes decides alone: this machine's press, or the
    # signed write at the highest counter, when every write there names one
    # text and its key counts. Neither falls back to the text before it, so
    # ending a key does not bring an older text back (Paul, REVIEW 2559 item
    # 3). A change by a key that never counted here is not among `.reads`,
    # so it is skipped, as an unsigned one is.
    def self.last_in_force(db : DB::Database | DB::Connection, note_stable_id : String, press : Press?) : String?
      rows = reads(db, note_stable_id)
      top = rows.max_of?(&.counter) || 0_i64
      pressed_at = press.try(&.at_counter)
      if pressed_at ? pressed_at >= top : rows.empty? # rule:lastpress
        return press.try { |p| p.hash unless p.hash == REMOVED }
      end
      if top > 0
        at_top = rows.select { |row| row.counter == top }
        return nil unless at_top.all?(&.how) # rule:lastended
        hashes = at_top.map(&.hash).uniq!
      else
        # Nothing here has a place in the order, so only one name is enough.
        hashes = rows.select(&.how).map(&.hash)
        press.try { |p| hashes << p.hash }
        hashes.uniq!
      end
      hashes.first if hashes.size == 1 && hashes.first != REMOVED # rule:lasttie
    end

    HOW = {"yours", "linked", "trusted", "ticked"}

    # The signer of this exact text whose key counts here now, or nil:
    # this machine's own first, then a linked machine, a trusted person, a
    # ticked agent; the earliest row within each. It says who wrote a text
    # and nothing about whether the text is in force (`.in_force`).
    def self.signer(db : DB::Database | DB::Connection, note_stable_id : String,
                    guidance_hash : String) : Signed?
      found = reads(db, note_stable_id).select { |row| row.hash == guidance_hash && row.how }
      found.min_by? { |row| HOW.index!(row.how.not_nil!) }.try do |row|
        Signed.new(row.name, row.fingerprint, row.how.not_nil!)
      end
    end

    # A removal that is waiting for a press: the text that was in force
    # here and is gone (nil when this machine cannot say which), and the
    # counter Accept removal records.
    record Removal, last_hash : String?, top : Int64

    # For a note that holds no guidance lines: whether a removal is waiting
    # for this machine's press (Paul, REVIEW 2561), or nil when nothing
    # waits. Nothing waits when no text was in force here, when a key that
    # counts signed the removal and nothing came after it, or when this
    # machine pressed Accept removal and nothing came after that.
    def self.removal(db : DB::Database | DB::Connection, note_stable_id : String, press : Press?) : Removal?
      rows = reads(db, note_stable_id)
      top = rows.max_of?(&.counter) || 0_i64
      # This machine's press is the latest word here.
      if press && (at = press.at_counter) && at >= top
        return press.hash == REMOVED ? nil : Removal.new(press.hash, top)
      end
      at_top = rows.select { |row| row.counter == top }
      if at_top.empty?
        # No signature is read here: only a press can have held a text.
        return press && press.hash != REMOVED ? Removal.new(press.hash, top) : nil
      end
      return nil if top > 0 && at_top.all? { |row| row.hash == REMOVED && row.how } # rule:guidanceremovalsigned
      # The text a key that counts signed last, by counter, then by arrival.
      last = rows.select { |row| row.hash != REMOVED && row.how }.reverse!.max_by?(&.counter)
      Removal.new(last.try(&.hash) || press.try { |p| p.hash unless p.hash == REMOVED }, top)
    end

    private def self.pressed_since?(press : Press?, top : Int64, guidance_hash : String) : Bool
      return false unless press && (at = press.at_counter)
      at >= top && press.hash != guidance_hash
    end

    # Who wrote a guidance text, and whether a signature that verifies says
    # so. An unsigned name is whatever the row holds.
    # `fingerprint` is the key whose signature verified, nil for an unsigned
    # writer: what a caller asks a trust level of (`Identity::Trust.level_of`).
    record Writer, name : String, signed : Bool, fingerprint : String? = nil

    # Who wrote this exact text (or removed the guidance, for `REMOVED`):
    # the latest signed writer whose signature verifies, else the latest
    # unsigned writer as recorded, or nil when nobody is recorded (a
    # drain's merge, or a save by a build before v40). A signature that
    # does not verify names nobody. An unsigned name is only a claim, so it
    # is shown to a person and never counted.
    #
    # The name is drawn as a machine's name is (`Identity::Link.display_name`),
    # and "latest" is the order rows reached this file. The author alone, as
    # the accept bar words it ("burl-44 changed ..."); `signed_by` adds an
    # agent's machine.
    def self.writer(db : DB::Database | DB::Connection, note_stable_id : String,
                    guidance_hash : String) : Writer?
      notebook = Identity::Link.notebook_of(db)
      rows = db.query_all(<<-SQL, note_stable_id, Merkle.bin(guidance_hash), as: {Bytes, Int64, String, String, String, String, Bytes})
        SELECT guidance_hash, counter, author, client, host, key_fingerprint, signature FROM guidance_writes
         WHERE note_stable_id = ? AND guidance_hash = ? ORDER BY rowid DESC
        SQL
      signed = rows.find { |row| !row[5].empty? && verified?(db, notebook, note_stable_id, row) }
      chosen = signed || rows.find { |row| row[5].empty? }
      chosen.try { |row| Writer.new(Identity::Link.display_name(row[2]), !signed.nil?, signed.try(&.[5])) }
    end

    # An agent is named with its machine, "burl-coordinator (lenovo)"; a
    # person by their machine's name, which is the author already. An
    # unsigned agent's author already names its machine ("burl-mcp on
    # lenovo").
    private def self.display(author : String, client : String, host : String) : String
      return author unless client == "mcp"
      author.ends_with?(" on #{host}") ? author : "#{author} (#{host})"
    end

    # A row as read: hash, counter, author, client, host, fingerprint,
    # signature.
    alias Row = {Bytes, Int64, String, String, String, String, Bytes}

    # The note's signed rows this machine reads, in the order they were
    # written, then arrived: each verifies under the statement its counter
    # names, and its key counts here or counted before.
    #
    # A row whose key no longer counts (an ended machine that was linked
    # with this one, a person or an agent whose level was taken back) still
    # holds its place in the order and never puts its own text in force
    # (Paul, REVIEW 2559 item 3, as a trust record's). So ending a key does
    # not bring back the text an earlier row signed.
    private def self.reads(db : DB::Database | DB::Connection, note_stable_id : String) : Array(Read)
      found = [] of Read
      return found unless home = Attribution.home_root(db)
      # This machine's own key ended: nothing counts for it.
      return found if Identity::Link.revoked?(db, home.fingerprint)
      notebook = Identity::Link.notebook_of(db)
      rows = db.query_all(<<-SQL, note_stable_id, as: {Bytes, Int64, String, String, String, String, Bytes})
        SELECT guidance_hash, counter, author, client, host, key_fingerprint, signature FROM guidance_writes
         WHERE note_stable_id = ? AND key_fingerprint <> ''
         ORDER BY at, rowid
        SQL
      rows.each do |row|
        hash, counter, author, client, host, fingerprint, _ = row
        how = counts(db, home.fingerprint, fingerprint)
        next unless how || counted_before?(db, home.fingerprint, fingerprint) # rule:guidanceendedorder
        next unless verified?(db, notebook, note_stable_id, row)
        found << Read.new(hash.hexstring, counter, display(author, client, host), fingerprint, how)
      end
      found
    end

    # Why `fingerprint`'s signature counts as `home` reads this file, or
    # nil when it does not. An ended key counts for nothing, this machine's
    # own included (`Link.linked?` already leaves an ended machine out).
    private def self.counts(db : DB::Database | DB::Connection, home : String, fingerprint : String) : String?
      return nil if Identity::Link.revoked?(db, fingerprint) # rule:guidanceended
      return "yours" if fingerprint == home
      return "linked" if Identity::Link.linked?(db, home, fingerprint)
      case Identity::Trust.level_of(db, fingerprint, home)
      when "trusted"  then "trusted"
      when "guidance" then "ticked"
      end
    end

    # Whether `fingerprint`'s guidance counted for `home` at some point: a
    # machine both halves of whose link are still here, or a key some
    # record `home` reads put at `trusted` or `guidance`.
    private def self.counted_before?(db : DB::Database | DB::Connection, home : String, fingerprint : String) : Bool
      return true if Identity::Link.half?(db, home, fingerprint) && Identity::Link.half?(db, fingerprint, home)
      Identity::Trust.granted_before?(db, fingerprint, home)
    end

    # Whether `row`'s signature verifies under the one statement its
    # counter names: counter 0 the statement from before v45, any other the
    # counted one. Never the other, so a row cannot be moved between the
    # two, and a signed row that does not verify is not read as unsigned.
    private def self.verified?(db : DB::Database | DB::Connection, notebook : String?, note_stable_id : String,
                               row : Row) : Bool
      hash, counter, author, client, host, fingerprint, signature = row
      bytes = if counter == 0 # rule:guidancestatement
                statement(note_stable_id, hash, author, client, host, fingerprint)
              elsif notebook
                statement(notebook, note_stable_id, hash, counter, author, client, host, fingerprint)
              else
                return false
              end
      Identity.keys_for(db, fingerprint).any? { |key| Identity.verify?(key, bytes, signature) }
    end
  end
end
