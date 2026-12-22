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

class FilledByCallers
  def run(db, query : String)
    delete_rows(db, "notes")
    delete_rows(db, "views")
    named(db, column: "archived")
    named(db)
    passes_on(db, "interactive")
    passes_on(db, "compacting")
  end

  # Every call gives the parameter fixed text, by place, by name, by its
  # default, or as a parameter its own callers fill: no alert.
  private def delete_rows(db, table : String)
    db.exec("DELETE FROM #{table}")
  end

  private def named(db, column : String = "deleted")
    db.exec("UPDATE notes SET #{column} = 0")
  end

  private def passes_on(db, kind : String)
    side(db, kind)
  end

  private def side(db, kind : String)
    db.exec("DELETE FROM #{kind}_locks")
  end
end

class NotFilled
  def run(db, query : String, args)
    mixed(db, "notes")
    mixed(db, query)
    open_def(db, "notes")
    changed(db, "notes")
    splatted(db)
    splatted(*args)
    shared(db, "notes")
  end

  # 1. One caller passes text that is not fixed: an alert.
  private def mixed(db, table : String)
    db.exec("DELETE FROM #{table}")
  end

  # 2. Not private, so callers can be anywhere: an alert.
  def open_def(db, table : String)
    db.exec("DELETE FROM #{table}")
  end

  # 3. The method gives its parameter another value: an alert.
  private def changed(db, table : String)
    table = table.strip
    db.exec("DELETE FROM #{table}")
  end

  # 4. A caller passes a splat, which can fill the parameter its default
  #    would: an alert.
  private def splatted(db, table : String = "notes")
    db.exec("DELETE FROM #{table}")
  end

  # 5. A private def of the same name in another type is called with text
  #    that is not fixed: both alert.
  private def shared(db, table : String)
    db.exec("DELETE FROM #{table}")
  end

  # 6. A public def of the same name elsewhere can reach a private one by
  #    super: an alert.
  private def reached(db, table : String)
    db.exec("DELETE FROM #{table}")
  end

  def go(db)
    reached(db, "notes")
  end
end

class OtherShared
  def run(db, query : String)
    shared(db, query)
  end

  private def shared(db, table : String)
    db.exec("DELETE FROM #{table}")
  end
end

class Overrider < NotFilled
  def reached(db, table : String)
    super
  end
end

class Pointed
  def run(db)
    pointed(db, "notes")
    @handler = ->pointed(DB::Database, String)
  end

  # 7. A proc pointer names the method, so it can be called with anything:
  #    an alert.
  private def pointed(db, table : String)
    db.exec("DELETE FROM #{table}")
  end
end

def limited(db, limit : Int64)
  # A number stays a number whatever its callers build it from, and a
  # condition only picks a branch: no alert, even with a constant name
  # one of whose assignments is not fixed text.
  db.exec("SELECT a FROM t LIMIT #{limit}")
end

def calls_limited(db, flag : String)
  limited(db, MixedA::MIXED_TABLE.size.to_i64)
  db.exec("SELECT a FROM t ORDER BY a #{flag == MixedA::MIXED_TABLE ? "DESC" : "ASC"}")
end

class Clauses
  def run(db, live : Bool, param : String)
    # A clause built by a string method on text every caller fixes: no
    # alert.
    db.exec("SELECT id FROM notes WHERE 1 #{live_clause(live, "n.archived")}")
    db.exec("SELECT id FROM notes WHERE 1 #{live_clause(live)}")
    db.exec("SELECT id FROM t WHERE c = '#{"ABC".downcase.strip}'")
    # A replacement that is not fixed, a receiver that is not fixed, a
    # block, a regex with a value pasted into it, a format, and a mapping:
    # alerts.
    db.exec("SELECT id FROM t WHERE #{"archived".sub("archived", param)} = 0")
    db.exec("SELECT id FROM t WHERE #{param.sub("archived", "deleted")} = 0")
    db.exec("SELECT id FROM t WHERE #{"x".gsub(/x/) { param }} = 0")
    db.exec("SELECT id FROM t WHERE #{"x".sub(/#{param}/, "y")} = 0")
    db.exec("SELECT id FROM t WHERE #{"%s" % param} = 0")
    db.exec("SELECT id FROM t WHERE #{"x".sub({"x" => "y"})} = 0")
  end

  private def live_clause(live : Bool, column : String = "archived") : String
    deleted = column.sub("archived", "deleted")
    live ? "AND #{deleted} = 0" : "AND #{column} = 0 AND #{deleted} = 0"
  end
end

TEMP_TABLES  = %w(gc_a gc_b)
LIST_COLUMNS = "id, title"

module MixedListA
  MIXED_LIST = %w(a b)
end

module MixedListB
  MIXED_LIST = ENV["T"].split(",")
end

GROWN_LIST = %w(a b)
GROWN_LIST << ENV["T"]

def over_fixed_lists(db, param : String, params : Array(String))
  # An element of a %w() constant, of a split of fixed text, and of an
  # array literal of fixed text: no alert.
  TEMP_TABLES.each { |t| db.exec("DROP TABLE IF EXISTS temp.#{t}") }
  db.exec("SELECT #{LIST_COLUMNS.split(", ").map { |c| "n.#{c}" }.join(", ")} FROM notes n")
  ["a", "b"].each { |t| db.exec("DELETE FROM #{t}") }
  # A list that is not fixed, a value pasted beside the element, a split
  # on text that is not fixed, an element given another value, and a
  # block with two parameters: alerts.
  params.each { |t| db.exec("DELETE FROM #{t}") }
  TEMP_TABLES.each { |t| db.exec("DELETE FROM #{t}#{param}") }
  LIST_COLUMNS.split(param).each { |t| db.exec("DELETE FROM #{t}") }
  TEMP_TABLES.each { |t| t = param; db.exec("DELETE FROM #{t}") }
  TEMP_TABLES.each { |t, i| db.exec("DELETE FROM #{t}") }
  # A constant name another assignment gives text that is not fixed, and
  # one a << changes: alerts.
  MixedListA::MIXED_LIST.each { |t| db.exec("DELETE FROM #{t}") }
  GROWN_LIST.each { |t| db.exec("DELETE FROM #{t}") }
end

def over_fixed_hashes(db, param : String)
  # The key and the value of a block over a literal hash of fixed text:
  # no alert.
  {"notes_idx" => "note_id", "lines_idx" => "line_id"}.each do |name, column|
    db.exec("CREATE INDEX #{name} ON notes (#{column})")
  end
  # A value that is not fixed, a key that is not fixed, and a value
  # given another value in the block: alerts.
  {"removed" => param}.each { |name, decl| db.exec("ALTER TABLE notes ADD COLUMN removed #{decl}") }
  {param => "TEXT"}.each { |name, decl| db.exec("ALTER TABLE notes ADD COLUMN #{name} TEXT") }
  {"removed" => "TEXT"}.each { |name, decl| decl = param; db.exec("ALTER TABLE notes ADD COLUMN removed #{decl}") }
end

def more_first_words(table : String)
  # REPLACE and WITH start a statement too, and the first word is all that
  # says so: `rows` is somebody's helper, with no receiver.
  rows("REPLACE INTO #{table} (id) VALUES (1)")
  rows("WITH recent AS (SELECT id FROM #{table}) SELECT id FROM recent")
end
