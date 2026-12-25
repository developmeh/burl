require "db"
require "uri"
require "./merkle"

module Burl
  # The trees that taking a whole arrival back needs (note 3071): the base it
  # was merged from, this notebook just before it and just after, and for
  # each undo the trees it was pressed on and left.
  #
  # A pin here holds its tree against compaction and is nothing else. No base
  # search reads it (`Merkle#named_rows`, `#named_trees`) and nothing that
  # leaves this notebook carries it: the tree from just after an arrival,
  # offered as a base to a computer that never took it, reads what this one
  # had written before as deleted.
  module ArrivalPins
    PREFIX = "arrival-pin:"
    BASE   = "#{PREFIX}base"
    BEFORE = "#{PREFIX}before"
    MERGED = "#{PREFIX}merged"

    def self.name?(name : String) : Bool
      name.starts_with?(PREFIX)
    end

    # One set, for the newest arrival: an older one is not undone once a
    # later one came. In the drain's own transaction.
    def self.drain!(store : Merkle, import_id : String, base : String, before : String,
                    merged : String) : Nil
      store.pin!(BASE, base, import_id)
      store.pin!(BEFORE, before, import_id)
      store.pin!(MERGED, merged, import_id)
    end

    # An arrival's own trees go with its History row. The pins of an undo
    # stay until they are as old as History keeps.
    def self.drop_orphans!(db) : Nil
      db.exec(<<-SQL, BASE, BEFORE, MERGED)
        DELETE FROM merkle_roots
        WHERE name IN (?, ?, ?)
          AND 'import ' || coalesce(reason, '') NOT IN (
            SELECT reason FROM merkle_roots WHERE kind = 'history' AND reason IS NOT NULL)
        SQL
    end

    # Takes the pins out of a file just copied from this notebook. Their
    # objects stay until the copy's first compaction, unnamed.
    def self.strip_copy!(path : String) : Nil
      encoded = URI.encode_path(File.expand_path(path))
      DB.open("sqlite3://#{encoded}?initial_pool_size=1&max_pool_size=1&max_idle_pool_size=1") do |db|
        # A notebook from before there were any trees is copied as it stands.
        next if db.scalar("SELECT count(*) FROM sqlite_schema WHERE type = 'table' AND name = 'merkle_roots'").as(Int64).zero?
        db.exec "DELETE FROM merkle_roots WHERE name LIKE '#{PREFIX}%'"
      end
    end
  end
end
