require "./spec_helper"
require "../src/burl_mount/saver"

private alias Saver = Burl::Mount::Saver
private alias Given = Burl::Mount::Given

private VIM  = Given::Owner.new(100_u32, 1_u64)
private ECHO = Given::Owner.new(200_u32, 2_u64)
private TWO  = "## Tea? {single}\n\n- [ ] a\n- [ ] b\n\n## Cats? {single}\n\n- [ ] c\n- [ ] d"

private class Scratch
  getter db : Burl::Database
  getter notes : Burl::Notes
  getter given : Given
  getter saver : Saver
  getter path : String

  def initialize(@path, @db)
    @notes = Burl::Notes.new(@db.db)
    @given = Given.new("#{@path}.given", boot: "boot", alive: ->(_o : Given::Owner) { true })
    @saver = Saver.new(@db, @given)
  end

  def note(body : String)
    notes.create(nil, "Note", body: body)
  end

  def stable(note) : String
    db.db.query_one("SELECT stable_id FROM notes WHERE id = ?", note.id, as: String)
  end

  def body(note) : String
    notes.find(note.id).not_nil!.body
  end

  # What a read through the mount records.
  def read(owner, note) : Nil
    given.given(owner, stable(note), notes.merkle.hash_of(note.id).not_nil!, Given.digest(body(note)))
  end

  def save(note, text : String, by owner = VIM, at_open : String? = nil, program = "vim") : Saver::Result
    saver.save(Saver::Save.new(stable(note), text.to_slice, at_open, owner, [owner] of Given::Owner?, program))
  end

  def cards(note) : Array(String)
    Burl::WriteConflicts.pending_for_note(db, note.id).map(&.theirs_text)
  end

  def history_by(note) : Array(String?)
    Burl::NoteLog.entries(db.db, stable(note)).map(&.by)
  end

  def logged : Int64
    db.db.scalar("SELECT count(*) FROM write_log").as(Int64)
  end

  # As a newer burl would leave the file while this one has it open.
  def upgrade : Nil
    stamp(Burl::Migrate::CURRENT_VERSION + 1)
  end

  # The burl that can write the upgraded file, played by this build on a
  # fresh open: it applies the log.
  def replay(meanwhile : (Burl::Notes ->)? = nil, & : Burl::Database, Burl::Notes, Int32 ->) : Nil
    stamp(Burl::Migrate::CURRENT_VERSION)
    newer = Burl::Database.open(path)
    begin
      meanwhile.try(&.call(Burl::Notes.new(newer.db)))
      count = Burl::WriteLog.replay!(newer.db)
      yield newer, Burl::Notes.new(newer.db), count
    ensure
      newer.close
    end
  end

  private def stamp(version) : Nil
    DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}") do |other|
      other.exec "PRAGMA user_version = #{version}"
    end
  end
end

private def with_scratch(&)
  path = File.tempname("saver", ".burl")
  begin
    db = Burl::Database.create(path)
    begin
      yield Scratch.new(path, db)
    ensure
      db.close
    end
  ensure
    {"", "-wal", "-shm", ".given"}.each { |tail| File.delete?("#{path}#{tail}") }
  end
end

describe Burl::Mount::Saver do
  it "keeps both changes when the note moved on after the read" do
    with_scratch do |s|
      note = s.note("one\ntwo\nthree")
      s.read(VIM, note)
      s.notes.set_body(note.id, "one\ntwo\nthree changed")
      s.save(note, "one changed\ntwo\nthree\n").outcome.should eq Saver::Outcome::Saved
      s.body(note).should eq "one changed\ntwo\nthree changed"
      s.cards(note).should be_empty
    end
  end

  it "leaves a line deleted elsewhere deleted when the screen still shows it" do
    with_scratch do |s|
      note = s.note("milk\neggs")
      s.read(VIM, note)
      s.notes.set_body(note.id, "milk")
      s.save(note, "milk\neggs\n")
      s.body(note).should eq "milk"
    end
  end

  it "asks when both changed the same word" do
    with_scratch do |s|
      note = s.note("eggs")
      s.read(VIM, note)
      s.notes.set_body(note.id, "ham")
      s.save(note, "tea")
      s.body(note).should eq "ham"
      s.cards(note).should eq ["tea"]
    end
  end

  it "combines changes to different places of one line" do
    with_scratch do |s|
      note = s.note("eggs")
      s.read(VIM, note)
      s.notes.set_body(note.id, "6 eggs")
      s.save(note, "eggs x12")
      s.body(note).should eq "6 eggs x12"
      s.cards(note).should be_empty
    end
  end

  it "asks about a number the note and the file both changed, and takes the other lines" do
    with_scratch do |s|
      note = s.note("milk\n2 eggs\nbread")
      s.read(VIM, note)
      s.notes.set_body(note.id, "milk\n12 eggs\nbread")
      s.save(note, "oat milk\n6 eggs\nbread\n").outcome.should eq Saver::Outcome::Saved
      s.body(note).should eq "oat milk\n12 eggs\nbread"
      s.cards(note).should eq ["6 eggs"]
    end
  end

  it "replaces the text for a program that read nothing, and History holds what it found" do
    with_scratch do |s|
      note = s.note("before")
      # Text that arrived with no history row, as a sync's does.
      s.db.db.exec "DELETE FROM note_log"
      s.save(note, "tea\n", by: ECHO, program: "echo").outcome.should eq Saver::Outcome::Saved
      s.body(note).should eq "tea"
      s.history_by(note).should eq ["found:mount", "mount:echo"]
      found = Burl::NoteLog.entries(s.db.db, s.stable(note)).first.version.not_nil!
      s.notes.blocks_at(note.id, found).not_nil!.map(&.text).should eq ["before"]
    end
  end

  it "changes nothing for a save that would leave the note empty" do
    with_scratch do |s|
      note = s.note("kept")
      result = s.save(note, "\n\n")
      result.outcome.should eq Saver::Outcome::Unchanged
      result.emptied.should be_true
      s.body(note).should eq "kept"
    end
  end

  # A file holds a note's text alone, so a save has no way to its guidance.
  it "leaves a note's guidance as it was, changed since the read or not" do
    with_scratch do |s|
      note = s.note("one\ntwo")
      guidance = Burl::Guidance.new(s.db.db)
      guidance.set(note.id, ["be terse"])
      s.read(VIM, note)
      s.save(note, "one!\ntwo\n")
      guidance.of(note.id).map(&.text).should eq ["be terse"]
      s.read(VIM, note)
      guidance.set(note.id, ["be long"])
      s.save(note, "one!\ntwo!\n")
      guidance.of(note.id).map(&.text).should eq ["be long"]
      s.body(note).should eq "one!\ntwo!"
      s.cards(note).should be_empty
    end
  end

  it "refuses bytes that are not text, and text over the limit" do
    with_scratch do |s|
      note = s.note("kept")
      {Bytes[0xff, 0xfe], Bytes[0x61, 0x00], Bytes.new(Saver::LIMIT + 1, 0x61_u8)}.each do |bytes|
        expect_raises(Saver::Refusal) do
          s.saver.save(Saver::Save.new(s.stable(note), bytes, nil, VIM, [VIM] of Given::Owner?, "x"))
        end
      end
      s.body(note).should eq "kept"
    end
  end

  it "adds a line once when it is saved twice after a merge that differed" do
    with_scratch do |s|
      note = s.note("milk\neggs")
      s.read(VIM, note)
      s.notes.set_body(note.id, "oat milk\neggs")
      s.save(note, "milk\neggs\ntea\n")
      s.body(note).should eq "oat milk\neggs\ntea"
      s.save(note, "milk\neggs\ntea\nbread\n")
      s.body(note).should eq "oat milk\neggs\ntea\nbread"
      s.cards(note).should be_empty
    end
  end

  it "keeps a line deleted elsewhere deleted through two saves" do
    with_scratch do |s|
      note = s.note("milk\neggs")
      s.read(VIM, note)
      s.notes.set_body(note.id, "eggs")
      s.save(note, "milk\neggs x2\n")
      s.body(note).should eq "eggs x2"
      s.save(note, "milk\neggs x2\ntea\n")
      s.body(note).should eq "eggs x2\ntea"
      s.cards(note).should be_empty
    end
  end

  it "asks when the version the file was opened on is gone" do
    with_scratch do |s|
      note = s.note("milk")
      s.save(note, "tea", at_open: "f" * 64)
      s.body(note).should eq "milk"
      s.cards(note).should eq ["tea"]
    end
  end

  it "refuses more lines than a note is given by a save" do
    with_scratch do |s|
      note = s.note("milk")
      refusal = expect_raises(Saver::Refusal) { s.save(note, "\n" * (Saver::MAX_LINES + 1)) }
      refusal.reason.should eq Saver::Reason::TooLarge
      s.body(note).should eq "milk"
    end
  end

  it "takes no tick as an answer, and the ticked line waits" do
    with_scratch do |s|
      note = s.note("## Tea? {single}\n\n- [ ] yes\n- [ ] no")
      s.read(VIM, note)
      s.save(note, "## Tea? {single}\n\n- [x] yes\n- [ ] no\n")
      s.body(note).should eq "## Tea? {single}\n\n- [ ] yes\n- [ ] no"
      s.cards(note).should eq ["- [x] yes"]
    end
  end

  it "keeps an answer over a program that replaces the text" do
    with_scratch do |s|
      note = s.note("## Tea? {single}\n\n- [x] yes\n- [ ] no")
      s.save(note, "## Tea? {single}\n\n- [ ] yes\n- [x] no\n", by: ECHO)
      s.body(note).should eq "## Tea? {single}\n\n- [x] yes\n- [ ] no"
      s.cards(note).sort.should eq ["- [ ] yes", "- [x] no"]
    end
  end

  it "names its program in History, and never the person" do
    Saver.plain("vim\u{202e}\n\u{2028}x").should eq "vimx"
    Saver.plain("é" * 20).bytesize.should eq 14
    with_scratch do |s|
      Burl::NoteLog.by.should eq "mount:"
      note = s.note("a")
      s.save(note, "b", program: "")
      s.history_by(note).last.should eq "mount:"
      Burl::NoteLog.by.should eq "mount:"
    end
  end

  moved_in = "\n## Tea? {single}\n\n- [x] green\n- [ ] black\n- [x] buy cups\n"
  tasked = "- [x] buy cups\n\n## Tea? {single}\n\n- [x] green\n- [ ] black"

  it "keeps a question answered when the file moves a done task into its list" do
    with_scratch do |s|
      note = s.note(tasked)
      s.read(VIM, note)
      s.save(note, moved_in)
      body = s.body(note)
      BurlMd.questions(body).map(&.answers).should eq [["green"]]
      body.should contain "- [x] buy cups\n## Tea? {single}"
      s.cards(note).should be_empty
    end
  end

  it "names the same lines after a line is put above an underlined heading" do
    with_scratch do |s|
      note = s.note("Which tea? {single}\n---\n\n- [x] green\n- [ ] black")
      s.read(VIM, note)
      file = "Which tea? {single}\n---\nthe small cup\n\n- [x] green\n- [ ] black\n"
      s.save(note, file).outcome.should eq Saver::Outcome::Saved
      first = s.body(note)
      first.should start_with "the small cup\n"
      BurlMd.questions(first).map(&.answers).should eq [["green"]]
      s.save(note, file)
      s.body(note).should eq first
      s.cards(note).should be_empty
    end
  end

  describe "on a notebook a newer burl upgraded" do
    it "keeps three saves in the log, and the replay adds the new line once" do
      with_scratch do |s|
        note = s.note("one\ntwo")
        s.read(VIM, note)
        s.upgrade
        s.save(note, "one\ntwo\nthree").outcome.should eq Saver::Outcome::Kept
        s.save(note, "one\ntwo\nthree").outcome.should eq Saver::Outcome::Kept
        s.save(note, "one\ntwo\nthree more").outcome.should eq Saver::Outcome::Kept
        s.save(note, "one!\ntwo\nthree more").outcome.should eq Saver::Outcome::Kept
        s.logged.should eq 3
        s.replay do |newer, notes, count|
          count.should eq 3
          notes.find(note.id).not_nil!.body.should eq "one!\ntwo\nthree more"
          Burl::WriteConflicts.pending_for_note(newer, note.id).should be_empty
        end
      end
    end

    it "asks at replay where a program that read nothing would have replaced a line" do
      with_scratch do |s|
        note = s.note("some green tea")
        s.upgrade
        s.save(note, "some black tea\n", by: ECHO).outcome.should eq Saver::Outcome::Kept
        changed = ->(notes : Burl::Notes) do
          id = notes.blocks.of(note.id).first.stable_id
          notes.set_body_lines(note.id, [{id.as(String?), "some green tea, hot"}])
          nil
        end
        s.replay(changed) do |newer, notes, _|
          notes.find(note.id).not_nil!.body.should eq "some green tea, hot"
          Burl::WriteConflicts.pending_for_note(newer, note.id).map(&.theirs_text).should eq ["some black tea"]
        end
      end
    end

    it "adds at replay a line that pairs with none, and removes none" do
      with_scratch do |s|
        note = s.note("before")
        s.upgrade
        s.save(note, "tea\n", by: ECHO)
        s.replay do |newer, notes, _|
          notes.find(note.id).not_nil!.body.should eq "tea\nbefore"
          Burl::WriteConflicts.pending_for_note(newer, note.id).should be_empty
        end
      end
    end

    { {"moved under another question", "## Tea? {single}\n\n- [ ] a\n\n## Cats? {single}\n\n- [ ] b\n- [ ] c\n- [ ] d"},
     {"moved there with its heading gone", "- [ ] a\n\n## Cats? {single}\n\n- [ ] b\n- [ ] c\n- [ ] d"},
    }.each do |(what, file)|
      {VIM, ECHO}.each do |who|
        it "keeps a tick given since under its own question: the option #{what}, pid #{who.pid}" do
          with_scratch do |s|
            note = s.note(TWO)
            s.read(VIM, note)
            lines = s.notes.blocks.of(note.id).map { |b| {b.stable_id.as(String?), b.text} }
            lines[3] = {lines[3][0], "- [x] b"}
            s.notes.set_body_lines(note.id, lines)
            s.upgrade
            s.save(note, file, by: who).outcome.should eq Saver::Outcome::Kept
            s.replay do |_, notes, _|
              body = notes.find(note.id).not_nil!.body
              answered = BurlMd.questions(body).reject(&.answers.empty?)
              answered.map { |q| {q.title, q.answers} }.should eq [{"Tea?", ["b"]}]
            end
          end
        end
      end
    end

    it "replays a done task moved into an answered question above its heading" do
      with_scratch do |s|
        note = s.note(tasked)
        s.read(VIM, note)
        s.upgrade
        s.save(note, moved_in).outcome.should eq Saver::Outcome::Kept
        s.replay do |_, notes, _|
          body = notes.find(note.id).not_nil!.body
          BurlMd.questions(body).map(&.answers).should eq [["green"]]
          body.should contain "- [x] buy cups\n## Tea? {single}"
        end
      end
    end

    it "carries no tick into the replay" do
      with_scratch do |s|
        note = s.note("## Tea? {single}\n\n- [ ] yes\n- [ ] no")
        s.read(VIM, note)
        s.upgrade
        s.save(note, "## Tea? {single}\n\n- [x] yes\n- [ ] no\n").ticks_dropped.should eq 1
        s.logged.should eq 1
        s.replay do |_, notes, _|
          notes.find(note.id).not_nil!.body.should eq "## Tea? {single}\n\n- [ ] yes\n- [ ] no"
        end
      end
    end
  end
end

# A key of the suite's own, so no example reads or makes this account's.
Burl::AcceptSignature.keys = Burl::AcceptSignature::FileKeys.new(
  File.join(File.tempname("mount-keys").tap { |dir| Dir.mkdir_p(dir, 0o700) }, "key"))

describe "Burl::Mount::Saver and what a save never grants" do
  it "leaves a recipe it wrote not accepted" do
    with_scratch do |s|
      s.notes.create(nil, "Inbox", "")
      recipe = s.notes.create(nil, "Tidy", body: "Recipe: Tidy\n  Add text \"a\" to [[Inbox]]", format: "recipe")
      acceptance = Burl::Recipe::Acceptance.new(s.db.db, s.notes, "device-a")
      acceptance.accept!(recipe.id)
      s.read(VIM, recipe)
      s.save(recipe, "Recipe: Tidy\n  Add text \"b\" to [[Inbox]]").outcome.should eq Saver::Outcome::Saved
      acceptance.accepted?(recipe.id).should be_false
    end
  end

  it "leaves a dated todo line it wrote waiting for a press" do
    with_scratch do |s|
      s.notes.create(nil, "Inbox", "")
      recipe = s.notes.create(nil, "Tidy", body: "Recipe: Tidy\n  Add text \"a\" to [[Inbox]]", format: "recipe")
      acceptance = Burl::Recipe::Acceptance.new(s.db.db, s.notes, "device-a")
      acceptance.accept!(recipe.id)
      todo = s.notes.create(nil, "Todo", body: "buy milk", format: "todotxt")
      s.read(VIM, todo)
      s.save(todo, "buy milk\ntidy [[Tidy]] due:2020-01-02").outcome.should eq Saver::Outcome::Saved

      Burl::Recipe::TodoSchedule.due_lines(s.notes, acceptance, "2026-01-01").size.should eq 1
      Burl::Recipe::TodoSchedule.entries(s.notes, acceptance, "2026-01-01").should be_empty
    end
  end
end

describe "Burl::Mount::Saver, line ends and a record that cannot be written" do
  it "takes Windows line ends as plain ones, a ticked question included" do
    with_scratch do |s|
      note = s.note(TWO)
      s.read(VIM, note)
      s.save(note, TWO.sub("- [ ] a", "- [x] a").gsub("\n", "\r\n"))
      s.body(note).should eq TWO
      s.cards(note).size.should eq 1
    end
  end

  it "keeps the line ends a note already has" do
    with_scratch do |s|
      note = s.note("one\r\ntwo")
      s.read(VIM, note)
      s.save(note, "one\r\ntwo\r\nthree")
      s.body(note).should eq "one\r\ntwo\r\nthree"
    end
  end

  it "takes a written save as saved when it cannot record it, and forgets what the writer holds" do
    with_scratch do |s|
      note = s.note("one")
      s.read(VIM, note)
      File.delete("#{s.path}.given")
      Dir.mkdir("#{s.path}.given")
      begin
        s.save(note, "two").outcome.should eq Saver::Outcome::Saved
        s.body(note).should eq "two"
        s.given.of(VIM, s.stable(note)).as(Given::Seen).lost.should be_true
      ensure
        Dir.delete("#{s.path}.given")
      end
    end
  end

  it "leaves a record that a later mount cannot trust" do
    with_scratch do |s|
      note = s.note("one")
      s.read(VIM, note)
      s.given.forget(VIM, s.stable(note))
      later = Given.new("#{s.path}.given", boot: "boot", alive: ->(_o : Given::Owner) { true })
      later.of(VIM, s.stable(note)).should be_a(Given::Unknown)
    end
  end
end

describe "Burl::Mount::Saver and a busy notebook" do
  it "waits, then refuses the save as busy and writes nothing" do
    with_scratch do |s|
      spans = [] of Burl::OTel::Span
      before = Burl::Trace.tracer
      Burl::Trace.tracer = Burl::OTel::Tracer.new(->(span : Burl::OTel::Span) { spans << span; nil })
      note = s.note("one")
      s.read(VIM, note)
      DB.open("sqlite3://#{URI.encode_path(File.expand_path(s.path))}") do |other|
        other.using_connection do |held|
          held.exec "BEGIN IMMEDIATE"
          began = Time.instant
          expect_raises(Saver::Refusal, "Busy") { s.save(note, "two") }
          (Time.instant - began).should be >= 4.seconds
          held.exec "ROLLBACK"
        end
      end
      s.body(note).should eq "one"
      s.save(note, "three")
      Burl::Trace.tracer = before
      saves = spans.select { |span| span.name == "burl.mount.save" }
      saves.map(&.attributes["burl.mount.outcome"]).should eq ["busy", "saved"]
      saves[0].attributes["burl.mount.waited_ms"].as(String).to_i.should be >= 4000
      saves[1].attributes.has_key?("burl.mount.waited_ms").should be_false
      saves.flat_map(&.attributes.keys).to_set.should eq Set{"burl.mount.outcome", "burl.mount.waited_ms"}
    end
  end
end
