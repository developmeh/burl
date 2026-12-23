require "./gate"
require "./code_socket"
require "../code_words"

module Burl
  module Serve
    # Where `serve` and the router may print their rotating codes (N4,
    # REVIEW 2026 item 5). A code admits a pair or a sign-in for the
    # 30-second step it is printed in. At a terminal, that is how a person
    # pairs. Under a system unit, stdout is the journal, which keeps every
    # line and which root and the systemd-journal group can read. So a code
    # line goes out only when stdout is a terminal, or when the person asked
    # for it with --print-code (for a pipe, tee or nohup file). Otherwise
    # one line at the start says where to get the code instead. `serve` has
    # a code only while one was asked for (REVIEW 2939).
    module CodeLines
      OFF_TERMINAL       = "codes are not printed here; run burl-backend code to see the current one"
      SERVE_OFF_TERMINAL = "codes are not printed here; run burl-backend code <notebook> to show one"
      FLAG               = "print-code"

      # How often a printing `serve` looks for a showing that started or ended.
      TICK = 200.milliseconds

      def self.print?(stdout : IO, asked : Bool) : Bool
        asked || stdout.tty?
      end

      # What a running `serve` does from its start until it is stopped. Where
      # codes may be printed, it says how to show one, prints the code every
      # step while one shows and says when none does; where they may not, one
      # line says where to get one. Enter at a terminal shows one, only where
      # codes are printed.
      def self.forever(gate : Gate, stdout : IO, asked : Bool, input : IO = STDIN, log : IO? = nil) : Nil
        unless print?(stdout, asked)
          stdout.puts SERVE_OFF_TERMINAL
          stdout.flush
          sleep
        end
        typed = input.tty?
        stdout.puts typed ? CodeWords.enter_hint(gate.show_for) : CodeWords.ask_hint
        stdout.flush
        spawn(name: "serve-code-enter") { read_enters(gate, input, log) } if typed
        print_while_shown(gate, stdout)
      end

      private def self.print_while_shown(gate : Gate, stdout : IO) : Nil
        printed = nil.as(String?)
        loop do
          if gate.showing?
            code = gate.code
            if code != printed
              stdout.puts "code #{code}  (#{gate.seconds_remaining}s)"
              stdout.flush
              printed = code
            end
          elsif printed
            stdout.puts CodeWords::NO_CODE
            stdout.flush
            printed = nil
          end
          sleep TICK
        end
      end

      # Each line typed is one Enter. Its text is read in bounded pieces and
      # dropped: never echoed by serve, logged or kept.
      private def self.read_enters(gate : Gate, input : IO, log : IO?) : Nil
        # A serve sent to the background would be stopped by reading its
        # terminal; ignored, the read fails instead and is tried again. The
        # whole process ignores it, and `serve` starts no other program that
        # would inherit that.
        Signal::TTIN.ignore
        loop do
          begin
            piece = input.gets(CodeSocket::MAX_LINE) || return
            until piece.ends_with?('\n')
              piece = input.gets(CodeSocket::MAX_LINE) || break
            end
          rescue IO::Error
            sleep 1.second
            next
          end
          gate.show!
          log.try(&.puts(CodeWords.shown_log(gate.show_for, "at the terminal")))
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
