require "./terminal_text"

module Burl
  # Who wrote each shader source, and whether a signature lets it draw
  # without the offer (plan 411, REVIEW 2247, SHADER-TRUST).
  #
  # `GuidanceWrites`' shape, for shaders. Every shader save from a handle
  # with a writer leaves one `shader_writes` row naming the source's hash
  # (`Shader#content_hash`). A person's save from the app or the CLI is
  # signed by this machine's root once identity is on for the file, and an
  # agent started with `--as` signs with its alias key. Anything else is
  # recorded unsigned.
  #
  # The row names the code and not the shader's name, so a fork's
  # `<name>-fork` copy (plan 1857 FORKDECOR) keeps its signature, and a
  # source edited by anyone is a new hash nobody has signed yet.
  #
  # Whose shaders count is narrower than whose guidance does (Paul, REVIEW
  # 2247): this machine's root, a machine linked with it, and a person
  # trusted at `trusted`. A person at `verified` is named and does not
  # count. An agent alias never counts, ticked or not (item 5): a shader
  # is GPU code, and an agent writing it with nobody watching is what the
  # offer is for. An ended key never counts.
  module ShaderWrites
    TAG = "burl shader v1"

    # A signature that lets a source draw: who signed, as the strip and
    # Settings name them, and why the key counts here.
    record Signed, name : String, fingerprint : String, how : String

    # The reasons a key's shaders count, best first.
    HOW = {"yours", "linked", "trusted"}

    # What a signature covers: the source's hash and the row's other
    # columns but the time, as SSH wire strings. No name and no notebook
    # id: the same code signed once is the same code in a fork.
    def self.statement(source_hash : Bytes, author : String, client : String, host : String,
                       fingerprint : String) : Bytes
      SshAgent::Writer.build do |w|
        w.string(TAG)
        w.string(source_hash)
        w.string(author)
        w.string(client)
        w.string(host)
        w.string(fingerprint)
      end
    end

    # The 32 bytes a row keys on for `source`.
    def self.hash_of(source : String) : Bytes
      Merkle.bin(Shader.content_hash_of(source))
    end

    # The `WHERE` that picks the rows for the shaders `db` holds, and its
    # argument: what a fork copies (`Fork.copy_identity`) and digests
    # (`Fork::Fresh.identity`). A fork holds every shader home does, so this
    # is every row that names one, and none about code it was not sent.
    HELD = "lower(hex(source_hash)) IN (SELECT value FROM json_each(?))"

    def self.held_args(db : DB::Database | DB::Connection) : Array(DB::Any)
      hashes = db.query_all("SELECT source FROM shaders", as: String).map { |source| Shader.content_hash_of(source) }
      [hashes.to_json.as(DB::Any)]
    end

    # The rows a fork carries of this table, as `Identity::Rows.for_fork`
    # names its own: the table, the `WHERE`, and its argument (plan 2184
    # RECORDS-11).
    def self.for_fork(db : DB::Database | DB::Connection) : {String, String?, Array(DB::Any)}
      {"shader_writes", HELD.as(String?), held_args(db)}
    end

    # Records `writer` as having written `source`, on the save's own
    # connection so the row commits or rolls back with the shader. A
    # refused signature raises `Identity::SignRefused` here, inside the
    # window, and nothing is saved, as `GuidanceWrites.record!` does.
    def self.record!(conn : DB::Connection, writer : Attribution::Writer, source : String) : Nil
      hash = hash_of(source)
      if root = Attribution.signing_root(conn, writer)
        signer = Attribution.device_signer || Attribution.identity.not_nil!.signer(root)
        signature = sign(signer, statement(hash, root.name, writer.client, writer.host, root.fingerprint))
        Identity.record_root!(conn, root)
        insert!(conn, hash, root.name, writer, root.fingerprint, signature)
      elsif writer.aliased && (store = Attribution.identity) &&
            (signer = Attribution.alias_signer(conn, store, writer))
        fingerprint = signer.root.fingerprint
        signature = sign(signer, statement(hash, writer.author, writer.client, writer.host, fingerprint))
        insert!(conn, hash, writer.author, writer, fingerprint, signature)
      else
        conn.exec(<<-SQL, hash, writer.author, writer.client, writer.host)
          INSERT OR IGNORE INTO shader_writes (source_hash, author, client, host)
          VALUES (?, ?, ?, ?)
          SQL
      end
    end

    private def self.sign(signer : Identity::Signs, bytes : Bytes) : Bytes
      signer.sign(bytes)
    rescue ex : Identity::SignRefused
      TerminalText::ERROR.puts "burl: not saved: #{ex.message}"
      raise ex
    end

    private def self.insert!(conn : DB::Connection, hash : Bytes, author : String, writer : Attribution::Writer,
                             fingerprint : String, signature : Bytes) : Nil
      conn.exec(<<-SQL, hash, author, writer.client, writer.host, fingerprint, signature)
        INSERT OR IGNORE INTO shader_writes
          (source_hash, author, client, host, key_fingerprint, signature)
        VALUES (?, ?, ?, ?, ?, ?)
        SQL
    end

    alias Row = {String, String, String, String, Bytes}

    # The signature that lets `source` draw here, or nil. Of several, this
    # machine's own first, then a linked machine, then a trusted person;
    # the earliest row within each.
    def self.in_force(db : DB::Database | DB::Connection, source : String) : Signed?
      return nil unless home = Attribution.home_root(db)
      hash = hash_of(source)
      found = signed_rows(db, hash).compact_map do |(author, client, host, fingerprint, signature)|
        next unless how = counts(db, home.fingerprint, fingerprint)
        next unless verified?(db, hash, author, client, host, fingerprint, signature)
        Signed.new(display(author, client, host), fingerprint, how)
      end
      found.min_by? { |signed| HOW.index!(signed.how) }
    end

    # Who wrote `source`, for the strip to name: the latest signed writer
    # whose signature checks out against a key this file holds, whether or
    # not that key counts here. An unsigned name proves nothing, so it is
    # never shown (REVIEW 2247 item 2, wording c), and nil means "someone
    # you have not trusted".
    def self.writer_name(db : DB::Database | DB::Connection, source : String) : String?
      hash = hash_of(source)
      signed_rows(db, hash).reverse.find do |(author, client, host, fingerprint, signature)|
        verified?(db, hash, author, client, host, fingerprint, signature)
      end.try { |(author, client, host, _, _)| display(author, client, host) }
    end

    # An agent is named with its machine, "burl-coordinator (lenovo)"; a
    # person by their machine's name, which is the author already.
    private def self.display(author : String, client : String, host : String) : String
      return author unless client == "mcp"
      author.ends_with?(" on #{host}") ? author : "#{author} (#{host})"
    end

    private def self.signed_rows(db : DB::Database | DB::Connection, hash : Bytes) : Array(Row)
      db.query_all(<<-SQL, hash, as: {String, String, String, String, Bytes})
        SELECT author, client, host, key_fingerprint, signature FROM shader_writes
         WHERE source_hash = ? AND key_fingerprint <> ''
         ORDER BY at, rowid
        SQL
    end

    # Why `fingerprint`'s signature lets a shader draw as `home` reads this
    # file, or nil when it does not. Never an agent alias's key, whatever
    # level it holds; never `verified`; never an ended key.
    private def self.counts(db : DB::Database | DB::Connection, home : String, fingerprint : String) : String?
      return nil if Identity::Link.revoked?(db, fingerprint) # rule:shaderended
      return nil if alias_key?(db, fingerprint)              # rule:shaderalias
      return "yours" if fingerprint == home
      return "linked" if Identity::Link.linked?(db, home, fingerprint)
      "trusted" if Identity::Trust.level_of(db, fingerprint, home) == "trusted" # rule:shadertrusted
    end

    private def self.alias_key?(db : DB::Database | DB::Connection, fingerprint : String) : Bool
      !db.query_one?("SELECT 1 FROM identity_keys WHERE fingerprint = ? AND kind = 'alias' LIMIT 1",
        fingerprint, as: Int64).nil?
    end

    private def self.verified?(db : DB::Database | DB::Connection, hash : Bytes, author : String, client : String,
                               host : String, fingerprint : String, signature : Bytes) : Bool
      bytes = statement(hash, author, client, host, fingerprint)
      Identity.keys_for(db, fingerprint).any? { |key| Identity.verify?(key, bytes, signature) }
    end
  end
end
