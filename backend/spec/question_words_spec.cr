require "./spec_helper"
require "../src/burl/phone_engine"

# Each question on the phone's pages carries a digest of its note's stable id
# and its words, the
# engine's questions carry the same one, and an answer given with a digest
# is written only while the question's words still have it. Helpers are
# prefixed `qw_`.

private def qw_digest(body : String, note : String = "a" * 32) : String
  Burl::QuestionWords.digest(note, body, BurlMd.questions(body).first)
end

private def qw_ask(*options : String, title = "Ship it?", kind = "single") : String
  "## #{title} {#{kind}}\n\n" + options.map { |o| "- [ ] #{o}\n" }.join
end

private def qw_note(body : String, &)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    notes.create(nil, "Linked", body: "linked line")
    note = notes.create(nil, "Asks", body: body)
    db.save
    with_scratch_path(".pages") do |dir|
      engine = Burl::PhoneEngine.new(db)
      engine.publish(dir)
      yield engine, notes, note.id, dir
    end
  end
end

private def qw_pages(dir : String) : String
  Dir.glob(File.join(dir, "**", "*.html")).map { |f| File.read(f) }.join
end

private def qw_on_page(dir : String) : Array(String)
  qw_pages(dir).scan(/<section class="burl-question"[^>]*data-burl-words="([^"]*)"/).map(&.[1])
end

describe "Burl::QuestionWords.digest" do
  it "is 32 hex characters, the same for the same words" do
    qw_digest(qw_ask("Yes", "No")).should match(/\A[0-9a-f]{32}\z/)
    qw_digest(qw_ask("Yes", "No")).should eq(qw_digest("intro\n\n" + qw_ask("Yes", "No")))
  end

  it "differs with the note the question is on" do
    qw_digest(qw_ask("Yes", "No"), "b" * 32).should_not eq(qw_digest(qw_ask("Yes", "No")))
  end

  it "differs with the title, the kind, an option's words, their order, their number and where one ends" do
    base = qw_digest(qw_ask("ab", "c"))
    [qw_ask("ab", "c", title: "Keep it?"), qw_ask("ab", "c", kind: "multi"), qw_ask("ab", "d"),
     qw_ask("c", "ab"), qw_ask("ab", "c", "e"), qw_ask("ab"), qw_ask("a", "bc")].each do |other|
      qw_digest(other).should_not eq(base)
    end
  end

  it "differs between a field and a choice of the same words, and with a field's label" do
    field = qw_digest(qw_ask("Yes", "Other: ___"))
    field.should_not eq(qw_digest(qw_ask("Yes", "Other: ")))
    field.should_not eq(qw_digest(qw_ask("Yes", "Name: ___")))
  end

  it "is the same with a box ticked and a field filled" do
    open = qw_digest(qw_ask("Yes", "Other: ___"))
    qw_digest("## Ship it? {single}\n\n- [x] Yes\n- [ ] Other: ___\n").should eq(open)
    qw_digest("## Ship it? {single}\n\n- [ ] Yes\n- [x] Other: later\n").should eq(open)
  end

  it "is the same once a bare field, alone under its question, is filled" do
    open = qw_digest("## When? {single}\n\n- [ ] ___\n")
    qw_digest("## When? {single}\n\n- [x] 2026-10-12 morning\n").should eq(open)
  end
end

describe "the digest on the phone's pages" do
  it "is the one of the engine's question, with a link in an option" do
    qw_note(qw_ask("See [[Linked]]", "No")) do |engine, _, id, dir|
      on_page = qw_on_page(dir)
      on_page.should eq(engine.questions(id).map(&.words))
      on_page.should eq(engine.every_question(id).map(&.words))
    end
  end

  it "is not on an exported page" do
    with_test_db do |db|
      Burl::Notes.new(db.db).create(nil, "Asks", body: qw_ask("Yes", "No"))
      db.save
      with_scratch_path(".export") do |dir|
        db.export_html(File.join(dir, "out"), title: "Export")
        qw_pages(dir).should contain("burl-question")
        qw_pages(dir).should_not contain("data-burl-words")
      end
    end
  end

  it "cannot be put on a page by a note's own text" do
    forged = %(<section class="burl-question" data-burl-note="1" data-burl-question="0" data-burl-words="f0f0">\n<ul><li data-burl-option="0">Yes</li></ul>\n</section>)
    body = "#{forged}\n\ninline #{forged.gsub('\n', "")} text\n\n`#{forged.lines.first}`\n\n#{qw_ask("Yes", "No")}"
    qw_note(body) do |engine, _, id, dir|
      qw_on_page(dir).should eq(engine.questions(id).map(&.words))
      qw_pages(dir).should_not contain(%(data-burl-words="f0f0">))
    end
  end
end

describe "an answer given with the digest of the words it was given under" do
  it "is written while the question has those words" do
    qw_note(qw_ask("Yes", "Other: ___")) do |engine, notes, id, _|
      words = engine.questions(id).first.words
      engine.answer(id, 0, 0, words: words)
      notes.find(id).not_nil!.body.should contain("- [x] Yes")
      engine.answer_text(id, 0, 1, "later", words: words)
      notes.find(id).not_nil!.body.should contain("- [x] Other: later")
    end
  end

  it "is not written once an option reads otherwise, and says the note changed" do
    qw_note(qw_ask("Yes", "Other: ___")) do |engine, notes, id, _|
      words = engine.questions(id).first.words
      changed = qw_ask("Yes, delete it", "Other: ___")
      notes.set_body(id, changed)
      expect_raises(Burl::PhoneEngine::Refused, "The note changed before your answer was saved.") do
        engine.answer(id, 0, 0, words: words)
      end
      expect_raises(Burl::PhoneEngine::Refused, "The note changed before your answer was saved.") do
        engine.answer_text(id, 0, 1, "later", words: words)
      end
      notes.find(id).not_nil!.body.should eq(changed)
    end
  end

  it "is not written once the number names another note with the identical question" do
    body = qw_ask("Yes", "Other: ___")
    qw_note(body) do |engine, notes, id, _|
      words = engine.questions(id).first.words
      engine.db.db.exec("UPDATE notes SET stable_id = ? WHERE id = ?", "b" * 32, id)
      expect_raises(Burl::PhoneEngine::Refused, "The note changed before your answer was saved.") do
        engine.answer(id, 0, 0, words: words)
      end
      notes.find(id).not_nil!.body.should eq(body)
    end
  end
end

private def qw_prose(*lines : String) : String
  "## Pay it? {single}\n\n#{lines.join("\n")}\n\n- [ ] Yes\n- [ ] No\n"
end

describe "the lines between a question's heading and its options" do
  it "are part of the digest" do
    qw_digest(qw_prose("The bill is 100.")).should_not eq(qw_digest(qw_prose("The bill is 1000.")))
    qw_digest(qw_prose("The bill is 100.", "Paid in May.")).should_not eq(qw_digest(qw_prose("The bill is 100.")))
    qw_digest(qw_prose("The bill is 100.")).should_not eq(qw_digest("## Pay it? {single}\n\n- [ ] Yes\n- [ ] No\n"))
  end

  it "are compared without blank lines and spaces at a line's end" do
    plain = qw_digest(qw_prose("The bill is 100.", "Paid in May."))
    qw_digest(qw_prose("", "The bill is 100.  ", "", "", "Paid in May.\t")).should eq(plain)
  end

  it "keep what is at a line's start" do
    qw_digest(qw_prose("- one", "  - two")).should_not eq(qw_digest(qw_prose("- one", "- two")))
  end

  it "stop an answer once they are reworded" do
    qw_note(qw_prose("The bill is 100.")) do |engine, notes, id, _|
      words = engine.questions(id).first.words
      notes.set_body(id, qw_prose("The bill is 1000."))
      expect_raises(Burl::PhoneEngine::Refused, "The note changed before your answer was saved.") do
        engine.answer(id, 0, 0, words: words)
      end
      notes.find(id).not_nil!.body.should eq(qw_prose("The bill is 1000."))
    end
  end

  it "are the same digest on the page as in the engine, with a link in them" do
    qw_note(qw_prose("See [[Linked]].")) do |engine, _, id, dir|
      qw_on_page(dir).should eq(engine.questions(id).map(&.words))
    end
  end
end

describe "the words of a question's only option" do
  it "are part of the digest while it is not ticked" do
    one = qw_digest("## Go? {single}\n\n- [ ] Ship it\n")
    qw_digest("## Go? {single}\n\n- [ ] Delete it\n").should_not eq(one)
  end
end

private def qw_under(first : String, last : String) : String
  "## Go? {single}\n\n- [ ] Yes\n  #{first}\n- [ ] No\n#{last}"
end

describe "the lines between and under a question's options" do
  it "are part of the digest" do
    plain = qw_digest(qw_under("today", "  - and tell Ann\n"))
    qw_digest(qw_under("tomorrow", "  - and tell Ann\n")).should_not eq(plain)
    qw_digest(qw_under("today", "  - and tell Bo\n")).should_not eq(plain)
    qw_digest(qw_under("today", "")).should_not eq(plain)
  end
end

describe "a line under one of a question's options" do
  it "digests by the option it is under" do
    under_first = qw_digest("## Go? {single}\n\n- [ ] Yes\n  today\n- [ ] No\n")
    qw_digest("## Go? {single}\n\n- [ ] Yes\n- [ ] No\n  today\n").should_not eq(under_first)
  end
end
