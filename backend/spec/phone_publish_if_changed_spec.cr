require "./spec_helper"
require "../src/burl/phone_engine"

# A switch shows a notebook from the pages it last published, and publishes
# behind them only when the copy has changed since. Either way the engine
# has to know where the pages are before it takes an answer.

private OPEN_BODY = "## Ship it? {single}\n\n- [ ] Yes\n- [ ] No\n"

private def with_published(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    note = notes.create(nil, "Asked", body: OPEN_BODY)
    notes.create(note.id, "Other", body: "one line")
    with_scratch_path(".pages") do |dir|
      Burl::PhoneEngine.new(db).publish(dir)
      yield db, notes, note, dir
    end
  end
end

private def written(dir : String) : Hash(String, Time)
  Dir.glob("#{dir}/**/*.html").to_h { |path| {path, File.info(path).modification_time} }
end

private def age(dir : String) : Nil
  written(dir).each_key { |path| File.touch(path, Time.utc(2026, 1, 1)) }
end

describe "Burl::PhoneEngine#publish_if_changed" do
  it "writes nothing for an unchanged copy, and then takes an answer" do
    with_published do |db, _notes, note, dir|
      age(dir)
      before = written(dir)
      engine = Burl::PhoneEngine.new(db)
      engine.publish_if_changed(dir).should be_nil
      written(dir).should eq(before)
      File.read(engine.answer(note.id, 0, 0, true)).should contain("(o)")
    end
  end

  it "publishes after an answer written since" do
    with_published do |db, _notes, note, dir|
      first = Burl::PhoneEngine.new(db)
      first.publish_if_changed(dir)
      first.answer(note.id, 0, 0, true)
      second = Burl::PhoneEngine.new(db)
      second.publish_if_changed(dir).should eq(File.join(dir, "index.html"))
      second.publish_if_changed(dir).should be_nil
    end
  end

  it "publishes after a note's text changes" do
    with_published do |db, notes, note, dir|
      notes.set_body(note.id, "changed")
      Burl::PhoneEngine.new(db).publish_if_changed(dir).should_not be_nil
    end
  end

  it "publishes when the record of the last publish cannot be read, is missing or names something else" do
    with_published do |db, _notes, _note, dir|
      stamp = "#{dir}.stamp"
      engine = Burl::PhoneEngine.new(db)
      File.write(stamp, "another build")
      engine.publish_if_changed(dir).should_not be_nil
      File.delete(stamp)
      engine.publish_if_changed(dir).should_not be_nil
      File.delete(stamp)
      Dir.mkdir(stamp)
      begin
        engine.publish_if_changed(dir).should_not be_nil
      rescue File::Error
        fail "an unreadable record stopped the publish"
      ensure
        Dir.delete(stamp) if Dir.exists?(stamp)
      end
    end
  end

  it "publishes when the pages' own list is gone, as after a publish cut off" do
    with_published do |db, _notes, _note, dir|
      File.delete("#{dir}.kept")
      Burl::PhoneEngine.new(db).publish_if_changed(dir).should_not be_nil
    end
  end
end
