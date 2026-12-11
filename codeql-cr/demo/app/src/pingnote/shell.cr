module Pingnote
  # Four ways to run the same "ping".
  module Shell
    # UNSAFE: the host goes through /bin/sh as it was typed.
    def self.ping(host : String) : String
      buf = IO::Memory.new
      Process.run("echo pong #{host}", shell: true, output: buf) # DEMO shell found
      buf.to_s.chomp
    end

    # Safe: an argument array, and no shell.
    def self.ping_argv(host : String) : String
      buf = IO::Memory.new
      Process.run("echo", ["pong", host], output: buf) # DEMO shell safe
      buf.to_s.chomp
    end

    # Safe: through the shell, with the host quoted.
    def self.ping_quoted(host : String) : String
      `echo pong #{Process.quote(host)}`.chomp # DEMO shell safe
    end

    # UNSAFE, and the query misses it: the command is built one line
    # earlier, so the call's argument is a plain variable.
    def self.ping_twice(host : String) : Nil
      command = "echo pong #{host}; echo pong #{host}"
      system(command) # DEMO shell missed
    end
  end
end
