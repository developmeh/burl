require "./spec_helper"
require "../src/burl/cli"

# Plan 285, REVIEW 1604 Q19 (ruled): the verbs that only read a notebook
# open it read-only, and refuse an older file in one line, as the man page
# now says. Opening an older file migrates it and saves, and the save
# prunes checkpoints, so reading used to be able to rewrite the file.
#
# Q19's note: a file that is not a notebook at all gets one sentence that
# names it, from every verb that opens a file, not SQLite's own message.

private record Run, status : Int32, stdout : String, stderr : String

private def cli(argv : Array(String)) : Run
  captured_out, captured_err = IO::Memory.new, IO::Memory.new
  status = Burl::CLI.run(argv, captured_out, captured_err)
  Run.new(status, captured_out.to_s, captured_err.to_s)
end

# One argv per read-only verb, each built from the PATH it is given. The
# last two need a network and refuse before they touch it.
private def read_only_verbs(path : String) : Hash(String, Array(String))
  {
    "open"        => ["open", path],
    "conflicts"   => ["conflicts", path],
    "copies"      => ["copies", path],
    "guidance"    => ["guidance", path, "1", "show"],
    "stats"       => ["stats", path],
    "tasks"       => ["tasks", path],
    "export"      => ["export", path, "1"],
    "export-html" => ["export-html", path, "#{path}.site"],
    "related"     => ["related", path, "http://127.0.0.1:9", "--code=123456"],
    "absent"      => ["absent", path],
  }
end

private def with_notebook(&)
  with_scratch_path do |path|
    db = Burl::Database.create(path)
    Burl::Notes.new(db.db).create(nil, "Alpha", body: "one")
    db.save
    db.close
    yield path
  end
end

private def stamp(path : String, version : Int64) : Nil
  DB.open("sqlite3://#{path}") { |raw| raw.exec "PRAGMA user_version = #{version}" }
end

describe Burl::CLI do
  describe "a read-only verb on an older notebook" do
    read_only_verbs("PATH").each_key do |verb|
      it "#{verb} refuses in one line and leaves the file byte-identical" do
        with_notebook do |path|
          stamp(path, Burl::Migrate::CURRENT_VERSION.to_i64 - 1)
          before = File.read(path)

          run = cli(read_only_verbs(path)[verb])

          run.status.should eq(Burl::CLI::REFUSED)
          run.stdout.should be_empty
          run.stderr.lines.size.should eq(1)
          run.stderr.should contain(path)
          run.stderr.should contain("older")
          run.stderr.should_not contain("refused")
          (File.read(path) == before).should be_true
        end
      end
    end

    it "stats on a current notebook still answers (the control)" do
      with_notebook do |path|
        run = cli(["stats", path])
        run.status.should eq(Burl::CLI::OK)
        run.stderr.should be_empty
        run.stdout.should_not be_empty
      end
    end
  end

  describe "a verb that opens a file that is not a notebook" do
    verbs = read_only_verbs("PATH").keys + %w[merge report resolve forget fork rehydrate repair-guidance snapshot]
    argvs = ->(path : String) do
      read_only_verbs(path).merge({
        "merge"           => ["merge", path, "#{path}.copy"],
        "report"          => ["report", path, "#{path}.copy"],
        "resolve"         => ["resolve", path, "1", "mine"],
        "forget"          => ["forget", path, "abc"],
        "rehydrate"       => ["rehydrate", path, "http://127.0.0.1:9", "--code=123456"],
        "repair-guidance" => ["repair-guidance", path],
        "snapshot"        => ["snapshot", path, "#{path}.snap"],
        "fork"            => ["fork", path, "1", "#{path}.fork"],
      })
    end
    verbs.each do |verb|
      it "#{verb} says so in one sentence naming the file" do
        with_scratch_path do |path|
          File.write(path, "this is not a notebook, just text\n")
          File.write("#{path}.copy", "nor is this\n")
          before = File.read(path)

          run = cli(argvs.call(path)[verb])

          run.status.should eq(Burl::CLI::REFUSED)
          run.stdout.should be_empty
          run.stderr.lines.size.should eq(1)
          run.stderr.should contain(" is not a burl notebook")
          run.stderr.should contain(path)
          run.stderr.should_not contain("SQLite")
          run.stderr.should_not contain("file is not a database")
          (File.read(path) == before).should be_true
        ensure
          File.delete?("#{path}.copy")
        end
      end
    end
  end
end
