# Standalone reproduction for the defect burl reports as #318:
#
#   crystal-sqlite3's Statement#perform_exec raises when a step does
#   not return SQLITE_DONE, but never calls sqlite3_reset on that
#   failure path (src/sqlite3/statement.cr). The statement stays cached
#   on the connection (crystal-db's per-connection prepared-statement
#   cache) and is left *active* -- and SQLite refuses to run COMMIT
#   while any statement on the connection is active. One refused write
#   then poisons every later write -- and every later read -- on that
#   connection, silently.
#
# Depends only on crystal-sqlite3 (pinned v0.23.0) and crystal-db
# (pinned v0.14.0), the same versions backend/shard.lock pins. Nothing
# from burl's own source is required.
#
# Run from backend/, where `shards install` has already populated
# lib/db and lib/sqlite3 (lib/cmark is not needed and can be broken --
# this script never requires it):
#
#   CRYSTAL_PATH="lib:$(crystal env CRYSTAL_PATH)" crystal run \
#     ../docs/upstream/repro/t318-crystal-sqlite3-reset.cr

require "db"
require "sqlite3"

path = "/tmp/t318-repro-#{Process.pid}.sqlite3"

setup = DB.open("sqlite3://#{path}?journal_mode=WAL")
setup.exec "CREATE TABLE t (id INTEGER PRIMARY KEY, code TEXT NOT NULL UNIQUE)"
setup.exec "INSERT INTO t (code) VALUES ('seed')"
setup.close

# Two connections to the same file: A plays "another writer", B is the
# connection under observation. busy_timeout=0 so a lock conflict fails
# immediately rather than retrying -- that immediate SQLITE_BUSY /
# SQLITE_BUSY_SNAPSHOT is the raise `perform_exec` does not reset after.
db_a = DB.open("sqlite3://#{path}?journal_mode=WAL&busy_timeout=0")
db_b = DB.open("sqlite3://#{path}?journal_mode=WAL&busy_timeout=0")
conn_a = db_a.checkout
conn_b = db_b.checkout

puts "=== Part 1: a write refusal poisons COMMIT on the SAME connection ==="

puts "-- B opens a transaction through crystal-db's own API and reads (takes a WAL snapshot) --"
tx = conn_b.begin_transaction
puts "   B sees #{conn_b.scalar("SELECT COUNT(*) FROM t")} row(s)"

puts "-- A writes and commits, advancing the database past B's snapshot --"
conn_a.exec "BEGIN IMMEDIATE"
conn_a.exec "INSERT INTO t (code) VALUES ('from-A')"
conn_a.exec "COMMIT"

puts "-- B tries to write: its snapshot is stale, SQLite answers SQLITE_BUSY_SNAPSHOT --"
begin
  conn_b.exec "INSERT INTO t (code) VALUES ('from-B')" # perform_exec raises, statement left active
rescue ex
  puts "   B's insert raised (expected): #{ex.class}: #{ex.message}"
end

puts "-- B calls tx.commit -- a DIFFERENT cached statement than the failed insert --"
begin
  tx.commit
  puts "   tx.commit unexpectedly succeeded"
rescue ex
  puts "   tx.commit raised: #{ex.class}: #{ex.message}"
end

puts
puts "=== Part 2: crystal-db's own transaction bookkeeping is now stuck ==="
puts "-- a caller that stops after handling the commit failure never calls tx.rollback --"
puts "-- does begin_transaction on B still work? --"
begin
  conn_b.begin_transaction
  puts "   begin_transaction succeeded (defect not present)"
rescue ex
  puts "   begin_transaction raised: #{ex.class}: #{ex.message}"
  puts "   -- PERMANENT on this connection: @transaction never reset, because"
  puts "      TopLevelTransaction#commit's raise skipped `super`/`close!`."
end

puts
puts "=== Part 3: the same poison silently freezes B's reads (burl #319) ==="
puts "-- B never reset or discarded its connection. Three more commits land on A. --"
3.times do |i|
  conn_a.exec "BEGIN IMMEDIATE"
  conn_a.exec "INSERT INTO t (code) VALUES ('from-A-#{i + 2}')"
  conn_a.exec "COMMIT"
  version = conn_b.scalar("PRAGMA data_version")
  count = conn_b.scalar("SELECT COUNT(*) FROM t")
  puts "   after peer commit #{i + 1}: B still reads data_version=#{version} count=#{count} -- no exception"
end

puts
puts "=== Part 4: the sqlite3_next_stmt/sqlite3_reset workaround ==="
puts "-- reset every cached statement on B (the standard sqlite3_next_stmt walk) --"
lib LibSQLite3
  fun next_stmt = sqlite3_next_stmt(db : SQLite3, stmt : Statement) : Statement
end

def reset_all_statements(conn) : Int32
  return 0 unless conn.is_a?(SQLite3::Connection)
  handle = conn.to_unsafe
  stmt = LibSQLite3.next_stmt(handle, Pointer(Void).null.as(LibSQLite3::Statement))
  count = 0
  until stmt.null?
    LibSQLite3.reset(stmt)
    count += 1
    stmt = LibSQLite3.next_stmt(handle, stmt)
  end
  count
end

reset_count = reset_all_statements(conn_b)
puts "   reset #{reset_count} cached statement(s) on B -- sqlite3_reset on an idle statement is a no-op"
puts "-- B's original transaction (from Part 1) was never committed or rolled back;"
puts "   roll it back now that nothing active blocks ROLLBACK from running --"
conn_b.exec "ROLLBACK"
begin
  conn_b.exec "BEGIN IMMEDIATE"
  conn_b.exec "INSERT INTO t (code) VALUES ('from-B-2')"
  conn_b.exec "COMMIT"
  puts "   B's write transaction succeeded after the reset walk (workaround confirmed)"
rescue ex
  puts "   still raised after reset: #{ex.class}: #{ex.message}"
end

puts
puts "=== Part 5: the reset walk fixes SQLite's state, not crystal-db's own flag ==="
puts "-- @transaction on conn_b was set by the ORIGINAL begin_transaction call in Part 1"
puts "   and is cleared only by that Transaction object's do_close, which never ran."
puts "   The sqlite3_next_stmt/sqlite3_reset walk touches SQLite's statements, not that"
puts "   Crystal-level ivar -- so crystal-db's own begin_transaction API is still stuck"
puts "   even though raw conn.exec \"BEGIN IMMEDIATE\" (used above) works fine again: --"
begin
  conn_b.begin_transaction
  puts "   begin_transaction succeeded (flag was not stuck after all)"
rescue ex
  puts "   begin_transaction still raised: #{ex.class}: #{ex.message}"
  puts "   -- confirms @transaction is a SEPARATE stuck flag from SQLite's own state,"
  puts "      unreachable by sqlite3_reset. burl's WriteTransaction never calls"
  puts "      begin_transaction/Transaction#commit for exactly this reason -- it drives"
  puts "      \"BEGIN IMMEDIATE\"/\"COMMIT\"/\"ROLLBACK\" as raw conn.exec strings throughout."
end

conn_a.release
conn_b.release
db_a.close rescue nil
db_b.close rescue nil
File.delete(path) rescue nil
File.delete("#{path}-wal") rescue nil
File.delete("#{path}-shm") rescue nil

puts
puts "=== Part 6: it is not \"unfinalised\" -- sqlite3_finalize's return is a stale report ==="
puts "-- a fresh, isolated connection, so this section stands on its own --"
puts "-- do_close still calls LibSQLite3.finalize unconditionally (the statement IS"
puts "   destroyed); what raises is `check` on its return value, which sqlite3_finalize's"
puts "   own docs give as the LAST EVALUATION's result code, not a leak indicator: --"
mem = DB.open("sqlite3::memory:")
mem.exec "CREATE TABLE t (id INTEGER PRIMARY KEY, code TEXT NOT NULL UNIQUE)"
mem.exec "INSERT INTO t (code) VALUES ('A')"
begin
  mem.exec "INSERT INTO t (code) VALUES ('A')" # UNIQUE violation, statement left un-reset
rescue ex
  puts "   insert raised: #{ex.class}: #{ex.message}"
end
begin
  mem.close
  puts "   mem.close succeeded (defect not present, or already patched -- see PR #114)"
rescue ex
  puts "   mem.close raised: #{ex.class}: #{ex.message}"
  puts "   -- the statement WAS finalized (destroyed) regardless; this is finalize's"
  puts "      stale return code being surfaced as a raise, not a resource that leaked."
end

puts
puts "-- done --"
