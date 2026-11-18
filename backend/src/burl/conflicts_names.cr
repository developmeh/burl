module Burl
  # ADR-0056 NH-2 (Paul, REVIEW 1538): which name a shared file keeps.
  # A same-digest attachment row's "theirs" is the copy's NAME, applied
  # to every note attaching the file by S1-2's rename verb. Kept beside
  # `conflicts.cr` rather than in it, for the file-size rule.
  module Conflicts
    # Whether `row` is the same bytes under two names: an attachment row
    # whose two sides hold one digest (ADR-0056 NH-1 queues it).
    def self.same_file?(row : Pending) : Bool
      (m = row.attachment_mine) && (t = row.attachment_theirs) ? m.digest == t.digest : false
    end

    # What choosing the copy's name would do, for the panel to say before
    # it is chosen (ADR-0056 NH-2, REVIEW 1538 item 2): the titles of the
    # notes it renames the file in, and how many links that name it follow.
    # `refused` is set instead when the rename cannot happen -- a note
    # sharing it is archived, or already uses the name -- with S1-2's own
    # words, and the panel draws Use disabled with them (item 3).
    record NameChoice, holders : Array(String), links : Int32, refused : String?

    # What the row says when the note it was queued on is gone (burl-support2,
    # Q4): Use cannot run, and the panel says why rather than drawing it
    # disabled with no reason.
    NAME_CHOICE_GONE = "the note this was queued on is gone; keep yours is the only answer"

    def self.name_choice(db : Database, row : Pending) : NameChoice?
      return nil unless same_file?(row)
      db.db.using_connection do |conn|
        notes = Notes.new(conn, bypass: ReadOnly::Bypass::ConflictResolver)
        args = name_args(notes, row) || return NameChoice.new([] of String, 0, NAME_CHOICE_GONE)
        begin
          preview = Verbs.find("attachment.rename").not_nil!.preview(notes, args)
        rescue ex : Verbs::Refused
          message = ex.message || "the file could not be renamed"
          # The short archived sentence only when archiving is what refused
          # (Q1): a name also taken would otherwise send the person to the
          # Archive, and Use would still refuse after.
          blocked = message.includes?("out of the Archive") ? archived_blockers(notes, args) : nil
          return NameChoice.new([] of String, 0, blocked || message)
        end
        held = preview.changes.select(&.field.==("attachment")).map(&.note_id)
        home = args.note(notes, "note")
        target = row.attachment_mine.not_nil!
        links = held.sum do |id|
          note = notes.find(id)
          next 0 unless note && note.format == "markdown"
          attached = notes.attachments.list(id)
          # One shared name, mine's, in every holder. The home note's file
          # is the row's whatever its kind, as the verb renames it (F2).
          shared = attached.find { |a| a.filename == target.filename && (id == home || a.kind.chunked?) } || next 0
          # The rewrite builds its edits from this same `find`, so the count
          # is what Use rewrites.
          AttachmentDestinations.find(note.body, attached, shared).size
        end
        NameChoice.new(held.map { |id| notes.find(id).try(&.title) || "(untitled)" }, links, nil)
      end
    end

    # The copy's name, everywhere: S1-2's rename on the resolver's own
    # connection, so it commits with the row's retirement or not at all.
    private def self.take_name!(conn : DB::Connection, row : Pending) : Nil
      notes = Notes.new(conn, bypass: ReadOnly::Bypass::ConflictResolver)
      args = name_args(notes, row) || raise Refused.new(row.id, NAME_CHOICE_GONE)
      begin
        Verbs.find("attachment.rename").not_nil!.run(notes, args)
      rescue ex : Verbs::Refused
        raise Refused.new(row.id, ex.message || "the file could not be renamed")
      end
    end

    # The panel's sentence when an archived note sharing the file blocks
    # the copy's name, as REVIEW 1538 item 3 draws it: S1-2's refusal,
    # shortened to what fits under the question -- the note, and the way
    # out. nil when no archived note is what refused, or when the row's own
    # file cannot be found (F1: this runs inside a rescue, so it must not
    # raise; the verb's words are shown instead).
    private def self.archived_blockers(notes : Notes, args : Verbs::Args) : String?
      note = args.note(notes, "note")
      shared = begin
        args.attachment(notes, note, "file")
      rescue Verbs::Refused
        return nil
      end
      named = notes.attachments.sharers(shared).compact_map do |id|
        found = notes.find(id)
        "#{found.title.inspect} (note #{id})" if found && found.archived?
      end
      return nil if named.empty?
      who = named.size == 1 ? "#{named[0]} also attaches it and is" : "#{named[0..-2].join(", ")} and #{named[-1]} also attach it and are"
      "#{who} archived, so read-only. Move #{named.size == 1 ? "it" : "them"} out of the Archive to use the copy's name."
    end

    private def self.name_args(notes : Notes, row : Pending) : Verbs::Args?
      note_id = notes.resolve_stable_id(row.note_stable_id) || return nil
      json = {"note" => note_id, "file" => row.attachment_mine.not_nil!.filename,
              "name" => row.attachment_theirs.not_nil!.filename}.to_json
      Verbs::Args.new(JSON.parse(json))
    end
  end
end
