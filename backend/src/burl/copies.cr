require "db"
require "./merkle"

module Burl
  # The record of each copy, `published_copies` (ADR-0026, #219): on home,
  # one row per copy it published (`is_copy = 0`), stamped consumed when a
  # drain takes it in; in a copy, the row that makes it one (`is_copy = 1`).
  # The seventh record kind to get methods of its own (plan 2184 RECORDS-7,
  # ADR-0069 R1).
  #
  # Roots are hex here, as `Merkle`'s methods take them; the table holds
  # them as bytes. No method opens a transaction: each caller is inside the
  # write it means its row to land with, beside the pin that names it.
  module Copies
    @@seeded_ids = 0

    # A new copy's id: random, or under the render harness's pinned seed
    # (`BURL_STABLE_ID_SEED`, `Notes.seeded_stable_id`'s variable) a stream
    # of its own, so a scenario's copy is "copy 3f2a" in every run (the
    # proposal pane names a sender by it, MR-PANE) without moving the
    # notes' own seeded ids.
    def self.new_id : String
      if seed = ENV[Notes::ENV_VAR_STABLE_ID_SEED]?.try(&.strip).presence
        @@seeded_ids += 1
        return Digest::SHA256.hexdigest("#{seed}/copy/#{@@seeded_ids}")[0, 32]
      end
      UUID.random.hexstring
    end

    # Records copy `copy_id` of the tree `fork_root`: home's record of a
    # copy it published, or a copy's record of being one.
    def self.record!(conn : DB::Connection, copy_id : String, fork_root : String, is_copy : Bool,
                     holder : String? = nil) : Nil
      conn.exec("INSERT INTO published_copies (copy_id, fork_root, is_copy, holder) VALUES (?, ?, ?, ?)",
        copy_id, Merkle.bin(fork_root), is_copy ? 1 : 0, holder)
    end

    # Drops copy `copy_id`'s record, whichever side it is.
    def self.forget!(conn : DB::Connection, copy_id : String) : Nil
      conn.exec("DELETE FROM published_copies WHERE copy_id = ?", copy_id)
    end

    # The statement that turns home's record of `copy_id`, carried into a
    # file copied whole, into that file's record of being the copy. Text,
    # for `Database.mark_as_copy`, which runs it on a raw handle before the
    # file is opened as a notebook. `copy_id` is one this process minted
    # as hex, never input.
    #
    # The base it records is the copy's own live root, so it is the tree
    # the copy holds, and the copy's pin names that root too.
    def self.mark_copy_sql(copy_id : String) : String
      live = "(SELECT hash FROM merkle_roots WHERE name = '#{Merkle::LIVE_ROOT}')"
      "UPDATE published_copies SET is_copy = 1, fork_root = #{live} WHERE copy_id = '#{copy_id}';" \
      "UPDATE merkle_roots SET hash = #{live} WHERE name = 'fork:#{copy_id}';"
    end

    # Home's base for copy `copy_id` becomes `root`, the tree the copy was
    # found to hold.
    def self.rebase!(conn : DB::Connection, copy_id : String, root : String) : Nil
      conn.exec("UPDATE published_copies SET fork_root = ? WHERE copy_id = ? AND is_copy = 0",
        Merkle.bin(root), copy_id)
    end

    # Every copy home published and has not forgotten, newest first: copy
    # id, root, when it was consumed (nil when not yet) and when it was
    # made.
    def self.published(session : DB::Database | DB::Connection) : Array({String, String, String?, String})
      session.query_all(<<-SQL, as: {String, Bytes, String?, String}).map { |(id, root, consumed, created)| {id, Merkle.hex(root), consumed, created} }
        SELECT copy_id, fork_root, consumed_at, created_at
        FROM published_copies WHERE is_copy = 0
        ORDER BY created_at DESC
        SQL
    end

    # Whether home published `copy_id` and has not forgotten it.
    def self.published?(session : DB::Database | DB::Connection, copy_id : String) : Bool
      !session.query_one?("SELECT 1 FROM published_copies WHERE copy_id = ? AND is_copy = 0", copy_id, as: Int64).nil?
    end

    # The copy id of the copy this file is, or nil when it is not one.
    def self.own_copy_id(session : DB::Database | DB::Connection) : String?
      session.query_one?("SELECT copy_id FROM published_copies WHERE is_copy = 1 LIMIT 1", as: String)
    end

    # The copy id of the copy this file is, and when its row was made; nil
    # when it is not one.
    def self.own(session : DB::Database | DB::Connection) : {String, String}?
      session.query_one?("SELECT copy_id, created_at FROM published_copies WHERE is_copy = 1 LIMIT 1",
        as: {String, String})
    end

    # The root of every copy this file is (`is_copy = 1`).
    def self.own_roots(session : DB::Database | DB::Connection) : Array(String)
      session.query_all("SELECT fork_root FROM published_copies WHERE is_copy = 1", as: Bytes).map { |root| Merkle.hex(root) }
    end

    # Each copy this file is, with its root: its claims to a lineage. In
    # copy-id order when `ordered`, else in table order.
    def self.own_claims(session : DB::Database | DB::Connection, ordered : Bool = false) : Array({String, String})
      session.query_all("SELECT copy_id, fork_root FROM published_copies WHERE is_copy = 1#{ordered ? " ORDER BY copy_id" : ""}",
        as: {String, Bytes}).map { |(id, root)| {id, Merkle.hex(root)} }
    end

    # The root recorded for copy `copy_id`, on either side, or nil.
    def self.fork_root_of(session : DB::Database | DB::Connection, copy_id : String) : String?
      session.query_one?("SELECT fork_root FROM published_copies WHERE copy_id = ?", copy_id, as: Bytes).try { |root| Merkle.hex(root) }
    end

    # Home's record of copy `copy_id` as a retirement reads it: whether it
    # was consumed, its root, and the root last consumed; nil when home
    # did not publish it.
    def self.retire_row(session : DB::Database | DB::Connection, copy_id : String) : {Bool, String, String?}?
      session.query_one?(<<-SQL, copy_id, as: {Int64, Bytes, Bytes?}).try { |(consumed, root, last)| {consumed == 1, Merkle.hex(root), last.try { |b| Merkle.hex(b) }} }
        SELECT consumed_at IS NOT NULL, fork_root, consumed_root
        FROM published_copies WHERE copy_id = ? AND is_copy = 0
        SQL
    end

    # The holder home recorded for copy `copy_id`, or nil for none or no
    # such copy.
    def self.holder_of(session : DB::Database | DB::Connection, copy_id : String) : String?
      session.query_one?("SELECT holder FROM published_copies WHERE copy_id = ? AND is_copy = 0", copy_id, as: String?)
    end

    # RECORDS-7b: what the drains, a checkout and a sync read and write.

    # Home's record of copy `copy_id`: the root it published and the root
    # last consumed (nil before the first drain); nil when home did not
    # publish it.
    def self.lineage(session : DB::Database | DB::Connection, copy_id : String) : {String, String?}?
      session.query_one?("SELECT fork_root, consumed_root FROM published_copies WHERE copy_id = ? AND is_copy = 0",
        copy_id, as: {Bytes, Bytes?}).try { |(root, last)| {Merkle.hex(root), last.try { |b| Merkle.hex(b) }} }
    end

    # The root home published as copy `copy_id`, or nil.
    def self.published_root(session : DB::Database | DB::Connection, copy_id : String) : String?
      session.query_one?("SELECT fork_root FROM published_copies WHERE copy_id = ? AND is_copy = 0",
        copy_id, as: Bytes).try { |root| Merkle.hex(root) }
    end

    # The base a drain of copy `copy_id` merges from: the root last
    # consumed, else the root published; nil when home did not publish it.
    def self.recorded_base(session : DB::Database | DB::Connection, copy_id : String) : String?
      Merkle.hex?(session.query_one?(
        "SELECT COALESCE(consumed_root, fork_root) FROM published_copies WHERE copy_id = ? AND is_copy = 0",
        copy_id, as: Bytes?))
    end

    # When home last consumed copy `copy_id`, else when it published it;
    # nil when home did not publish it. Orders a copy's claims.
    def self.claimed_at(session : DB::Database | DB::Connection, copy_id : String) : String?
      session.query_one?("SELECT COALESCE(consumed_at, created_at) FROM published_copies WHERE copy_id = ? AND is_copy = 0",
        copy_id, as: String?)
    end

    # Whether this file holds any record of copy `copy_id`, either side.
    def self.known?(session : DB::Database | DB::Connection, copy_id : String) : Bool
      !session.query_one?("SELECT 1 FROM published_copies WHERE copy_id = ?", copy_id, as: Int64).nil?
    end

    # Every record of a copy this file is, whole: copy id, root, when and
    # what it last consumed, when it was made, and its holder.
    def self.own_rows(session : DB::Database | DB::Connection) : Array({String, String, String?, String?, String, String?})
      session.query_all(<<-SQL, as: {String, Bytes, String?, Bytes?, String, String?}).map { |(id, root, at, last, created, holder)| {id, Merkle.hex(root), at, last.try { |b| Merkle.hex(b) }, created, holder} }
        SELECT copy_id, fork_root, consumed_at, consumed_root, created_at, holder
        FROM published_copies WHERE is_copy = 1
        SQL
    end

    # Writes a record of a copy this file is, exactly as another file held
    # it (`SyncExchange.fill!`).
    def self.carry_in!(conn : DB::Connection, copy_id : String, fork_root : String, consumed_at : String?,
                       consumed_root : String?, created_at : String, holder : String?) : Nil
      conn.exec(<<-SQL, copy_id, Merkle.bin(fork_root), consumed_at, consumed_root.try { |h| Merkle.bin(h) }, created_at, holder)
        INSERT INTO published_copies (copy_id, fork_root, is_copy, consumed_at, consumed_root, created_at, holder)
        VALUES (?, ?, 1, ?, ?, ?, ?)
        SQL
    end

    # Stamps copy `copy_id` consumed now, at `root`: home's record of it
    # (`is_copy` false), or the copy's own record of being it (true). Scoped
    # to the side, so a drain never stamps the other side's row (#219).
    def self.consume!(conn : DB::Connection, copy_id : String, root : String, is_copy : Bool) : Nil
      conn.exec(<<-SQL, Merkle.bin(root), copy_id, is_copy ? 1 : 0)
        UPDATE published_copies
        SET consumed_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now'), consumed_root = ?
        WHERE copy_id = ? AND is_copy = ?
        SQL
    end

    # Marks copy `copy_id` not drained, its consumed root back at its fork
    # root: a revert undid its only drain (REVERT-FIRST). The root stays so
    # the next drain takes the re-drain path, not the first drain's pin match.
    def self.unconsume!(conn : DB::Connection, copy_id : String, fork_root : String) : Nil
      conn.exec("UPDATE published_copies SET consumed_at = NULL, consumed_root = ? WHERE copy_id = ?", Merkle.bin(fork_root), copy_id)
    end

    # Moves copy `copy_id`'s last consumed root back to `root`: a revert
    # undid a later drain.
    def self.rewind!(conn : DB::Connection, copy_id : String, root : String) : Nil
      conn.exec("UPDATE published_copies SET consumed_root = ? WHERE copy_id = ?", Merkle.bin(root), copy_id)
    end

    # Drops every record of a copy this file is: a phone takes a fresh
    # fork's in their place (`SyncExchange.switch!`).
    def self.forget_own!(conn : DB::Connection) : Nil
      conn.exec "DELETE FROM published_copies WHERE is_copy = 1"
    end

    # Drops every record, both sides: a rebuilt file starts from the
    # desk's snapshot, and takes home's records in their place.
    def self.forget_all!(conn : DB::Connection) : Nil
      conn.exec "DELETE FROM published_copies"
    end
  end
end
