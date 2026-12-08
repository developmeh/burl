require "./spec_helper"

# Plan 280 BOTHLINES (Paul, by question prompt on plan 280: "Keep both
# lines, write the rule into docs/design/0006, and name those lines in the
# preview"). When either copy wrote a note's body whole (`Notes#set_body`),
# a line both copies changed is kept twice, with nothing queued.
# `Notes#set_body` keeps a line's id only where the line at the same index
# is textually unchanged, so a changed line gets a new id, and the merge
# sees one side delete the line and add another. Deletion loses to edit,
# and the added line is kept: two lines. Pairing the two by place would be
# the guess ADR-0016 rules out, and wrong where a whole-body write shifted
# lines (K4, W/W). docs/design/0006's "Lines of a body" cites this spec.
#
# The matrix (measured by lane-tableview on 48f91000, 2026-11-01, and
# again by burl-history on d8e73f1de, 2026-12-08, identical): one kind of
# edit to line 1 on both copies (rows), home's write path then the copy's
# (E keeps ids, as the editor and MCP `lines` do; W is `Notes#set_body`).
# Helpers are prefixed `blp_`, since every backend spec shares one binary.

private BLP_TITLE = "Ref"
private BLP_BODY  = "intro\nalpha beta gamma\nnext line\nend"
private BLP_TABLE = "intro\n\n| A | B | C |\n| --- | --- | --- |\n| a1 | b1 | c1 |\n\nend"

private alias BlpEdits = Hash(Int32, String?)

private def blp_note(db : Burl::Database) : Burl::Note
  Burl::Notes.new(db.db).all.find { |n| n.title == BLP_TITLE } || raise "no note titled #{BLP_TITLE}"
end

# Writes each line in `edits` (index => text, or nil to delete it) through
# `path`: "E" with every line's id kept, "W" as one whole body.
private def blp_write(db : Burl::Database, path : String, edits : BlpEdits) : Nil
  notes = Burl::Notes.new(db.db)
  note = blp_note(db)
  blocks = notes.blocks.of(note.id)
  if path == "E"
    lines = [] of {String?, String}
    blocks.each_with_index do |block, i|
      text = edits.has_key?(i) ? edits[i] : block.text
      lines << {block.stable_id, text} if text
    end
    notes.set_body_lines(note.id, lines)
  else
    texts = blocks.each_with_index.compact_map { |(block, i)| edits.has_key?(i) ? edits[i] : block.text }.to_a
    notes.set_body(note.id, texts.join('\n'))
  end
end

# The drain of one cell: home's body after it, the conflicts it queued,
# and the preview's line rows by kind.
private def blp_drain(body : String, home_path : String, home : BlpEdits,
                      copy_path : String, copy : BlpEdits) : {Array(String), Int32, Hash(String, Int32)}
  with_test_db do |db|
    with_scratch_path do |path|
      Burl::Notes.new(db.db).create(nil, BLP_TITLE, body: body)
      db.save
      db.publish_copy_to(path)
      copy_db = Burl::Database.open(path)
      begin
        blp_write(copy_db, copy_path, copy)
      ensure
        copy_db.save
        copy_db.close
      end
      blp_write(db, home_path, home)
      db.save
      rows = db.import_report(path).blocks.map(&.kind).tally
      conflicts = db.import_from!(path).conflict_count
      {blp_note(db).body.split('\n'), conflicts, rows}
    end
  end
end

private BLP_KINDS = {
  "K1: the same characters changed differently"  => {BLP_BODY, BlpEdits{1 => "alpha beta Y"}, BlpEdits{1 => "alpha beta Z"}},
  "K2: different characters of the line"         => {BLP_BODY, BlpEdits{1 => "X beta gamma"}, BlpEdits{1 => "alpha beta Z"}},
  "K3: the same change on both"                  => {BLP_BODY, BlpEdits{1 => "alpha beta Y"}, BlpEdits{1 => "alpha beta Y"}},
  "K4: home edits the line, the copy deletes it" => {BLP_BODY, BlpEdits{1 => "alpha beta Y"}, BlpEdits{1 => nil}},
  "K5: home edits the line, the copy the next"   => {BLP_BODY, BlpEdits{1 => "alpha beta Y"}, BlpEdits{2 => "next line Z"}},
  "T1: a table row, different cells"             => {BLP_TABLE, BlpEdits{4 => "| a1 | B-home | c1 |"}, BlpEdits{4 => "| a1 | b1 | C-copy |"}},
  "T2: a table row, the same cell differently"   => {BLP_TABLE, BlpEdits{4 => "| a1 | B-home | c1 |"}, BlpEdits{4 => "| a1 | B-copy | c1 |"}},
}

private BLP_TBL = ["intro", "", "| A | B | C |", "| --- | --- | --- |"]

# Each cell: home's lines after the drain, conflicts, and preview rows.
private BLP_EXPECTED = {
  "K1: the same characters changed differently" => {
    "EE" => {["intro", "alpha beta Y", "next line", "end"], 1, {"conflict" => 1}},
    "EW" => {["intro", "alpha beta Y", "alpha beta Z", "next line", "end"], 0, {"added" => 1}},
    "WE" => {["intro", "alpha beta Z", "alpha beta Y", "next line", "end"], 0, {"added" => 1}},
    "WW" => {["intro", "alpha beta Z", "alpha beta Y", "next line", "end"], 0, {"added" => 1}},
  },
  "K2: different characters of the line" => {
    "EE" => {["intro", "X beta Z", "next line", "end"], 0, {"merged" => 1}},
    "EW" => {["intro", "X beta gamma", "alpha beta Z", "next line", "end"], 0, {"added" => 1}},
    "WE" => {["intro", "alpha beta Z", "X beta gamma", "next line", "end"], 0, {"added" => 1}},
    "WW" => {["intro", "alpha beta Z", "X beta gamma", "next line", "end"], 0, {"added" => 1}},
  },
  "K3: the same change on both" => {
    "EE" => {["intro", "alpha beta Y", "next line", "end"], 0, {} of String => Int32},
    "EW" => {["intro", "alpha beta Y", "alpha beta Y", "next line", "end"], 0, {"added" => 1}},
    "WE" => {["intro", "alpha beta Y", "alpha beta Y", "next line", "end"], 0, {"added" => 1}},
    "WW" => {["intro", "alpha beta Y", "alpha beta Y", "next line", "end"], 0, {"added" => 1}},
  },
  "K4: home edits the line, the copy deletes it" => {
    "EE" => {["intro", "alpha beta Y", "next line", "end"], 0, {} of String => Int32},
    "EW" => {["intro", "alpha beta Y", "next line", "end"], 0, {"added" => 2, "removed" => 2}},
    "WE" => {["intro", "alpha beta Y", "next line", "end"], 0, {} of String => Int32},
    "WW" => {["intro", "next line", "alpha beta Y", "end"], 0, {"added" => 2, "removed" => 2}},
  },
  "K5: home edits the line, the copy the next" => {
    "EE" => {["intro", "alpha beta Y", "next line Z", "end"], 0, {"merged" => 1}},
    "EW" => {["intro", "alpha beta Y", "next line Z", "end"], 0, {"added" => 1, "removed" => 1}},
    "WE" => {["intro", "alpha beta Y", "next line Z", "end"], 0, {"merged" => 1}},
    "WW" => {["intro", "alpha beta Y", "next line Z", "end"], 0, {"added" => 1, "removed" => 1}},
  },
  "T1: a table row, different cells" => {
    "EE" => {BLP_TBL + ["| a1 | B-home | C-copy |", "", "end"], 0, {"merged" => 1}},
    "EW" => {BLP_TBL + ["| a1 | B-home | c1 |", "| a1 | b1 | C-copy |", "", "end"], 0, {"added" => 1}},
    "WE" => {BLP_TBL + ["| a1 | b1 | C-copy |", "| a1 | B-home | c1 |", "", "end"], 0, {"added" => 1}},
    "WW" => {BLP_TBL + ["| a1 | b1 | C-copy |", "| a1 | B-home | c1 |", "", "end"], 0, {"added" => 1}},
  },
  "T2: a table row, the same cell differently" => {
    "EE" => {BLP_TBL + ["| a1 | B-home | c1 |", "", "end"], 1, {"conflict" => 1}},
    "EW" => {BLP_TBL + ["| a1 | B-home | c1 |", "| a1 | B-copy | c1 |", "", "end"], 0, {"added" => 1}},
    "WE" => {BLP_TBL + ["| a1 | B-copy | c1 |", "| a1 | B-home | c1 |", "", "end"], 0, {"added" => 1}},
    "WW" => {BLP_TBL + ["| a1 | B-copy | c1 |", "| a1 | B-home | c1 |", "", "end"], 0, {"added" => 1}},
  },
}

describe "BOTHLINES: a line both copies changed, when either wrote the body whole (plan 280; design 0006)" do
  BLP_KINDS.each do |kind, (body, home, copy)|
    %w[EE EW WE WW].each do |paths|
      it "#{kind}, home #{paths[0]} and the copy #{paths[1]}" do
        lines, conflicts, rows = BLP_EXPECTED[kind][paths]
        blp_drain(body, paths[0].to_s, home, paths[1].to_s, copy).should eq({lines, conflicts, rows})
      end
    end
  end
end
