require "./spec_helper"
require "../src/burl/mcp"

# Plan 281, OPENBUSY: burl-mcp's startup open waits out a write lock held
# elsewhere, inside its budget, instead of dying of `OpenBusy`. Lanes
# launched together lost their notebook tools to that crash (2026-11-17).
#
# The lock is held by another connection in this process. `Database.open`
# blocks the thread for its 5 s busy timeout, so the holder (a fiber) can
# let go only in the pauses between attempts, which yield: an attempt
# here never sees the release during its own busy wait, and the open
# succeeds in the attempt after it (burl-support). spec/mcp_openbusy.sh
# (checks.burl-mcp-openbusy) holds the lock from another process, where
# a release during an attempt lets that attempt through.
describe "Burl::MCP.open_waiting" do
  # Under `with_short_busy_timeout` (#382, BUSYWAIT): the lock is held ten
  # busy timeouts rather than one and a half, which is still "past the
  # busy timeout", and the example takes about 1 s instead of 7.
  it "waits out a write lock held past the busy timeout, and opens once it is released" do
    with_short_busy_timeout do
      with_test_db do |db|
        path = db.path
        log = IO::Memory.new
        held = (Burl::SpecBusy::SHORT_MS * 10).milliseconds
        DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}") do |holder|
          holder.using_connection do |conn|
            conn.exec "BEGIN IMMEDIATE"
            spawn do
              sleep held
              conn.exec "ROLLBACK"
            end
            started = Time.instant
            opened = Burl::MCP.open_waiting(path, 20.seconds, log)
            took = Time.instant - started
            opened.close
            # The fixture fired: the first attempt met the lock, so it waited.
            log.to_s.should contain("#{path} is busy: another process holds its write lock")
            took.should be >= held
            # Opened at all is the event that it beat its 20 s budget:
            # `open_waiting` raises at the budget rather than returning (plan
            # 281 LOADBOUNDS dropped a `took < 20.seconds` that said the same).
          end
        end
      end
    end
  end

  it "past its budget, raises OpenBusy naming the path" do
    with_short_busy_timeout do
      with_test_db do |db|
        path = db.path
        DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}") do |holder|
          holder.using_connection do |conn|
            conn.exec "BEGIN IMMEDIATE"
            # The real open, counted. One attempt waits out the busy
            # timeout, past a budget of half of it, so there is no second: a
            # count, not a wall-clock ceiling (`< 9 s` before plan 281
            # LOADBOUNDS-3). Under `with_short_busy_timeout` (BUSYWAIT) that
            # is 100 ms against 50, where it was 5 s against 1.
            attempts = 0
            opener = ->(p : String) {
              attempts += 1
              Burl::Database.open(p)
            }
            log = IO::Memory.new
            refusal = expect_raises(Burl::Database::OpenBusy) do
              Burl::MCP.open_waiting(path, (Burl::SpecBusy::SHORT_MS // 2).milliseconds, log, opener)
            end
            refusal.path.should eq(path)
            attempts.should eq(1)
            log.to_s.should_not contain("trying again")
            conn.exec "ROLLBACK"
          end
        end
      end
    end
  end

  it "pauses 0.25 s, then 0.5 s, between attempts, each said on the log" do
    with_test_db do |db|
      path = db.path
      calls = 0
      opener = ->(p : String) {
        calls += 1
        raise Burl::Database::OpenBusy.new(p) if calls <= 2
        Burl::Database.open(p)
      }
      log = IO::Memory.new
      Burl::MCP.open_waiting(path, 10.seconds, log, opener).close
      calls.should eq(3)
      lines = log.to_s.lines
      lines.size.should eq(2)
      lines[0].should contain("trying again in 0.25 s")
      lines[1].should contain("trying again in 0.5 s")
    end
  end

  it "raises any other failure at once, without waiting" do
    calls = 0
    opener = ->(p : String) {
      calls += 1
      raise Burl::Database::NotFoundError.new("no #{p}")
      Burl::Database.open(p)
    }
    log = IO::Memory.new
    expect_raises(Burl::Database::NotFoundError) do
      Burl::MCP.open_waiting("/nonexistent.burl", 10.seconds, log, opener)
    end
    calls.should eq(1)
    log.to_s.should eq("")
  end

  it "reads its budget from BURL_MCP_OPEN_WAIT_S, else 15 s" do
    old = ENV["BURL_MCP_OPEN_WAIT_S"]?
    begin
      ENV.delete("BURL_MCP_OPEN_WAIT_S")
      Burl::MCP.open_wait_budget.should eq(15.seconds)
      ENV["BURL_MCP_OPEN_WAIT_S"] = "3.5"
      Burl::MCP.open_wait_budget.should eq(3.5.seconds)
    ensure
      old ? (ENV["BURL_MCP_OPEN_WAIT_S"] = old) : ENV.delete("BURL_MCP_OPEN_WAIT_S")
    end
  end
end
