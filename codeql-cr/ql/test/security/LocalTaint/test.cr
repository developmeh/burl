# Controls for security/LocalTaint.ql. Every sink in a method whose name
# starts with `found` must be a row of LocalTaint.expected, from each
# source the comments name, and none in a method whose name starts with
# `stopped` or `passed_over` may be. `missed` and `false_positive` hold
# what the query is known to get wrong.

# The planted path of plan 2459, slice 6: from ARGV to a shell through four
# assignments.
def found_shell
  host = ARGV[0]
  trimmed = host.strip
  target = "#{trimmed}.example.org"
  command = "ping -c 1 #{target}"
  system(command)
end

# The same path with the value quoted for the shell on the way.
def stopped_shell
  host = ARGV[0]
  trimmed = host.strip
  target = Process.quote("#{trimmed}.example.org")
  command = "ping -c 1 #{target}"
  system(command)
end

def found_sql(db, context)
  # From an HTTP request, through a branch and `+`.
  title = context.request.query_params["title"]
  wanted = title.empty? ? "untitled" : title
  where = "title = '" + wanted + "'"
  db.query_all("SELECT id FROM notes WHERE #{where}", as: Int64)
  # A statement held in a local is a sink as well, whatever it starts with.
  statement = "#{ENV["NOTES_QUERY"]} LIMIT 5"
  db.exec(statement)
end

def stopped_sql(db, context)
  # A number cannot carry text.
  page = context.request.query_params["page"].to_i
  offset = page * 20
  db.query_all("SELECT id FROM notes LIMIT 20 OFFSET #{offset}", as: Int64)
  # Neither can a value the code says is one.
  version = db.scalar("PRAGMA schema_version").as(Int64)
  db.exec("PRAGMA schema_version = #{version + 1}")
  # A bound parameter is not the statement.
  title = context.request.query_params["title"]
  db.query_all("SELECT id FROM notes WHERE title = ?", title, as: Int64)
end

def found_path(root : String, db)
  # From a database row, through a list and a block.
  names = db.query_all("SELECT name FROM attachments", as: String)
  names.each do |name|
    File.join(root, name)
  end
  # From STDIN, one piece of a pair.
  first, rest = gets.to_s.split(":")
  folder = first
  puts rest
  File.read("#{root}/#{folder}/index.txt")
end

def stopped_path(root : String, db)
  # A bare basename can still be "..": a row.
  name = db.query_one("SELECT name FROM attachments", as: String)
  File.join(root, File.basename(name))
  # Tested in this method.
  folder = gets.to_s
  raise ArgumentError.new("not a folder name") if folder.includes?("/")
  File.join(root, folder)
end

def found_replaced_late
  # The new value comes after the sink.
  command = "ls #{ARGV[0]}"
  system(command)
  command = "ls"
end

def found_before_replaced
  # What is read on the right of an assignment is the value from before it.
  command = ARGV[0]
  command = `#{command}`
end

def stopped_before_assigned
  # The same from the other side: the new value is not in its own right.
  command = "ls"
  command = "#{ARGV[0]}: #{`#{command}`}"
  puts command
end

def stopped_replaced
  # An assignment that always runs replaces the value before the sink.
  command = "ls #{ARGV[0]}"
  command = "ls"
  system(command)
end

def found_added
  # `+=` and `<<` add to what the local holds: they bring a value in, and
  # they do not take one out.
  command = "tar cf #{ARGV[0]}"
  command += " --verbose"
  system(command)
  listing = "ls"
  listing += " #{ENV["NOTES_DIR"]}"
  system(listing)
  script = String::Builder.new
  script << ENV["NOTES_HOOK"]
  system(script.to_s)
end

def found_in_proc
  # A proc's body reads the locals of the method around it, and an
  # assignment inside one does not always run.
  host = ARGV[0]
  reset = -> { host = "localhost" }
  ping = -> { system("ping #{host}") }
end

# Between the methods of this file: the value comes back from one, and
# goes into another through a parameter, by place and by name.
def notes_host
  return "localhost" unless ENV.has_key?("NOTES_HOST")
  ENV["NOTES_HOST"].strip
end

def first_argument
  return ARGV[0] unless ARGV.empty?
  "localhost"
end

def found_in_ping(host : String, count : Int32 = 1)
  system("ping -c #{count} #{host}")
end

def found_between_methods
  found_in_ping(notes_host)
  found_in_ping(count: 3, host: first_argument)
end

def found_through_a_call
  # A call is taken to give back what it was given.
  system(shorten(ARGV[0]))
  system(with_port(host: STDIN.read_line, port: 22))
end

def stopped_in_ping(host : String, label : String)
  puts label
  system("ping #{host}")
end

def stopped_between_methods(mailer)
  # A value handed over by name goes to the parameter of that name, and
  # `label` reaches no sink.
  stopped_in_ping(label: ARGV[0], host: "localhost")
  # A call on another object is not taken to reach the method here.
  mailer.stopped_in_ping(ARGV[1], "to the mailer")
  # With no receiver, `found_in_run` is not the one in the class Runner.
  found_in_run(ARGV[2])
end

def stopped_by_block(names : Array(String))
  # The block's own `name` hides the local of the same name.
  name = ARGV[0]
  names.each do |name|
    system("ls #{name}")
  end
end

def passed_over(db, root : String, name : String)
  # No source: a parameter is not one.
  system("ls #{name}")
  db.exec("DELETE FROM notes WHERE title = '#{name}'")
  File.join(root, name)
  # A source that reaches no sink.
  puts ARGV[0]
  # Without a shell, and after "--", an argument is handed over as it is.
  Process.run("git", ["clone", "--", ARGV[0]])
end

def false_positive(flag : Bool)
  # Replaced in both branches, which the query does not work out.
  command = "ls #{ARGV[0]}"
  if flag
    command = "ls"
  else
    command = "pwd"
  end
  system(command)
  # A call is taken to give back what it was given, whatever it does with it.
  system("sleep #{seconds_in(ARGV[1])}")
end

class Runner
  def found_in_run(command : String)
    system(command)
  end

  def start
    # A call on `self` reaches a method of the same class.
    self.found_in_run(ENV["NOTES_COMMAND"])
  end
end

def missed(runner : Runner)
  # Through an instance variable.
  @host = ARGV[0]
  system("ping #{@host}")
  # Into a method of another object: which `found_in_run` a call on
  # `runner` reaches is not known, so Runner's has no row from here.
  runner.found_in_run(ARGV[3])
end

# Outside any method the file is the scope.
branch = ENV["NOTES_BRANCH"]
system("git checkout #{branch}")

def quoted_table
  # A name from outside, quoted as an identifier: no row.
  table = ENV["NOTES_TABLE"]
  db.exec("DELETE FROM #{quote_identifier(table)}")
end

def mapped_names
  # A map gives back what its block gives: each name is quoted, so no row.
  checks = ENV["NOTES_TABLES"].split(",").map { |t| "PRAGMA foreign_key_check(#{quote_identifier(t)})" }
  checks.each { |check| db.query(check) }
  # The same map without the quoting: a row.
  raw = ENV["NOTES_TABLES"].split(",").map { |t| "PRAGMA foreign_key_check(#{t})" }
  raw.each { |check| db.query(check) }
end

def found_as_an_option
  # A whole argument without a shell, with no "--" before it, can be read
  # as an option.
  Process.run("git", ["clone", ARGV[0]])
end

def found_through_a_shell_with_a_list
  # With a shell, a list argument is a shell argument, not an option.
  Process.run("tar", ["xf", ARGV[1]], shell: true)
end

# What the operating system hands over: the files and URLs another program
# asked this one to open. `OpenQueue.take` is named in ext/names.model.yml.
# In a program this stands for, the handlers that fill the queue can be in
# a macro block, which the extractor does not read; the queue's reader is
# then the first place the value is seen.
module OpenQueue
  def self.take : Array(String)
    [] of String
  end
end

class Opener
  def open_entry(entry : String)
    system("xdg-open #{entry}")
  end
end

def found_from_open_queue
  OpenQueue.take.each { |entry| system("xdg-open #{entry}") }
end

def missed_open_queue(opener : Opener)
  # Into a method of another object: which `open_entry` a call on `opener`
  # reaches is not known, so Opener's has no row from here.
  OpenQueue.take.each { |entry| opener.open_entry(entry) }
end

NOTES_TABLES = {"live" => "notes", "old" => "archived_notes"}
NOTES_FILES  = {"index" => "index.md", "log" => "log.md"}

def stopped_by_a_table(db, root : String)
  # What a constant table of fixed text gives back is one of its values,
  # whatever the key is.
  db.exec("DELETE FROM #{NOTES_TABLES[ARGV[0]]}")
  File.read(File.join(root, NOTES_FILES[ARGV[1]]))
end

# Outside any method a block holds its own locals.
# A local the script wrote first is shared with a block: a row.
shared = ENV["NOTES_SHARED"]
3.times do
  system("echo #{shared}")
end

# A local first written in one block is not the next block's: a row in
# the first block, and none in the second, whose `own` is fixed text.
1.times do
  own = ENV["NOTES_OWN"]
  system("echo #{own}")
end
1.times do
  own = "fixed"
  system("echo #{own}")
end

# A write inside a block to a local the script wrote first is seen after
# the block, and does not replace what the script wrote: a row.
kept = "fixed"
1.times do
  kept = ENV["NOTES_KEPT"]
end
system("echo #{kept}")

# A block inside a block reads the outer block's local: a row.
1.times do
  outer = ENV["NOTES_OUTER"]
  1.times do
    system("echo #{outer}")
  end
end

# A write that always runs in a block replaces the value for the rest of
# that block: no row inside. The block may not run: a row after it.
again = ENV["NOTES_AGAIN"]
1.times do
  again = "fixed"
  system("echo #{again}")
end
system("echo #{again}")

# A block parameter with the name of a local of the script is the block's
# own: what is written to it inside is not read after the block. No row.
item = "fixed"
%w(a b).each do |item|
  item = ENV["NOTES_ITEM"]
end
system("echo #{item}")

# A method that gives back only fixed text, whatever it is given: no row.
# One of the same class that may give back what it was given: a row.
class Listing
  def passed_over_fixed_flag
    system("ls #{flag_named(ARGV[0])}")
  end

  def found_in_own_flag
    system("ls #{flag_or_own(ARGV[1])}")
  end

  private def flag_named(name : String) : String
    name == "long" ? "-l" : "-1"
  end

  private def flag_or_own(name : String) : String
    name == "long" ? "-l" : name
  end
end

# Stopped: a database value cast to a number. A cast is no call, so only
# the number stop holds it.
def stopped_path_cast(root : String, db)
  id = db.scalar("SELECT max(id) FROM notes").as(Int64)
  File.read(File.join(root, "#{id}.md"))
end

# Found: a fetch from a table of fixed text gives back the default when the
# key is missing, and the default is from outside.
FETCHED_COMMANDS = {"list" => "ls", "space" => "df"}

def found_hash_default
  system(FETCHED_COMMANDS.fetch(ARGV[0], ARGV[1]))
end

# Found: the method checks the name and gives back something else.
private def checked_name_suffix(name : String) : String
  raise "bad name" unless name.matches?(/\A[a-z]+\z/)
  ENV["EXPORT_SUFFIX"]
end

def found_beside_a_check(root : String)
  File.read(File.join(root, checked_name_suffix("notes")))
end

# Found: one slice is checked and another is used. A call with arguments is
# not the same value twice.
def found_other_slice(root : String)
  target = ENV["TARGET"]
  raise "no folders" if target.byte_slice(0, 1).includes?("/")
  File.read(File.join(root, target.byte_slice(1, 8)))
end

# Found: as above for a call with a block.
def found_other_block(root : String)
  wanted = ENV["WANTED"]
  raise "no folders" if wanted.try { |text| text[0, 1] }.includes?("/")
  File.read(File.join(root, wanted.try { |text| text[1..] }))
end
