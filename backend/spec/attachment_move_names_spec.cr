require "./spec_helper"
require "../src/burl/serve"
require "../src/burl/cli"

# A file moved on a computer that holds only its name: the notebook that has
# the contents, merging that side or sent it, has them on the note the file
# moved to. Helpers are prefixed `mvn_`.

private def mvn_note(db : Burl::Database, title : String) : Burl::Note
  Burl::Notes.new(db.db).all.find! { |n| n.title == title }
end

private def mvn_holders(db : Burl::Database, contents : Bytes) : Array(String)
  attachments = Burl::Attachments.new(db.db)
  Burl::Notes.new(db.db).all.select do |note|
    attachments.list(note.id).any? { |a| !a.absent? && attachments.open_bytes(a) == contents }
  end.map(&.title)
end

# Home with the file on `Older`, and a copy that never had its contents, on
# which the file is then moved to `Newer`.
private def mvn_moved(contents : Bytes, &)
  with_test_db do |home|
    with_scratch_path do |desk_path|
      notes = Burl::Notes.new(home.db)
      notes.create(nil, "Older", body: "older")
      notes.create(nil, "Newer", body: "newer")
      Burl::Attachments.new(home.db).add(mvn_note(home, "Older").id, "kept.bin", contents)
      home.save
      home.publish_stripped_snapshot_to(desk_path)
      desk = Burl::Database.open(desk_path)
      begin
        mvn_holders(desk, contents).should be_empty
        attachments = Burl::Attachments.new(desk.db)
        attachments.move(attachments.list(mvn_note(desk, "Older").id)[0], mvn_note(desk, "Newer").id)
        desk.save
      ensure
        desk.close
      end
      yield home, desk_path
    end
  end
end

# `burl-backend send` with a code, to a host that serves `home`.
private def mvn_send(home : Burl::Database, desk_path : String) : Nil
  config = File.tempname("burl-mvn-config")
  Dir.mkdir_p(config)
  begin
    saved = ENV["XDG_CONFIG_HOME"]?
    ENV["XDG_CONFIG_HOME"] = config
    gate = Burl::Serve::Gate.new
    host = Burl::Serve::Host.new(home, gate, log: nil, receive_enabled: true)
    host.bind("127.0.0.1", 0)
    spawn { host.listen }
    Fiber.yield
    begin
      stdout, stderr = IO::Memory.new, IO::Memory.new
      status = Burl::CLI.run(["send", desk_path, host.base_url, "--code=#{gate.code}"], stdout, stderr)
      {status, stderr.to_s}.should eq({Burl::CLI::OK, ""})
    ensure
      host.close
      saved ? (ENV["XDG_CONFIG_HOME"] = saved) : ENV.delete("XDG_CONFIG_HOME")
    end
  ensure
    FileUtils.rm_rf(config)
  end
end

describe "a file moved where only its name is held" do
  { {"small", "moved words".to_slice},
   {"large", Bytes.new(Burl::Attachments::SQLAR_MAX_BYTES + 16, 9_u8)} }.each do |(size, contents)|
    it "keeps the contents, #{size}, merged from the file" do
      mvn_moved(contents) do |home, desk_path|
        home.import_from!(desk_path)
        home.save
        mvn_holders(home, contents).should eq(["Newer"])
      end
    end

    it "keeps the contents, #{size}, sent with a code" do
      mvn_moved(contents) do |home, desk_path|
        mvn_send(home, desk_path)
        mvn_holders(home, contents).should eq(["Newer"])
      end
    end
  end
end
