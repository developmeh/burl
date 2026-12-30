require "./merkle"
require "./note_log"
require "./sort_key"

module Burl
  # Two sibling notes under one sort key. The tree hash orders children by
  # the key alone, so twins come in rowid order, which differs from file to
  # file, and one file's tree cannot then be checked out in another. No
  # write leaves two, and a pair already in a file is moved apart.
  #
  # The key a twin takes is its old key, cut to `SortKey::NOTE_MADE`, with the
  # suffix of its own stable id. It depends on nothing else, so two copies
  # repaired apart write the same key.
  module SortTwins
    GROUPS = "SELECT parent_id, sort_key FROM notes GROUP BY parent_id, sort_key HAVING count(*) > 1"

    def self.any?(session : DB::Database | DB::Connection) : Bool
      !session.query_one?("SELECT 1 FROM (#{GROUPS}) LIMIT 1", as: Int64).nil?
    end

    # The key `stable_id` takes under `parent_id` when it asks for `key`.
    def self.free(conn : DB::Connection, parent_id : Int64?, key : String, stable_id : String) : String
      suffixed(key, stable_id) do |asked|
        !conn.query_one?("SELECT 1 FROM notes WHERE parent_id IS ? AND sort_key = ? AND stable_id <> ? LIMIT 1",
          parent_id, asked, stable_id, as: Int64).nil?
      end
    end

    # What a repair keeps of a key.
    def self.head(key : String) : String
      key.size > SortKey::NOTE_MADE ? key[0, SortKey::NOTE_MADE] : key # rule:repairhead
    end

    # The key a repair of `stable_id` under `key` writes first.
    def self.repaired(key : String, stable_id : String) : String
      head(key) + SortKey.suffix_for(stable_id)
    end

    # `key` while nothing holds it, else its repair, lengthened until the
    # block says nothing holds that. Each try after the first is longer than
    # the last, so it ends within one try per key held.
    private def self.suffixed(key : String, stable_id : String, & : String -> Bool) : String
      return key unless yield key
      key = repaired(key, stable_id)
      while yield key
        key += SortKey.suffix_for(stable_id) # rule:freekey
      end
      key
    end

    # `.repair!`'s moves for one parent's children held in memory, each as
    # {stable id, sort key}: the new key of each child that moves.
    def self.apart(children : Array({String, String})) : Hash(String, String)
      held = children.map(&.[1]).to_set
      moved = {} of String => String
      children.group_by(&.[1]).to_a.sort_by!(&.[0]).each do |(key, shared)|
        shared.map(&.[0]).sort!.skip(1).each do |stable_id|
          taken = suffixed(key, stable_id) { |asked| held.includes?(asked) }
          held << taken
          moved[stable_id] = taken
        end
      end
      moved
    end

    # Whether `key` is what a repair of `stable_id` under `base` writes.
    def self.repair_of?(base : String?, key : String?, stable_id : String) : Bool
      return false unless base && key
      key == repaired(base, stable_id)
    end

    # Moves every twin apart: the smallest stable id keeps the key, and each
    # other takes its own, as an ordinary logged move. `rehash` is false
    # only for a caller that rebuilds the whole tree afterwards. Returns how
    # many notes moved.
    def self.repair!(conn : DB::Connection, rehash : Bool = true) : Int32
      moved = 0
      store = Merkle.new(conn)
      loop do
        groups = conn.query_all(GROUPS, as: {Int64?, String})
        break if groups.empty?
        groups.group_by(&.first).each do |parent_id, shared|
          # Read once for all of a parent's twins: the index is by parent
          # alone, so asking per note would read every sibling each time.
          held = conn.query_all("SELECT sort_key FROM notes WHERE parent_id IS ?", parent_id, as: String).to_set
          shared.each do |(_, key)|
            rows = conn.query_all("SELECT id, stable_id FROM notes WHERE parent_id IS ? AND sort_key = ? " \
                                  "ORDER BY stable_id", parent_id, key, as: {Int64, String})
            rows.skip(1).each do |(id, stable_id)| # rule:firstkeeps
              taken = suffixed(key, stable_id) { |asked| held.includes?(asked) }
              held << taken
              conn.exec("UPDATE notes SET sort_key = ? WHERE id = ?", taken, id)
              store.recompute!(id) if rehash
              NoteLog.append!(conn, id, "move", parent_id, key)
              moved += 1
            end
          end
          # Once for the parent and what is above it, however many moved.
          store.touch!(parent_id) if rehash
        end
      end
      moved
    end
  end
end
