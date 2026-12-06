require "db"

module Burl
  # What this file has recorded each sync peer holding (plan 247): one
  # `sync_peers` row per peer and scope, naming the last sync, and one
  # `sync_peer_roots` row per root name that peer was recorded holding.
  # The sixth record kind to get methods of its own (plan 2184 RECORDS-6,
  # ADR-0069 R1). `SyncExchange` and its desk pull (`sync_tree.cr`) reach the
  # two tables only through here.
  #
  # Every method takes the caller's session, and none opens a transaction:
  # each caller is inside the write it means these rows to land with.
  module SyncPeers
    # Records that `peer` holds the roots `names` in `scope`, as well as
    # those already recorded, after the sync `sync_id`, stamped now.
    def self.record!(conn : DB::Connection, peer : String, scope : String, sync_id : String,
                     names : Enumerable(String)) : Nil
      conn.exec(<<-SQL, peer, scope, sync_id)
        INSERT INTO sync_peers (peer, scope, sync_id, synced_at)
        VALUES (?, ?, ?, strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))
        ON CONFLICT (peer, scope) DO UPDATE SET sync_id = excluded.sync_id, synced_at = excluded.synced_at
        SQL
      names.each do |name|
        conn.exec "INSERT OR IGNORE INTO sync_peer_roots (peer, scope, root_name) VALUES (?, ?, ?)", peer, scope, name
      end
    end

    # Whether `peer` has a record in `scope`.
    def self.holds?(session : DB::Database | DB::Connection, peer : String, scope : String) : Bool
      !session.query_one?("SELECT 1 FROM sync_peers WHERE peer = ? AND scope = ?", peer, scope, as: Int64).nil?
    end

    # The root names recorded for `peer` in `scope`.
    def self.roots(session : DB::Database | DB::Connection, peer : String, scope : String) : Set(String)
      session.query_all("SELECT root_name FROM sync_peer_roots WHERE peer = ? AND scope = ?",
        peer, scope, as: String).to_set
    end

    # Drops `peer`'s record in `scope`.
    def self.forget!(session : DB::Database | DB::Connection, peer : String, scope : String) : Nil
      session.exec "DELETE FROM sync_peer_roots WHERE peer = ? AND scope = ?", peer, scope
      session.exec "DELETE FROM sync_peers WHERE peer = ? AND scope = ?", peer, scope
    end

    # Drops `peer`'s records in every scope matching the LIKE pattern
    # `scopes`: a newer send's replacement of the one waiting
    # (`SyncExchange.pending!`).
    def self.forget_like!(session : DB::Database | DB::Connection, peer : String, scopes : String) : Nil
      session.exec "DELETE FROM sync_peer_roots WHERE peer = ? AND scope LIKE ?", peer, scopes
      session.exec "DELETE FROM sync_peers WHERE peer = ? AND scope LIKE ?", peer, scopes
    end

    # Drops every record: a rebuilt file starts from the desk's snapshot,
    # and its records of peers are the desk's, not its own (`SyncExchange.fill!`).
    def self.forget_all!(conn : DB::Connection) : Nil
      conn.exec "DELETE FROM sync_peer_roots"
      conn.exec "DELETE FROM sync_peers"
    end
  end
end
