require "./spec_helper"
require "../src/burl/cli"

# NOTBURL (plan 412's backlog): `burl-backend report` and `merge` given a
# file that is not a burl notebook died with "Unhandled exception: no such
# table: notes" and a backtrace, or, for an empty file, treated it as a new
# notebook. Each of the three shapes below must print one line saying the
# file is not a burl notebook, name the file, exit non-zero, and leave every
# file as it was (bytes, and no -wal/-shm/-journal made beside it).

private record Run, status : Int32, stdout : String, stderr : String

private def cli(argv : Array(String)) : Run
  captured_out, captured_err = IO::Memory.new, IO::Memory.new
  status = Burl::CLI.run(argv, captured_out, captured_err)
  Run.new(status, captured_out.to_s, captured_err.to_s)
end

# The three shapes of "not a notebook": no bytes, a SQLite file that has
# no burl tables, and text.
private SHAPES = {
  "an empty file"                           => ->(path : String) { File.write(path, "") },
  "a plain SQLite file with no burl tables" => ->(path : String) do
    DB.open("sqlite3://#{path}") { |raw| raw.exec "CREATE TABLE things (id INTEGER PRIMARY KEY, name TEXT)" }
  end,
  "a text file" => ->(path : String) { File.write(path, "this is not a notebook, just text\n") },
}

private def make_notebook(path : String) : Nil
  db = Burl::Database.create(path)
  Burl::Notes.new(db.db).create(nil, "Alpha", body: "one")
  db.save
  db.close
end

private def siblings(path : String) : Array(String)
  Dir.glob("#{path}*").sort
end

describe Burl::CLI do
  describe "report and merge given a file that is not a burl notebook" do
    SHAPES.each do |shape, make|
      {"report", "merge"}.each do |verb|
        {"as PATH", "as the copy"}.each do |role|
          it "#{verb} says so in one line when #{shape} is given #{role}" do
            with_scratch_path do |good|
              with_scratch_path do |bad|
                make_notebook(good)
                make.call(bad)
                good_before = File.read(good)
                bad_before = File.read(bad)
                files_before = siblings(good) + siblings(bad)
                argv = role == "as PATH" ? [verb, bad, good] : [verb, good, bad]

                run = cli(argv)

                run.status.should eq(Burl::CLI::REFUSED)
                run.stdout.should be_empty
                run.stderr.lines.size.should eq(1)
                run.stderr.should contain(" is not a burl notebook")
                run.stderr.should contain(bad)
                run.stderr.should_not contain("no such table")
                run.stderr.should_not contain("SQLite")
                (File.read(good) == good_before).should be_true
                (File.read(bad) == bad_before).should be_true
                (siblings(good) + siblings(bad)).should eq(files_before)
              end
            end
          end
        end
      end
    end

    it "report on two real notebooks still answers (the control)" do
      with_scratch_path do |a|
        with_scratch_path do |b|
          make_notebook(a)
          FileUtils.cp(a, b)
          run = cli(["report", a, b])
          run.status.should_not eq(Burl::CLI::REFUSED)
          run.stderr.should be_empty
        end
      end
    end

    it "does not refuse an old notebook stamped 0 that has a notes table (the control)" do
      with_scratch_path do |path|
        DB.open("sqlite3://#{path}") { |raw| raw.exec "CREATE TABLE notes (id INTEGER PRIMARY KEY, title TEXT)" }
        Burl::CLI.require_notebook_file!(path)
        Burl::CLI.require_notebook_file!(path, "compare")
      end
    end
  end

  describe "fork --stamp=false given a file that is not a burl notebook" do
    SHAPES.each do |shape, make|
      it "says so in one line when PATH is #{shape}" do
        with_scratch_path do |bad|
          make.call(bad)
          bad_before = File.read(bad)
          files_before = siblings(bad)

          run = cli(["fork", bad, "1", "#{bad}.fork", "--stamp=false"])

          run.status.should eq(Burl::CLI::REFUSED)
          run.stdout.should be_empty
          run.stderr.lines.size.should eq(1)
          run.stderr.should contain(" is not a burl notebook")
          run.stderr.should contain(bad)
          run.stderr.should_not contain("no such table")
          (File.read(bad) == bad_before).should be_true
          siblings(bad).should eq(files_before)
        end
      end
    end
  end
end
