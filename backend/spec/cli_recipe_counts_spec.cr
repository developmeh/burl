require "./spec_helper"
require "../src/burl/cli"

# `burl-backend recipe-counts PATH [--json | --delete]`: the counts of
# `burl-mcp --count-recipes`, read by a person.

private alias Counts = Burl::Recipe::Counts

private def cli(*args : String) : {Int32, String, String}
  out_io, err_io = IO::Memory.new, IO::Memory.new
  code = Burl::CLI.run(args.to_a, out_io, err_io)
  {code, out_io.to_s, err_io.to_s}
end

private def with_notebook(&)
  root = File.tempname("cli-counts")
  Dir.mkdir_p(root)
  ENV["XDG_STATE_HOME"] = File.join(root, "state")
  begin
    path = File.join(root, "a.burl")
    db = Burl::Database.create(path)
    id = db.notebook_id
    db.close
    yield path, id
  ensure
    FileUtils.rm_rf(root)
  end
end

private def steps(n : Int32) : String
  Counts.known.reject { |t| t == "a verb" || t == "?" }.sort![n]
end

describe "burl-backend recipe-counts" do
  it "says there are none, and makes no folder" do
    with_notebook do |path, _|
      cli("recipe-counts", path).should eq({0, "No counts for this notebook.\n", ""})
      Dir.exists?(Counts.default_dir).should be_false
    end
  end

  it "names the notebook and the first day, and lists the most runs first" do
    with_notebook do |path, id|
      Counts.new.add(id, {steps(0) + " > " + steps(1) => Counts::Delta.new(runs: 2)}, "2026-12-25")
      Counts.new.add(id, {"whole: " + steps(2) => Counts::Delta.new(runs: 7, sessions: 3)}, "2026-12-26")
      code, said, _ = cli("recipe-counts", path)
      code.should eq(0)
      lines = said.lines
      lines[0].should eq("Recipe counts for #{path}, since 2026-12-25")
      lines[1].split.should eq(%w[Runs Sessions Failed Marked Undone Previews First Last Steps])
      lines[2].split(limit: 9).should eq(["7", "3", "0", "0", "0", "0", "2026-12-26", "2026-12-26",
                                          "whole: " + steps(2)])
      lines[3].should end_with(steps(0) + " > " + steps(1))
    end
  end

  it "writes one JSON object a line with --json, the notebook first" do
    with_notebook do |path, id|
      Counts.new.add(id, {"whole: " + steps(0) => Counts::Delta.new(runs: 2)}, "2026-12-25")
      code, said, _ = cli("recipe-counts", path, "--json")
      code.should eq(0)
      lines = said.lines.map { |l| JSON.parse(l) }
      lines[0]["notebook"].as_s.should eq(path)
      lines[0]["since"].as_s.should eq("2026-12-25")
      lines[1]["steps"].as_s.should eq("whole: " + steps(0))
      lines[1]["runs"].as_i.should eq(2)
    end
  end

  it "deletes them" do
    with_notebook do |path, id|
      Counts.new.add(id, {"whole: " + steps(0) => Counts::Delta.new(runs: 1)}, "2026-12-25")
      cli("recipe-counts", path, "--delete").should eq({0, "Deleted the counts for this notebook.\n", ""})
      Counts.new.read(id).state.empty?.should be_true
      cli("recipe-counts", path, "--delete").should eq({0, "No counts for this notebook.\n", ""})
    end
  end

  it "says the delete failed, and exits nonzero, when the counts stay" do
    with_notebook do |path, id|
      Counts.new.add(id, {"whole: " + steps(0) => Counts::Delta.new(runs: 1)}, "2026-12-25")
      File.chmod(Counts.default_dir, 0o500)
      begin
        cli("recipe-counts", path, "--delete").should eq({Burl::CLI::REFUSED, "", "Could not delete the counts for this notebook: Permission denied\n"})
      ensure
        File.chmod(Counts.default_dir, 0o700)
      end
      Counts.new.read(id).state.counted?.should be_true
    end
  end

  it "says when the counts cannot be read, and still deletes them" do
    with_notebook do |path, id|
      Dir.mkdir_p(Counts.default_dir)
      File.write(File.join(Counts.default_dir, "#{id}.json"), "torn")
      cli("recipe-counts", path).should eq({1, "", "These counts cannot be read. Delete them with --delete.\n"})
      cli("recipe-counts", path, "--delete")[0].should eq(0)
    end
  end

  it "has no counts for a notebook whose id is not one burl makes" do
    with_notebook do |path, _|
      db = Burl::Database.open(path)
      # 32 characters, as the schema asks, and not the hex burl makes.
      db.db.exec("UPDATE notebook_identity SET id = ?", "../../" + "v" * 26)
      db.close
      ["", "--delete"].each do |flag|
        args = ["recipe-counts", path]
        args << flag unless flag.empty?
        out_io, err_io = IO::Memory.new, IO::Memory.new
        Burl::CLI.run(args, out_io, err_io).should eq(1)
        err_io.to_s.should eq("This notebook's id is not one that burl makes, so it has no counts.\n")
      end
    end
  end

  it "does not migrate or write the notebook" do
    with_notebook do |path, _|
      before = File.read(path)
      cli("recipe-counts", path)
      (File.read(path) == before).should be_true
    end
  end
end
