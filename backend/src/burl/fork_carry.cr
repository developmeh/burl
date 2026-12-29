require "./decor_drain"
require "./file_settings"
require "./write_transaction"
require "./import"
require "./identity_rows"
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
    private def self.copy_decoration(rows : Rows, fork : Database) : Nil
      shaders, bindings, reaches = rows.shaders, rows.bindings, rows.reaches
      return if shaders.empty? && bindings.empty? && reaches.empty?
      WriteTransaction.open(fork.db) do |conn|
        shaders.each { |s| Shaders.insert_on!(conn, s.name, s.source, s.created_at, s.updated_at) }
        bindings.each { |b| Bindings.insert_on!(conn, b.region, b.shader, b.created_at, b.updated_at) }
        settings = FileSettings.new(fork.db, Merkle.new(conn))
        reaches.each { |(key, value)| settings.set!(key, value, on: conn) }
        settings.set!("decor_base", DecorDrain.base_json(shaders, bindings), on: conn)
      end
    end

    # Home's identity rows the fork was read with (`.identity_of`).
    private def self.copy_identity(rows : Rows, fork : Database) : Nil
      WriteTransaction.open(fork.db) do |conn|
        Identity::Rows.union!(conn, rows.identity)
        # The fork is home's notebook for links (ADR-0059): `Database.create`
        # minted it an id of its own, which is replaced by home's here, in the
        # window that gives it home's link rows. A fork that kept its own id
        # would be a different notebook, and those rows would verify nowhere.
        conn.exec("UPDATE notebook_identity SET id = ?", rows.notebook_id)
      end
    end
  end
end
