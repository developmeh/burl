# Controls for security/SqlInterpolation.ql. Every call in `flagged` must
# be a row of SqlInterpolation.expected, and none in `passed_over` may be.
# `false_positive` and `missed` hold what the query is known to get wrong.

def flagged(db, title : String, ids : Array(Int64), table : String)
  # A crystal-db method, and the string starts with an SQL keyword.
  db.exec("DELETE FROM notes WHERE title = '#{title}'")
  db.query_all("SELECT id FROM notes WHERE id IN (#{ids.join(",")})", as: Int64)
  # A crystal-db method alone: the keyword is not in capitals.
  db.query_one?("select body from #{table} where id = ?", 1, as: String)
  # The SQL keyword alone: `rows` is somebody's helper, with no receiver.
  rows("SELECT * FROM #{table}")
  # The same, as a named argument.
  run(sql: "UPDATE #{table} SET seen = 1")
  # A heredoc is a string too.
  db.scalar(<<-SQL)
    SELECT count(*) FROM #{table}
    SQL
end

def passed_over(db, title : String)
  # A placeholder, and the value beside it.
  db.exec("DELETE FROM notes WHERE title = ?", title)
  # A number written in the source.
  db.query_all("SELECT id FROM notes LIMIT #{10}", as: Int64)
  # Not SQL: the first word is not a keyword in capitals.
  log("Select a note called #{title}")
  puts "SELECTED #{title}"
  # A crystal-db name with no receiver, and no SQL keyword.
  exec("ls #{title}")
end

def false_positive(title : String)
  # A message that starts with an SQL keyword in capitals.
  raise "DELETE failed for #{title}"
end

def missed(db, title : String)
  # The statement is built on the line above: this takes data flow.
  sql = "DELETE FROM notes WHERE title = '#{title}'"
  db.exec(sql)
  # Built with `+`, not by interpolation.
  db.exec("DELETE FROM notes WHERE title = '" + title + "'")
end

NOTES_TABLE = "notes"
SEEN_COLUMN = <<-SQL
  seen
  SQL
LIVE_NOTES = "#{NOTES_TABLE}_live"

def fixed_text(db, newest : Bool, kind : String)
  # A constant set to a literal, and a heredoc constant with nothing
  # pasted into it: the alert query passes over both.
  db.exec("DELETE FROM #{NOTES_TABLE} WHERE #{SEEN_COLUMN} = 1")
  # A constant built only from constants.
  db.exec("DELETE FROM #{LIVE_NOTES}")
  # An if and a case whose every branch is a literal.
  db.query_all("SELECT id FROM notes ORDER BY id #{newest ? "DESC" : "ASC"}", as: Int64)
  db.query_all("SELECT id FROM #{case kind
                                 when "a" then "notes"
                                 else          "views"
                                 end}", as: Int64)
end

def pasted_three(db, table : String, column : String, title : String)
  # Three values pasted into one statement: one alert, naming two
  # identifiers and a value.
  db.exec("UPDATE #{table} SET \"#{column}\" = 1 WHERE title = '#{title}'")
end

def heredoc_pasted(db, title : String)
  # A heredoc with a value pasted into it: still an alert.
  db.exec(<<-SQL)
    DELETE FROM #{NOTES_TABLE} WHERE title = '#{title}'
    SQL
end

def not_fixed(db, kind : String)
  # What a method gives back is not looked at, and a branch that is not
  # a literal keeps the alert.
  db.exec("DELETE FROM #{table_name}")
  db.exec("DELETE FROM #{kind == "a" ? "notes" : kind}")
end

def more_names(db, schema : String, table : String, name : String, decl : String, column : String, value : String)
  # After COLUMN, after SET, and right after a dot: identifiers.
  db.exec("ALTER TABLE notes ADD COLUMN #{name} #{decl}")
  db.exec("UPDATE notes SET #{column} = '#{value}'")
  db.exec("DELETE FROM #{schema}.#{table}")
end

def quoted_names(db, table : String, column : String)
  # A name quoted as an identifier: no alert, and no row.
  db.exec("DELETE FROM #{quote_identifier(table)}")
  db.exec("UPDATE notes SET #{Sql.quote_identifier(column)} = 1")
end

VERSION_NUMBER = 39

def numbers(db, limit : Int32, own : Int64?, text : String, count)
  # Numbers whatever the program is given: no alert.
  db.exec("SELECT a FROM t LIMIT #{limit}")
  db.exec("PRAGMA busy_timeout = #{own}")
  db.exec("SELECT a FROM t LIMIT #{count.to_i}")
  db.exec("PRAGMA user_version = #{VERSION_NUMBER - 1}")
  version = db.scalar("PRAGMA schema_version").as(Int64)
  db.exec("PRAGMA schema_version = #{version + 1}")
  ms : Int32 = text.size
  db.exec("PRAGMA busy_timeout = #{ms}")
  last = "SELECT id FROM t ORDER BY id DESC LIMIT #{count.to_i}"
  db.exec("DELETE FROM t WHERE id IN (#{last})")
  # Not numbers: alerts.
  db.exec("SELECT a FROM t LIMIT #{text}")
  db.exec("SELECT a FROM t LIMIT #{count.to_s}")
  other = "LIMIT #{count.to_i}"
  other = text
  db.exec("SELECT a FROM t #{other}")
end

def renumbered(db, n : Int32, text : String)
  # A number parameter its method gives other text: an alert.
  n = text
  db.exec("SELECT a FROM t LIMIT #{n}")
end

module MixedA
  MIXED_TABLE = "notes"
end

module MixedB
  MIXED_TABLE = ENV["T"]
end

def mixed_constants(db)
  # A constant name one of whose assignments is not fixed text: an
  # alert, pasted directly or through a local.
  db.exec("DELETE FROM #{MixedA::MIXED_TABLE}")
  name = MixedA::MIXED_TABLE
  db.exec("DELETE FROM #{name}")
end

def fixed_type(conn) : String
  sql = conn.query_one?("SELECT sql FROM sqlite_schema", as: String?)
  sql && sql.includes?("BLOB") ? "BLOB" : "TEXT"
end

def returns_given(kind : String) : String
  return kind if kind.size > 3
  "TEXT"
end

def given_type(kind : String) : String
  "#{kind} NOT NULL"
end

def twice_named : String
  "notes"
end

class OtherTwice
  def twice_named
    ENV["T"]
  end
end

def fixed_methods(db, kind : String)
  # A method of this file every value of which is fixed text: no alert.
  db.exec("CREATE TABLE t (hash #{fixed_type(db)})")
  # A method that can give back its parameter, at a return or at its
  # end: alerts.
  db.exec("CREATE TABLE t (hash #{returns_given(kind)})")
  db.exec("CREATE TABLE t (hash #{given_type(kind)})")
  # A name another def gives other text for, and a call on another
  # receiver: alerts.
  db.exec("DELETE FROM #{twice_named}")
  db.exec("CREATE TABLE t (hash #{db.fixed_type(db)})")
end

def repeated(db, ids : Array(Int64), names : Array(String), mark : String)
  # Copies of one fixed piece, joined with fixed text: no alert.
  db.exec("DELETE FROM t WHERE id IN (#{Array.new(ids.size, "?").join(", ")})", args: ids)
  marks = ids.map { "?" }.join(", ")
  db.exec("DELETE FROM t WHERE id IN (#{marks})", args: ids)
  terms = Array.new(ids.size, "instr(body, ?) > 0").join(" OR ")
  db.exec("SELECT id FROM t WHERE #{terms}", args: ids)
  # The values joined, a piece that is not fixed, a block that gives its
  # element, and a separator that is not fixed: alerts.
  db.exec("DELETE FROM t WHERE id IN (#{ids.join(", ")})")
  db.exec("DELETE FROM t WHERE id IN (#{Array.new(ids.size, mark).join(", ")})")
  db.exec("DELETE FROM t WHERE name IN (#{names.map { |n| "'#{n}'" }.join(", ")})")
  db.exec("DELETE FROM t WHERE id IN (#{Array.new(ids.size, "?").join(mark)})")
end

def quoted_local(db, table : String, column : String, other : String)
  # A local given only a quoted name: no alert.
  quoted = Sql.quote_identifier(table)
  db.exec("DELETE FROM #{quoted}")
  # A local also given the bare name, and one added to: alerts.
  name = Sql.quote_identifier(column)
  name = column
  db.exec("DELETE FROM #{name}")
  grown = Sql.quote_identifier(other)
  grown += other
  db.exec("DELETE FROM #{grown}")
end
