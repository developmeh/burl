require "./spec_helper"
require "../src/burl/cli"

# #532: the line `burl-backend serve` prints about whether other devices can
# send changes back. It is a statement about what the server accepts, so it
# has to follow `--receive` in both states: said the wrong way round, it
# tells someone a notebook is read-only when it takes writes, or the reverse.
#
# `serve` never returns, so it runs in a fiber and the example reads what it
# has printed once the line is there. The fiber is left sleeping, as the
# process is about to end with the suite.

private def with_receive_config(&)
  base = File.tempname("burl-spec-config")
  Dir.mkdir_p(base)
  saved = ENV["XDG_CONFIG_HOME"]?
  ENV["XDG_CONFIG_HOME"] = base
  begin
    yield base
  ensure
    saved ? (ENV["XDG_CONFIG_HOME"] = saved) : ENV.delete("XDG_CONFIG_HOME")
    FileUtils.rm_rf(base)
  end
end

# What `serve path --port=0 <flags>` has printed by the time its routes line
# appears, or the whole output if that never happens within a few seconds.
private def routes_line(flags : Array(String)) : String?
  with_receive_config do
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      Burl::Notes.new(db.db).create(nil, "Alpha", body: "one")
      db.save
      db.close

      stdout, stderr = IO::Memory.new, IO::Memory.new
      spawn { Burl::CLI.run(["serve", path, "--port=0"] + flags, stdout, stderr) }
      300.times do
        line = stdout.to_s.lines.find(&.starts_with?("routes "))
        return line if line
        sleep 10.milliseconds
      end
      nil
    end
  end
end

describe "burl-backend serve: the line about receiving" do
  it "says other devices can send changes back when --receive=true" do
    line = routes_line(["--receive=true"])
    line.should_not be_nil
    line.not_nil!.should contain("receiving is enabled: other devices can send changes back")
    line.not_nil!.should_not contain("nothing here writes")
  end

  it "says nothing here writes when --receive is not given" do
    line = routes_line([] of String)
    line.should_not be_nil
    line.not_nil!.should contain("nothing here writes to")
    line.not_nil!.should_not contain("receiving is enabled")
  end
end
