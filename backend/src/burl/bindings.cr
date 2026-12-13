require "./binding"
require "./write_transaction"
require "./file_settings"
require "./merkle"

module Burl
  # Store/list/read/remove over schema.sql's `bindings` table (ADR-0024,
  # slice 7 of #250's plan), the same way `Shaders` is over `shaders` —
  # one class per domain concern, taking the same `DB::Database` every
  # caller already has.
  #
  # ## What is deliberately not here
  #
  # **Nothing validates a region name.** `backend/` draws nothing and
  # holds no list of regions; `ui/src/burl_ui/regions.cr` owns the
  # namespace and ADR-0024 §1 rules out a second copy of it. A misspelt
  # region is therefore stored and never painted, which is the same
  # answer §1 gives a `.burl` decorated by a newer burl: "an unknown
  # target id is ignored and draws the default". The one check that is
  # available on this side is whether the *shader* is in this file, and
  # that is `MCP::Tools#binding_set`'s to make rather than this class's —
  # the table has to keep admitting a dangling binding, because that is
  # what a deleted-and-not-yet-restored shader leaves behind.
  #
  # **Nothing compiles and nothing draws.** As with `Shaders`: the region
  # is resolved to rectangles and the shader to a program in `ui/`, at
  # draw time, from the manifest ADR-0013 already emits.
  #
  # **There is no `#rename`.** `region` is the identity, so moving a
  # decoration from one region to another is a delete and a set — which
  # is exactly what it means, since the two regions are different
  # rectangles with different pixels. `Shaders` has no `#rename` for a
  # sharper version of the same reason (the name is the reference), and
  # here there is nothing to orphan at all.
  #
  # ## Errors
  #
  # None are defined here, the same choice `Shaders` and `Attachments`
  # explain: a NULL shader raises on `NOT NULL`, and a second binding for
  # a region cannot raise because `#set` is an upsert — see it for why
  # that is the right shape rather than a convenience.
  class Bindings
    # Every column of `bindings`, in the table's own physical order,
    # which `Binding.from_result_set` reads positionally. Written once,
    # next to the reader, exactly as `Shaders::COLUMNS` is.
    COLUMNS = "region, shader, created_at, updated_at"

    def initialize(@db : DB::Database)
    end

    # Plan 2184 RECORDS-11: the rows a fork copies and a drain writes, raw,
    # with the times they carry, as `Shaders.rows_on` says why.

    # Every binding in `session`'s `schema` ("main", or an attached file's
    # name), with its times (`DecorDrain`).
    def self.rows_on(session : DB::Database | DB::Connection, schema : String = "main") : Array(DecorDrain::Binding)
      session.query_all("SELECT region, shader, created_at, updated_at FROM #{Sql.quote_identifier(schema)}.bindings ORDER BY region",
        as: {String, String, String, String}).map { |r| DecorDrain::Binding.new(*r) }
    end

    # Writes a binding into a file that holds none for its region: a
    # fork's copy of home's.
    def self.insert_on!(conn : DB::Connection, region : String, shader : String, created_at : String, updated_at : String) : Nil
      conn.exec("INSERT INTO bindings (region, shader, created_at, updated_at) VALUES (?, ?, ?, ?)",
        region, shader, created_at, updated_at)
    end

    # Binds `region` to `shader`, keeping the row's times when the region
    # was bound already: a drain's bind (`Import.apply_decoration!`).
    def self.bind_on!(conn : DB::Connection, region : String, shader : String?, created_at : String?, updated_at : String?) : Nil
      conn.exec(<<-SQL, region, shader, created_at, updated_at)
        INSERT INTO main.bindings (region, shader, created_at, updated_at) VALUES (?, ?, ?, ?)
        ON CONFLICT(region) DO UPDATE SET shader = excluded.shader
        SQL
    end

    def self.unbind_on!(conn : DB::Connection, region : String) : Nil
      conn.exec("DELETE FROM main.bindings WHERE region = ?", region)
    end

    # Every binding in the file, by region.
    #
    # `ORDER BY region` is the primary key's own order, so this is an
    # index scan rather than a sort — and it is a stable order for a
    # listing, which matters for the same reason `Shaders#all`'s does:
    # `rowid` order would reshuffle on any rebuild, and a file has few
    # enough bindings that loading them all at once is the right shape.
    # There are 51 promised region names at the time of writing, so
    # "all of them" is an upper bound a caller can hold.
    def all : Array(Binding)
      bindings = [] of Binding
      @db.query("SELECT #{COLUMNS} FROM bindings ORDER BY region") do |rs|
        rs.each { bindings << Binding.from_result_set(rs) }
      end
      bindings
    end

    # One binding by region, or nil.
    #
    # **Nil is the ordinary answer**, and it is the answer for all but a
    # handful of regions in any real file: an undecorated region is the
    # default, and the caller draws exactly what it drew before shaders
    # existed. #250's AC 5 is that sentence from the other end — binding
    # "none" returns a region to exactly its undecorated pixels, and it
    # is spelled `#delete`.
    def find(region : String) : Binding?
      @db.query_one?("SELECT #{COLUMNS} FROM bindings WHERE region = :region", region) do |rs|
        Binding.from_result_set(rs)
      end
    end

    # Binds `region` to `shader`, replacing whatever it was bound to.
    # Returns the row the file now holds, and whether it is new.
    #
    # **An upsert rather than a create and a separate update**, which is
    # a stronger case than `Shaders#set_source`'s: a region is bound to
    # one shader at a time by the primary key, so "bind this region to
    # that shader" has exactly one outcome whatever was there before, and
    # spelling it as create-or-fail would make the caller's first move a
    # read answering a question it does not have. One statement for the
    # write also means a rebind is never a window in which the region is
    # unbound, which delete-then-insert would be, while burl may be
    # drawing that frame.
    #
    # `updated_at` is not written here. `bindings_set_updated_at` does
    # it, which is why the trigger exists at all — a client-side
    # timestamp would be a second clock, and `burl-mcp` and the app can
    # both be writing this file (ADR-0015).
    #
    # ## Why the row is read back instead of arriving in a `RETURNING`
    #
    # `Shaders#create` and `#set_source` both take the row straight out
    # of `RETURNING`, and copying that here would return an
    # `updated_at` the file does not hold. **`RETURNING` reports a row
    # as it stood before the AFTER triggers ran**, and
    # `bindings_set_updated_at` is exactly such a trigger, so on a
    # rebind its output carries the *previous* timestamp while the table
    # carries the new one. Measured on sqlite 3.53.3 against this
    # table's own DDL with the trigger writing a sentinel: the
    # `RETURNING` row read `2026-09-26T10:50:02.840Z` and the row left
    # behind read the sentinel.
    #
    # The other shape tried first was a conditional upsert — `DO UPDATE
    # SET shader = excluded.shader WHERE bindings.shader <>
    # excluded.shader` — so that re-binding a region to the shader it
    # already wears would not move `updated_at` at all. Measured the
    # same way: suppressing the write suppresses `RETURNING`, and the
    # statement answers **no rows** for precisely the case it was added
    # to handle. A conditional upsert and a `RETURNING` read cannot both
    # be had from one statement.
    #
    # So: write unconditionally, then read. Re-binding to the same
    # shader does move `updated_at`, which is `Shaders#set_source`'s
    # documented no-op behaviour rather than a departure from it, and
    # `created` in the answer is what tells a caller the thing it
    # actually wanted to know.
    #
    # **The same `RETURNING`-before-trigger fact applies unchanged to
    # `Shaders#set_source`**, which reports `updated_at` to
    # `burl_shader_set`'s caller. That is not fixed here: it is a defect
    # in a different table's writer, and a lane that quietly repaired it
    # under a schema slice would be hiding the finding rather than
    # handing it over.
    #
    # In a window (#347): the read-back is not what makes this a write,
    # the `INSERT` is, and `Burl::WriteAudit` sees it because it asks
    # SQLite which rows were written rather than asking the source which
    # methods look like writers.
    def set(region : String, shader : String) : {Binding, Bool}
      WriteTransaction.open(@db) do |conn|
        upsert(conn, region, shader)
      end
    end

    # `#set`, but only if a shader of that name exists, checked INSIDE the
    # same write transaction: nil, and nothing written, when it does not.
    #
    # For Decorate mode's Bind (plan 186 slice 9, burl-ff's D2): the bind
    # panel listed the shader when it opened, and a second writer may have
    # deleted it since. `burl_binding_set` checks `exists?` before its
    # transaction and argues why that race is tolerable for a tool call;
    # the panel's case is one a person reaches just by leaving it open, so
    # it is closed here rather than argued.
    def set_if_shader_exists(region : String, shader : String) : {Binding, Bool}?
      WriteTransaction.open(@db) do |conn|
        set_if_shader_exists_on(conn, region, shader)
      end
    end

    # `set_if_shader_exists` that also sets the binding's own reach (plan
    # 1857 G5), both in one write: `reach` is stored as
    # `decor.reach.<region>`, and nil clears it so the shader's own
    # `// burl: reach N` applies. Nil, with nothing written, when the
    # shader is gone. For the bind panel's Bind.
    def bind_at_reach(region : String, shader : String, reach : Int32?) : {Binding, Bool}?
      WriteTransaction.open(@db) do |conn|
        bound = set_if_shader_exists_on(conn, region, shader)
        if bound
          key = FileSettings.reach_key(region)
          reach ? reach_settings.set!(key, reach.to_s, on: conn) : reach_settings.unset!(key, on: conn)
        end
        bound
      end
    end

    private def set_if_shader_exists_on(conn : DB::Connection, region : String, shader : String) : {Binding, Bool}?
      present = conn.scalar(
        "SELECT COUNT(*) FROM shaders WHERE name = :name", shader).as(Int64) > 0
      present ? upsert(conn, region, shader) : nil
    end

    # The region's reach belongs to the shader it was set with, so binding
    # the region to a different shader forgets it here, in the same write,
    # and the new shader draws at its own reach (plan 1857 G5).
    private def upsert(conn : DB::Connection, region : String, shader : String) : {Binding, Bool}
      was = conn.query_one?(
        "SELECT shader FROM bindings WHERE region = :region", region, as: String)
      existed = !was.nil?
      reach_settings.unset!(FileSettings.reach_key(region), on: conn) if was && was != shader
      conn.exec(<<-SQL, region, shader)
        INSERT INTO bindings (region, shader) VALUES (:region, :shader)
        ON CONFLICT (region) DO UPDATE SET shader = excluded.shader
        SQL
      binding = conn.query_one(
        "SELECT #{COLUMNS} FROM bindings WHERE region = :region", region) do |rs|
        Binding.from_result_set(rs)
      end
      {binding, !existed}
    end

    # Unbinds a region, returning whether there was a binding to remove.
    #
    # This is #250's AC 5 — "binding 'none' returns that region to
    # exactly its undecorated pixels" — and it is a row disappearing
    # rather than a column being cleared, which is why `bindings` has no
    # `enabled` flag. A region with no row is a region nothing paints,
    # and that is the same state the table's absence describes for every
    # region in an undecorated file.
    #
    # The region's reach goes with it, in the same write, so the next
    # shader bound there draws at its own reach (plan 1857 G5). Through
    # `FileSettings`, which republishes the root: the key is in the hash.
    def delete(region : String) : Bool
      WriteTransaction.open(@db) do |conn|
        reach_settings.unset!(FileSettings.reach_key(region), on: conn)
        conn.exec("DELETE FROM bindings WHERE region = :region", region).rows_affected > 0
      end
    end

    # The writer of a binding's reach key, with a fresh `Merkle` over the
    # same database, as `Annotations` and `Attachments` build theirs.
    private def reach_settings : FileSettings
      FileSettings.new(@db, Merkle.new(@db))
    end

    # Every binding that names `shader`, by region.
    #
    # Both callers are in `mcp/tools/shaders.cr` and both are about the
    # same blind spot: before this table, "is anything wearing this
    # shader" and "how many notes wear this shader" were one question,
    # and `used_by` answered both. `burl_shader_delete` reports the
    # regions a delete is about to stop painting, and `burl_shader_list`
    # reports them beside `used_by` so a shader with no notes on it is
    # not read as unused.
    #
    # The rows are **not** removed with the shader: schema.sql argues
    # that beside the table, and the short version is that putting the
    # source back under the same name brings the decoration back with
    # it. Which is exactly why the delete has to name them -- afterwards
    # the bindings are still there and still look correct, so nothing
    # else in the tool surface can tell anybody what went dark.
    def for_shader(shader : String) : Array(Binding)
      bindings = [] of Binding
      @db.query(
        "SELECT #{COLUMNS} FROM bindings WHERE shader = :shader ORDER BY region", shader) do |rs|
        rs.each { bindings << Binding.from_result_set(rs) }
      end
      bindings
    end

    def exists?(region : String) : Bool
      @db.scalar("SELECT COUNT(*) FROM bindings WHERE region = :region", region).as(Int64) > 0
    end

    def count : Int64
      @db.scalar("SELECT COUNT(*) FROM bindings").as(Int64)
    end
  end
end
