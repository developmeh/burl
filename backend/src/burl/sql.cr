module Burl
  # Names pasted into SQL text (plan 2542, follow-up E1). A value goes in
  # as a placeholder argument; a table, column or schema name cannot, so
  # it goes through `.quote_identifier`, which quotes it SQLite's way.
  module Sql
    # `name` double-quoted, with any double quote inside it doubled:
    # SQLite's own identifier quoting, so no name can end the quote and
    # add SQL. An empty name, and one holding a NUL (which SQLite's C
    # interface would cut short), raise ArgumentError.
    #
    # SQLite reads a double-quoted name that matches no column as a string
    # literal, where a column is expected. A quoted name with a typo in a
    # SELECT list therefore gives back its own text rather than failing:
    # quote names that come from the schema or from constants, which
    # cannot be misspelled.
    def self.quote_identifier(name : String) : String
      raise ArgumentError.new("an SQL name cannot be empty") if name.empty?
      raise ArgumentError.new("an SQL name cannot hold a NUL") if name.includes?('\0')
      %("#{name.gsub('"', %(""))}")
    end

    # `schema.name`, each part quoted: `"main"."notes"`.
    def self.qualified(schema : String, name : String) : String
      "#{quote_identifier(schema)}.#{quote_identifier(name)}"
    end
  end
end
