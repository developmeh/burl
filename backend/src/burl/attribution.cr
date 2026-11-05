require "./discovery/machine"
require "./merkle"
require "./blocks"

module Burl
  # Who wrote a line (plan 411, ID1-NAMES): one `attribution_writes` row
  # per write that changed lines, and one `line_attributions` row per line
  # it changed. Nothing here signs; a row names its writer and nothing
  # proves it (Paul, REVIEW 1097 item 2: *"Client + machine, unsigned"*).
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
    record Writer, author : String, client : String, host : String

    # The writer every `Notes` handle in this process uses unless it is
    # handed another. Each binary sets it once at startup; nil, the
    # default, records nothing, which is what a library caller and every
    # spec that does not ask for attribution get.
    class_property process : Writer? = nil

    # This machine's name, for every write it records, spelt by
    # `Machine.name` as discovery spells it.
    def self.host : String
      if override = ENV[HOST_ENV_VAR]?
        trimmed = override.strip
        return trimmed unless trimmed.empty?
      end
      Machine.name(System.hostname) || "localhost"
    end

    # A person's write from burl-ui or the CLI. The author is the machine
    # until identity gives the person a name.
    def self.person(client : String) : Writer
      host = self.host
      Writer.new(host, client, host)
    end

    # An agent's write. With no `--as` it is named for the client and the
    # machine, "burl-mcp on lenovo" (REVIEW 1097 item 2).
    def self.agent(as_name : String?) : Writer
      host = self.host
      name = as_name.try(&.strip).presence || "burl-mcp on #{host}"
      Writer.new(name, "mcp", host)
    end

    # burl-mcp's `--as NAME`, taken out of its arguments: the name, or nil
    # when none was passed, and what is left. Nil when `--as` has no name
    # after it, or an empty one.
    def self.split_as(argv : Array(String)) : {String?, Array(String)}?
      return {nil, argv} unless i = argv.index("--as")
      name = argv[i + 1]?
      return nil if name.nil? || name.strip.empty?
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
    # nothing when `lines` is empty.
    def self.record_lines!(conn : DB::Connection, writer : Writer, write_id : String,
                           lines : Array(Line)) : Nil
      return if lines.empty?
      conn.exec(<<-SQL, write_id, writer.author, writer.client, writer.host)
        INSERT OR IGNORE INTO attribution_writes (write_id, author, client, host)
        VALUES (?, ?, ?, ?)
        SQL
      lines.each { |(stable_id, text, spans)| record_line!(conn, stable_id, content_hash(stable_id, text, spans), write_id) }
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
      copy_id, theirs_root = conn.query_one(<<-SQL, import_id, as: {String?, Bytes})
        SELECT copy_id, theirs_root FROM imports WHERE import_id = ?
        SQL
      if copy_id
        name = conn.query_one?("SELECT alias FROM senders WHERE token = ?", copy_id, as: String?)
        return name if name && !name.strip.empty?
      end
      "copy #{(copy_id || theirs_root.hexstring)[0, 8]}"
    end

    # One line's row. `seq` is how many times this line already held this
    # text, so a line that goes A to B to A keeps both A rows.
    #
    # A plain `INSERT`, not `OR IGNORE`: `seq` makes every row's key new,
    # so there is no duplicate to ignore, and `OR IGNORE` would also drop a
    # row that breaks a NOT NULL or a CHECK without a word (measured: a
    # mutant that made `seq` NULL left no rows and raised nothing).
    def self.record_line!(conn : DB::Connection, stable_id : String, content_hash : Bytes,
                          write_id : String) : Nil
      conn.exec(<<-SQL, stable_id, content_hash, stable_id, content_hash, write_id)
        INSERT INTO line_attributions (line_stable_id, content_hash, seq, write_id)
        VALUES (?, ?, (SELECT COALESCE(MAX(seq) + 1, 0) FROM line_attributions
                       WHERE line_stable_id = ? AND content_hash = ?), ?)
        SQL
    end
  end
end
