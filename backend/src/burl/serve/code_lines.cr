require "./gate"

module Burl
  module Serve
    # Where `serve` and the router may print their rotating codes (N4,
    # REVIEW 2026 item 5). A code admits a pair or a sign-in for the
    # 30-second step it is printed in. At a terminal, that is how a person
    # pairs. Under a system unit, stdout is the journal, which keeps every
    # line and which root and the systemd-journal group can read. So a code
    # line goes out only when stdout is a terminal, or when the person asked
    # for it with --print-code (for a pipe, tee or nohup file). Otherwise
    # one line at the start says where to get the code instead.
    module CodeLines
      OFF_TERMINAL = "codes are not printed here; run burl-backend code to see the current one"
      FLAG         = "print-code"

      def self.print?(stdout : IO, asked : Bool) : Bool
        asked || stdout.tty?
      end

      # What a running `serve` prints from its start until it is stopped:
      # the code every step where codes may be printed, and otherwise the
      # one line saying where to get it.
      def self.forever(gate : Gate, stdout : IO, asked : Bool) : Nil
        unless print?(stdout, asked)
          stdout.puts OFF_TERMINAL
          stdout.flush
          sleep
        end
        loop do
          stdout.puts "code #{gate.code}  (#{gate.seconds_remaining}s)"
          stdout.flush
          sleep gate.seconds_remaining.seconds
        end
      end

      # Every other flag takes a value, but Paul's ruling spells this one
      # bare, as `--print-code`. So the bare form is read as
      # `--print-code=true`, and `=true` and `=false` still work.
      def self.bare_flag(argv : Array(String)) : Array(String)
        argv.map { |argument| argument == "--#{FLAG}" ? "--#{FLAG}=true" : argument }
      end
    end
  end
end
