require "./decor_drain"
require "./file_settings"
require "./write_transaction"
require "./import"
# `Fresh::IDENTITY_TABLES` names the tables `.copy_identity` copies whole.
require "./fork_fresh"

# Two of `Fork`'s copy steps, the rows a fork carries beside its notes:
# home's identity rows and the file's decoration. Here because `fork.cr`
# reached the shape gate's file-length limit.
module Burl
  module Fork
    # The file's decoration, whole (plan 1857 FORKDECOR; Paul, plan 412,
    # 2026-11-29: a fork opens decorated the way home is). A binding names
    # a region of the window, not a note, so there is no subset to choose:
    # every shader, every binding, and each binding's reach
    # (`decor.reach.<region>`, plan 1857 G5) are copied. Shaders and
    # bindings keep home's `created_at` and `updated_at`: the drain home
    # decides a binding both sides changed by the newer `updated_at` (Paul,
    # the fork decoration review, item 2 A), so a copy must not look newer
    # than what it copies.
    #
    # The fork also records what it was given, as its copy-local
    # `decor_base` (`DecorDrain`): the base the drain home diffs each side
    # against. It lives in the fork, not at home, because writing a fork
    # leaves home's tree alone; home keeps its own copy only once a drain
    # has consumed the fork (`decor_base.<copy_id>`).
    private def self.copy_decoration(home : Database, fork : Database) : Nil
      shaders = DecorDrain.shaders_on(home.db)
      bindings = DecorDrain.bindings_on(home.db)
      reaches = FileSettings.new(home.db, home.merkle).pairs.select { |(key, _)| key.starts_with?(FileSettings::REACH_PREFIX) }
      return if shaders.empty? && bindings.empty? && reaches.empty?
      WriteTransaction.open(fork.db) do |conn|
        shaders.each do |s|
          conn.exec("INSERT INTO shaders (name, source, created_at, updated_at) VALUES (?, ?, ?, ?)",
            s.name, s.source, s.created_at, s.updated_at)
        end
        bindings.each do |b|
          conn.exec("INSERT INTO bindings (region, shader, created_at, updated_at) VALUES (?, ?, ?, ?)",
            b.region, b.shader, b.created_at, b.updated_at)
        end
        settings = FileSettings.new(fork.db, Merkle.new(conn))
        reaches.each { |(key, value)| settings.set!(key, value, on: conn) }
        settings.set!("decor_base", DecorDrain.base_json(shaders, bindings), on: conn)
      end
    end

    # Plan 411 ID1-SCHEMA: home's identity rows the fork needs. Every key,
    # alias certificate and cross-signature, so the fork's reader can
    # verify without home. Only the attributions of lines the fork carries
    # under home's ids, and only the writes those name: an attribution
    # names a line, and a left-out line's author is about text the fork
    # does not hold. No root signature: home's roots are not the fork's
    # tree.
    private def self.copy_identity(home : Database, fork : Database) : Nil
      lines = fork.db.query_all("SELECT stable_id FROM blocks UNION SELECT stable_id FROM guidance_blocks",
        as: String).to_json
      attributed = home.db.query_all(
        "SELECT DISTINCT write_id FROM line_attributions WHERE line_stable_id IN (SELECT value FROM json_each(?))",
        lines, as: String).to_json
      # The tables copied whole are `Fresh::IDENTITY_TABLES`, so a fresh
      # fork's digest covers exactly what this copies, and the filtered
      # ones are filtered the same way there (`Fresh.identity`).
      chosen = Fresh::IDENTITY_TABLES.to_h { |table| {table, {"1", [] of DB::Any}} }
      chosen["line_attributions"] = {"line_stable_id IN (SELECT value FROM json_each(?))", [lines.as(DB::Any)]}
      chosen["attribution_writes"] = {"write_id IN (SELECT value FROM json_each(?))", [attributed.as(DB::Any)]}
      # Who wrote each guidance text, only for the notes this fork holds:
      # a subtree fork is not sent the rest, so it is not told who signed
      # them (GUIDE-SIGN). Its own "Linked from home" folder is new and has
      # no rows at home.
      notes = fork.db.query_all("SELECT stable_id FROM notes", as: String).to_json
      chosen["guidance_writes"] = {"note_stable_id IN (SELECT value FROM json_each(?))", [notes.as(DB::Any)]}
      # Who wrote each shader source the fork is given, so a signed sticker
      # draws there without asking (SHADER-TRUST). `#copy_decoration` copies
      # every shader home holds, so this picks home's rows for home's
      # shaders; it runs first, so it cannot ask the fork.
      chosen["shader_writes"] = {ShaderWrites::HELD, ShaderWrites.held_args(home.db)}
      rows = Import::IdentityRows.new
      chosen.each do |table, (where, args)|
        columns = Migrate.carried_columns(home.db, table)
        found = [] of Array(DB::Any)
        # In the order the rows arrived here, so the fork's reader can tell
        # which arrived last (`Attribution.line_author`). A `WHERE` on the
        # key reads it through its covering index, in key order, otherwise
        # (measured: `SEARCH ... USING COVERING INDEX`).
        home.db.query("SELECT #{columns.join(", ")} FROM #{table} WHERE #{where} ORDER BY rowid", args: args) do |rs|
          rs.each { found << columns.map { rs.read.as(DB::Any) } }
        end
        rows[table] = {columns, found}
      end
      WriteTransaction.open(fork.db) do |conn|
        Import.union_identity!(conn, rows)
        # The fork is home's notebook for links (ADR-0059): `Database.create`
        # minted it an id of its own, which is replaced by home's here, in the
        # window that gives it home's link rows. A fork that kept its own id
        # would be a different notebook, and those rows would verify nowhere.
        conn.exec("UPDATE notebook_identity SET id = ?", home.notebook_id)
      end
    end
  end
end
