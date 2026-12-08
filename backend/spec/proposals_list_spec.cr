require "./spec_helper"

# Plan 280, MR-PANE (note 1068): the proposal pane's list and what each
# arrival records for its header (format v43). Helpers are
# prefixed `pls_`, since every backend spec shares one binary.

private def pls_set(db : Burl::Database, title : String, index : Int32, text : String) : Nil
  blocks = Burl::Blocks.new(db.db)
  note = Burl::Notes.new(db.db).all.find! { |n| n.title == title }
  blocks.set_text(blocks.of(note.id)[index].stable_id, text)
end

private def pls_copy(path : String, &)
  copy = Burl::Database.open(path)
  begin
    yield copy
  ensure
    copy.save
    copy.close
  end
end

private def pls_fork(&)
  with_test_db do |home|
    with_scratch_path do |copy_path|
      notes = Burl::Notes.new(home.db)
      notes.create(nil, "Alpha", body: "one\ntwo\nthree")
      notes.create(nil, "Beta", body: "untouched")
      home.save
      home.publish_copy_to(copy_path)
      yield home, copy_path
    end
  end
end

describe "The proposal pane's list (MR-PANE, note 1068)" do
  it "records the arrival's file name and how many clean changes it applied" do
    pls_fork do |home, copy_path|
      pls_copy(copy_path) do |copy|
        pls_set(copy, "Alpha", 0, "one, the copy's")
        pls_set(copy, "Beta", 0, "clean, the copy's")
      end
      pls_set(home, "Alpha", 0, "one, home's")
      id = home.import_from!(copy_path).import_id.not_nil!
      Burl::Drains.arrival_of(home.db, id).should eq({File.basename(copy_path), 0, 1}) # Beta's line; Alpha's waits
    end
  end

  it "lists an earlier arrival under the copy's newer one, closed" do
    pls_fork do |home, copy_path|
      pls_copy(copy_path) { |copy| pls_set(copy, "Alpha", 0, "one, at 10:51") }
      pls_set(home, "Alpha", 0, "one, home's")
      first = home.import_from!(copy_path).import_id.not_nil!
      pls_copy(copy_path) { |copy| pls_set(copy, "Alpha", 0, "one, at 11:20") }
      second = home.import_from!(copy_path).import_id.not_nil!
      Burl::Proposals.list(home).map { |e| {e.import_id, e.state, e.waiting, e.under} }.should eq([
        {second, "open", 1, nil},
        {first, "superseded", 0, second},
      ])
    end
  end

  it "keeps the ten most recently closed proposals listed, and deletes none" do
    pls_fork do |home, copy_path|
      ids = (0..10).map do |i|
        pls_copy(copy_path) { |copy| pls_set(copy, "Beta", 0, "round #{i}") }
        sleep 2.milliseconds
        home.import_from!(copy_path).import_id.not_nil!
      end
      listed = Burl::Proposals.list(home)
      listed.map(&.state).uniq.should eq(["accepted"])
      listed.map(&.import_id).should eq(ids[1..])
      Burl::Drains.all(home.db).size.should eq(11)
    end
  end
end
