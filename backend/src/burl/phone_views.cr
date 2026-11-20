require "./phone_engine"
require "./fork"
require "./bell"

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
      row = @db.db.query_one?(
        "SELECT copy_id, created_at FROM published_copies WHERE is_copy = 1 LIMIT 1",
        as: {String, String})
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
    record TreeRow, id : Int64, stable_id : String, parent_id : Int64?, title : String, open : Int32,
      page : String, home_id : Int64?

    # Every live note of the copy, parents before children and siblings in
    # their `sort_key` order: the order the desktop's tree draws. Archived
    # notes and saved searches are left out, as the desktop's tree leaves
    # them. A note whose parent is not in the copy (the fork's root) is a
    # root here. The open counts are the bell's (`Bell#open_questions`),
    # so the drawer and the desktop's bell count one question the same way.
    def tree : Array(TreeRow)
      notes = Notes.new(@db.db)
      every = notes.all
      ids = every.map(&.id).to_set
      open = Bell.new(@db.db, notes).open_questions.to_h { |(id, lines)| {id, lines.size} }
      # Keyed by the real parent, archived or not, so a live note under an
      # archived one is never reached: the walk starts at the roots and
      # never enters an archived note.
      kids = every.reject(&.archived?).group_by { |n| n.parent_id.try { |p| ids.includes?(p) ? p : nil } }
      kids.each_value(&.sort_by!(&.sort_key))
      home_ids = Fork.home_ids(@db)
      rows = [] of TreeRow
      walk = uninitialized Proc(Int64?, Nil)
      walk = ->(parent : Int64?) do
        kids[parent]?.try &.each do |n|
          home_id = home_ids.empty? ? n.id : home_ids[n.stable_id]?
          rows << TreeRow.new(n.id, n.stable_id, parent, n.title, open[n.id]? || 0,
            File.join(HtmlExport::NOTES_DIR, HtmlExport.filename_for(n)), home_id)
          walk.call(n.id)
        end
        nil
      end
      walk.call(nil)
      rows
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
  end
end
