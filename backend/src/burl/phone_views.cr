require "./phone_engine"
require "./fork"
require "./bell"
require "./phone_conflicts"

module Burl
  # What the Android app's own screens read from the copy (plan 1507,
  # SLICE DROID-SCREENS): the chip's age, the tree drawer, and resolving a
  # burl link. Read-only. Kept apart from `phone_engine.cr`, whose sync and
  # pull belong to DROID-QUEUE, so the two slices' changes do not meet.
  class PhoneEngine
    # The fork this copy is, and when home made it.
    record Held, copy_id : String, pulled_at : Time

    # When home made the fork this copy is, read off the copy's own
    # `published_copies` row (`Fork` stamps it in the fork, `is_copy = 1`,
    # at home's clock). It is the copy's age because a sync replaces the
    # whole file with a fresh fork, which carries a fresh row. Nil when the
    # copy is not a fork: one put on the phone by hand.
    def held : Held?
      row = Copies.own(@db.db)
      return nil unless row
      Held.new(row[0], Time.parse_rfc3339(row[1]))
    end

    # One row of the tree drawer (android-tree.svg): a note, its parent,
    # and how many open questions the note itself holds. The drawer adds
    # the totals a collapsed row shows (Paul, 2026-11-19, on 1564: "Own
    # count, plus totals when collapsed"), because what is collapsed is the
    # app's state, not the copy's. `page` is the note's published page,
    # relative to the publish directory, so the drawer opens a note and
    # knows which note the page showing is, with no further call.
    # `home_id` is the note's id at home, which search by id takes (Paul,
    # 2026-11-19: "a way to search for a note by id"): read off the fork's
    # `home_ids`, or the note's own id in a copy that has none (home
    # itself, or a Save As of home). Nil for a note a fork made itself,
    # such as its "Linked from home" folder.
    # `updated_at` is when the note last changed, as stored: the app keeps
    # the rows from before a sync and lists the notes whose stamp moved,
    # the snackbar's "See what" (REVIEW 1588 §6 B).
    # `conflicts` is how many of the note's lines owe a write-conflict
    # answer (plan 2052 PHONEQUEUE P5), for the answers strip.
    record TreeRow, id : Int64, stable_id : String, parent_id : Int64?, title : String, open : Int32,
      page : String, home_id : Int64?, updated_at : String, conflicts : Int32 = 0,
      # How many of `conflicts` are kept answers and not conflicts.
      kept : Int32 = 0

    # Every live note of the copy, parents before children and siblings in
    # their `sort_key` order: the order the desktop's tree draws. Archived
    # notes and saved searches are left out, as the desktop's tree leaves
    # them. A note whose parent is not in the copy (the fork's root) is a
    # root here. The open counts are the bell's (`Bell#open_questions`),
    # so the drawer and the desktop's bell count one question the same way.
    def tree : Array(TreeRow)
      tree_with_total[0]
    end

    # `#tree`'s rows and every open question in the copy, from one scan.
    # The total is the bar's pill. It is not the rows' sum: a live note
    # under a flagged one has no row, and the bell counts it.
    def tree_with_total : {Array(TreeRow), Int32}
      notes = Notes.new(@db.db)
      every = notes.all
      ids = every.map(&.id).to_set
      open = Bell.new(@db.db, notes).open_questions.to_h { |(id, lines)| {id, lines.size} }
      owed = conflict_counts
      kept = kept_counts
      # Keyed by the real parent, archived or not, so a live note under an
      # archived one is never reached: the walk starts at the roots and
      # never enters an archived note.
      kids = every.reject(&.read_only?).group_by { |n| n.parent_id.try { |p| ids.includes?(p) ? p : nil } }
      kids.each_value(&.sort_by!(&.sort_key))
      home_ids = Fork.home_ids(@db)
      rows = [] of TreeRow
      walk = uninitialized Proc(Int64?, Nil)
      walk = ->(parent : Int64?) do
        kids[parent]?.try &.each do |n|
          home_id = home_ids.empty? ? n.id : home_ids[n.stable_id]?
          rows << TreeRow.new(n.id, n.stable_id, parent, n.title, open[n.id]? || 0,
            File.join(HtmlExport::NOTES_DIR, HtmlExport.filename_for(n)), home_id, n.updated_at,
            owed[n.id]? || 0, kept[n.id]? || 0)
          walk.call(n.id)
        end
        nil
      end
      walk.call(nil)
      {rows, open.values.sum}
    end

    # Every open question in the copy at `path`, by the bell's rule, for the
    # badge in the Notebooks list (DROID-BADGE). Read as `Database.read_beside`
    # reads: no file is written or made, and a `-wal` with no `-shm` is left
    # unread. 0 for a path with no copy and for any copy that cannot be read,
    # since the list then shows no badge.
    def self.open_at(path : String) : Int32
      Database.read_beside(path) do |db|
        Bell.new(db, Notes.new(db)).open_questions.sum { |(_, lines)| lines.size }.to_i32
      end
    rescue DB::Error | SQLite3::Exception | Database::NotFoundError | IO::Error
      0
    end

    # Whether the copy at `path` holds the note `note_sid` (plan 1507,
    # LINKALL: a burl link opens in whichever notebook on the phone holds
    # the note). Read on a connection of its own, like `pending_at`, so it
    # works whether or not an engine has the copy open, and never makes a
    # file: a path with no copy holds nothing. Any failure to read the copy
    # answers false, since the app then tries the next notebook.
    def self.holds_at(path : String, note_sid : String) : Bool
      return false unless File.exists?(path)
      DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}") do |db|
        Notes.exists?(db, note_sid)
      end
    rescue DB::Error
      false
    end

    # Where a burl link lands in this copy (android-open-link.svg): the
    # note's id, title and page, and, when the link names a line, which
    # line it is, which question holds it (its place among the note's
    # questions, as the page's cards number them), and its text for a
    # page to find when no card holds it.
    record Landing, note_id : Int64, title : String, page : String,
      line : Int32?, question : Int32?, text : String?

    # Resolves `burl://note/<note_sid>#<line_sid>` in this copy, as REVIEW
    # 1512 item 7 rules ("The phone resolves it in its own copy"). Nil
    # when the note is not here, which is android-link-missing.svg. A
    # line the note no longer has lands on the note with no line, as a
    # link to a deleted line does on the desktop.
    def land(note_sid : String, line_sid : String? = nil) : Landing?
      notes = Notes.new(@db.db)
      id = notes.resolve_stable_id(note_sid) || return nil
      note = notes.find(id) || return nil
      page = File.join(HtmlExport::NOTES_DIR, HtmlExport.filename_for(note))
      index = line_sid.try { |sid| notes.blocks.of(id).index { |b| b.stable_id == sid } }
      return Landing.new(id, note.title, page, nil, nil, nil) unless index
      lines = note.body.split('\n')
      question = BurlMd.questions(note.body).index do |q|
        last = q.items.empty? ? q.marker_line : q.items.last.line
        (q.line..last).includes?(index)
      end
      Landing.new(id, note.title, page, index.to_i32, question.try(&.to_i32), lines[index]?)
    end

    # One open question as the bell lists it (android-bell.svg, asked on
    # note 1564): its heading's line id, which a tap lands on as a burl
    # link does, and what the row shows.
    record Asking, line_sid : String, title : String, kind : String, options : Int32

    # A note holding open questions: its stable id, its id at home (the
    # tree's `home_id`, which the sheet's path line starts with: "1564 ·
    # Plans › Backlog"), its title, the titles above it in the copy
    # (outermost first), when it last changed, and its open questions in
    # body order.
    record Asked, note_sid : String, home_id : Int64?, title : String, path : Array(String),
      updated_at : String, questions : Array(Asking)

    # Every open question in the copy, by note, the note changed most
    # recently first. Open as the desktop's bell counts open
    # (`Bell#open_questions`), so the two never disagree about a copy.
    def bell : Array(Asked)
      notes = Notes.new(@db.db)
      out = [] of Asked
      home_ids = Fork.home_ids(@db)
      Bell.new(@db.db, notes).open_questions.each do |(note_id, heads)|
        note = notes.find(note_id) || next
        blocks = notes.blocks.of(note_id)
        questions = BurlMd.questions(note.body)
        asking = heads.compact_map do |line|
          q = questions.find { |found| found.line == line } || next
          sid = blocks[line]?.try(&.stable_id) || next
          Asking.new(sid, q.title, q.kind.to_s.downcase, q.items.size.to_i32)
        end
        next if asking.empty?
        home_id = home_ids.empty? ? note.id : home_ids[note.stable_id]?
        out << Asked.new(note.stable_id, home_id, note.title, path_of(notes, note), note.updated_at, asking)
      end
      out.sort_by! { |a| {a.updated_at, a.note_sid} }.reverse!
    end

    # One line owed an answer, as the conflict list's row shows it.
    record OwedLine, line_sid : String, row : Int32, mine : String

    # A note that owes answers, as the conflict list lists it: what the
    # bell's `Asked` says of a note, its lines in body order, and whether
    # it is archived or deleted, which the list puts last.
    record Conflicted, note_sid : String, home_id : Int64?, title : String, path : Array(String),
      updated_at : String, put_away : Bool, lines : Array(OwedLine)

    # Every unanswered line in the copy, by note, counted as the desktop's
    # conflict chip counts them (`WriteConflicts.pending_count`): wherever
    # it is, archived and deleted notes included. Live notes first, the
    # newest conflict first in each half, as the Conflicts view sorts.
    def conflicted : Array(Conflicted)
      notes = Notes.new(@db.db)
      home_ids = Fork.home_ids(@db)
      newest = notes.write_conflict_newest
      found = WriteConflicts.lines_by_note(@db.db).compact_map do |(note_id, rows)|
        note = notes.find(note_id) || next
        blocks = notes.blocks.of(note_id)
        lines = rows.to_a.sort!.compact_map do |row|
          sid = blocks[row]?.try(&.stable_id) || next
          OwedLine.new(sid, row, blocks[row].text)
        end
        next if lines.empty?
        home_id = home_ids.empty? ? note.id : home_ids[note.stable_id]?
        {newest[note_id]? || "", Conflicted.new(note.stable_id, home_id, note.title, path_of(notes, note),
          note.updated_at, note.read_only?, lines)}
      end
      found.sort! do |(at_a, a), (at_b, b)|
        band = (a.put_away ? 1 : 0) <=> (b.put_away ? 1 : 0)
        band.zero? ? at_b <=> at_a : band
      end
      found.map { |(_, note)| note }
    end

    # How many lines of the copy at `path` are owed an answer, for the
    # pill in the Notebooks list. Read as `.open_at` reads; 0 for a copy
    # that cannot be read.
    def self.conflicts_at(path : String) : Int32
      Database.read_beside(path) do |db|
        WriteConflicts.lines_by_note(db).values.sum(0, &.size).to_i32
      end
    rescue DB::Error | SQLite3::Exception | Database::NotFoundError | IO::Error
      0
    end

    # The rows of notes that owe an answer and are not in `rows`, the
    # tree's, which leaves archived notes out: the app paints their strip
    # from these, and counts them in the bar's pill.
    def off_tree(rows : Array(TreeRow) = tree) : Array(TreeRow)
      notes = Notes.new(@db.db)
      inside = rows.map(&.id).to_set
      kept = kept_counts
      home_ids = Fork.home_ids(@db)
      conflict_counts.compact_map do |(id, owed)|
        next if inside.includes?(id)
        n = notes.find(id) || next
        home_id = home_ids.empty? ? n.id : home_ids[n.stable_id]?
        TreeRow.new(n.id, n.stable_id, nil, n.title, 0,
          File.join(HtmlExport::NOTES_DIR, HtmlExport.filename_for(n)), home_id, n.updated_at,
          owed, kept[id]? || 0)
      end
    end

    # Every open question in the copy, for the bar's pill.
    def open_total : Int32
      tree_with_total[1]
    end

    # One option as the answer sheet draws it (REVIEW 1588 §4 B): its text
    # as written, whether it is ticked, and whether it is a short-answer
    # field ("Other: ___"), which takes text (`#answer_text`) rather than a
    # tap. `label` is the field's text before its blank ("Other: ").
    record Choice, text : String, checked : Bool, field : Bool, label : String?

    # One open question of a note, as the answer sheet steps through them:
    # `index` is its place among the note's questions, which `#answer` and
    # `#answer_text` take; `line_sid` its heading's line id.
    record Open, index : Int32, line_sid : String, title : String, kind : String, choices : Array(Choice),
      words : String

    # The open questions of note `note_id`, in body order: those the bell
    # counts open, so "Answer N" and the sheet agree with the bell. Empty
    # for a note with none, or one not in the copy.
    def questions(note_id : Int64) : Array(Open)
      notes = Notes.new(@db.db)
      note = notes.find(note_id) || return [] of Open
      heads = Bell.new(@db.db, notes).open_questions_of(note_id)
      return [] of Open if heads.empty?
      blocks = notes.blocks.of(note_id)
      found = BurlMd.questions(note.body)
      heads.compact_map do |line|
        index = found.index { |q| q.line == line } || next
        q = found[index]
        step(note.stable_id, q, index, blocks[line]?.try(&.stable_id))
      end
    end

    # Every question of note `note_id`, answered and stale ones too: what the
    # app compares the words a sheet showed with before it writes.
    def every_question(note_id : Int64) : Array(Open)
      notes = Notes.new(@db.db)
      note = notes.find(note_id) || return [] of Open
      blocks = notes.blocks.of(note_id)
      found = BurlMd.questions(note.body)
      found.each_with_index.compact_map { |q, index| step(note.stable_id, q, index, blocks[q.line]?.try(&.stable_id)) }.to_a
    end

    private def step(note : String, q : BurlMd::Question, index : Int32, sid : String?) : Open?
      return unless sid
      choices = q.items.map { |item| Choice.new(item.text, item.checked?, item.field?, item.label) }
      Open.new(index.to_i32, sid, q.title, q.kind.to_s.downcase, choices, QuestionWords.digest(note, q))
    end

    # The titles above `note` in this copy, outermost first.
    private def path_of(notes : Notes, note : Note) : Array(String)
      titles = [] of String
      seen = Set(Int64).new
      at = note.parent_id
      while at && seen.add?(at)
        parent = notes.find(at) || break
        titles.unshift(parent.title)
        at = parent.parent_id
      end
      titles
    end
  end
end
