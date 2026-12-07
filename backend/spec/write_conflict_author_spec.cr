require "./spec_helper"

# Plan 2184 backlog, DRAIN-AUTHOR's lead (WC-AUTHOR): a line answered from
# the write-conflict queue names who wrote the text it now holds, as a
# line answered from a drain's conflict queue does (`Conflicts.write_line!`).
# Edited is typed by the person answering, so it is theirs. Theirs puts
# back the text another writer sent, so it is that writer's.
#
# The collision is `write_conflicts_spec`'s shape: a common prefix, and each
# side adding something different after it. The agent's write lands first;
# the person's, from the same base, collides with it, so the person's text
# is live and the agent's is version 1 in the queue.

private WCA_PERSON   = Burl::Attribution::Writer.new("paul", "ui", "laptop")
private WCA_AGENT    = Burl::Attribution::Writer.new("burl-mcp on laptop", "mcp", "laptop")
private WCA_ANSWERER = Burl::Attribution::Writer.new("paul", "ui", "desk")

# A note whose first line holds a collision, and the line's id.
private def wca_collide(db : Burl::Database) : String
  person = Burl::Notes.new(db.db, writer: WCA_PERSON)
  id = person.create(nil, "Note", body: "shared\ntail").id
  base = person.blocks.of(id)
  theirs = base.map { |block| {block.stable_id.as(String?), block.text} }
  theirs[0] = {theirs[0][0], "shared, the agent's"}
  Burl::Notes.new(db.db, writer: WCA_AGENT).merge_body_lines(id, theirs, base, Burl::Blocks::Side::Mine)
  mine = base.map { |block| {block.stable_id.as(String?), block.text} }
  mine[0] = {mine[0][0], "shared, mine"}
  person.merge_body_lines(id, mine, base, Burl::Blocks::Side::Mine)
  Burl::WriteConflicts.pending(db).size.should eq(1)
  base[0].stable_id
end

private def wca_author(db : Burl::Database, line : String) : Burl::Attribution::LineAuthor?
  block = Burl::Blocks.new(db.db).find(line).not_nil!
  Burl::Attribution.line_author(db.db, line, block.text, block.rich_spans)
end

# `block` run as the person answering, from another machine than the one
# that wrote, so the card's name says which write it read.
private def wca_answering(&)
  saved = Burl::Attribution.process
  Burl::Attribution.process = WCA_ANSWERER
  begin
    yield
  ensure
    Burl::Attribution.process = saved
  end
end

describe "a line answered from the write-conflict queue (plan 2184, WC-AUTHOR)" do
  it "names the person's write while the line is still queued (the control)" do
    with_test_db do |db|
      line = wca_collide(db)
      author = wca_author(db, line).not_nil!
      {author.name, author.host}.should eq({"laptop", "laptop"})
    end
  end

  it "names the person answering when the answer is Edited" do
    with_test_db do |db|
      line = wca_collide(db)
      wca_answering do
        Burl::WriteConflicts.resolve_line!(db, line, Burl::WriteConflicts::Resolution::Edited, edited_text: "shared, both")
      end
      author = wca_author(db, line)
      author.should_not be_nil
      {author.not_nil!.name, author.not_nil!.host}.should eq({"desk", "desk"})
    end
  end

  it "names the writer whose version it takes when the answer is Theirs" do
    with_test_db do |db|
      line = wca_collide(db)
      wca_answering do
        Burl::WriteConflicts.resolve_line!(db, line, Burl::WriteConflicts::Resolution::Theirs, version: 1)
      end
      author = wca_author(db, line)
      author.should_not be_nil
      {author.not_nil!.name, author.not_nil!.host}.should eq({"burl-mcp on laptop", "laptop"})
    end
  end
end
