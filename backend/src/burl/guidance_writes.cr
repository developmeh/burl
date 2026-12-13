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
  # A signature covers one hash, so a text a drain merged from two sides,
  # which nobody wrote, waits for a press. An unsigned row never puts
  # anything in force; it only names who changed it.
  module GuidanceWrites
    TAG = "burl guidance v1"

    # A signature that puts a text in force: who signed, as the bar and
    # `burl_guidance_read` name them, and why the key counts here.
    record Signed, name : String, fingerprint : String, how : String

    # What a signature covers: the note, the text's hash and the row's
    # other columns but the time, as SSH wire strings. No notebook id: a
    # fork is the same notebook's guidance, and its rows travel with it.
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

    # Records `writer` as having written the guidance text `guidance_hash`
    # (hex) of note `note_stable_id`, on the save's own connection so the
    # row commits or rolls back with the lines. A refused signature raises
    # `Identity::SignRefused` here, inside the window, and nothing is
    # saved, as `Attribution.record_lines!` does.
    def self.record!(conn : DB::Connection, writer : Attribution::Writer, note_stable_id : String,
                     guidance_hash : String) : Nil
      hash = Merkle.bin(guidance_hash)
      if root = Attribution.signing_root(conn, writer)
        signature = sign(Attribution.device_signer || Attribution.identity.not_nil!.signer(root),
          statement(note_stable_id, hash, root.name, writer.client, writer.host, root.fingerprint))
        Identity.record_root!(conn, root)
        insert!(conn, note_stable_id, hash, root.name, writer, root.fingerprint, signature)
      elsif writer.aliased && (store = Attribution.identity) &&
            (signer = Attribution.alias_signer(conn, store, writer))
        fingerprint = signer.root.fingerprint
        signature = sign(signer, statement(note_stable_id, hash, writer.author, writer.client, writer.host, fingerprint))
        insert!(conn, note_stable_id, hash, writer.author, writer, fingerprint, signature)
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
      STDERR.puts "burl: not saved: #{ex.message}"
      raise ex
    end

    private def self.insert!(conn : DB::Connection, note_stable_id : String, hash : Bytes, author : String,
                             writer : Attribution::Writer, fingerprint : String, signature : Bytes) : Nil
      conn.exec(<<-SQL, note_stable_id, hash, author, writer.client, writer.host, fingerprint, signature)
        INSERT OR IGNORE INTO guidance_writes
          (note_stable_id, guidance_hash, author, client, host, key_fingerprint, signature)
        VALUES (?, ?, ?, ?, ?, ?, ?)
        SQL
    end

    alias Row = {String, String, String, String, Bytes}

    # The signature that puts this exact text in force here, or nil. Of
    # several, this machine's own first, then a linked machine, a trusted
    # person, a ticked agent; the earliest row within each.
    def self.in_force(db : DB::Database | DB::Connection, note_stable_id : String,
                      guidance_hash : String) : Signed?
      return nil unless home = Attribution.home_root(db)
      found = signed_rows(db, note_stable_id, guidance_hash).compact_map do |(author, client, host, fingerprint, signature)|
        next unless how = counts(db, home.fingerprint, fingerprint)
        next unless verified?(db, note_stable_id, guidance_hash, author, client, host, fingerprint, signature)
        Signed.new(display(author, client, host), fingerprint, how)
      end
      found.min_by? { |signed| HOW.index!(signed.how) }
    end

    HOW = {"yours", "linked", "trusted", "ticked"}

    # Who wrote a guidance text, and whether a signature that verifies says
    # so. An unsigned name is whatever the row holds.
    record Writer, name : String, signed : Bool

    # Who wrote this exact text: the latest signed writer whose signature
    # verifies, else the latest unsigned writer as recorded, or nil when
    # nobody is recorded (a drain's merge, or a save by a build before
    # v40). A signature that does not verify names nobody. An unsigned name
    # is only a claim, so it is shown to a person and never counted.
    #
    # The name is drawn as a machine's name is (`Identity::Link.display_name`),
    # and "latest" is the order rows reached this file. The author alone, as
    # the accept bar words it ("burl-44 changed ..."); `signed_by` adds an
    # agent's machine.
    def self.writer(db : DB::Database | DB::Connection, note_stable_id : String,
                    guidance_hash : String) : Writer?
      rows = db.query_all(<<-SQL, note_stable_id, Merkle.bin(guidance_hash), as: {String, String, String, String, Bytes})
        SELECT author, client, host, key_fingerprint, signature FROM guidance_writes
         WHERE note_stable_id = ? AND guidance_hash = ? ORDER BY rowid DESC
        SQL
      signed = rows.find do |(author, client, host, fingerprint, signature)|
        !fingerprint.empty? && verified?(db, note_stable_id, guidance_hash, author, client, host, fingerprint, signature)
      end
      chosen = signed || rows.find { |row| row[3].empty? }
      chosen.try { |row| Writer.new(Identity::Link.display_name(row[0]), !signed.nil?) }
    end

    # An agent is named with its machine, "burl-coordinator (lenovo)"; a
    # person by their machine's name, which is the author already. An
    # unsigned agent's author already names its machine ("burl-mcp on
    # lenovo").
    private def self.display(author : String, client : String, host : String) : String
      return author unless client == "mcp"
      author.ends_with?(" on #{host}") ? author : "#{author} (#{host})"
    end

    private def self.signed_rows(db : DB::Database | DB::Connection, note_stable_id : String,
                                 guidance_hash : String) : Array(Row)
      db.query_all(<<-SQL, note_stable_id, Merkle.bin(guidance_hash), as: {String, String, String, String, Bytes})
        SELECT author, client, host, key_fingerprint, signature FROM guidance_writes
         WHERE note_stable_id = ? AND guidance_hash = ? AND key_fingerprint <> ''
         ORDER BY at, rowid
        SQL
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

    private def self.verified?(db : DB::Database | DB::Connection, note_stable_id : String, guidance_hash : String,
                               author : String, client : String, host : String, fingerprint : String,
                               signature : Bytes) : Bool
      bytes = statement(note_stable_id, Merkle.bin(guidance_hash), author, client, host, fingerprint)
      Identity.keys_for(db, fingerprint).any? { |key| Identity.verify?(key, bytes, signature) }
    end
  end
end
