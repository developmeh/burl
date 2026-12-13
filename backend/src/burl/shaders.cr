require "./shader"
require "./write_transaction"

module Burl
  # Store/list/read/remove over schema.sql's `shaders` table (ADR-0023 §1,
  # ticket #121), the same way `Notes` is over `notes` and `Attachments`
  # over the three attachment shapes — one class per domain concern,
  # taking the same `DB::Database` every caller already has.
  #
  # ## What is deliberately not here
  #
  # **Nothing compiles.** `backend/` links no GL and must go on being
  # runnable headless — `burl-mcp` is two pipes and a file path, and
  # `nix flake check` builds this suite with no display anywhere near it.
  # The compile cache ADR-0023 §2 describes lives in `ui/`, keyed on
  # `Shader#content_hash`, and this class hands it the source and the key.
  #
  # **Nothing touches `notes.icon`.** A shader is named by that column and
  # is not owned by it; schema.sql argues at length for why there is no
  # foreign key between them, and the short version is that `notes.icon`
  # is an icon slot rather than a shader column and ticket #123 is what
  # decides its namespace. So `#delete` below leaves a note's icon naming
  # a shader that is gone, on purpose, and that note draws its text
  # marker — the same fallback a compile failure, an untrusted file and a
  # headless run all land on.
  #
  # **There is no `#rename`.** The name *is* the reference (see
  # schema.sql), so renaming would orphan every note wearing the icon, and
  # repointing them is not possible until #123 has said how `notes.icon`
  # spells a shader reference. A rename that silently left them behind is
  # the worse of the two answers, so neither is offered yet.
  #
  # ## Errors
  #
  # None are defined here, and that is the same choice `Attachments`
  # explains: storing a shader whose name is taken raises on the primary
  # key, and a NULL source raises on `NOT NULL`. Both are the schema
  # saying so, which is one authority rather than two that can disagree.
  class Shaders
    # Every column of `shaders`, in the table's own physical order, which
    # `Shader.from_result_set` reads positionally. Written once, next to
    # the reader, exactly as `Notes::RETURNING_NOTE` is.
    COLUMNS = "name, source, created_at, updated_at"

    RETURNING_SHADER = "RETURNING #{COLUMNS}"

    # A connection rather than the database when the caller is inside a
    # write window already (`App#commit_authored_shader!`, which reads
    # and writes the table in one window): every write here then joins
    # that window, since `WriteTransaction.open` yields a connection
    # straight through. `Attachments` takes the same pair.
    #
    # `writer` is who `#create` and `#set_source` record the source as
    # written by (`ShaderWrites`, SHADER-TRUST): the process's writer unless
    # a caller names another, as `Guidance` does. Nil records nothing.
    def initialize(@db : DB::Database | DB::Connection, @writer : Attribution::Writer? = Attribution.process)
    end

    # Plan 2184 RECORDS-11: the rows a fork copies and a drain writes, raw,
    # with the times they carry and no writer recorded. The fork keeps
    # home's times, and a drain takes the fork's, because the drain decides
    # a binding both sides changed by the newer `updated_at`.

    # Every shader in `session`'s `schema` ("main", or an attached file's
    # name), with its times: what a fork copies, what home fingerprints,
    # and what a drain reads off each side (`DecorDrain`).
    def self.rows_on(session : DB::Database | DB::Connection, schema : String = "main") : Array(DecorDrain::Shader)
      session.query_all("SELECT name, source, created_at, updated_at FROM #{Sql.quote_identifier(schema)}.shaders ORDER BY name",
        as: {String, String, String, String}).map { |r| DecorDrain::Shader.new(*r) }
    end

    # Writes a shader with the times it carries.
    def self.insert_on!(conn : DB::Connection, name : String, source : String?, created_at : String?, updated_at : String?) : Nil
      conn.exec("INSERT INTO main.shaders (name, source, created_at, updated_at) VALUES (?, ?, ?, ?)",
        name, source, created_at, updated_at)
    end

    # Replaces a shader's source, its times left as they are.
    def self.set_source_on!(conn : DB::Connection, name : String, source : String?) : Nil
      conn.exec("UPDATE main.shaders SET source = ? WHERE name = ?", source, name)
    end

    def self.delete_on!(conn : DB::Connection, name : String) : Nil
      conn.exec("DELETE FROM main.shaders WHERE name = ?", name)
    end

    # Every shader in the file, by name.
    #
    # `ORDER BY name` is the primary key's own order, so this is an index
    # scan rather than a sort — and it is a stable order for the icon
    # UI's list, which matters more than it looks: `rowid` order would
    # reshuffle the list on any rebuild, and a file has few enough shaders
    # that loading them all at once is the right shape.
    def all : Array(Shader)
      shaders = [] of Shader
      @db.query("SELECT #{COLUMNS} FROM shaders ORDER BY name") do |rs|
        rs.each { shaders << Shader.from_result_set(rs) }
      end
      shaders
    end

    # One shader by name, or nil.
    #
    # **Nil is an ordinary answer, not an error**, and it is the whole
    # reason `notes.icon` carries no foreign key: a `.burl` whose icon
    # names a shader that was deleted — or that was never in this file,
    # because the note arrived from somewhere else — has to open. The
    # caller draws the text marker and moves on.
    def find(name : String) : Shader?
      @db.query_one?("SELECT #{COLUMNS} FROM shaders WHERE name = :name", name) do |rs|
        Shader.from_result_set(rs)
      end
    end

    # Stores a new shader. Raises on the primary key if `name` is taken —
    # see the class comment for why that is left to the schema.
    #
    # Returns the full row via `RETURNING`, so `created_at`/`updated_at`
    # come from the schema's own defaults rather than being recomputed
    # here against a clock that might not be SQLite's.
    #
    # ## Why a `RETURNING` write still needs a window (#347)
    #
    # This does not look like a write, and that is the whole trouble
    # with it. `query_one` reads a row back; the row it reads back is
    # the one this statement just inserted, so the statement is a write
    # and everything `Burl::WriteTransaction` exists for applies to it
    # unchanged. A `#347` sweep that greps for `exec` finds `#delete`
    # below and walks straight past these two -- which is how they
    # outlived #322's pass over `Dictionary`, `Attachments` and
    # `Merkle`. `Burl::WriteAudit` sees them, because it asks SQLite
    # which rows were written rather than asking the source which
    # methods look like writers.
    def create(name : String, source : String) : Shader
      WriteTransaction.open(@db) do |conn|
        shader = conn.query_one(<<-SQL, name, source) { |rs| Shader.from_result_set(rs) }
          INSERT INTO shaders (name, source) VALUES (:name, :source)
          #{RETURNING_SHADER}
          SQL
        record_writer!(conn, source)
        shader
      end
    end

    # Replaces a shader's source, returning the updated row, or nil if no
    # shader by that name exists.
    #
    # `updated_at` is not written here: `shaders_set_updated_at` does it,
    # which is why the trigger exists at all. A client-side timestamp
    # would be a second clock, and `burl-mcp` and the app can both be
    # writing this file (ADR-0015).
    #
    # No-op guard on purpose: an `UPDATE` that sets the source it already
    # has still fires the trigger and still moves `updated_at`, which is
    # the honest reading of "somebody saved this shader". The *cache* has
    # nothing to invalidate — `Shader#content_hash` is over the source, so
    # identical bytes are identical keys and the compiled program stands.
    # In a window since #347, for the reason `#create` spells out.
    #
    # **Written, then read back -- not `RETURNING`.** SQLite takes a
    # `RETURNING` row before the AFTER triggers run, and
    # `shaders_set_updated_at` is one, so an `UPDATE ... RETURNING` here
    # answered with the *previous* `updated_at` while the file held the
    # new one, and `burl_shader_set` reported it. `Bindings#set` reads
    # back for the same reason; `shaders_spec`'s "reports an updated_at
    # the file actually holds" is the pin. The read is on the window's own
    # connection, so it sees this write and nobody else's.
    def set_source(name : String, source : String) : Shader?
      WriteTransaction.open(@db) do |conn|
        updated = conn.exec("UPDATE shaders SET source = :source WHERE name = :name", source, name)
        next nil if updated.rows_affected == 0
        record_writer!(conn, source)
        conn.query_one?("SELECT #{COLUMNS} FROM shaders WHERE name = :name", name) do |rs|
          Shader.from_result_set(rs)
        end
      end
    end

    # Removes a shader, returning whether there was one to remove.
    #
    # Leaves every `notes.icon` naming it exactly as it was. That is the
    # design and not an oversight: clearing them would rewrite the user's
    # notes as a side effect of deleting an icon, and `notes.icon` is
    # inside a note's content hash — so it would surface on the next sync
    # as an edit nobody made. An icon that resolves to nothing draws the
    # text marker, and putting the shader back under its old name brings
    # every one of those notes back with it.
    def delete(name : String) : Bool
      WriteTransaction.open(@db) do |conn|
        conn.exec("DELETE FROM shaders WHERE name = :name", name).rows_affected > 0
      end
    end

    # Who wrote `source`, in the save's window, so a refused signature rolls
    # the save back.
    private def record_writer!(conn : DB::Connection, source : String) : Nil
      return unless writer = @writer
      ShaderWrites.record!(conn, writer, source)
    end

    def exists?(name : String) : Bool
      @db.scalar("SELECT COUNT(*) FROM shaders WHERE name = :name", name).as(Int64) > 0
    end

    def count : Int64
      @db.scalar("SELECT COUNT(*) FROM shaders").as(Int64)
    end
  end
end
