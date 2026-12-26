require "digest/sha256"
require "../notes"
require "./trigger_seen"

module Burl
  module Recipe
    # What changed under the note a `Trigger:` line names (note 2871). No
    # write is hooked: the hashes of the notes directly under it are compared
    # with what was seen, so it does not matter who wrote. A note is read only
    # when the hash of it and all below it moved.
    module Trigger
      # A note directly under the watched one, as `note_hashes` has it.
      private record Under, id : Int64, stable_id : String, hash : String

      # What is under `watched` now, every note of it read: what an accept
      # keeps, so that no change before it starts a run.
      def self.look(notes : Notes, watched : Note) : Seen::Entry
        entry = Seen::Entry.new(watched.stable_id)
        mark!(notes, entry)
        under(notes, watched.id).each do |child|
          seen_of(notes, child).try { |now| entry.children[child.stable_id] = now }
        end
        entry
      end

      # The notes whose content is not what `entry` has, by stable id, each
      # with what it is now, nil for one no longer there. A note whose hash
      # moved for something deeper down is taken as seen here, in `entry`.
      def self.changes(notes : Notes, entry : Seen::Entry) : Hash(String, Seen::Child?)
        found = {} of String => Seen::Child?
        watched = notes.resolve_stable_id(entry.parent)
        there = Set(String).new
        under(notes, watched).each do |child|
          there << child.stable_id
          was = entry.children[child.stable_id]?
          next if was && was.hash == child.hash
          now = seen_of(notes, child) || next
          if was && was.body == now.body && (was.place == now.place || repaired_from?(notes, child, was))
            entry.children[child.stable_id] = now
          else
            found[child.stable_id] = now
          end
        end if watched
        entry.children.each_key { |id| found[id] = nil unless there.includes?(id) }
        found
      end

      # Takes `found`, as it was when `.changes` read it, as seen. A write made
      # since is new at the next check.
      def self.apply!(entry : Seen::Entry, found : Hash(String, Seen::Child?)) : Nil
        found.each do |id, now|
          now ? (entry.children[id] = now) : entry.children.delete(id)
        end
      end

      # Takes the notes a triggered run wrote as they are now, so its own
      # writes start nothing. Only theirs: what another program wrote while it
      # ran is still new, and so is a note in `keep`, a change not yet run for.
      def self.take!(notes : Notes, entry : Seen::Entry, wrote : Array(Int64),
                     keep : Array(String)? = nil) : Nil
        return if wrote.empty?
        watched = notes.resolve_stable_id(entry.parent) || return
        here = under(notes, watched).to_h { |child| {child.id, child} }
        wrote.each do |id|
          child = here[id]?
          stable_id = child.try(&.stable_id) || notes.find(id).try(&.stable_id) || next
          next if keep.try(&.includes?(stable_id))
          if child
            seen_of(notes, child).try { |now| entry.children[child.stable_id] = now }
          else
            entry.children.delete(stable_id)
          end
        end
      end

      # Reads again, in `found`, the changes a run has since written on, so
      # that taking them takes its write too.
      def self.refresh!(notes : Notes, entry : Seen::Entry, found : Hash(String, Seen::Child?),
                        wrote : Array(Int64)) : Nil
        return if wrote.empty? || found.empty?
        watched = notes.resolve_stable_id(entry.parent) || return
        here = under(notes, watched).to_h { |child| {child.id, child} }
        wrote.each do |id|
          child = here[id]?
          stable_id = child.try(&.stable_id) || notes.find(id).try(&.stable_id) || next
          found[stable_id] = child.try { |there| seen_of(notes, there) } if found.has_key?(stable_id)
        end
      end

      private def self.under(notes : Notes, watched : Int64) : Array(Under)
        Merkle.settle(notes.session, watched)
        notes.session.query_all(<<-SQL, watched, Note::VIEW_FORMAT, as: {Int64, String, String}).map { |row| Under.new(*row) }
          SELECT n.id, n.stable_id, hex(h.hash) FROM notes n JOIN note_hashes h ON h.note_id = n.id
           WHERE n.parent_id = ? AND n.format != ?
          SQL
      end

      # The note's own content: its title, place, whether it is put away, and
      # its text. Not what is under it.
      private def self.seen_of(notes : Notes, child : Under) : Seen::Child?
        note = notes.find(child.id) || return nil
        Seen::Child.new(child.hash, Digest::SHA256.hexdigest(note.body), place_of(note, note.sort_key))
      end

      # A key counts as far as a repair keeps it (`SortTwins.head`), so a
      # repaired note keeps its place. Two things follow for a key over that
      # length: a move between two that begin alike is not seen, and a place
      # recorded whole by an earlier release reads as changed once.
      private def self.place_of(note : Note, sort_key : String) : String
        Digest::SHA256.hexdigest({note.title, SortTwins.head(sort_key), note.archived?, note.format}.to_json) # rule:placehead
      end

      # Whether all that changed in its place is a repair of a shared sort
      # key (`SortTwins`), which nobody asked for and nothing is to run on.
      private def self.repaired_from?(notes : Notes, child : Under, was : Seen::Child) : Bool
        note = notes.find(child.id) || return false
        before = note.sort_key.rchop(SortKey.suffix_for(note.stable_id))
        SortTwins.repair_of?(before, note.sort_key, note.stable_id) &&
          was.place == place_of(note, before) # rule:repairunseen
      end
    end
  end
end
