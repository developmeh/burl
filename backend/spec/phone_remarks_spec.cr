require "./spec_helper"
require "../src/burl/phone_engine"

# Slice REMARKS (plan 1507, REVIEW 1908, NOTE 1906): margin remarks written
# on the phone. A remark writes no `attribution_writes` row, so before this
# slice a copy holding only a remark read "nothing waits", sent nothing, and
# the next pull replaced it: the remark was lost. Paul ruled (1908 item 8)
# that a remark never blocks a pull, so a pull carries unsent remarks into
# the fresh copy, and the next sync sends them home.

private PHONE_ID = "a1" * 16
private HOME_ID  = "b2" * 16

private def with_phone_env(&)
  saved = {"HOME", "XDG_CONFIG_HOME", "XDG_CACHE_HOME", "XDG_STATE_HOME", "XDG_DATA_HOME",
           Burl::Attribution::HOST_ENV_VAR, Burl::DeviceId::ENV_VAR}.map { |v| {v, ENV[v]?} }
  previous_process = Burl::Attribution.process
  with_scratch_path(".app") do |app|
    begin
      Burl::PhoneEngine.home!(app)
      ENV[Burl::DeviceId::ENV_VAR] = PHONE_ID
      yield app
    ensure
      saved.each { |(var, value)| value ? (ENV[var] = value) : ENV.delete(var) }
      Burl::Attribution.process = previous_process
    end
  end
end

# Home serves "Active", whose child "Plan" has two lines.
private def with_home(receive : Bool = true, &)
  with_test_db do |home|
    notes = Burl::Notes.new(home.db)
    active = notes.create(nil, "Active", body: "The subtree the phone holds.")
    notes.create(active.id, "Plan", body: "keep this line\ndrop this line\n")
    home.save
    gate = Burl::Serve::Gate.new
    with_scratch_path(".spool") do |spool|
      Dir.mkdir_p(spool)
      host = Burl::Serve::Host.new(home, gate, spool: spool, log: nil, host_key: Burl::Serve::HostKey.generate,
        receive_enabled: receive, forks_enabled: true)
      host.bind("127.0.0.1", 0)
      spawn { host.listen }
      Fiber.yield
      begin
        yield home, host, gate, active
      ensure
        host.close
      end
    end
  end
end

private def plan_id(db : Burl::Database) : Int64
  Burl::Notes.new(db.db).all.find { |n| n.title == "Plan" }.not_nil!.id
end

private def line_sid(db : Burl::Database, text : String) : String
  Burl::Notes.new(db.db).blocks.of(plan_id(db)).find { |b| b.text == text }.not_nil!.stable_id.not_nil!
end

private def remark_rows(db : Burl::Database) : Array({String, String, String, Bool})
  db.db.query_all("SELECT stable_id, author, text, retired_at IS NOT NULL FROM annotations ORDER BY at, stable_id",
    as: {String, String, String, Bool})
end

describe "Burl::PhoneEngine remarks (plan 1507, slice REMARKS)" do
  it "keeps a remark waiting, and a sync sends it home under the phone's device id" do
    with_phone_env do |app|
      with_home do |home, host, gate, active|
        path = File.join(app, "phone.burl")
        Burl::PhoneEngine.pull_first(host.base_url, gate.code, active.stable_id, path)
        Burl::PhoneEngine.remarks_waiting_at(path).should eq(0)
        engine = Burl::PhoneEngine.open(path, "SM-S921U", app)
        begin
          engine.publish(File.join(app, "pages"))
          engine.remark(plan_id(engine.db), line_sid(engine.db, "keep this line"), "water on Sunday")
          Burl::PhoneEngine.remarks_waiting_at(path).should eq(1)
          # A remark is not an answer: the pull guard does not count it.
          Burl::PhoneEngine.pending_at(path).should eq(0)

          synced = engine.sync(host.base_url, gate.code, active.stable_id)
          synced.remarks.should eq(1)
          synced.sent.should_not be_nil

          remark_rows(home).map { |r| {r[1], r[2]} }.should eq([{PHONE_ID, "water on Sunday"}])
          remark_rows(engine.db).size.should eq(1)
          Burl::PhoneEngine.remarks_waiting_at(path).should eq(0)
        ensure
          engine.close
        end
      end
    end
  end

  it "carries an unsent remark through a pull from a home that takes nothing back" do
    with_phone_env do |app|
      with_home(receive: false) do |home, host, gate, active|
        path = File.join(app, "phone.burl")
        Burl::PhoneEngine.pull_first(host.base_url, gate.code, active.stable_id, path)
        engine = Burl::PhoneEngine.open(path, "SM-S921U", app)
        begin
          engine.publish(File.join(app, "pages"))
          engine.remark(plan_id(engine.db), line_sid(engine.db, "keep this line"), "still here?")
          remark_rows(engine.db).size.should eq(1)

          Burl::Notes.new(home.db).set_body(active.id, "Changed at home.")
          synced = engine.sync(host.base_url, gate.code, active.stable_id)
          synced.sent.should be_nil
          synced.forked.should_not be_nil # pulled, not refused

          remark_rows(engine.db).map { |r| r[2] }.should eq(["still here?"])
          Burl::PhoneEngine.remarks_waiting_at(path).should eq(1)
          remark_rows(home).should be_empty
          Burl::Notes.new(engine.db.db).find(active.id).try(&.body).should eq("Changed at home.")
        ensure
          engine.close
        end
      end
    end
  end

  it "sends a remark carried across a pull as one row at home, not two" do
    with_phone_env do |app|
      with_home do |home, host, gate, active|
        path = File.join(app, "phone.burl")
        Burl::PhoneEngine.pull_first(host.base_url, gate.code, active.stable_id, path)
        engine = Burl::PhoneEngine.open(path, "SM-S921U", app)
        engine.publish(File.join(app, "pages"))
        engine.remark(plan_id(engine.db), line_sid(engine.db, "keep this line"), "once only")
        engine.close

        # A fresh pull over the copy carries the remark, unsent.
        Burl::PhoneEngine.pull_first(host.base_url, gate.code, active.stable_id, path)
        Burl::PhoneEngine.remarks_waiting_at(path).should eq(1)

        engine = Burl::PhoneEngine.open(path, "SM-S921U", app)
        begin
          engine.sync(host.base_url, gate.code, active.stable_id)
          remark_rows(home).map { |r| r[2] }.should eq(["once only"])
          remark_rows(engine.db).map { |r| r[2] }.should eq(["once only"])
          Burl::PhoneEngine.remarks_waiting_at(path).should eq(0)

          # And a second sync sends nothing more.
          Burl::Notes.new(home.db).set_body(active.id, "Changed at home.")
          engine.sync(host.base_url, gate.code, active.stable_id)
          remark_rows(home).size.should eq(1)
          remark_rows(engine.db).size.should eq(1)
        ensure
          engine.close
        end
      end
    end
  end

  it "lands retired when home deleted the line before the pull, and brings no line back" do
    with_phone_env do |app|
      with_home(receive: false) do |home, host, gate, active|
        path = File.join(app, "phone.burl")
        Burl::PhoneEngine.pull_first(host.base_url, gate.code, active.stable_id, path)
        engine = Burl::PhoneEngine.open(path, "SM-S921U", app)
        engine.publish(File.join(app, "pages"))
        engine.remark(plan_id(engine.db), line_sid(engine.db, "drop this line"), "on a doomed line")
        engine.close

        home_plan = plan_id(home)
        Burl::Notes.new(home.db).set_body(home_plan, "keep this line\n")

        Burl::PhoneEngine.pull_first(host.base_url, gate.code, active.stable_id, path)
        engine = Burl::PhoneEngine.open(path, "SM-S921U", app)
        begin
          rows = remark_rows(engine.db)
          rows.map { |r| {r[2], r[3]} }.should eq([{"on a doomed line", true}])
          phone_lines = Burl::Notes.new(engine.db.db).blocks.of(plan_id(engine.db)).map(&.text)
          phone_lines.should_not contain("drop this line")
          phone_lines.should eq(Burl::Notes.new(home.db).blocks.of(home_plan).map(&.text))
          Burl::PhoneEngine.remarks_waiting_at(path).should eq(1)
        ensure
          engine.close
        end
      end
    end
  end

  it "brings home's own remark on the same line beside the phone's, in time order" do
    with_phone_env do |app|
      with_home do |home, host, gate, active|
        path = File.join(app, "phone.burl")
        Burl::PhoneEngine.pull_first(host.base_url, gate.code, active.stable_id, path)
        engine = Burl::PhoneEngine.open(path, "SM-S921U", app)
        begin
          engine.publish(File.join(app, "pages"))
          engine.remark(plan_id(engine.db), line_sid(engine.db, "keep this line"), "from the phone")
          sleep 5.milliseconds
          Burl::Notes.new(home.db).annotate(plan_id(home), line_sid(home, "keep this line"), "from home", author: HOME_ID)

          engine.sync(host.base_url, gate.code, active.stable_id)
          expected = [{PHONE_ID, "from the phone"}, {HOME_ID, "from home"}]
          remark_rows(home).map { |r| {r[1], r[2]} }.should eq(expected)
          remark_rows(engine.db).map { |r| {r[1], r[2]} }.should eq(expected)
          engine.remarks(plan_id(engine.db)).map(&.text).should eq(["from the phone", "from home"])
        ensure
          engine.close
        end
      end
    end
  end

  it "counts only this phone's remarks in a copy with no remarks baseline beside it" do
    with_phone_env do |app|
      with_home do |home, host, gate, active|
        Burl::Notes.new(home.db).annotate(plan_id(home), line_sid(home, "keep this line"), "home's", author: HOME_ID)
        path = File.join(app, "phone.burl")
        Burl::PhoneEngine.pull_first(host.base_url, gate.code, active.stable_id, path)
        engine = Burl::PhoneEngine.open(path, "SM-S921U", app)
        engine.publish(File.join(app, "pages"))
        engine.remark(plan_id(engine.db), line_sid(engine.db, "keep this line"), "mine")
        engine.close
        File.delete("#{path}#{Burl::PhoneEngine::REMARKS_SUFFIX}")
        Burl::PhoneEngine.unsent_remarks(path).map(&.text).should eq(["mine"])
      end
    end
  end
end

# M1 (Paul, REVIEW 1908 item 1: "each root says phone.burl"): every copy on
# the phone is a file called phone.burl, so the index page is headed with
# the notebook's name, the title of the note the copy is a fork of.
describe "Burl::PhoneEngine pages (plan 1507, M1)" do
  it "heads the index page with the forked note's title, not the file's name" do
    with_phone_env do |app|
      with_home do |_home, host, gate, active|
        path = File.join(app, "phone.burl")
        Burl::PhoneEngine.pull_first(host.base_url, gate.code, active.stable_id, path)
        engine = Burl::PhoneEngine.open(path, "SM-S921U", app)
        begin
          engine.notebook_title.should eq("Active")
          index = File.read(engine.publish(File.join(app, "pages")))
          index.should contain(%(<h1 class="burl-index-title">Active</h1>))
          index.should_not contain("<h1>phone.burl</h1>")
        ensure
          engine.close
        end
      end
    end
  end
end

# Slice REMARKS (REVIEW 1908 items 5 and 6): the phone finds a remark's line
# on its page by source line: line i of `PhoneEngine#lines` is source line
# i + 1, which the page names in `data-sourcepos="first:col-last:col"`. Two
# consecutive lines of markdown are one paragraph, so the line is found
# in the block whose range holds it.
describe "Burl::PhoneEngine lines on the phone's page (slice REMARKS)" do
  it "finds each line in the page block whose source range holds it" do
    with_phone_env do |app|
      with_home do |_home, host, gate, active|
        path = File.join(app, "phone.burl")
        Burl::PhoneEngine.pull_first(host.base_url, gate.code, active.stable_id, path)
        engine = Burl::PhoneEngine.open(path, "SM-S921U", app)
        begin
          pages = File.join(app, "pages")
          engine.publish(pages)
          note = Burl::Notes.new(engine.db.db).find(plan_id(engine.db)).not_nil!
          page = File.read(File.join(pages, "notes", Burl::HtmlExport.filename_for(note)))
          blocks = page.scan(/data-sourcepos="(\d+):\d+-(\d+):\d+"[^>]*>([^<]*)/).map { |m| {m[1].to_i, m[2].to_i, m[3]} }
          engine.lines(note.id).each_with_index do |(sid, text), i|
            next if text.strip.empty?
            sid.should_not be_empty
            holding = blocks.select { |(first, last, _)| first <= i + 1 && i + 1 <= last }
            holding.should_not be_empty
            holding.any? { |(_, _, words)| words.includes?(text) }.should be_true
          end
        ensure
          engine.close
        end
      end
    end
  end
end
