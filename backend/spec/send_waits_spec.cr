require "./spec_helper"
require "../src/burl/serve"
require "../src/burl/cli"

# A send waits for the answers to what the last pull left in Proposals
# (plan 411). After a pull both sides name the tree that was pulled, so the
# other side merges from it, and there a line that clashed here reads as
# changed on this side only. It would replace theirs with no question.
#
# "Home" is the computer that serves, "desk" the one that pulls and sends.
# A pull here is home's snapshot merged by `import_from!`, as a pull that
# cannot go by diff is. Helpers are prefixed `swt_`: every backend spec
# shares one binary.

private SWT_ONE = "1 change from that computer waits for you in Proposals. " \
                  "Answer it, then send again. Nothing was sent."

private def swt_plan(db : Burl::Database) : Int64
  db.db.query_one("SELECT id FROM notes WHERE title = 'Plan'", as: Int64)
end

private def swt_body(db : Burl::Database) : String
  db.db.query_one("SELECT body FROM notes WHERE title = 'Plan'", as: String)
end

# Types over line `at` of Plan, which keeps its id, as an editor does.
private def swt_type(db : Burl::Database, at : Int32, text : String) : Nil
  id = swt_plan(db)
  lines = db.db.query_all("SELECT stable_id, text FROM blocks WHERE note_id = ? ORDER BY ordinal", id,
    as: {String, String}).map { |(sid, was)| {sid.as(String?), was} }
  lines[at] = {lines[at][0], text}
  Burl::Notes.new(db.db).set_body_lines(id, lines)
  db.save
end

private def swt_named(db : Burl::Database) : Array(String)
  db.merkle.roots.map(&.hash)
end

private def swt_pull(home : Burl::Database, desk : Burl::Database) : Nil
  with_scratch_path do |copy|
    home.publish_snapshot_to(copy)
    desk.import_from!(copy)
    desk.save
  end
end

# Home, and a desk that is a plain copy of it. Both have typed over the
# second of Plan's three lines since.
private def swt_pair(&)
  with_test_db do |home|
    Burl::Notes.new(home.db).create(nil, "Plan", body: "first\nshared\nlast")
    home.save
    with_scratch_path do |path|
      home.publish_snapshot_to(path)
      desk = Burl::Database.open(path)
      begin
        swt_type(home, 1, "as home wrote it")
        swt_type(desk, 1, "as the desk wrote it")
        yield home, desk
      ensure
        desk.close
      end
    end
  end
end

# What `burl-backend send` answers for `desk`, over a real socket, with a
# config directory of its own (`serve_send_spec.cr`'s `send_config`).
private def swt_send(home : Burl::Database, desk : Burl::Database) : {Int32, String, String}
  config = File.tempname("burl-send-waits-config")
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
    status = Burl::CLI.run(["send", desk.path, host.base_url, "--code=#{gate.code}"], stdout, stderr)
    {status, stdout.to_s, stderr.to_s}
  ensure
    host.close
    saved ? (ENV["XDG_CONFIG_HOME"] = saved) : ENV.delete("XDG_CONFIG_HOME")
    FileUtils.rm_rf(config)
  end
end

describe "a send while changes from that computer wait in Proposals (plan 411)" do
  it "sends nothing, says so, and home keeps its line" do
    swt_pair do |home, desk|
      swt_pull(home, desk)
      desk.pending_conflicts.size.should eq(1)
      before = home.merkle.root_hash

      status, _stdout, stderr = swt_send(home, desk)
      status.should eq(Burl::CLI::REFUSED)
      stderr.should eq("burl-backend: #{SWT_ONE} burl-backend conflicts #{desk.path} lists what waits\n")
      home.merkle.root_hash.should eq(before)
      swt_body(home).should eq("first\nas home wrote it\nlast")
    end
  end

  it "sends nothing when home saved more after the pull" do
    swt_pair do |home, desk|
      swt_pull(home, desk)
      swt_type(home, 0, "first, and more")

      status, _stdout, stderr = swt_send(home, desk)
      status.should eq(Burl::CLI::REFUSED)
      stderr.should contain(SWT_ONE)
      swt_body(home).should eq("first, and more\nas home wrote it\nlast")
    end
  end

  # The answer is the person's own choice, so it goes over home's line.
  it "sends once they are answered, and home gets the answer" do
    {Burl::Conflicts::Resolution::Mine   => "as the desk wrote it",
     Burl::Conflicts::Resolution::Theirs => "as home wrote it"}.each do |answer, line|
      swt_pair do |home, desk|
        swt_type(desk, 2, "last, from the desk")
        swt_pull(home, desk)
        desk.resolve_conflict!(desk.pending_conflicts.first.id, answer)
        desk.save

        status, _stdout, stderr = swt_send(home, desk)
        stderr.should be_empty
        status.should eq(Burl::CLI::OK)
        swt_body(home).should eq("first\n#{line}\nlast, from the desk")
      end
    end
  end

  it "sends with nothing waiting" do
    swt_pair do |home, desk|
      status, _stdout, stderr = swt_send(home, desk)
      stderr.should be_empty
      status.should eq(Burl::CLI::OK)
      # With no pull first, home merges from the tree the copy was made
      # from, so the clash is home's to answer.
      home.pending_conflicts.size.should eq(1)
      swt_body(home).should eq("first\nas home wrote it\nlast")
    end
  end
end

describe "Burl::Proposals.waiting_from (plan 411)" do
  # Home drops old trees by age, so it can still name a later pull and no
  # longer the one that clashed. It would then merge from the later one,
  # which holds its line all the same.
  it "counts a clash from an earlier pull when home names only the later one" do
    swt_pair do |home, desk|
      swt_pull(home, desk)
      first = home.merkle.root_hash
      swt_type(home, 0, "first, and more")
      swt_pull(home, desk)
      desk.pending_conflicts.size.should eq(1)

      named = swt_named(home)
      named.should contain(first)
      Burl::Proposals.waiting_from(desk, named).should eq(1)
      Burl::Proposals.waiting_from(desk, named.reject(first)).should eq(1)
    end
  end

  # Home would not merge from a tree it does not name, so its line is safe.
  it "counts nothing that came from a copy home does not name" do
    swt_pair do |home, desk|
      with_scratch_path do |path|
        home.publish_snapshot_to(path)
        third = Burl::Database.open(path)
        begin
          swt_type(third, 1, "as a third copy wrote it")
          swt_pull(third, desk)
          desk.pending_conflicts.size.should eq(1)
          Burl::Proposals.waiting_from(desk, [third.merkle.root_hash]).should eq(1)
          Burl::Proposals.waiting_from(desk, swt_named(home)).should eq(0)
        ensure
          third.close
        end
      end
    end
  end
end

describe "Burl::Proposals.send_waits (plan 411)" do
  it "says one and several, and nothing for none" do
    Burl::Proposals.send_waits(0).should be_nil
    Burl::Proposals.send_waits(1).should eq(SWT_ONE)
    Burl::Proposals.send_waits(2).should eq(
      "2 changes from that computer wait for you in Proposals. Answer them, then send again. Nothing was sent.")
  end
end
