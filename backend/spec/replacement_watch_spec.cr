require "./spec_helper"
require "../src/burl/mcp"

# A burl-mcp idle between an agent's turns still notices that its
# notebook was replaced on disk, and empties its unsaved frames into the
# original before the replacement's first opener can take them (plan 285,
# A1b; burl-fb's ruling on burl-ff's pass, 2026-10-17).
#
# The frames are committed without a save, which is what a tool call
# leaves when its #save meets a reader holding the WAL
# (`Database::CheckpointBusy`, rescued in `Tools#call`).
describe Burl::MCP::ReplacementWatch do
  it "empties unsaved frames into the original with no tool call, so the replacement's opener sees only its own notes" do
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      log = IO::Memory.new
      begin
        Burl::Notes.new(db.db).create(nil, "x-unsaved")
        File.size("#{path}-wal").should be > 0 # the unsaved frames are there
        Burl::MCP::ReplacementWatch.new(db, 10.milliseconds, log).start

        other = "#{path}.y"
        y = Burl::Database.create(other)
        Burl::Notes.new(y.db).create(nil, "y-own")
        y.close
        File.rename(other, path)
        sleep 200.milliseconds # no tool call: only the watch's fiber runs

        db.final_save.should eq(Burl::Database::FinalSave::Saved)
        log.to_s.should contain("was replaced on disk")
        opener = Burl::Database.open(path)
        begin
          opener.db.query_all("SELECT title FROM notes ORDER BY title", as: String).should eq(["y-own"])
        ensure
          opener.close
        end
      ensure
        db.close
        FileUtils.rm_rf("#{path}.y")
      end
    end
  end

  # The absence control: nothing replaced, so the watch says nothing and
  # saves nothing.
  it "does nothing while the notebook is not replaced" do
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      log = IO::Memory.new
      begin
        watch = Burl::MCP::ReplacementWatch.new(db, 10.milliseconds, log)
        watch.tick.should be_false
        db.final_save.should be_nil
        log.to_s.should be_empty
      ensure
        db.close
      end
    end
  end
end

# A look that raises (a pool timeout, say) keeps raising on every look
# until the server restarts, so the watch logs it once and keeps looking.
private class RaisingWatch < Burl::MCP::ReplacementWatch
  getter asks = 0

  protected def ask : Burl::Database::FinalSave?
    @asks += 1
    raise DB::PoolTimeout.new("no connection free")
  end
end

describe "a replacement watch whose look raises" do
  it "logs the first failure only and keeps looking" do
    with_test_db do |db|
      log = IO::Memory.new
      watch = RaisingWatch.new(db, 10.milliseconds, log)
      3.times { watch.tick.should be_false }
      watch.asks.should eq(3)
      log.to_s.lines.size.should eq(1)
      log.to_s.should contain("no connection free")
    end
  end
end
