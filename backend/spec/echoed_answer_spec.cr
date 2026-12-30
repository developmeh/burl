require "./spec_helper"
require "../src/burl/serve"
require "../src/burl/cli"

# A kept version answered on the desk, and the desk's next pull. The
# pull's file is built from the desk's own, so the desk's answer is in it
# beside home's line. Helpers are prefixed `echo_`, since every backend
# spec shares one binary.

private def echo_config(&)
  base = File.tempname("burl-echo-config")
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

private def echo_run(*argv : String) : Nil
  sleep 2.milliseconds
  stderr = IO::Memory.new
  status = Burl::CLI.run(argv.to_a, IO::Memory.new, stderr)
  raise "#{argv[0]}: #{stderr}" unless status.in?(Burl::CLI::OK, 2)
end

private def echo_line(db : Burl::Database) : String
  db.db.query_one("SELECT body FROM notes WHERE title = 'P'", as: String)
end

# Home is served and the desk runs `pull`, `merge` and `send`.
private def echo_pair(&)
  echo_config do
    with_test_db do |home|
      Burl::Notes.new(home.db).create(nil, "P", body: "eggs")
      home.save
      with_scratch_path do |desk|
        home.publish_snapshot_to(desk)
        gate = Burl::Serve::Gate.new
        host = Burl::Serve::Host.new(home, gate, log: nil, receive_enabled: true)
        host.bind("127.0.0.1", 0)
        spawn { host.listen }
        Fiber.yield
        sync = -> do
          with_scratch_path do |pulled|
            echo_run("pull", desk, host.base_url, pulled, "--code=#{gate.code}")
            echo_run("merge", desk, pulled)
          end
          echo_run("send", desk, host.base_url, "--code=#{gate.code}")
        end
        begin
          yield home, desk, sync
        ensure
          host.close
        end
      end
    end
  end
end

private def echo_desk(path : String, &)
  db = Burl::Database.open(path)
  begin
    yield db
  ensure
    db.close
  end
end

# A version waits beside the desk's line, and the desk answers it.
private def echo_answer(db : Burl::Database, how : Burl::WriteConflicts::Resolution) : Nil
  sleep 2.milliseconds
  note = db.db.query_one("SELECT stable_id FROM notes WHERE title = 'P'", as: String)
  line = db.db.query_one("SELECT b.stable_id FROM blocks b JOIN notes n ON n.id = b.note_id WHERE n.title = 'P'", as: String)
  Burl::WriteConflicts.queue!(db.db, note, line, nil, "eggs x12", Burl::WriteConflicts::Origin::Stored)
  db.save
  Burl::WriteConflicts.resolve_line!(db, line, how, version: how.theirs? ? 1 : nil)
  db.save
end

describe "a kept version answered on the desk, then a pull" do
  # {the answer, the line it leaves}
  [
    {Burl::WriteConflicts::Resolution::Mine, "eggs"},
    {Burl::WriteConflicts::Resolution::Theirs, "eggs x12"},
  ].each do |(how, left)|
    it "is not asked again after #{how.to_column}, and both sides hold the answer" do
      echo_pair do |home, desk, sync|
        sync.call
        echo_desk(desk) { |db| echo_answer(db, how) }
        2.times do
          sync.call
          echo_desk(desk) do |db|
            Burl::WriteConflicts.pending(db).should be_empty
            echo_line(db).should eq(left)
          end
          Burl::WriteConflicts.pending(home).should be_empty
          echo_line(home).should eq(left)
        end
      end
    end
  end
end
