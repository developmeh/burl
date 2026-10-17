require "./spec_helper"

# `existing_file_connection.cr` is a copy of crystal-sqlite3 0.23.0's
# `Connection#initialize` with `CREATE` taken out (F4 on BUG note 666).
# A copy does not follow the shard when it moves, so a version bump has
# to fail here first, and whoever bumps it re-copies the constructor.
RECOPY = "crystal-sqlite3 is no longer 0.23.0: re-copy " \
         "backend/src/burl/existing_file_connection.cr from the shard's " \
         "src/sqlite3/connection.cr (its #initialize), keeping the open " \
         "without CREATE and the PathEmptyRefused arm, then update this spec"

describe "the constructor copied from crystal-sqlite3" do
  it "is copied from the sqlite3 version shard.lock pins and this build compiled" do
    # The `version:` line of shard.lock's `sqlite3:` entry.
    lines = File.read_lines("#{__DIR__}/../shard.lock")
    entry = lines.index("  sqlite3:")
    pinned = entry && lines[(entry + 1)..].take_while(&.starts_with?("    "))
      .find(&.starts_with?("    version: "))
      .try(&.lchop("    version: "))
    fail RECOPY unless pinned == "0.23.0"
    fail RECOPY unless SQLite3::VERSION == "0.23.0"
  end
end
