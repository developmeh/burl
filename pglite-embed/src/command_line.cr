# Splitting a command line without a shell to split it.
#
# `initdb` and `postgres` both hand their `system`/`popen` replacement a
# single string — `"/pglite/bin/postgres" -V`, `locale -a` — and burl has to
# turn that back into an argument vector. There is no shell here and never
# will be, so this covers exactly what those two callers produce: double
# quotes, whitespace, and stopping at the first operator (PGlite's own parser
# discards everything from there too).
#
# Kept apart from `initdb.cr` because it is pure string handling with no WASM
# runtime behind it, which means it can be tested without one.
module PGlite
  module CommandLine
    def self.parse(line : String) : Array(String)
      words = [] of String
      current = String::Builder.new
      quoted = false
      started = false

      finish = -> do
        words << current.to_s if started
        current = String::Builder.new
        started = false
      end

      line.each_char do |character|
        case
        when quoted && character == '"'
          quoted = false
        when quoted
          current << character
          started = true
        when character == '"'
          # A quote starts a word even if what it encloses is empty, which is
          # how an empty argument survives.
          quoted = true
          started = true
        when character.whitespace?
          finish.call
        when character.in?('>', '<', '|')
          finish.call
          return words
        else
          current << character
          started = true
        end
      end
      finish.call
      words
    end
  end
end
