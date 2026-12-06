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
    def self.mark_copy_sql(copy_id : String) : String
      "UPDATE published_copies SET is_copy = 1 WHERE copy_id = '#{copy_id}';"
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
  end
end
