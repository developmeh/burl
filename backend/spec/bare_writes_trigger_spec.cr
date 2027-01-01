require "./spec_helper"
require "../src/burl/recipe_timer"

# The run rows a triggered recipe's grouping deletes and inserts, and the
# claim a run gives back, are written in the write transaction. Every `bwt_`
# and `BWT_` name is this file's own.

private BWT_RAN  = "2099-01-05T10:00:00.000"
private BWT_HASH = "ab" * 32

private def bwt_row(log : Burl::Recipe::Trigger::RunLog, key : String) : Nil
  log.record!(Burl::Recipe::Schedule::RunRecord.new("r", key, "d", "ran", BWT_RAN, %({"written": 1})), BWT_HASH)
end

private def bwt_keys(log : Burl::Recipe::Trigger::RunLog) : Array(String)
  log.list("r").map(&.scheduled_for).sort!
end

private def bwt_log(&)
  with_test_db do |db|
    yield db, Burl::Recipe::Trigger::RunLog.new(db.db)
  end
end

private def bwt_stop(db : Burl::Database, event : String) : Nil
  db.db.exec "CREATE TEMP TRIGGER bwt_stop_#{event} BEFORE #{event} ON recipe_runs " \
             "BEGIN SELECT RAISE(ABORT, 'stopped'); END"
end

describe "the run rows of a triggered recipe" do
  it "are written only in the write transaction" do
    bwt_log do |_, log|
      log.claim!("r", "trigger:a", "d", BWT_RAN, BWT_HASH)
      bwt_row(log, "trigger:b")
      violations = Burl::WriteAudit.watching do
        log.release!("r", "trigger:a", "d")
        log.counted!("r", "trigger:b", "d")
        log.group!("r", "trigger:c", "d", "ran", BWT_RAN, BWT_HASH, "{}")
      end
      violations.map(&.table).select("recipe_runs").should eq([] of String)
      bwt_keys(log).should eq(["trigger:c"])
    end
  end

  it "says a row a group counted is gone, or was never there" do
    bwt_log do |_, log|
      bwt_row(log, "trigger:b")
      log.counted!("r", "trigger:b", "d").should be_true
      log.counted!("r", "trigger:b", "d").should be_true
    end
  end

  it "keeps the row, and says so, where the delete is refused" do
    bwt_log do |db, log|
      bwt_row(log, "trigger:b")
      bwt_stop(db, "DELETE")
      log.counted!("r", "trigger:b", "d").should be_false
      bwt_keys(log).should eq(["trigger:b"])
    end
  end

  it "says a group's row was not written where the insert is refused" do
    bwt_log do |db, log|
      bwt_stop(db, "INSERT")
      log.group!("r", "trigger:c", "d", "ran", BWT_RAN, BWT_HASH, "{}").should be_false
      bwt_keys(log).should eq([] of String)
    end
  end
end
