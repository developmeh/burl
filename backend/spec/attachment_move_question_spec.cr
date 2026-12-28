require "./spec_helper"
require "digest/sha256"
require "../src/burl/serve"
require "../src/burl/cli"

# A file moved off one note while both sides changed the file on the other,
# the moving side to the moved contents: they are on no note until the
# question is answered, and the notebook holds them until then. Helpers are
# prefixed `mvq_`.

private KEPT  = "moved words".to_slice
private OTHER = "other words".to_slice
private ASKED = "asked words".to_slice

private def mvq_note(db : Burl::Database, title : String) : Burl::Note
  Burl::Notes.new(db.db).all.find! { |n| n.title == title }
end

private def mvq_files(db : Burl::Database, title : String) : Array(Burl::Attachment)
  Burl::Attachments.new(db.db).list(mvq_note(db, title).id)
end

private def mvq_holders(db : Burl::Database, contents : Bytes) : Array(String)
  attachments = Burl::Attachments.new(db.db)
  Burl::Notes.new(db.db).all.select do |note|
    attachments.list(note.id).any? { |a| !a.absent? && attachments.open_bytes(a) == contents }
  end.map(&.title)
end

# Attaches `contents`, in the large format when `large`, which a file of any
# size may be in.
private def mvq_add(db : Burl::Database, title : String, name : String, contents : Bytes, large : Bool) : Nil
  id = mvq_note(db, title).id
  unless large
    Burl::Attachments.new(db.db).add(id, name, contents)
    return
  end
  Burl::WriteTransaction.open(db.db) do |conn|
    file_id = Burl::Attachments.store_file(conn, name, contents, nil)[0]
    Burl::Attachments.attach_file!(conn, id, file_id, name)
    Burl::Merkle.new(conn).touch!(id)
  end
end

private def mvq_change(path : String, &) : Nil
  copy = Burl::Database.open(path)
  begin
    yield copy
    copy.save
  ensure
    copy.close
  end
end

private def mvq_drop(db : Burl::Database) : Nil
  Burl::Attachments.new(db.db).remove(mvq_files(db, "Older")[0])
end

private def mvq_replace(db : Burl::Database, contents : Bytes) : Nil
  Burl::Attachments.new(db.db).replace(mvq_files(db, "Newer")[0], contents)
end

# Home with a file on each note and a copy of that, the file on Newer then
# changed at home.
private def mvq_fork(large : Bool, &)
  with_test_db do |home|
    with_scratch_path do |copy_path|
      notes = Burl::Notes.new(home.db)
      notes.create(nil, "Older", body: "older")
      notes.create(nil, "Newer", body: "newer")
      mvq_add(home, "Older", "kept.bin", KEPT, large)
      mvq_add(home, "Newer", "asked.bin", OTHER, large)
      home.save
      home.publish_copy_to(copy_path)
      mvq_replace(home, ASKED)
      home.save
      yield home, copy_path
    end
  end
end

# `burl-backend send` with a code, to a host that serves `home`.
private def mvq_send(home : Burl::Database, path : String) : Nil
  config = File.tempname("burl-mvq-config")
  Dir.mkdir_p(config)
  saved = ENV["XDG_CONFIG_HOME"]?
  ENV["XDG_CONFIG_HOME"] = config
  gate = Burl::Serve::Gate.new
  host = Burl::Serve::Host.new(home, gate, log: nil, receive_enabled: true)
  begin
    host.bind("127.0.0.1", 0)
    spawn { host.listen }
    Fiber.yield
    stdout, stderr = IO::Memory.new, IO::Memory.new
    status = Burl::CLI.run(["send", path, host.base_url, "--code=#{gate.code}"], stdout, stderr)
    status.should eq(Burl::CLI::OK), stderr.to_s
  ensure
    host.close
    saved ? (ENV["XDG_CONFIG_HOME"] = saved) : ENV.delete("XDG_CONFIG_HOME")
    FileUtils.rm_rf(config)
  end
end

private def mvq_waits(home : Burl::Database) : Nil
  Burl::Attachments.held_digests(home.db).should contain(Digest::SHA256.hexdigest(KEPT))
end

private def mvq_answer(home : Burl::Database, answer : Burl::Conflicts::Resolution) : Nil
  asked = home.pending_conflicts.find!(&.attachment?)
  home.resolve_conflict!(asked.id, answer)
end

describe "a moved file a question waits for" do
  {false, true}.each do |large|
    format = large ? "in the large format" : "embedded"

    {false, true}.each do |sent|
      road = sent ? "sent with a code" : "merged from the file"

      {
        {Burl::Conflicts::Resolution::Theirs, "is taken when told to", ["Newer"], [] of String},
        {Burl::Conflicts::Resolution::Mine, "leaves mine when told to", [] of String, ["Newer"]},
      }.each do |(answer, says, kept_on, asked_on)|
        it "is held and #{says}, #{format}, #{road}" do
          mvq_fork(large) do |home, copy_path|
            mvq_change(copy_path) do |copy|
              mvq_drop(copy)
              mvq_replace(copy, KEPT)
            end
            if sent
              mvq_send(home, copy_path)
            else
              home.import_from!(copy_path)
              home.save
            end
            mvq_waits(home)
            mvq_answer(home, answer)
            mvq_holders(home, KEPT).should eq(kept_on)
            mvq_holders(home, ASKED).should eq(asked_on)
          end
        end
      end
    end

    # The question is asked by one merge, and a later one takes the same
    # contents off the note that still had them.
    it "is held where an earlier merge asked and a later one takes its file off, #{format}" do
      mvq_fork(large) do |home, copy_path|
        mvq_change(copy_path) { |copy| mvq_replace(copy, KEPT) }
        home.import_from!(copy_path)
        home.save
        mvq_change(copy_path) { |copy| mvq_drop(copy) }
        home.import_from!(copy_path)
        home.save
        mvq_holders(home, KEPT).should be_empty
        mvq_waits(home)
        mvq_answer(home, Burl::Conflicts::Resolution::Theirs)
        mvq_holders(home, KEPT).should eq(["Newer"])
      end
    end
  end
end
