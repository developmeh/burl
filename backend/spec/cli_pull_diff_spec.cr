require "./spec_helper"
require "../src/burl/serve"
require "../src/burl/cli"

# `burl-backend pull` and `merge` against a real host, by diff (plan 247
# slice B, design note 1930, "Pull and send by diff"). Helpers are prefixed
# `cpd_`, since every backend spec shares one binary.

private def cpd_config(&)
  base = File.tempname("burl-spec-config")
  Dir.mkdir_p(base)
  saved = ENV["XDG_CONFIG_HOME"]?
  ENV["XDG_CONFIG_HOME"] = base
  begin
    yield
  ensure
    saved ? (ENV["XDG_CONFIG_HOME"] = saved) : ENV.delete("XDG_CONFIG_HOME")
    FileUtils.rm_rf(base)
  end
end

# A home with a 200-line note, a desk that is a snapshot of it, and a host
# in front of home.
private def cpd_pair(&)
  cpd_config do
    with_test_db do |home|
      notes = Burl::Notes.new(home.db)
      log = notes.create(nil, "Log", body: (1..200).map { |i| "line #{i}" }.join('\n'))
      home.save
      with_scratch_path do |desk_path|
        home.publish_snapshot_to(desk_path)
        desk = Burl::Database.open(desk_path)
        gate = Burl::Serve::Gate.new
        host = Burl::Serve::Host.new(home, gate, log: nil)
        host.bind("127.0.0.1", 0)
        spawn { host.listen }
        Fiber.yield
        begin
          yield home, desk, host, gate, log.id
        ensure
          host.close
          desk.close
        end
      end
    end
  end
end

private def cpd_run(argv : Array(String)) : {Int32, String, String}
  stdout, stderr = IO::Memory.new, IO::Memory.new
  status = Burl::CLI.run(argv, stdout, stderr)
  {status, stdout.to_s, stderr.to_s}
end

private def cpd_body(db : Burl::Database, title : String) : String
  db.db.query_one("SELECT body FROM notes WHERE title = ?", title, as: String)
end

describe "burl-backend pull by diff" do
  # Predicted: after ten edits at home the pull receives a small fraction
  # of a whole snapshot, and the merge brings in every edit.
  it "receives a fraction of the snapshot after ten home edits, and the merge lands them" do
    cpd_pair do |home, desk, host, gate, log_id|
      notes = Burl::Notes.new(home.db)
      10.times do |i|
        notes.append_body(log_id, "home edit #{i}")
        home.save
      end
      desk_path = desk.path
      desk.close
      with_scratch_path do |dest|
        status, out, err = cpd_run(["pull", desk_path, host.base_url, dest, "--code=#{gate.code}"])
        err.should eq("")
        status.should eq(Burl::CLI::OK)
        received = out.match(/rebuilt from (\d+) bytes received/).not_nil![1].to_i64
        with_scratch_path do |whole|
          home.publish_snapshot_to(whole)
          # The fixture fired: the whole snapshot is far larger than ten lines.
          File.size(whole).should be > 200_000
          received.should be < File.size(whole) // 4
        end
        out.should contain("to apply it: burl-backend merge")
        status, out, err = cpd_run(["merge", desk_path, dest])
        err.should eq("")
        out.should contain("of home's root(s) as history")
      end
      merged = Burl::Database.open(desk_path)
      begin
        10.times { |i| cpd_body(merged, "Log").should contain("home edit #{i}") }
      ensure
        merged.close
      end
    end
  end

  # Predicted: a host without the route serves the whole snapshot, as
  # before this slice.
  it "downloads the whole snapshot from a host without the route" do
    cpd_pair do |home, desk, host, gate, log_id|
      host.sync_enabled = false
      Burl::Notes.new(home.db).append_body(log_id, "home edit")
      home.save
      desk_path = desk.path
      desk.close
      with_scratch_path do |dest|
        status, out, _ = cpd_run(["pull", desk_path, host.base_url, dest, "--code=#{gate.code}"])
        status.should eq(Burl::CLI::OK)
        out.should contain("sha256 verified")
        out.should_not contain("rebuilt from")
      end
    end
  end
end
