require "./database"
require "./merkle"

module Burl
  # Finds notes past drains deleted that neither side had deleted (BUG
  # MERKLEORPHAN, plan 280). Before the fix, `Merkle::Diff` reported the
  # children of a note moved under a parent the other side lacked as
  # removed, and a drain deleted them at home. This reads the record every
  # drain leaves and names what was lost, without writing anything.
  #
  # ## The test, and why it needs no diff
  #
  # A note is lost when it was in home's tree just before the drain
  # (`imports.pre_import_root`), and in the copy's tree the drain read
  # (`theirs_root`), and not in the tree the drain produced
  # (`merged_root`). Home had it and the copy had it, so nobody deleted it;
  # no correct drain removes such a note. The test reads the three trees
  # and runs no diff, so it does not share the bug it looks for.
  #
  # ## What it cannot see
  #
  # A drain keeps its pre-import tree as a history root and its copy's
  # tree as a pin, and `Database#compact!` retires both in time. A drain
  # whose trees are gone is reported as one that cannot be checked, never
  # as clean.
  module DrainAudit
    # A note the drain deleted. `text` is its body from the pre-import
    # tree, nil when that tree's blocks are gone. `at_home` says whether a
    # note with this stable id is in the notebook now, restored or
    # re-created since.
    record Lost, stable_id : String, title : String, text : String?, at_home : Bool

    enum State
      Clean
      Lossy
      # A tree the test needs is no longer in the store.
      Unknown
      # The merged tree is gone, and the two before it are kept. `lost`
      # holds the notes both sides had that are not in the notebook now:
      # the drain deleted them, or somebody did after it.
      Suspect
      # Begun and never finished: the drain rolled back, or is running.
      Unfinished
    end

    record Finding, import_id : String, started_at : String, copy_id : String?,
      state : State, lost : Array(Lost), missing : Array(String)

    def self.run(db : Database) : Array(Finding)
      store = db.merkle
      at_home = Set(String).new
      db.db.query("SELECT stable_id FROM notes") do |rs|
        rs.each { at_home << rs.read(String) }
      end

      rows = [] of {String, String, String?, Bytes, Bytes?, Bytes?}
      db.db.query(<<-SQL) do |rs|
        SELECT import_id, started_at, copy_id, theirs_root, pre_import_root, merged_root
        FROM imports ORDER BY started_at
        SQL
        rs.each do
          rows << {rs.read(String), rs.read(String), rs.read(String?), rs.read(Bytes),
                   rs.read(Bytes?), rs.read(Bytes?)}
        end
      end

      rows.map do |(import_id, started_at, copy_id, theirs, pre, merged)|
        unless pre && merged
          next Finding.new(import_id, started_at, copy_id, State::Unfinished, [] of Lost, [] of String)
        end
        trees = {"pre-import" => Merkle.hex(pre), "copy" => Merkle.hex(theirs), "merged" => Merkle.hex(merged)}
        notes = trees.transform_values { |root| notes_of(store, root) }
        missing = notes.select { |_, found| found.nil? }.keys
        before = notes["pre-import"]
        copy = notes["copy"]
        if missing == ["merged"] && before && copy
          gone = lost_from(store, before, copy, at_home) { |sid| at_home.includes?(sid) }
          next Finding.new(import_id, started_at, copy_id, State::Suspect, gone, missing)
        end
        unless missing.empty?
          next Finding.new(import_id, started_at, copy_id, State::Unknown, [] of Lost, missing)
        end
        after = notes["merged"].not_nil!
        lost = lost_from(store, before.not_nil!, copy.not_nil!, at_home) { |sid| after.has_key?(sid) }
        Finding.new(import_id, started_at, copy_id, lost.empty? ? State::Clean : State::Lossy, lost, [] of String)
      end
    end

    # The notes in both `before` and `copy` that `kept` says are gone.
    private def self.lost_from(store : Merkle, before : Hash(String, Merkle::NoteObject),
                               copy : Hash(String, Merkle::NoteObject), at_home : Set(String),
                               & : String -> Bool) : Array(Lost)
      before.keys.select { |sid| copy.has_key?(sid) && !yield(sid) }.sort!.map do |sid|
        object = before[sid]
        Lost.new(sid, object.title, text_of(store, object), at_home.includes?(sid))
      end
    end

    # Every note object under `root`, by stable id, or nil when any object
    # on the way has been collected.
    private def self.notes_of(store : Merkle, root : String) : Hash(String, Merkle::NoteObject)?
      found = {} of String => Merkle::NoteObject
      queue = store.root_children(root)
      while hash = queue.pop?
        object = store.note_object?(hash) || return nil
        found[object.stable_id] = object
        queue.concat(object.children)
      end
      found
    rescue Merkle::Error
      nil
    end

    private def self.text_of(store : Merkle, object : Merkle::NoteObject) : String?
      store.body_of(object)
    rescue Merkle::Error
      nil
    end
  end
end
