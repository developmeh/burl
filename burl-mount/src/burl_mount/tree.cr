require "./kept_folder"
require "./names"

module Burl
  module Mount
    # One note as the folder shows it: its text and what names and dates it.
    # `version` is the note's stored hash, what `burl_note_read` answers as
    # `hash`. Guidance, remarks and marks are not here, so the folder cannot
    # show them.
    record NoteRow, id : Int64, parent_id : Int64?, stable_id : String,
      title : String, format : String, extension : String?, updated_at : Time,
      version : String, body : String

    # One name in a folder: a note's file, or the folder of its children.
    record Child, name : String, note : NoteRow, folder : Bool

    # The notes of one moment as folders of files. Built whole and never
    # changed, so what one listing and the lookups after it see agrees.
    class Tree
      @folders = {} of String? => Array(Child)
      @by_name = {} of {String?, String} => Child
      @notes = {} of String => NoteRow
      @parents = Set(String).new

      # `rows` are the notes to show, in any order, with nothing in Deleted
      # among them. A note whose parent is not among them is left out.
      def initialize(rows : Array(NoteRow))
        by_parent = rows.group_by(&.parent_id)
        pending = [{nil.as(String?), by_parent[nil]?}]
        while entry = pending.pop?
          key, notes = entry
          next unless notes
          names = Names.folder(notes.map do |n|
            Names::Entry.new(n.stable_id, n.title, n.format, n.extension)
          end, key ? [] of String : [KeptFolder::NAME])
          children = [] of Child
          notes.each do |note|
            @notes[note.stable_id] = note
            named = names[note.stable_id]
            children << Child.new(named.file, note, false)
            if under = by_parent[note.id]?
              children << Child.new(named.folder, note, true)
              @parents << note.stable_id
              pending << {note.stable_id.as(String?), under}
            end
          end
          children.sort_by!(&.name)
          children.each { |c| @by_name[{key, c.name}] = c }
          @folders[key] = children
        end
      end

      # The names in the folder of `stable_id`, or of the top for nil.
      def children(stable_id : String?) : Array(Child)
        @folders[stable_id]? || [] of Child
      end

      def child(stable_id : String?, name : String) : Child?
        @by_name[{stable_id, name}]?
      end

      def note(stable_id : String) : NoteRow?
        @notes[stable_id]?
      end

      # Whether the note has a folder: it is shown and has children.
      def folder?(stable_id : String) : Bool
        @parents.includes?(stable_id)
      end
    end
  end
end
