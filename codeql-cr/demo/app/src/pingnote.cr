# pingnote: keeps short notes and "pings" hosts (with echo, so it needs no
# network). A toy for the codeql-cr demo: several functions here are
# unsafe on purpose, and each planted case carries a "DEMO" comment that
# demo/run.sh reads to check the queries against.
require "./pingnote/store"
require "./pingnote/shell"
require "./pingnote/files"
require "./pingnote/commands"

module Pingnote
  def self.usage : String
    "usage: pingnote DIR COMMAND [ARG]\ncommands: #{COMMANDS.join(" ")}"
  end

  def self.main(argv : Array(String)) : Int32
    if argv.size < 2
      puts usage
      return 2
    end
    notes = Files.new(argv[0])
    command = argv[1]
    arg = argv[2]? || ""
    log_info("#{command} #{arg}")
    case command
    when "ping"          then puts Shell.ping(arg)
    when "ping-argv"     then puts Shell.ping_argv(arg)
    when "ping-quoted"   then puts Shell.ping_quoted(arg)
    when "ping-twice"    then Shell.ping_twice(arg)
    when "read"          then puts notes.read_note(arg)
    when "read-checked"  then puts notes.read_checked(arg)
    when "read-visible"  then puts notes.read_visible(arg)
    when "find"          then Notes.find(arg)
    when "find-param"    then Notes.find_param(arg)
    when "recent"        then Notes.recent(arg.to_i? || 5)
    when "list"          then Notes.sample.each { |n| puts "#{n.title}: #{n.body}" }
    when "hello", "echo" then puts Commands.run(command, arg)
    else
      puts usage
      return 2
    end
    0
  rescue ex : ArgumentError | File::Error
    log_warn(ex.message || "error")
    1
  end
end

exit Pingnote.main(ARGV)
