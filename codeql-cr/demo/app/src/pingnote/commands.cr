# Two kinds of macro, each of which writes defs. The extractor reads
# source before macro expansion, so neither kind of def reaches the
# database.

# A top-level loop that writes log_info and log_warn.
{% for level in %w(info warn) %}
  def log_{{level.id}}(message : String) : Nil
    STDERR.puts "[{{level.id}}] #{message}"
  end
{% end %}

# A plain top-level def, for comparison: this one extracts.
def log_error(message : String) : Nil
  STDERR.puts "[error] #{message}"
end

module Pingnote
  COMMANDS = %w(ping ping-argv ping-quoted ping-twice read read-checked
    read-visible find find-param recent list hello echo)

  module Commands
    # Writes `cmd_<name>`, which runs `<program> ARG` through the shell.
    # UNSAFE, and invisible to the query: the interpolated system call
    # exists only after expansion.
    macro shell_command(name, program)
      def self.cmd_{{name.id}}(arg : String) : String
        system("{{program.id}} #{arg}") ? "ok" : "failed" # DEMO shell missed
      end
    end

    shell_command echo, echo

    def self.cmd_hello(arg : String) : String
      "hello, #{arg}"
    end

    def self.run(name : String, arg : String) : String
      name == "echo" ? cmd_echo(arg) : cmd_hello(arg)
    end
  end
end
