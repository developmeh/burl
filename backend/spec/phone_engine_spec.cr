require "./spec_helper"
require "../src/burl/phone_engine"

# Plan 1507, SLICE DROID-ENGINE: what burl's Android app asks of the
# engine. It opens the phone's copy, publishes pages whose question cards
# name their note, question and option, and answers a question from a tap.
# The answer is written as a person's (`client ui`) under the phone's own
# name, and drains home like any other write.

QUESTION_BODY = <<-MD
  Some text.

  ## Which stack? {single}

  - [ ] Option A
  - [ ] Option B
  - [ ] Other: ___
  MD

private def with_phone_copy(&)
  with_test_db do |home|
    with_scratch_path do |copy_path|
      notes = Burl::Notes.new(home.db)
      note = notes.create(nil, "Review", body: QUESTION_BODY)
      notes.create(nil, "Elsewhere", body: "untouched")
      home.save
      home.publish_copy_to(copy_path)
      with_scratch_path(".pages") do |pages|
        previous_process = Burl::Attribution.process
        previous_host = ENV[Burl::Attribution::HOST_ENV_VAR]?
        engine = Burl::PhoneEngine.open(copy_path, "SM-S921U")
        begin
          yield home, engine, note.id, copy_path, pages
        ensure
          unless engine.closed?
            engine.db.save
            engine.close
          end
          Burl::Attribution.process = previous_process
          if previous_host
            ENV[Burl::Attribution::HOST_ENV_VAR] = previous_host
          else
            ENV.delete(Burl::Attribution::HOST_ENV_VAR)
          end
        end
      end
    end
  end
end

private def page_of(engine : Burl::PhoneEngine, note_id : Int64) : String
  File.read(engine.page(note_id))
end

private def answers(db : Burl::Database, note_id : Int64) : Array(String)
  body = Burl::Notes.new(db.db).find(note_id).not_nil!.body
  BurlMd.questions(body).first.answers
end

describe Burl::PhoneEngine do
  it "publishes cards that name their note, question and option, and the desktop's do not" do
    with_phone_copy do |home, engine, note_id, _copy, pages|
      index = engine.publish(pages)
      File.exists?(index).should be_true
      page = page_of(engine, note_id)
      page.should contain(%(data-burl-note="#{note_id}" data-burl-question="0"))
      page.should contain(%(data-burl-option="0"))
      page.should contain(%(data-burl-option="1"))

      # The absence control: the desktop's publish of the same note.
      with_scratch_path(".html") do |desktop|
        home.export_html(desktop)
        desktop_page = File.read(File.join(desktop, "notes", Burl::HtmlExport.filename_for(
          Burl::Notes.new(home.db).find(note_id).not_nil!)))
        desktop_page.should contain(%(class="burl-question"))
        desktop_page.should_not contain("data-burl-")
      end
    end
  end

  it "answers from a tap, redraws the page chosen, and records the phone as the writer" do
    with_phone_copy do |_home, engine, note_id, _copy, pages|
      engine.publish(pages)
      page = File.read(engine.answer(note_id, 0, 1))
      page.should contain(%(<li class="burl-question-chosen" data-burl-option="1">))
      answers(engine.db, note_id).should eq(["Option B"])

      writer = engine.db.db.query_one(
        "SELECT client, host FROM attribution_writes ORDER BY at DESC LIMIT 1", as: {String, String})
      writer.should eq({"ui", "SM-S921U"})
    end
  end

  it "under {single}, a second tap moves the answer" do
    with_phone_copy do |_home, engine, note_id, _copy, pages|
      engine.publish(pages)
      engine.answer(note_id, 0, 0)
      engine.answer(note_id, 0, 1)
      answers(engine.db, note_id).should eq(["Option B"])
    end
  end

  it "takes a tap delivered twice as one answer, and writes once" do
    with_phone_copy do |_home, engine, note_id, _copy, pages|
      engine.publish(pages)
      writes = -> { engine.db.db.scalar("SELECT count(*) FROM attribution_writes WHERE client = 'ui'").as(Int64) }
      engine.answer(note_id, 0, 1, true)
      after_one = writes.call
      engine.answer(note_id, 0, 1, true)
      answers(engine.db, note_id).should eq(["Option B"])
      writes.call.should eq(after_one)
    end
  end

  it "writes nothing when the tap asks for the state the option already has" do
    with_phone_copy do |_home, engine, note_id, _copy, pages|
      engine.publish(pages)
      before = Burl::Notes.new(engine.db.db).find(note_id).not_nil!.body
      engine.answer(note_id, 0, 0, false) # take back an option nobody chose
      Burl::Notes.new(engine.db.db).find(note_id).not_nil!.body.should eq(before)
      engine.answer(note_id, 0, 0, true)
      # A {single} choice is not taken back by a tap, as in burl-ui:
      # BurlMd makes no edit for the chosen option.
      engine.answer(note_id, 0, 0, false)
      answers(engine.db, note_id).should eq(["Option A"])
    end
  end

  it "answers a {multi} by the state the tap asks for, so a doubled tap stays answered" do
    with_test_db do |home|
      with_scratch_path do |copy_path|
        notes = Burl::Notes.new(home.db)
        note = notes.create(nil, "Pick any", body: "## Which? {multi}\n\n- [ ] Red\n- [ ] Blue\n")
        home.save
        home.publish_copy_to(copy_path)
        with_scratch_path(".pages") do |pages|
          previous_process = Burl::Attribution.process
          previous_host = ENV[Burl::Attribution::HOST_ENV_VAR]?
          engine = Burl::PhoneEngine.open(copy_path, "SM-S921U")
          begin
            engine.publish(pages)
            engine.answer(note.id, 0, 1, true)
            engine.answer(note.id, 0, 1, true) # delivered twice: a bare toggle would untick it
            answers(engine.db, note.id).should eq(["Blue"])
            engine.answer(note.id, 0, 1, false)
            answers(engine.db, note.id).should be_empty
          ensure
            engine.close
            Burl::Attribution.process = previous_process
            previous_host ? (ENV[Burl::Attribution::HOST_ENV_VAR] = previous_host) : ENV.delete(Burl::Attribution::HOST_ENV_VAR)
          end
        end
      end
    end
  end

  it "refuses what a tap cannot answer, and writes nothing" do
    with_phone_copy do |_home, engine, note_id, _copy, pages|
      engine.publish(pages)
      before = Burl::Notes.new(engine.db.db).find(note_id).not_nil!.body
      expect_raises(Burl::PhoneEngine::Refused) { engine.answer(note_id, 0, 2) } # the open Other field
      expect_raises(Burl::PhoneEngine::Refused) { engine.answer(note_id, 1, 0) } # no second question
      expect_raises(Burl::PhoneEngine::Refused) { engine.answer(note_id, 0, 9) } # no such option
      expect_raises(Burl::PhoneEngine::Refused) { engine.answer(999_999_i64, 0, 0) }
      Burl::Notes.new(engine.db.db).find(note_id).not_nil!.body.should eq(before)
    end
  end

  it "keeps HOME and every XDG directory inside the app's own directory" do
    saved = {"HOME", "XDG_CONFIG_HOME", "XDG_CACHE_HOME", "XDG_STATE_HOME", "XDG_DATA_HOME"}.map { |v| {v, ENV[v]?} }
    with_scratch_path(".app") do |app|
      begin
        Burl::PhoneEngine.home!(app)
        ENV["HOME"].should eq(app)
        Burl::Paths.cache_dir.should start_with(app)
        Burl::Paths.config_dir.should start_with(app)
        Dir.exists?(File.join(app, "cache")).should be_true
      ensure
        saved.each { |(var, value)| value ? (ENV[var] = value) : ENV.delete(var) }
      end
    end
  end

  # Android gives an app no folder for temporary files, so SQLite has to be
  # told of one. The files are read off this process's open files, because
  # SQLite unlinks each one as soon as it is made.
  it "has SQLite make its temporary files in the app's own folder, and leaves none there" do
    kept = LibSQLite3.temp_directory
    saved = {"HOME", "XDG_CONFIG_HOME", "XDG_CACHE_HOME", "XDG_STATE_HOME", "XDG_DATA_HOME"}.map { |v| {v, ENV[v]?} }
    with_scratch_path(".app") do |app|
      folder = File.join(app, "state", "sqlite-temp")
      # A copy opened before the app's folder is named, as `pending_at` may.
      DB.open("sqlite3::memory:") do |db|
        db.exec("SELECT 1")
        Dir.mkdir_p(folder)
        File.write(File.join(folder, "etilqs_left"), "")
        Burl::PhoneEngine.home!(app)
        Dir.children(folder).should be_empty

        db.using_connection do |one|
          one.exec("PRAGMA temp.cache_size = 10")
          one.exec("CREATE TEMP TABLE big AS WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 60) SELECT randomblob(50000) AS b FROM n")
          {% if flag?(:linux) %}
            open_files = Dir.children("/proc/self/fd").compact_map { |fd| File.readlink("/proc/self/fd/#{fd}") rescue nil }
            open_files.count(&.starts_with?("#{folder}/etilqs_")).should be > 0
          {% end %}
          Dir.children(folder).should be_empty
        end

        # Gone while the app runs: the next call that names it makes it again.
        FileUtils.rm_rf(folder)
        Burl::PhoneEngine.home!(app)
        File.info(folder).permissions.value.should eq(0o700)
      end
    ensure
      LibSQLite3.temp_directory = kept
      saved.each { |(var, value)| value ? (ENV[var] = value) : ENV.delete(var) }
    end
  end

  it "refuses a phone with no name, rather than writing as localhost" do
    with_scratch_path do |path|
      Burl::Database.create(path).close
      expect_raises(ArgumentError) { Burl::PhoneEngine.open(path, "  ") }
    end
  end

  it "drains home: the answer arrives with no conflict, under the phone's name" do
    with_phone_copy do |home, engine, note_id, copy_path, pages|
      engine.publish(pages)
      engine.answer(note_id, 0, 1)
      engine.db.save
      engine.close # `close` is idempotent, so the helper closing it again is harmless

      home.import_from!(copy_path).conflict_count.should eq(0)
      answers(home, note_id).should eq(["Option B"])
      host = home.db.query_one?(
        "SELECT w.host FROM line_attributions l JOIN attribution_writes w ON w.write_id = l.write_id " \
        "WHERE w.client = 'ui' ORDER BY w.at DESC LIMIT 1", as: String)
      host.should eq("SM-S921U")
    end
  end
end

describe "Burl::PhoneEngine#answer_text (plan 1507, DROID-SCREENS: the answer sheet's Other field, REVIEW 1588 §4 B)" do
  it "fills the Other field with the text, ticks it, and unticks a {single}'s other choice" do
    with_phone_copy do |_home, engine, note_id, _copy, pages|
      engine.publish(pages)
      engine.answer(note_id, 0, 0) # Option A first, so the fill must untick it
      answers(engine.db, note_id).should eq(["Option A"])
      page = engine.answer_text(note_id, 0, 2, "Neither, a third way")
      answers(engine.db, note_id).should eq(["Other: Neither, a third way"])
      File.read(page).should contain("Neither, a third way")
    end
  end

  it "refills a filled field, replacing its answer" do
    with_phone_copy do |_home, engine, note_id, _copy, pages|
      engine.publish(pages)
      engine.answer_text(note_id, 0, 2, "first")
      engine.answer_text(note_id, 0, 2, "second")
      answers(engine.db, note_id).should eq(["Other: second"])
    end
  end

  it "refuses text the field cannot hold, a choice, or a closed question, and writes nothing" do
    with_phone_copy do |_home, engine, note_id, _copy, pages|
      engine.publish(pages)
      before = Burl::Notes.new(engine.db.db).find(note_id).not_nil!.body
      expect_raises(Burl::PhoneEngine::Refused) { engine.answer_text(note_id, 0, 2, "   ") }
      expect_raises(Burl::PhoneEngine::Refused) { engine.answer_text(note_id, 0, 2, "two\nlines") }
      expect_raises(Burl::PhoneEngine::Refused) { engine.answer_text(note_id, 0, 0, "Option A is a choice") }
      expect_raises(Burl::PhoneEngine::Refused) { engine.answer_text(note_id, 1, 0, "no such question") }
      Burl::Notes.new(engine.db.db).find(note_id).not_nil!.body.should eq(before)
    end
  end
end

# Device run (e), plan 1507's "Backlog from device-run-e": a copy opened
# but not yet published refused an answer with "nothing is published yet"
# only after saving it, so the copy held an answer the app had called
# refused. The refusal now comes before anything is written.
describe "Burl::PhoneEngine on a copy with nothing published" do
  it "refuses an answer, an Other answer and a remark, and writes nothing" do
    with_phone_copy do |_home, engine, note_id, _copy, _pages|
      notes = Burl::Notes.new(engine.db.db)
      body = notes.find(note_id).not_nil!.body
      line = notes.blocks.of(note_id).find { |b| b.text == "Some text." }.not_nil!.stable_id.not_nil!
      writes = engine.db.db.query_one("SELECT count(*) FROM attribution_writes", as: Int64)
      remarks = engine.db.db.query_one("SELECT count(*) FROM annotations", as: Int64)

      expect_raises(Burl::PhoneEngine::Refused, "nothing is published yet") { engine.answer(note_id, 0, 1) }
      expect_raises(Burl::PhoneEngine::Refused, "nothing is published yet") { engine.answer_text(note_id, 0, 2, "Option C") }
      expect_raises(Burl::PhoneEngine::Refused, "nothing is published yet") { engine.remark(note_id, line, "water on Sunday") }

      notes.find(note_id).not_nil!.body.should eq(body)
      engine.db.db.query_one("SELECT count(*) FROM attribution_writes", as: Int64).should eq(writes)
      engine.db.db.query_one("SELECT count(*) FROM annotations", as: Int64).should eq(remarks)
    end
  end

  # The control: the same three writes, published first, are recorded, so
  # the example above fails for the missing pages and nothing else.
  it "records the same three writes once the pages are published" do
    with_phone_copy do |_home, engine, note_id, _copy, pages|
      engine.publish(pages)
      notes = Burl::Notes.new(engine.db.db)
      line = notes.blocks.of(note_id).find { |b| b.text == "Some text." }.not_nil!.stable_id.not_nil!
      writes = engine.db.db.query_one("SELECT count(*) FROM attribution_writes", as: Int64)

      engine.answer(note_id, 0, 1)
      answers(engine.db, note_id).should eq(["Option B"])
      engine.answer_text(note_id, 0, 2, "Option C")
      answers(engine.db, note_id).should eq(["Other: Option C"])
      engine.remark(note_id, line, "water on Sunday")

      engine.db.db.query_one("SELECT count(*) FROM attribution_writes", as: Int64).should be > writes
      engine.db.db.query_one("SELECT count(*) FROM annotations", as: Int64).should eq(1)
    end
  end
end
