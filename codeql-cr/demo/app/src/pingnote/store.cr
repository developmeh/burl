module Pingnote
  record Note, title : String, body : String

  # A small typed collection: Store(Note) holds the sample notes.
  class Store(T)
    include Enumerable(T)

    def initialize
      @items = [] of T
    end

    def add(item : T) : self
      @items << item
      self
    end

    def each(&)
      @items.each { |item| yield item }
    end
  end

  # A stand-in for a database client. It prints the SQL it is given and
  # what it would bind, and runs nothing.
  module DB
    def self.query(sql : String, *params) : Nil
      puts "DB.query: #{sql}"
      params.each { |p| puts "  bound: #{p.inspect}" }
    end
  end

  module Notes
    def self.sample : Store(Note)
      Store(Note).new.add(Note.new("todo", "water the plants"))
        .add(Note.new("idea", "a ping that answers in haiku"))
    end

    # UNSAFE: the title is pasted into the SQL text.
    def self.find(title : String)
      DB.query("SELECT body FROM notes WHERE title = '#{title}'") # DEMO sql found
    end

    # Safe: the title is a bound parameter.
    def self.find_param(title : String)
      DB.query("SELECT body FROM notes WHERE title = ?", title) # DEMO sql safe
    end

    # Safe, but the query flags it: `limit` is an Int32 and cannot carry
    # SQL, and a syntax-only query does not know types.
    def self.recent(limit : Int32)
      DB.query("SELECT title FROM notes ORDER BY id DESC LIMIT #{limit}") # DEMO sql false-positive
    end
  end
end
