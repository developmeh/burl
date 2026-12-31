require "./fork"
require "./sync_exchange"

# A fork's tree and the rows a `/sync` answer carries, worked out from one
# reading of home. No notebook is written and no file's bytes are read.
#
# Every object is computed from the rows a fork file would have held, never
# taken from home's store: what nobody hands over here is not in the answer.
# `.build` (fork.cr) writes the same fork to a file, and
# `fork_answer_spec.cr` holds the two equal.
module Burl
  module Fork
    # The objects of a computed tree, read the way `Merkle` is read.
    struct Tree
      def initialize(objects : Array(Merkle::Blob))
        @objects = {} of String => Merkle::Blob
        objects.each { |object| @objects[object.hash] = object }
      end

      def object(hash : String) : String?
        @objects[hash]?.try(&.text)
      end

      def object_kind(hash : String) : String?
        @objects[hash]?.try(&.kind)
      end

      def edges_of(hash : String) : Array(String)
        @objects[hash]?.try(&.children) || [] of String
      end
    end

    # For specs only: called once a computed answer's reading has ended,
    # before anything is worked out from it. Nil outside specs.
    class_property on_answer_read : Proc(Nil)? = nil

    # `objects` come children before parents, each one `root` reaches.
    record Answer, copy_id : String, root : String, note_count : Int32, guidance : String,
      objects : Array(Merkle::Blob), notes : Array(SyncExchange::NoteRow),
      retired : Array(SyncExchange::RetiredRow), identity : Array(SyncExchange::IdentityTable),
      write_conflicts : Array(SyncExchange::ConflictRow) do
      def tree : Tree
        Tree.new(objects)
      end
    end

    # What a build makes up rather than reads: the linked folder's ids and
    # time, and the ids of the guidance lines. A spec hands in the ones a
    # fork file holds; anything left out is made here.
    record Minted, folder_id : String? = nil, folder_line_id : String? = nil,
      folder_created : String? = nil, folder_updated : String? = nil,
      guidance_line_ids : Array(String) = [] of String

    # The linked folder's row, which home does not have.
    private FOLDER = -1_i64
    # How long the one read may take; a save waits 5 s for readers.
    READ_LIMIT = 3.seconds
    # `note_files.role`, as an attach leaves it (schema.sql).
    private EMBEDDED_ROLE = "embedded"

    # The answer for `note_id`, for a peer whose notebook is at `peer_format`.
    def self.answer(home : Database, note_id : Int64, choices : Choices = SERVED_CHOICES,
                    peer_format : Int32 = Migrate::CURRENT_VERSION, copy_id : String = UUID.random.hexstring,
                    minted : Minted = Minted.new, read_limit : Time::Span = READ_LIMIT) : Answer
      minted = minted.copy_with(folder_id: minted.folder_id || Notes.new_stable_id)
      reader = Database.open_reader(home.path, query_only: true, checkpoint_on_close: false, read_only: true)
      begin
        rows, identity = reader.snapshot do
          read = read_rows(reader, note_id, choices, Time.instant + read_limit)
          {read, answer_identity(reader, read, peer_format)}
        end
        on_answer_read.try(&.call)
        compute(rows, identity, choices, copy_id, minted)
      ensure
        reader.close
      end
    end

    # The identity rows `.identity_of` picks, less what `peer_format` cannot
    # hold (`Migrate.carried_for_peer`).
    private def self.answer_identity(home : Database, rows : Rows, peer_format : Int32) : Array(SyncExchange::IdentityTable)
      lines = rows.notes.values.flat_map { |read| read.lines.map(&.[3]) + read.guidance.map(&.[3]) }
      chosen = Identity::Rows.for_fork(home.db, lines.to_json, rows.selection.notes.map(&.stable_id).to_json)
      chosen << ShaderWrites.for_fork(home.db)
      picked = chosen.to_h { |(table, where, args)| {table, {where, args}} }
      Identity::Rows::CARRIED.to_a.map do |table|
        columns, kept = Migrate.carried_for_peer(home.db, table, peer_format)
        found = [] of Array(JSON::Any)
        if pick = picked[table]?
          where = [pick[0], kept].compact.map { |part| "(#{part})" }.join(" AND ").presence
          Identity::Rows.each(home.db, table, columns, where: where, args: pick[1]) do |cells|
            found << cells.map { |cell| SyncExchange.to_json_any(cell) }
          end
        end
        SyncExchange::IdentityTable.new(table, columns, found)
      end
    end

    private def self.compute(rows : Rows, identity : Array(SyncExchange::IdentityTable), choices : Choices,
                             copy_id : String, minted : Minted) : Answer
      selection = rows.selection
      notes = selection.top.map do |note|
        note_row(note, note.id == selection.note.id ? nil : note.parent_id, note.sort_key)
      end
      move_twins!(notes)

      blocks = {} of Int64 => Array(Blocks::Block)
      guidance = {} of Int64 => Array(Blocks::Block)
      unless selection.linked.empty?
        notes << folder_row(selection.note.sort_key, minted)
        blocks[FOLDER] = [Blocks::Block.new(0_i64, FOLDER, SortKey.key_between(nil, nil, DeviceId.current), "", nil,
          minted.folder_line_id || Notes.new_stable_id)]
        key = nil.as(String?)
        selection.linked.each do |note|
          key = SortKey.key_between(key, nil, DeviceId.current)
          notes << note_row(note, FOLDER, key)
        end
      end

      annotations = {} of String => Array(Annotations::Annotation)
      attached = {} of Int64 => Merkle::Attached
      carried = {} of Int64 => Array(SyncExchange::AttachmentRow)
      # A large file is stored once, under the type it was first added with.
      large_types = {} of String => String?
      selection.notes.each do |note|
        read = rows.notes[note.id]
        blocks[note.id] = line_blocks(note.id, read.lines)
        guidance[note.id] = line_blocks(note.id, read.guidance)
        annotations[note.stable_id] = read.remarks
        small = [] of Merkle::FileEntry
        large = [] of Merkle::LinkedEntry
        carried[note.id] = read.files.map do |file|
          Attachments.check_filename!(file.filename)
          mime = file.mime
          if file.size <= Attachments::SQLAR_MAX_BYTES
            small << Merkle::FileEntry.new(file.filename, mime, file.hash)
          else
            large_types[file.hash] = mime unless large_types.has_key?(file.hash)
            mime = large_types[file.hash]
            large << Merkle::LinkedEntry.new(file.hash, EMBEDDED_ROLE, mime, file.filename)
          end
          SyncExchange::AttachmentRow.new(file.filename, mime, file.hash)
        end
        # A fork file holds one file of a name among these, so `.build`
        # fails on two, and so does this.
        raise Error.new("note #{note.stable_id} holds two files of one name") if small.map(&.filename).uniq!.size < small.size
        attached[note.id] = Merkle::Attached.new(small, large, [] of Merkle::ShortcutEntry)
      end
      if text = rows.given.text
        guidance[selection.note.id] = given_blocks(selection.note.id, text, minted)
      end

      tree = Merkle.tree(notes.sort_by(&.sort_key), blocks, guidance, annotations, attached,
        fork_settings(rows).sort_by!(&.[0]))
      Answer.new(copy_id, tree.root_hash, selection.count, rows.given.words, tree.blobs,
        time_rows(selection, carried, minted), retired_of(rows), identity, conflicts_of(rows))
    end

    private def self.note_row(note : Note, parent_id : Int64?, sort_key : String) : Merkle::Row
      Merkle::Row.new(note.id, parent_id, note.stable_id, sort_key, note.title, note.format, note.extension,
        note.icon, note.rich_spans, note.archived?, note.deleted?)
    end

    # `SortTwins.repair!` on the chosen tree, before the linked folder is in it.
    private def self.move_twins!(notes : Array(Merkle::Row)) : Nil
      moved = {} of String => String
      notes.group_by(&.parent_id).each_value do |children|
        moved.merge!(SortTwins.apart(children.map { |row| {row.stable_id, row.sort_key} }))
      end
      notes.map! do |row|
        (key = moved[row.stable_id]?) ? row.copy_with(sort_key: key) : row
      end
    end

    # The folder `Notes#create` makes after the one top note, keyed `top`.
    private def self.folder_row(top : String, minted : Minted) : Merkle::Row
      device = DeviceId.current
      key = SortKey.key_between(top, nil, device)
      key = Notes.nearest_short_key([top], top, device) || key if key.size > SortKey::NOTE_MADE
      Merkle::Row.new(FOLDER, nil, minted.folder_id.not_nil!, key, Notes.fold_title(LINKED_FOLDER, refuse_empty: true),
        "markdown", nil, nil, nil, false)
    end

    private def self.line_blocks(note_id : Int64, lines : Array(Blocks::RawLine)) : Array(Blocks::Block)
      lines.map { |(ordinal, text, spans, stable_id)| Blocks::Block.new(0_i64, note_id, ordinal, text, spans, stable_id) }
    end

    # The given guidance as the lines `.write_from_home` writes.
    private def self.given_blocks(note_id : Int64, text : String, minted : Minted) : Array(Blocks::Block)
      previous = nil.as(String?)
      text.split('\n').map_with_index do |line, at|
        ordinal = SortKey.key_between(previous, nil, DeviceId.current)
        previous = ordinal
        Blocks::Block.new(0_i64, note_id, ordinal, line, nil, minted.guidance_line_ids[at]? || UUID.random.hexstring)
      end
    end

    # The file settings a fork file holds, and no other of home's.
    private def self.fork_settings(rows : Rows) : Array({String, String})
      selection = rows.selection
      pairs = [] of {String, String}
      pairs << {"guidance_enable", "false"} unless rows.given.enabled
      pairs << {"guidance_from_home", selection.note.stable_id} if rows.given.text
      pairs << {"fork_of", selection.note.stable_id}
      pairs << {"home_ids", home_ids_json(selection)}
      unless rows.shaders.empty? && rows.bindings.empty? && rows.reaches.empty?
        pairs.concat(rows.reaches)
        pairs << {"decor_base", DecorDrain.base_json(rows.shaders, rows.bindings)}
      end
      pairs
    end

    # The note rows, by stable id, as `SyncExchange.note_rows` reads them.
    private def self.time_rows(selection : Selection, carried : Hash(Int64, Array(SyncExchange::AttachmentRow)),
                               minted : Minted) : Array(SyncExchange::NoteRow)
      rows = selection.notes.map do |note|
        SyncExchange::NoteRow.new(note.stable_id, note.created_at, note.updated_at, note.view, carried[note.id])
      end
      unless selection.linked.empty?
        now = Time.utc.to_s("%Y-%m-%dT%H:%M:%S.%3NZ")
        rows << SyncExchange::NoteRow.new(minted.folder_id.not_nil!, minted.folder_created || now,
          minted.folder_updated || now, nil, [] of SyncExchange::AttachmentRow)
      end
      rows.sort_by!(&.stable_id)
    end

    private def self.retired_of(rows : Rows) : Array(SyncExchange::RetiredRow)
      retired = rows.notes.values.flat_map(&.remarks).compact_map do |remark|
        remark.retired_at.try { |at| SyncExchange::RetiredRow.new(remark.stable_id, at) }
      end
      retired.sort_by!(&.stable_id)
    end

    # In the order a fork file takes them: note by note, as chosen.
    private def self.conflicts_of(rows : Rows) : Array(SyncExchange::ConflictRow)
      rows.selection.notes.flat_map { |note| rows.notes[note.id].conflicts }
        .map { |row| SyncExchange::ConflictRow.new(*row) }
    end
  end
end
