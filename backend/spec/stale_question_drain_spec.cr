require "./spec_helper"

# Plan 1303, slice 1, the offline case: a question marked stale on one
# copy of a notebook while the other copy does something else to it,
# then one copy imported into the other. The mark is an edit to the
# heading line and an answer is an edit to an option's line, so an import
# merges them line by line, and two edits to the heading merge by
# character ranges (`Diff3`).
#
# Each edit is written with `Blocks#set_text`, which keeps the line's
# identity, as the editor and the MCP's line writes do. Each example's
# comment says what was predicted before it first ran.

private STALE_DRAIN_TITLE = "Asks"
private STALE_DRAIN_BODY  = <<-MD
  ## Ship it? {single}

  - [ ] Yes
  - [ ] No

  After the question.
  MD

private def with_question_fork(&)
  with_test_db do |home|
    with_scratch_path do |copy_path|
      Burl::Notes.new(home.db).create(nil, STALE_DRAIN_TITLE, body: STALE_DRAIN_BODY)
      home.save
      home.publish_copy_to(copy_path)
      yield home, copy_path
    end
  end
end

private def on_copy(copy_path : String, &)
  copy = Burl::Database.open(copy_path)
  begin
    yield copy
  ensure
    copy.save
    copy.close
  end
end

private def drained_note(db : Burl::Database) : Burl::Note
  Burl::Notes.new(db.db).all.find { |n| n.title == STALE_DRAIN_TITLE } || raise "no question note"
end

# Rewrites one line by its text, keeping its identity.
private def rewrite_line(db : Burl::Database, device : String, from : String, to : String) : Nil
  blocks = Burl::Blocks.new(db.db, device_id: device)
  block = blocks.of(drained_note(db).id).find { |b| b.text == from } || raise "no line #{from.inspect}"
  blocks.set_text(block.stable_id, to)
end

private def drained_question(db : Burl::Database) : BurlMd::Question
  questions = BurlMd.questions(drained_note(db).body)
  questions.size.should eq(1)
  questions.first
end

describe "a question marked stale on one copy (plan 1303)" do
  it "reads answered on home when the copy answered it, with no conflict" do
    # Predicted: different lines, so both land; the tick outranks the word.
    with_question_fork do |home, copy_path|
      on_copy(copy_path) { |copy| rewrite_line(copy, "laptop-copy", "- [ ] Yes", "- [x] Yes") }
      rewrite_line(home, "home", "## Ship it? {single}", "## Ship it? {single stale}")
      home.save

      home.import_from!(copy_path).conflict_count.should eq(0)
      question = drained_question(home)
      question.state.should eq(BurlMd::State::Answered)
      question.answers.should eq(["Yes"])
      question.stale_marked?.should be_true
    end
  end

  it "reads answered on home when home answered it and the copy marked it stale" do
    # Predicted: the same merged text as the example above, from the other side.
    with_question_fork do |home, copy_path|
      on_copy(copy_path) do |copy|
        rewrite_line(copy, "laptop-copy", "## Ship it? {single}", "## Ship it? {single stale}")
      end
      rewrite_line(home, "home", "- [ ] Yes", "- [x] Yes")
      home.save

      home.import_from!(copy_path).conflict_count.should eq(0)
      drained_note(home).body.lines.first.should eq("## Ship it? {single stale}")
      drained_question(home).state.should eq(BurlMd::State::Answered)
    end
  end

  it "stays stale, with no conflict, when both copies marked it stale" do
    # Predicted: identical edits merge to one.
    with_question_fork do |home, copy_path|
      on_copy(copy_path) do |copy|
        rewrite_line(copy, "laptop-copy", "## Ship it? {single}", "## Ship it? {single stale}")
      end
      rewrite_line(home, "home", "## Ship it? {single}", "## Ship it? {single stale}")
      home.save

      home.import_from!(copy_path).conflict_count.should eq(0)
      drained_note(home).body.lines.first.should eq("## Ship it? {single stale}")
      drained_question(home).state.should eq(BurlMd::State::Stale)
    end
  end

  it "keeps the mark and the new title when the copy retitled it" do
    # Predicted: two edits to one line at different offsets compose.
    with_question_fork do |home, copy_path|
      on_copy(copy_path) do |copy|
        rewrite_line(copy, "laptop-copy", "## Ship it? {single}", "## Ship it today? {single}")
      end
      rewrite_line(home, "home", "## Ship it? {single}", "## Ship it? {single stale}")
      home.save

      home.import_from!(copy_path).conflict_count.should eq(0)
      question = drained_question(home)
      {question.title, question.state}.should eq({"Ship it today?", BurlMd::State::Stale})
    end
  end

  it "arrives on a home that did nothing: the question is stale there too" do
    # Predicted: one side changed the line, so that side is taken. The
    # control for the examples above: before the import, home reads it open.
    with_question_fork do |home, copy_path|
      on_copy(copy_path) do |copy|
        rewrite_line(copy, "laptop-copy", "## Ship it? {single}", "## Ship it? {single stale}")
      end
      drained_question(home).state.should eq(BurlMd::State::Unanswered)

      home.import_from!(copy_path).conflict_count.should eq(0)
      drained_question(home).state.should eq(BurlMd::State::Stale)
    end
  end
end
