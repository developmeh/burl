require "./spec_helper"
require "./support/before_save"
require "../src/burl/cli"

# A verb whose write is committed reports it done, though the save after
# it is refused: the save is left to the next one, and one line on stderr
# says so. A save that may have lost the write is still refused.

private SAW_SENDER = "SHA256:laptop"
private SAW_LEFT   = "The change is saved. If you copy this file before the next save, copy the -wal file beside it too.\n"

private def saw_refuse_the_save(path : String) : Nil
  Burl::Database.spec_save_at = path
  Burl::Database.spec_before_save = ->(db : Burl::Database) { raise Burl::Database::CheckpointBusy.new(db.path) }
end

private def saw_run(args : Array(String)) : {Int32, String, String}
  said, err = IO::Memory.new, IO::Memory.new
  code = Burl::CLI.run(args, said, err)
  {code, said.to_s, err.to_s}
ensure
  Burl::Database.spec_before_save = nil
  Burl::Database.spec_save_at = nil
end

private def saw_file(&)
  with_test_db do |db|
    with_scratch_path do |copy|
      Burl::Notes.new(db.db).create(nil, "Alpha", body: "one\ntwo")
      db.db.exec "INSERT INTO senders (token, alias, trusted, policy, is_primary) VALUES (?, NULL, 0, 'guarded', 0)",
        SAW_SENDER
      db.save
      db.publish_copy_to(copy)
      yield db, copy
    end
  end
end

# The copy and home each change Alpha's first line their own way.
private def saw_contest(db : Burl::Database, copy : String) : Nil
  {Burl::Database.open(copy) => "the copy's", db => "home's"}.each do |file, text|
    blocks = Burl::Blocks.new(file.db)
    note = Burl::Notes.new(file.db).all.find! { |each| each.title == "Alpha" }
    blocks.set_text(blocks.of(note.id)[0].stable_id, text)
    file.save
    file.close unless file.same?(db)
  end
end

describe "a verb whose write is committed and whose save is then refused" do
  it "says a sender is named" do
    saw_file do |db, _copy|
      saw_refuse_the_save(db.path)
      code, said, err = saw_run(["senders", db.path, "name", SAW_SENDER[0, 10], "my laptop"])
      {code, err}.should eq({Burl::CLI::OK, SAW_LEFT})
      said.should contain("is named my laptop")
      Burl::Senders.alias_of(db.db, SAW_SENDER).should eq("my laptop")
    end
  end

  it "says a copy is forgotten" do
    saw_file do |db, _copy|
      id = db.db.query_one("SELECT copy_id FROM published_copies", as: String)
      saw_refuse_the_save(db.path)
      code, said, err = saw_run(["forget", db.path, id])
      {code, err}.should eq({Burl::CLI::OK, SAW_LEFT})
      said.should contain("forgot #{id}")
    end
  end

  it "says a drain is merged" do
    saw_file do |db, copy|
      saw_contest(db, copy)
      saw_refuse_the_save(db.path)
      code, said, err = saw_run(["merge", db.path, copy])
      err.should eq(SAW_LEFT)
      code.should_not eq(Burl::CLI::REFUSED)
      said.should contain("merged #{copy}")
    end
  end

  it "says a fork is written" do
    saw_file do |db, _copy|
      with_scratch_path do |fork|
        note = Burl::Notes.new(db.db).all.find! { |each| each.title == "Alpha" }
        saw_refuse_the_save(db.path)
        code, _, err = saw_run(["fork", db.path, note.stable_id, fork])
        {code, err}.should eq({Burl::CLI::OK, SAW_LEFT})
      end
    end
  end

  it "says nothing on stderr where the save goes through" do
    saw_file do |db, _copy|
      code, _, err = saw_run(["senders", db.path, "name", SAW_SENDER[0, 10], "my laptop"])
      {code, err}.should eq({Burl::CLI::OK, ""})
    end
  end

  it "still refuses where the file went away before the save" do
    saw_file do |db, _copy|
      with_file_gone_at_save(db.path) do
        code, said, err = saw_run(["senders", db.path, "name", SAW_SENDER[0, 10], "my laptop"])
        {code, said}.should eq({Burl::CLI::REFUSED, ""})
        err.should start_with("burl-backend: ")
      end
    end
  end
end

# The verbs above are the ones set up cheaply; this holds the rest to the
# same save. The one bare save left reports the refusal in its own words
# (`guidance repair`); `save_written` is the only caller of
# `save_committed`, and it says the line.
describe "the command line's saves after a write" do
  it "are all the save that keeps a committed write's answer and says what it left" do
    bare = Dir.glob("#{__DIR__}/../src/burl/cli*.cr").flat_map do |file|
      File.read_lines(file).select(&.matches?(/^\s*db\.save(_committed)?(\s+(if|unless)\b.*)?$/)).map { File.basename(file) }
    end
    bare.should eq(["cli.cr"])
  end
end
