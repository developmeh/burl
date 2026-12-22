require "../seen"
require "../remark_news"
require "../write_transaction"
require "../bell"

module Burl
  module Verbs
    # seen.clear_all: everything a list shows as new, marked seen at once
    # (plan 369, REVIEW 1522 items 4 and 5; Paul, 2026-11-18). `changes`
    # marks every note changed since you looked as looked at now, as
    # leaving each one would; `remarks` marks every remark new to you read,
    # as opening its card would; `both` is the Updates view's, which lists
    # notes and remarks alike.
    #
    # On this machine only: a mark is a `note_seen` row under this device,
    # outside the merkle hash, in no drain (ADR-0053). So clearing never
    # touches anyone else's copy.
    #
    # **Not an MCP tool** (Paul, 2026-11-18: "seen.clear_all is NOT an MCP
    # tool"): an agent could otherwise clear the person's bell. The app's
    # Clear all calls it, and so can a `verb:` step.
    #
    # The undo puts back every mark the clear replaced, exactly -- a row
    # as it was, or no row for a note never looked at -- and forgets the
    # remark marks it wrote, even over a look taken since (Paul,
    # 2026-11-18). The app keeps the undo in memory until the strip
    # offering it goes (burl-coordinator's mechanics ruling).
    class SeenClearAll
      include VerbForward

      LISTS = {"changes", "remarks", "both"}

      SPEC = Spec.new(
        name: "seen.clear_all",
        pattern: "Clear all {list: text}",
        tool: "burl_seen_clear_all",
        title: "Clear all as seen",
        description: "Mark everything the list shows as new as seen, on this machine.",
        params: [Param.new("list", Kind::Text, "changes, remarks or both")],
        writes: true,
        guards: nil,
        guards_reason: "it names no note: it marks every note or remark the list counts",
        result: nil,
        mcp: false,
        doc: Doc.new(
          summary: "Marks everything a list shows as new as seen on this machine: notes " \
                   "changed since you looked, remarks new to you, or both.",
          writes: "This machine's seen marks: each changed note's, set to the note as it " \
                  "is now, and a read mark for each new remark. No note's text changes.",
          preview: "Each note that would stop reading as changed, and each note whose " \
                   "remarks would stop reading as new."),
      )

      def verb_spec : Spec
        SPEC
      end

      # The marks are written on the notebook itself (`#db_of`).
      def own_window? : Bool
        true
      end

      # **One write, all or nothing** (burl-support2's F1): every note's mark
      # and every remark's is read first, then written in a single
      # transaction, so a refused write (another writer holding the file)
      # leaves nothing cleared, rather than some notes cleared with no Undo
      # to give them back.
      def run(notes : Notes, args : Args) : Done
        list = list_of(args)
        seen, news = readers(notes)
        cleared = [] of Hash(String, String?)
        due = [] of {String, String}
        if list != "remarks" && seen.enabled?
          seen.unseen_ids.each do |id|
            note, hash = notes.find_with_hash(id) || next
            # Only what the list shows: no archived note (REVIEW 1522).
            next if note.read_only? || hash.nil?
            before = seen.raw_mark(note.stable_id)
            cleared << {"note" => note.stable_id, "mark" => before.try { |m| Merkle.hex(m) }}
            due << {note.stable_id, hash}
          end
        end
        remarks = list == "changes" ? [] of String : news.unread_ids
        unless due.empty? && remarks.empty?
          WriteTransaction.open(db_of(notes)) do |conn|
            due.each { |(stable_id, hash)| seen.mark_on(conn, stable_id, hash) }
            news.read_on(conn, remarks)
          end
        end
        Verbs.done(notes, 0_i64, [] of Int64, {"list" => list, "notes" => cleared, "remarks" => remarks})
      end

      # Every mark back as it was, even over a look taken since (Paul's
      # ruling), in one write. A note deleted since gets no mark back: there
      # is nothing for it to mark, and the row would be an orphan.
      def undo(notes : Notes, undo : JSON::Any) : Nil
        seen, news = readers(notes)
        data = undo["data"]
        marks = data["notes"].as_a.compact_map do |n|
          stable = n["note"].as_s
          next unless notes.resolve_stable_id(stable)
          {stable, n["mark"].as_s?.try { |hex| Merkle.bin(hex) }}
        end
        remarks = data["remarks"].as_a.map(&.as_s)
        return if marks.empty? && remarks.empty?
        WriteTransaction.open(db_of(notes)) do |conn|
          seen.restore_marks_on(conn, marks)
          news.unread_on(conn, remarks)
        end
      end

      def preview(notes : Notes, args : Args) : Preview
        list = list_of(args)
        seen, news = readers(notes)
        changes = [] of Change
        if list != "remarks" && seen.enabled?
          Bell.live(db_of(notes), seen.unseen_ids).each { |id| changes << Change.new(id, "seen", "changed", "seen") }
        end
        if list != "changes"
          news.lines.map(&.note_stable_id).uniq!.each do |stable|
            notes.resolve_stable_id(stable).try { |id| changes << Change.new(id, "remarks", "new", "read") }
          end
        end
        Preview.new(changes, [] of String)
      end

      private def list_of(args : Args) : String
        list = args.text("list")
        raise Refused.new("list must be changes, remarks or both, not #{list.inspect}") unless LISTS.includes?(list)
        list
      end

      # Seen and the person's remark marks read through the notebook's own
      # handle. Not inside another write's window: the marks open their own.
      private def readers(notes : Notes) : {Seen, RemarkNews}
        db = db_of(notes)
        {Seen.new(db, notes), RemarkNews.new(db)}
      end

      private def db_of(notes : Notes) : DB::Database
        notes.session.as?(DB::Database) ||
          raise Refused.new("seen.clear_all cannot run inside another write")
      end
    end
  end
end
