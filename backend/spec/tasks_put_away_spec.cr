require "./spec_helper"
require "../src/burl/cli"
require "../src/burl/search_vocabulary"

# The window's task list and `burl tasks` listed the tasks of archived and
# Deleted notes. Note 2078: Deleted "has to be hidden from ... tasks", as
# archived notes are elsewhere. Both read `Tasks#all` with its default.

private def with_put_away(&)
  path = File.tempname("burl-put-away", ".burl")
  begin
    db = Burl::Database.create(path)
    begin
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Live", body: "live task +p", format: Burl::Tasks::FORMAT)
      old = notes.create(nil, "Old", body: "archived task +p", format: Burl::Tasks::FORMAT)
      gone = notes.create(nil, "Gone", body: "deleted task +p", format: Burl::Tasks::FORMAT)
      Burl::Archive.archive!(notes, old.id)
      Burl::Deleted.trash!(notes, gone.id)
      db.save
      yield path, db, old.id
    ensure
      db.close
    end
  ensure
    File.delete?(path)
  end
end

private def printed(*argv : String) : Array(String)
  captured = IO::Memory.new
  Burl::CLI.run(argv.to_a, captured, IO::Memory.new).should eq(Burl::CLI::OK)
  captured.to_s.each_line.map { |line| JSON.parse(line)["text"].as_s }.to_a.sort!
end

describe "the task list and notes that are put away" do
  it "reads live notes' tasks only" do
    with_put_away do |_path, db, _old|
      Burl::Tasks.new(db.db).all.map(&.text).should eq(["live task +p"])
    end
  end

  it "prints live notes' tasks only, filtered or not" do
    with_put_away do |path, _db, _old|
      printed("tasks", path).should eq(["live task +p"])
      printed("tasks", path, "--project=p").should eq(["live task +p"])
    end
  end

  it "still prints a note named by its id" do
    with_put_away do |path, _db, old|
      printed("tasks", path, "--note=#{old}").should eq(["archived task +p"])
    end
  end

  it "still counts every word for the search box, as before" do
    with_put_away do |_path, db, _old|
      entries = Burl::Search::Vocabulary.of(Burl::Tasks.new(db.db))
      entries.find! { |entry| entry.name.ends_with?("p") }.count.should eq(3)
    end
  end
end
