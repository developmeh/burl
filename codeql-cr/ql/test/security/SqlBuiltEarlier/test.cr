# Controls for security/SqlBuiltEarlier.ql. Every database call marked
# "row" must be a row of SqlBuiltEarlier.expected, once for each value
# pasted into its statement, and no other call may be. `false_positive`
# is a row that is not a fault, and `missed` holds what the query is
# known not to see.

class Store
  def flagged(db, table, column, value)
    sql = "INSERT INTO #{table} (#{column}) VALUES (?)"
    db.exec(sql, value) # row, twice
  end

  def flagged_through_locals(db, table)
    base = "SELECT count(*) FROM #{table}"
    query = base
    query += " WHERE archived = 0"
    db.scalar(query) # row
  end

  def flagged_in_another_method(db, table)
    db.query_all(statement(table), as: Int64) # row
  end

  def statement(table)
    "SELECT id FROM #{table}"
  end

  def fixed(db, value)
    sql = "INSERT INTO notes (title) VALUES (?)"
    db.exec(sql, value)
  end

  def fixed_number(db)
    sql = "SELECT id FROM notes LIMIT #{10}"
    db.query_all(sql, as: Int64)
  end

  def pasted_in_the_call(db, table)
    # SqlInterpolation's row, not this query's.
    db.exec("DELETE FROM #{table}")
  end

  def not_sql(db, name)
    label = "notes about #{name}"
    db.exec(label)
  end

  def no_receiver(table)
    # A call with no receiver is not taken as crystal-db, as in
    # SqlInterpolation.
    sql = "DELETE FROM #{table}"
    exec(sql)
  end

  def false_positive(db, kind)
    # The pasted value is a constant chosen in a case; still a row.
    table = case kind
            when :a then TABLE_A
            else         TABLE_B
            end
    sql = "DELETE FROM #{table}"
    db.exec(sql) # row
  end

  def missed(db, table)
    # Kept in an instance variable between two methods.
    @sql = "DELETE FROM #{table}"
    db.exec(@sql)
  end
end

def quoted_name(db, table : String)
  # A name quoted as an identifier: no row.
  sql = "DELETE FROM #{quote_identifier(table)}"
  db.exec(sql)
end

def built_on_something_else(exporter_class, table : String)
  # build on something that is not a database: no row.
  sql = "DELETE FROM #{table}"
  exporter_class.build(sql)
end

def run_by_another_method(db, table : String)
  # Another statement method on a database still counts.
  sql = "DELETE FROM #{table}"
  db.query_each(sql) { |rs| rs } # row
end
