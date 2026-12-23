require "./discovery/machine"
require "./merkle"
require "./drains"
require "./senders"
require "./blocks"
require "./device_id"
require "./terminal_text"

module Burl
  # Who wrote a line (plan 411, ID1-NAMES): one `attribution_writes` row
  # per write that changed lines, and one `line_attributions` row per line
  # it changed. A row names its writer. Once identity is on for the file
  # (ID1-ROOT), a person's write from burl-ui or the CLI is also signed by
  # this machine's root: one signature per write, over all its line rows.
  # An agent's write stays unsigned (Paul, REVIEW 1097 item 2: *"Client +
  # machine, unsigned"*), and so does a drain's.
  #
  # `Notes` fills these at its six body writers and nowhere else, so
  # burl-ui, the CLI and burl-mcp are covered in one place, burl-ui's
  # writers that skip the editor's save included. An import fills its own
  # rows, for the lines it merges from both sides. A checkout writes none:
  # a restored line's old rows still match its text, so it keeps the
  # author of that text.
  module Attribution
    # The testability override, in `DeviceId::ENV_VAR`'s pattern: a spec
    # or a render scenario names the machine instead of the hostname.
    HOST_ENV_VAR = "BURL_HOSTNAME"

    # What a write is recorded as. `client` is one of the four the table's
    # CHECK allows.
    record Writer, author : String, client : String, host : String, aliased : Bool = false

    # The writer every `Notes` handle in this process uses unless it is
    # handed another. Each binary sets it once at startup; nil, the
    # default, records nothing, which is what a library caller and every
    # spec that does not ask for attribution get.
    class_property process : Writer? = nil

    # Where this process reads which key signs for which file. burl-ui and
    # the CLI set it at startup; nil, the default, signs nothing, which is
    # what burl-mcp and every spec that does not make its own get. So a
    # spec never reaches the identity of whoever runs it.
    class_property identity : Identity::Store? = nil

    # A signer whose key the process cannot hold (plan 1507, SLICE
    # DROID-KEY): the phone's Keystore key, set only for the length of one
    # JNI call that writes (`PhoneEngine#answer`). When set, a person's
    # write is signed by it, under its root, instead of through `identity`.
    class_property device_signer : Identity::Signs? = nil

    # The clients whose writes are a person's, and so are signed once
    # identity is on.
    SIGNED_CLIENTS = {"ui", "cli"}

    # This machine's name, for every write it records, spelt by
    # `Machine.name` as discovery spells it.
    def self.host : String
      if override = ENV[HOST_ENV_VAR]?
        trimmed = override.strip
        return trimmed unless trimmed.empty?
      end
      Machine.name(System.hostname) || "localhost"
    end

    # How many writes `db` holds after the one at `rowid`: a phone's
    # answers home has not confirmed (`PhoneEngine.pending_at`).
    def self.writes_after(db : DB::Database | DB::Connection, rowid : Int64) : Int64
      db.query_one("SELECT count(*) FROM attribution_writes WHERE rowid > ?", rowid, as: Int64)
    end

    # How many writes `db` holds that `host` made.
    def self.writes_from(db : DB::Database | DB::Connection, host : String) : Int64
      db.query_one("SELECT count(*) FROM attribution_writes WHERE host = ?", host, as: Int64)
    end

    # The rowid of the last write `db` holds, or 0.
    def self.last_write(db : DB::Database | DB::Connection) : Int64
      db.query_one("SELECT coalesce(max(rowid), 0) FROM attribution_writes", as: Int64)
    end

    # A person's write from burl-ui or the CLI. The author is the machine
    # until identity gives the person a name.
    def self.person(client : String) : Writer
      host = self.host
      Writer.new(host, client, host)
    end

    # What burl-ui and the CLI call once at startup: this process writes as
    # a person, and signs once identity is on for the file it writes
    # (ID1-ROOT), reading identity.json from `Paths.config_dir`. Sets both
    # and returns the writer.
    def self.person!(client : String) : Writer
      # burl-ui waits UI_SIGN_TIMEOUT for a sign, so a silent agent cannot
      # hold the window for the agent's whole 60 s (F2).
      timeout = client == "ui" ? Identity::UI_SIGN_TIMEOUT : SshAgent::TIMEOUT
      self.identity = Identity::Store.new(sign_timeout: timeout)
      self.process = person(client)
    end

    # An agent's write. With no `--as` it is named for the client and the
    # machine, "burl-mcp on lenovo" (REVIEW 1097 item 2).
    def self.agent(as_name : String?) : Writer
      host = self.host
      name = as_name.try(&.strip).presence || "burl-mcp on #{host}"
      Writer.new(name, "mcp", host, aliased: !as_name.try(&.strip).presence.nil?)
    end

    # A scheduled run's write (epic RECIPES 2): nobody pressed anything, so
    # it is recorded as an agent's is, unsigned, under the recipe's title.
    # A recipe run by hand is the person's write.
    def self.recipe(title : String) : Writer
      Writer.new("recipe #{title}", "mcp", host)
    end

    # burl's own rewrite of a recipe's step after a rename (slice 3, note 2892):
    # not the person's write, and not whoever renamed the heading.
    def self.burl : Writer
      host = self.host
      Writer.new("burl on #{host}", "mcp", host)
    end

    # burl-mcp's `--as NAME`, taken out of its arguments: the name, or nil
    # when none was passed, and what is left. Nil when `--as` has no name
    # after it, an empty one, or one shaped like a device id: a remark's
    # author of that shape reads as a person (`DeviceId.shaped?`).
    def self.split_as(argv : Array(String)) : {String?, Array(String)}?
      return {nil, argv} unless i = argv.index("--as")
      name = argv[i + 1]?
      return nil if name.nil? || name.strip.empty? || DeviceId.shaped?(name.strip)
      {name.strip, argv[0, i] + argv[(i + 2)..]}
    end

    # A line, as far as attribution can tell one version from another.
    alias Line = {String, String, String?}

    def self.lines(blocks : Array(Blocks::Block)) : Set(Line)
      blocks.map { |block| {block.stable_id, block.text, block.rich_spans} }.to_set
    end

    # Records `writer` for every line in `after` that `before` did not
    # spell. Runs on the write's own connection, so the rows commit or roll
    # back with the lines they describe. A write that changed no line
    # records nothing, not even its write row.
    def self.record!(conn : DB::Connection, writer : Writer, before : Set(Line),
                     after : Array(Blocks::Block), write_id : String) : Nil
      changed = after.compact_map do |block|
        line = {block.stable_id, block.text, block.rich_spans}
        line unless before.includes?(line)
      end
      record_lines!(conn, writer, write_id, changed)
    end

    # One write row for `writer` and a line row for each of `lines`, or
    # nothing when `lines` is empty. When identity is on for this file and
    # the write is a person's, the write row also carries the root's
    # fingerprint and one signature over the statement, and the root's
    # public key goes into `identity_keys`. A refused signature raises
    # `Identity::SignRefused` here, inside the write's transaction, so
    # the lines roll back with these rows and nothing is written.
    def self.record_lines!(conn : DB::Connection, writer : Writer, write_id : String,
                           lines : Array(Line)) : Nil
      return if lines.empty?
      rows = lines.map do |(stable_id, text, spans)|
        hash = content_hash(stable_id, text, spans)
        {stable_id, hash, record_line!(conn, stable_id, hash, write_id)}
      end
      if root = signing_root(conn, writer)
        signature = begin
          signer = device_signer || identity.not_nil!.signer(root)
          signer.sign(statement(write_id, root.name, writer.client, writer.host, root.fingerprint, rows))
        rescue ex : Identity::SignRefused
          # The client's own words go to stderr, where they are approved
          # (1105); burl-ui reads its footer line off the exception itself.
          TerminalText::ERROR.puts "burl: not saved: #{ex.message}"
          raise ex
        end
        Identity.record_root!(conn, root)
        conn.exec(<<-SQL, write_id, root.name, writer.client, writer.host, root.fingerprint, signature)
          INSERT INTO attribution_writes (write_id, author, client, host, key_fingerprint, signature)
          VALUES (?, ?, ?, ?, ?, ?)
          SQL
      elsif writer.aliased && (store = identity) && (alias_signer = alias_signer(conn, store, writer))
        # An agent registered with `--as`: its alias key signs, under the
        # alias's own fingerprint, and the root's certificate for it
        # travels in the same write (ID1-ALIAS).
        fingerprint = alias_signer.root.fingerprint
        signature = begin
          alias_signer.sign(statement(write_id, writer.author, writer.client, writer.host, fingerprint, rows))
        rescue ex : Identity::SignRefused
          TerminalText::ERROR.puts "burl: not saved: #{ex.message}"
          raise ex
        end
        conn.exec(<<-SQL, write_id, writer.author, writer.client, writer.host, fingerprint, signature)
          INSERT INTO attribution_writes (write_id, author, client, host, key_fingerprint, signature)
          VALUES (?, ?, ?, ?, ?, ?)
          SQL
      else
        conn.exec(<<-SQL, write_id, writer.author, writer.client, writer.host)
          INSERT OR IGNORE INTO attribution_writes (write_id, author, client, host)
          VALUES (?, ?, ?, ?)
          SQL
      end
    end

    # The alias key `writer`'s write signs with, minted and certified on its
    # first use, or nil when identity is off for this connection's file. A
    # refusal (the root's key not in ssh-agent, a key file too wide) is
    # reported on stderr as a person's refused sign is, and raised so the
    # write rolls back.
    def self.alias_signer(conn : DB::Connection, store : Identity::Store, writer : Writer) : Identity::Signs?
      Identity::Alias.prepare!(conn, store, file_of(conn), writer.author)
    rescue ex : Identity::SignRefused
      TerminalText::ERROR.puts "burl: not saved: #{ex.message}"
      raise ex
    end

    # The root `writer`'s write to this connection's file signs with, or
    # nil when it is not signed.
    def self.signing_root(conn : DB::Connection, writer : Writer) : Identity::Root?
      return nil unless SIGNED_CLIENTS.includes?(writer.client)
      if device = device_signer
        return device.root
      end
      return nil unless store = identity
      store.for_file(file_of(conn))
    end

    # The file this connection writes, as SQLite names it; nil for an
    # in-memory database, which then follows the global choice.
    def self.file_of(conn : DB::Connection) : String?
      conn.query_all("PRAGMA database_list", as: {Int64, String, String?})
        .find { |(_, name, _)| name == "main" }
        .try { |(_, _, file)| file.presence }
    end

    # A line row, as a signature covers it: the line, its content hash
    # and its `seq`.
    alias SignedRow = {String, Bytes, Int64}

    # What a signed write's signature covers: every column of its write
    # row but the time, and every line row it wrote, sorted, so a reader
    # rebuilds the same bytes from the rows in any order. SSH wire
    # strings, so no field can run into the next.
    def self.statement(write_id : String, author : String, client : String, host : String,
                       fingerprint : String, rows : Array(SignedRow)) : Bytes
      SshAgent::Writer.build do |w|
        w.string("burl attribution v1")
        w.string(write_id)
        w.string(author)
        w.string(client)
        w.string(host)
        w.string(fingerprint)
        sorted = rows.sort_by { |(id, hash, seq)| {id, hash.hexstring, seq} }
        w.uint32(sorted.size)
        sorted.each do |(id, hash, seq)|
          w.string(id)
          w.string(hash)
          w.uint32(seq)
        end
      end
    end

    # Who wrote `write_id`, proven: the author of the one write row under
    # it whose signature verifies against a key this file holds under that
    # row's fingerprint, or nil when none does (unsigned, forged, or its
    # key not arrived yet). Rebuilds the statement from the line rows as
    # they stand, so a line row added or changed since makes it fail.
    def self.verified_author(conn : DB::Connection | DB::Database, write_id : String) : String?
      writes = conn.query_all(<<-SQL, write_id, as: {String, String, String, String, Bytes})
        SELECT author, client, host, key_fingerprint, signature FROM attribution_writes
        WHERE write_id = ? AND key_fingerprint IS NOT NULL
        SQL
      writes.each do |(author, client, host, fingerprint, signature)|
        return author if verified?(conn, write_id, author, client, host, fingerprint, signature)
      end
      nil
    end

    # Whether one write row's signature verifies against a key this file
    # holds under its fingerprint, over its line rows as they stand.
    def self.verified?(conn : DB::Connection | DB::Database, write_id : String, author : String,
                       client : String, host : String, fingerprint : String?, signature : Bytes?) : Bool
      return false unless fingerprint && signature
      rows = conn.query_all(<<-SQL, write_id, as: {String, Bytes, Int64})
        SELECT line_stable_id, content_hash, seq FROM line_attributions WHERE write_id = ?
        SQL
      bytes = statement(write_id, author, client, host, fingerprint, rows)
      Identity.keys_for(conn, fingerprint).any? { |key| Identity.verify?(key, bytes, signature) }
    end

    # Lines a drain wrote that neither side wrote as they stand: a line it
    # merged from both sides' edits, or theirs' line taken in a conflict's
    # resolution. One `client = 'import'` write keyed by the drain's import
    # id, so a reader joins `imports` for the copy (burl-coordinator's
    # rulings, 2026-11-01 and 2026-11-05; Paul's card in REVIEW 1116). Its
    # host is home's machine, where the import ran.
    def self.record_import!(conn : DB::Connection, import_id : String, lines : Array(Line)) : Nil
      return if lines.empty?
      record_lines!(conn, Writer.new(import_author(conn, import_id), "import", host), import_id, lines)
    end

    # A line's `content_hash`: its block object's hash, as bytes.
    def self.content_hash(stable_id : String, text : String, rich_spans : String?) : Bytes
      Merkle.bin(Merkle::Blob.of("block", Merkle.serialize_block(stable_id, text, rich_spans), [] of String).hash)
    end

    # The author an import's lines are recorded under (REVIEW 1116): the
    # copy's sender's alias, else "copy " and the copy's short id. A drain
    # with no copy id names the root it drained instead.
    def self.import_author(conn : DB::Connection, import_id : String) : String
      copy_id, theirs_root = Drains.source_of(conn, import_id)
      if (token = Senders.token_for(conn, import_id)) && (name = Senders.alias_of(conn, token) || Senders.key_name(conn, token))
        return name
      end
      "copy #{(copy_id || theirs_root)[0, 8]}"
    end

    # Who a line's card names (plan 411, ID1-NAMES; 1104's "The hover
    # card's reader and its states"). `You` is a person's write from
    # burl-ui or the CLI on this machine, `OtherHost` the same from
    # another, `Agent` burl-mcp's, `Merged` a line a drain built from both
    # sides, and `Theirs` a drain's line kept by a conflict answered
    # "Theirs" (Paul, REVIEW 1161: its own card).
    enum Kind
      You
      OtherHost
      Agent
      Merged
      Theirs
    end

    # `name` is what the card's first line names: the host for `You` and
    # `OtherHost`, the author for the rest. `host` is the write's machine,
    # `copy` a drain's copy in short form (nil but for `Merged` and
    # `Theirs`), and `at` when the write was recorded. `signed` is that
    # its signature verifies (`.verified?`), not merely that it has one.
    # `trust` is the level this machine's trust records give the key behind
    # a signed write that is not yours, "verified" or "trusted", or nil:
    # the person's own key for `OtherHost`, the certifying root for `Agent`
    # (plan 411, REVIEW 2187).
    record LineAuthor, kind : Kind, name : String, host : String, signed : Bool,
      copy : String?, at : String, mine : Bool = false,
      root_name : String? = nil, root_fingerprint : String? = nil, broken_chain : Bool = false,
      trust : String? = nil

    # The author of `stable_id` as it reads now, or nil when nothing
    # recorded one: a line written before ID1-NAMES, or one a rename's
    # link rebinding rewrote, which goes through none of the six writers.
    # One function, so the changes view's card and plan 369's Updates
    # "who" cannot name a line two ways.
    #
    # Keyed by the line and its text's block hash, so a line that changed
    # since its row was written has no author until its new text gets
    # one, and a row for a text the line no longer holds never counts.
    #
    # Among that text's rows (Paul, 2026-11-06: *"You first, else last
    # arrived"*): a person's write that is yours, from burl-ui or the CLI,
    # names you whatever else wrote the text. Otherwise the row that
    # arrived in this file last names the writer. `line_attributions`'
    # rowid is that order: a write appends its rows, and a drain or a fork
    # appends theirs in the order they arrived there
    # (`Import.read_identity`, `Fork.copy_identity`). `seq` counts on one
    # machine only, so after a drain it says which machine wrote the text
    # most often, not last; and `at` is the writer's clock. Neither is
    # read. The rest of the key only makes the answer stable.
    #
    # Which write is yours is decided here, row by row, and not in the
    # query, because in a file this machine signs it takes a signature
    # that verifies (`.person_yours?`). A query that preferred any row
    # naming this host would let a forged row hide your own signed one.
    def self.line_author(db : DB::Database | DB::Connection, stable_id : String, text : String,
                         rich_spans : String?) : LineAuthor?
      rows = db.query_all(<<-SQL, stable_id, content_hash(stable_id, text, rich_spans),
        SELECT w.write_id, w.author, w.client, w.host, w.key_fingerprint, w.signature, w.at
        FROM line_attributions l JOIN attribution_writes w USING (write_id)
        WHERE l.line_stable_id = ? AND l.content_hash = ?
        ORDER BY l.rowid DESC, w.author, w.client, w.host
        SQL
        as: {String, String, String, String, String?, Bytes?, String})
      return nil if rows.empty?
      # Signed means proven (1105's reader obligation): a signature that
      # does not verify, or whose key has not arrived, reads as unsigned.
      # Each row's verdict is worked out at most once.
      signs = home_root(db)
      row = rows.first
      known : Bool? = nil
      rows.each do |candidate|
        next unless SIGNED_CLIENTS.includes?(candidate[2])
        verdict = verified?(db, candidate[0], candidate[1], candidate[2], candidate[3], candidate[4], candidate[5])
        next unless person_yours?(db, signs, candidate[3], candidate[4], verdict) # rule:hostyoursfirst
        row, known = candidate, verdict
        break
      end
      write_id, author, client, host, fingerprint, signature, at = row
      signed = known.is_a?(Bool) ? known : verified?(db, write_id, author, client, host, fingerprint, signature)
      case client
      when "import"
        # The drain that wrote it, as `Drains` holds it (none in a fork,
        # which carries no drains), and whether a conflict on this line
        # kept theirs in that drain, as the queue's owner answers.
        origin = Drains.origin_of(db, write_id)
        copy = origin.try { |(copy_id, theirs_root)| (copy_id || theirs_root.try(&.hexstring)).try(&.[0, 8]) }
        kept_theirs = origin ? Conflicts.kept_theirs?(db, write_id, stable_id) : false
        LineAuthor.new(kept_theirs ? Kind::Theirs : Kind::Merged, author, host, signed, copy, at)
      when "mcp"
        # An alias's write is signed only when the root that certified the
        # alias is in this file too (ID1-ALIAS): a signature that verifies
        # under a key nobody certified proves nothing about whose agent it
        # was. It is yours when that root is yours (ALIAS-2 names that root,
        # for the green card, preferring one of yours when several certify).
        # A signature that verifies under a chain that does not is
        # `broken_chain`, which the card says in one sentence (note 1106,
        # ruled 2026-11-24).
        roots = signed && fingerprint ? Identity::Alias.certified_roots(db, fingerprint, author) : [] of String
        proven = signed && !roots.empty?
        # Yours first, then one you trust (trust in a root reaches the
        # aliases it certified, note 639 Q4), then any.
        certifier = roots.find { |root| yours?(db, root) } || roots.find { |root| trust_level(db, root) } || roots.first?
        mine = proven && !!certifier && yours?(db, certifier)
        trust = proven && !mine ? certifier.try { |root| trust_level(db, root) } : nil
        LineAuthor.new(Kind::Agent, author, host, proven, nil, at, mine,
          root_name: certifier.try { |root| Identity.root_name(db, root) },
          root_fingerprint: certifier, broken_chain: signed && roots.empty?, trust: trust)
      else
        mine = person_yours?(db, signs, host, fingerprint, signed)
        trust = !mine && signed && fingerprint ? trust_level(db, fingerprint) : nil
        if trust && fingerprint
          LineAuthor.new(Kind::OtherHost, host, host, signed, nil, at,
            root_name: Identity.root_name(db, fingerprint), root_fingerprint: fingerprint, trust: trust)
        else
          LineAuthor.new(mine ? Kind::You : Kind::OtherHost, host, host, signed, nil, at)
        end
      end
    end

    # Whether a person's write is yours (plan 411 backlog, burl-support2,
    # 2026-11-18). A host name is a claim anyone can write: a drained copy
    # can record any host string, and host names are easy to guess. So in
    # a file this machine signs, a write is yours only when its signature
    # verifies under this machine's root for the file or one linked with
    # it (`.yours?`). The host match is kept for a file this machine
    # signs nothing in, where it is the only evidence there is.
    private def self.person_yours?(db : DB::Database | DB::Connection, signs : Identity::Root?,
                                   host : String, fingerprint : String?, signed : Bool) : Bool
      return host == self.host unless signs # rule:hostonlyunsigned
      signed && !fingerprint.nil? && yours?(db, fingerprint)
    end

    # The root this machine signs this file with, or nil when it signs
    # nothing here: no identity store (burl-mcp, most specs), or none
    # chosen for this file.
    def self.home_root(db : DB::Database | DB::Connection) : Identity::Root?
      return nil unless store = identity
      case db
      in DB::Connection then store.for_file(file_of(db))
      in DB::Database   then db.using_connection { |conn| store.for_file(file_of(conn)) }
      end
    end

    # Whether a person's write signed by `fingerprint`, which the caller has
    # already verified, is yours: signed by the root this machine uses for
    # this file, or by a machine linked with that root (ID1-LINK, note 1107:
    # once linked, "the Mac's writes read as his"). Linked is read from the
    # file's cross-signatures on each call and never stored. With no
    # identity store, as in burl-mcp and in specs that set none, nothing is
    # yours this way.
    def self.yours?(db : DB::Database | DB::Connection, fingerprint : String) : Bool
      return false unless home = home_root(db)
      fingerprint == home.fingerprint || Identity::Link.linked?(db, home.fingerprint, fingerprint)
    end

    # The level this machine trusts another person's key `fingerprint` at in
    # this file, "verified" or "trusted", or nil (plan 411, REVIEW 2187).
    # Read from the trust records your machines signed (`Identity::Trust`);
    # with no identity store, as with `.yours?`, nobody is trusted.
    def self.trust_level(db : DB::Database | DB::Connection, fingerprint : String) : String?
      return nil unless home = home_root(db)
      level = Identity::Trust.level_of(db, fingerprint, home.fingerprint)
      level if level == "verified" || level == "trusted"
    end

    # One line's row. `seq` is how many times this line already held this
    # text, so a line that goes A to B to A keeps both A rows.
    #
    # A plain `INSERT`, not `OR IGNORE`: `seq` makes every row's key new,
    # so there is no duplicate to ignore, and `OR IGNORE` would also drop a
    # row that breaks a NOT NULL or a CHECK without a word (measured: a
    # mutant that made `seq` NULL left no rows and raised nothing).
    #
    # Returns the `seq` written, which a signature covers.
    def self.record_line!(conn : DB::Connection, stable_id : String, content_hash : Bytes,
                          write_id : String) : Int64
      conn.query_one(<<-SQL, stable_id, content_hash, stable_id, content_hash, write_id, as: Int64)
        INSERT INTO line_attributions (line_stable_id, content_hash, seq, write_id)
        VALUES (?, ?, (SELECT COALESCE(MAX(seq) + 1, 0) FROM line_attributions
                       WHERE line_stable_id = ? AND content_hash = ?), ?)
        RETURNING seq
        SQL
    end
  end
end
