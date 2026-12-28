require "./spec_helper"
require "file_utils"

# A copy without attachments holds every small file the large way, so a
# note's hash differs where nobody edited. A merge reads such a file as the
# one it already has. Helpers are prefixed `smf_`.

private def smf_as(device : String, &)
  was = ENV["BURL_DEVICE_ID"]?
  ENV["BURL_DEVICE_ID"] = device * 32
  begin
    yield
  ensure
    was ? (ENV["BURL_DEVICE_ID"] = was) : ENV.delete("BURL_DEVICE_ID")
  end
end

private def smf_edit(path : String, device : String, &) : Nil
  smf_as(device) do
    db = Burl::Database.open(path)
    sleep 20.milliseconds
    yield db
    db.save
    db.close
  end
end

private def smf_merge(home : String, copy : String) : Nil
  smf_as("a") do
    db = Burl::Database.open(home)
    sleep 20.milliseconds
    db.import_from!(copy)
    db.save
    db.close
  end
end

private def smf_id(db : Burl::Database, title : String) : Int64
  Burl::Notes.new(db.db).all.find!(&.title.==(title)).id
end

# "Title[file:kind,...]" for every note, by title.
private def smf_listing(path : String) : String
  db = Burl::Database.open(path)
  begin
    attachments = Burl::Attachments.new(db.db)
    Burl::Notes.new(db.db).all.sort_by(&.title).map do |n|
      files = attachments.list(n.id).map { |a| "#{a.filename}:#{a.kind.sqlar? ? "s" : "c"}" }.sort!
      "#{n.title}[#{files.join(",")}]"
    end.join(" ")
  ensure
    db.close
  end
end

private def smf_delete(path : String, device : String, title : String) : Nil
  smf_edit(path, device) do |db|
    notes = Burl::Notes.new(db.db)
    notes.delete(smf_id(db, title))
  end
end

# The copy's handles filled with their bytes, as its first sync leaves them.
private def smf_fill(copy : String) : Nil
  db = Burl::Database.open(copy)
  begin
    {"moved words", "same words"}.each do |words|
      id = db.db.query_one?("SELECT id FROM files WHERE content_hash = ?",
        Digest::SHA256.hexdigest(words), as: Int64) || next
      Burl::WriteTransaction.open(db.db) { |conn| Burl::Attachments.fill_row(conn, id, words.to_slice) }
    end
    db.merkle.rebuild!
    db.save
  ensure
    db.close
  end
end

private def smf_case(stripped : Bool = true, &)
  dir = File.tempname("smf")
  Dir.mkdir_p(dir)
  begin
    home_path, copy_path = File.join(dir, "home.burl"), File.join(dir, "copy.burl")
    smf_as("a") do
      home = Burl::Database.create(home_path)
      notes = Burl::Notes.new(home.db)
      folder = notes.create(nil, "Folder", body: "folder").id
      small = notes.create(folder, "Small", body: "small").id
      twice = notes.create(nil, "Twice", body: "twice").id
      attachments = Burl::Attachments.new(home.db)
      attachments.add(small, "small.bin", "moved words".to_slice)
      attachments.add(twice, "one.bin", "same words".to_slice)
      attachments.add(twice, "two.bin", "same words".to_slice)
      home.save
      stripped ? home.publish_stripped_snapshot_to(copy_path) : home.publish_snapshot_to(copy_path)
      home.close
    end
    yield home_path, copy_path
  ensure
    FileUtils.rm_rf(dir)
  end
end

private SMF_HOME = "Folder[] Small[small.bin:s] Twice[one.bin:s,two.bin:s]"
private SMF_GONE = "Folder[] Twice[one.bin:s,two.bin:s]"

describe "a merge of a copy that holds small files by name" do
  it "changes nothing when the copy is unchanged, both names of one contents kept" do
    smf_case do |home, copy|
      smf_merge(home, copy)
      smf_listing(home).should eq(SMF_HOME)
    end
  end

  {false, true}.each do |filled|
    state = filled ? "filled" : "names-only"

    it "keeps a note deleted for good at home deleted, #{state}, at the first merge and the next" do
      smf_case do |home, copy|
        smf_fill(copy) if filled
        smf_delete(home, "a", "Small")
        smf_merge(home, copy)
        smf_listing(home).should eq(SMF_GONE)
        smf_merge(home, copy)
        smf_listing(home).should eq(SMF_GONE)
      end
    end

    it "keeps a folder deleted for good at home deleted, #{state}" do
      smf_case do |home, copy|
        smf_fill(copy) if filled
        smf_delete(home, "a", "Folder")
        smf_merge(home, copy)
        smf_listing(home).should eq("Twice[one.bin:s,two.bin:s]")
      end
    end

    it "deletes at home a folder the copy deleted after one merge, #{state}" do
      smf_case do |home, copy|
        smf_fill(copy) if filled
        smf_merge(home, copy)
        smf_delete(copy, "b", "Folder")
        smf_merge(home, copy)
        smf_listing(home).should eq("Twice[one.bin:s,two.bin:s]")
      end
    end

    it "lets a real edit on the copy beat the deletion, #{state}" do
      smf_case do |home, copy|
        smf_fill(copy) if filled
        smf_delete(home, "a", "Small")
        smf_edit(copy, "b") { |db| Burl::Notes.new(db.db).set_body(smf_id(db, "Small"), "small, answered") }
        smf_merge(home, copy)
        smf_listing(home).should contain("Small[small.bin:")
      end
    end

    it "lets a file added on the copy beat the deletion, #{state}" do
      smf_case do |home, copy|
        smf_fill(copy) if filled
        smf_delete(home, "a", "Small")
        smf_edit(copy, "b") { |db| Burl::Attachments.new(db.db).add(smf_id(db, "Small"), "new.bin", "new".to_slice) }
        smf_merge(home, copy)
        smf_listing(home).should contain("new.bin:s")
      end
    end

    it "takes only the copy's real file change, leaving its other files as home holds them, #{state}" do
      smf_case do |home, copy|
        smf_fill(copy) if filled
        smf_edit(copy, "b") { |db| Burl::Attachments.new(db.db).add(smf_id(db, "Twice"), "new.bin", "new".to_slice) }
        smf_merge(home, copy)
        smf_listing(home).should eq("Folder[] Small[small.bin:s] Twice[new.bin:s,one.bin:s,two.bin:s]")
      end
    end
  end

  it "keeps the name a copy could never hold when it removes the one it shows" do
    smf_case do |home, copy|
      smf_edit(copy, "b") do |db|
        id = smf_id(db, "Twice")
        attachments = Burl::Attachments.new(db.db)
        attachments.remove(attachments.list(id).first)
      end
      smf_merge(home, copy)
      smf_listing(home).should eq("Folder[] Small[small.bin:s] Twice[two.bin:s]")
    end
  end

  it "still removes one of two names a whole copy removed" do
    smf_case(stripped: false) do |home, copy|
      smf_edit(copy, "b") do |db|
        attachments = Burl::Attachments.new(db.db)
        found = attachments.list(smf_id(db, "Twice")).find!(&.filename.==("two.bin"))
        attachments.remove(found)
      end
      smf_merge(home, copy)
      smf_listing(home).should eq("Folder[] Small[small.bin:s] Twice[one.bin:s]")
    end
  end
end

describe "Burl::Merkle::Attached#same_files?" do
  files = [Burl::Merkle::FileEntry.new("a", "text/plain", "h")]
  none = [] of Burl::Merkle::ShortcutEntry
  small = Burl::Merkle::Attached.new(files, [] of Burl::Merkle::LinkedEntry, none)
  large = ->(role : String, mime : String?) do
    Burl::Merkle::Attached.new([] of Burl::Merkle::FileEntry,
      [Burl::Merkle::LinkedEntry.new("h", role, mime, "a")], none)
  end

  it "reads one file held either way as the same, whatever type the large way gives it" do
    small.same_files?(large.call("embedded", "text/plain")).should be_true
    small.same_files?(large.call("embedded", nil)).should be_true
    large.call("embedded", "image/png").same_files?(small).should be_true
  end

  it "keeps the role, and the type between two held alike" do
    small.same_files?(large.call("cover", "text/plain")).should be_false
    large.call("embedded", nil).same_files?(large.call("cover", nil)).should be_false
    large.call("embedded", nil).same_files?(large.call("embedded", "text/plain")).should be_false
  end
end

# Limits, as they are.
describe "what a names-only copy still cannot tell a merge" do
  # The only small files are the two of one contents, so the copy that
  # removed one reads as a whole copy: both go.
  it "removes both names when the copy has no other small file left" do
    dir = File.tempname("smf-pair")
    Dir.mkdir_p(dir)
    begin
      home_path, copy = File.join(dir, "home.burl"), File.join(dir, "copy.burl")
      smf_as("a") do
        home = Burl::Database.create(home_path)
        twice = Burl::Notes.new(home.db).create(nil, "Twice", body: "twice").id
        attachments = Burl::Attachments.new(home.db)
        attachments.add(twice, "one.bin", "same words".to_slice)
        attachments.add(twice, "two.bin", "same words".to_slice)
        home.save
        home.publish_stripped_snapshot_to(copy)
        home.close
      end
      smf_edit(copy, "b") do |db|
        attachments = Burl::Attachments.new(db.db)
        attachments.remove(attachments.list(smf_id(db, "Twice")).first)
      end
      smf_merge(home_path, copy)
      smf_listing(home_path).should eq("Twice[]")
    ensure
      FileUtils.rm_rf(dir)
    end
  end

  # After a merge the copy's tree is the base, with one name, and home holds
  # two, which reads as home having changed the note's files.
  it "leaves at home a note with two names that the copy deletes after one merge" do
    smf_case do |home, copy|
      smf_merge(home, copy)
      smf_delete(copy, "b", "Twice")
      smf_merge(home, copy)
      smf_listing(home).should eq(SMF_HOME)
    end
  end
end
