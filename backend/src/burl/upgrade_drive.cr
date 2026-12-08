require "./upgrade"

module Burl
  module Upgrade
    # The question every upgrade asks before it writes, read from the
    # terminal. Nil when there is none, as over `ssh host cmd`: then
    # nothing is written and the command says to use `--yes`. Settable so
    # a spec can answer it.
    class_property ask : Proc(String, String?) = ->(prompt : String) { Upgrade.read_tty(prompt) }

    def self.read_tty(prompt : String) : String?
      File.open("/dev/tty", "r+") do |tty|
        tty.print prompt
        tty.flush
        tty.gets
      end
    rescue File::Error | IO::Error
      nil
    end

    NO_TERMINAL = "no terminal to ask on, so nothing was changed; run it again with --yes to upgrade without asking"

    # One upgrade command, for `burl-backend upgrade` and `router upgrade`:
    # prints a line per notebook (`label`, then its path and formats),
    # reports each one it will not touch, asks once unless `yes`, then
    # applies `apply` to each older one and prints what happened.
    #
    # Returns the exit code: 0 when every older notebook was upgraded or
    # there was none, 1 when anything was skipped or refused (each named
    # on `stderr`).
    def self.drive(targets : Array({String, String}), yes : Bool, stdout : IO, stderr : IO,
                   & : String, String -> Outcome) : Int32
      plans = targets.map { |(label, path)| {label, path, plan(path)} }
      plans.each { |(label, path, each)| stdout.puts "#{label}  #{path}  #{each.formats}" }
      refused = false
      plans.each do |(label, path, each)|
        next if each.verdict.upgraded?
        outcome = Outcome.new(path, each.from, each.to, each.verdict, nil)
        next unless outcome.refused?
        stderr.puts outcome.sentence(label)
        refused = true
      end
      older = plans.select { |(_, _, each)| each.verdict.upgraded? }
      if older.empty?
        stdout.puts "nothing to upgrade"
        return refused ? 1 : 0
      end
      unless yes
        answer = ask.call("Upgrade #{older.size == 1 ? "it" : "these #{older.size}"}? [y/N] ")
        unless answer
          stderr.puts NO_TERMINAL
          return 1
        end
        unless {"y", "yes"}.includes?(answer.strip.downcase)
          stdout.puts "nothing was changed"
          return refused ? 1 : 0
        end
      end
      older.each do |(label, path, _)|
        outcome = yield label, path
        (outcome.refused? ? stderr : stdout).puts outcome.sentence(label)
        refused ||= outcome.refused?
      end
      refused ? 1 : 0
    end
  end
end
