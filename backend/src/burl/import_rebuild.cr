require "./import"

module Burl
  # An import of a copy that does not match its own record, taken on a
  # person's say (plan 2542, REBUILDWAY; DESIGN 2689). The import rebuilds
  # the record of its own working copy from that copy's rows and reads it
  # again as a file burl never stamped: no lineage, so no sender, nothing
  # written back into the copy, and home's record of the lineage left as
  # it was. The file the person named is never opened for writing.
  #
  # Only a whole copy is taken this way. A fork's scope is found through
  # its stamp, so a fork is told apart first, on the file as it arrived,
  # and stays stopped.
  module Import
    # `RECORD_MISMATCH`, raised as its own class so a surface can ask
    # whether the person can be offered the rebuild: false for a fork.
    class RecordMismatch < Refused
      getter? way_through : Bool

      def initialize(@way_through : Bool)
        super(RECORD_MISMATCH)
      end
    end

    # The pins only `Fork.write!` sets.
    FORK_PINS = {"fork_of", "guidance_from_home"}

    # Whether the copy claims, in any way an import reads, to be a fork:
    # a pin in its settings rows, which a rebuild would publish; a pin in
    # the record it arrived with; a base it was vouched for by; or a stamp
    # whose tree, as home recorded it, is a forked note beside its folder.
    private def self.fork_claimed?(conn : DB::Connection, tconn : DB::Connection, claims : Claims) : Bool
      return true if claims.vouched                                             # rule:rebuildvouched
      return true if FORK_PINS.any? { |pin| FileSettings.value_on(tconn, pin) } # rule:rebuildrows
      recorded = Merkle.new(tconn).root_settings(claims.theirs_root).try(&.pairs.to_h) || {} of String => String
      return true if FORK_PINS.any? { |pin| recorded[pin]? } # rule:rebuildrecord
      written_as_fork?(conn, claims.copy_id)                 # rule:rebuildstamp
    rescue Merkle::Error
      # A record or a tree that cannot be read answers nothing, so the
      # copy is not shown to be whole.
      true
    end

    # `.fork_shape`'s test of a stamped copy with no pin: the tree home
    # recorded for it holds one note home has and the folder, which home
    # does not.
    private def self.written_as_fork?(conn : DB::Connection, copy_id : String?) : Bool
      store = Merkle.new(conn)
      original = original_tree(store, conn, copy_id) || return false
      at_home = Notes.all_stable_ids(conn).to_set
      tops = store.root_children(original).map { |hash| store.note_object(hash) }
      folders, others = tops.partition { |n| n.title == Fork::LINKED_FOLDER && !at_home.includes?(n.stable_id) }
      others.size == 1 && folders.size == 1 && at_home.includes?(others[0].stable_id)
    end

    # The working copy read, and whether its record was rebuilt first. A
    # copy that matches its record is read as it always was, whatever
    # `rebuild_record` says. One that does not is stopped, unless the
    # person said to go on and it is a whole copy: then its record is
    # rebuilt and it is read again with its stamp ignored, and the record
    # is checked again on that read, so a rebuild that changed nothing
    # stops as before.
    #
    # The open copy is closed here on every refusal.
    private def self.read_or_rebuild(db : Database, scratch : String, rebuild_record : Bool) : {Database, Source, Bool}
      opened = Database.open_reader(scratch, read_only: true)
      begin
        return {opened, read_file(db, opened), false}
      rescue ex : RecordMismatch
        opened.close
        raise ex unless rebuild_record && ex.way_through? # rule:rebuildsay
      rescue ex
        opened.close
        raise ex
      end
      rebuild_scratch!(scratch)
      opened = Database.open_reader(scratch, read_only: true)
      begin
        {opened, read_file(db, opened, unstamped: true), true}
      rescue ex
        opened.close
        raise ex
      end
    end

    # The working copy's record, made again from its rows. A reader's
    # open, since `Database.open` can publish a root by itself; and the
    # working copy only, which is this import's own.
    private def self.rebuild_scratch!(scratch : String) : Nil
      writer = Database.open_reader(scratch, query_only: false)
      begin
        writer.merkle.rebuild! # rule:rebuildruns
      ensure
        writer.close
      end
    end
  end
end
