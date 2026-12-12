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
