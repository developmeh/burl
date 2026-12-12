# The control for resolved_calls.cr: one small program with each thing the
# tool has to see, and control/EXPECTED.tsv with the facts it must print.
# It is type-checked and never run.

# A method named like a database's, on a class that is not one. Reading
# calls by name takes `store.exec(...)` for a database call. Resolved, it
# reaches this method.
class Store
  def exec(text : String) : Nil
  end
end

class Shelf
  LIMIT = 10
  TABLE = "notes"
  KINDS = %w(note task).join(", ")

  enum Order
    Newest
    Oldest
  end

  def initialize(@store : Store, @dir : String)
  end

  # Five pasted values, and each reads differently once it has a type:
  # text of a constant, a constant that is computed, a number, an enum and
  # a String.
  def find(name : String, count : Int32, order : Order) : Nil
    @store.exec("SELECT * FROM #{TABLE} WHERE kind IN (#{KINDS}) AND name = '#{name}' ORDER BY #{order} LIMIT #{count}, #{LIMIT}")
  end

  def path_of(name : String, page : Int32) : String
    File.join(@dir, name, "#{page}.txt")
  end

  # A method that yields is typed once for each call that passes a block.
  def each_page(& : Int32 ->) : Nil
    yield 1
    puts File.join(@dir, "pages")
  end
end

# A class with a subclass is called through its virtual type.
class Runner
  def start(command : String) : Nil
    Process.run(command, shell: true)
  end
end

class QuietRunner < Runner
  def start(command : String) : Nil
  end
end

# A default value that is a proc literal: the call inside is typed only in
# the copy of `initialize` made for a caller that leaves the argument out.
class Swapper
  def initialize(@name : String, @swap : Proc(String, Nil) = ->(path : String) { Process.exec(path) })
  end

  def go : Nil
    @swap.call(@name)
  end
end

# A call a macro writes has no place of its own in the source.
macro remove(name)
  File.delete(File.join("tmp", {{ name }}))
end

shelf = Shelf.new(Store.new, "notes")
shelf.find(ARGV[0], 3, Shelf::Order::Newest)
shelf.path_of(ARGV[0], 2)
shelf.each_page { |page| shelf.path_of("index", page) }
runner = ARGV.empty? ? Runner.new : QuietRunner.new
runner.start(ARGV[0])
Swapper.new(ARGV[0]).go
remove(ARGV[0])

# A string handed to a C function is wrapped in a call before it is passed.
lib LibNotes
  fun lookup(name : UInt8*) : UInt8*
end

LibNotes.lookup("NOTES_#{ARGV[0]}")
