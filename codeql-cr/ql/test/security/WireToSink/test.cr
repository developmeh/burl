# Controls for security/WireToSink.ql. Every call marked "row" must be a
# row of WireToSink.expected, and no other call may be.
# `false_positive` is a row that is not a fault, and `missed` holds what
# the query is known not to see.

TABLES = %w[notes files]

struct Row
  include JSON::Serializable
  getter table : String
  getter name : String
end

def flagged_table(db, text)
  row = Row.from_json(text)
  db.exec("INSERT INTO #{row.table} (id) VALUES (?)", 1) # row
end

def flagged_path(root, text)
  parsed = JSON.parse(text)
  File.join(root, parsed["name"].as_s) # row
end

def flagged_pull(db, io)
  pull = JSON::PullParser.new(io)
  column = pull.read_string
  db.query_all("SELECT #{column} FROM notes", as: String) # row
end

def checked_includes(db, text)
  row = Row.from_json(text)
  raise "unknown table" unless TABLES.includes?(row.table)
  db.exec("INSERT INTO #{row.table} (id) VALUES (?)", 1)
end

def checked_in(db, text)
  row = Row.from_json(text)
  return unless row.table.in?(TABLES)
  db.exec("INSERT INTO #{row.table} (id) VALUES (?)", 1)
end

def checked_basename(root, text)
  parsed = JSON.parse(text)
  File.join(root, File.basename(parsed["name"].as_s)) # row: a bare basename can be ".."
end

def checked_number(db, text)
  parsed = JSON.parse(text)
  db.exec("DELETE FROM notes WHERE id = #{parsed["id"].as_s.to_i64}")
end

def false_positive(db, text)
  # The test is of another spelling of the same value.
  row = Row.from_json(text)
  table = row.table
  raise "unknown table" unless TABLES.includes?(table)
  db.exec("INSERT INTO #{row.table} (id) VALUES (?)", 1) # row
end

def missed(db, text)
  # A test written after the statement still counts as a test.
  row = Row.from_json(text)
  db.exec("INSERT INTO #{row.table} (id) VALUES (?)", 1)
  TABLES.includes?(row.table)
end
