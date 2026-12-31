module Burl
  # A question asked of the terminal itself, never of stdin, so a script or
  # an agent with no terminal cannot answer it.
  module Tty
    # One line typed after `prompt`, or nil when there is no terminal.
    def self.ask(prompt : String) : String?
      File.open("/dev/tty", "r+") do |tty|
        tty.print prompt
        tty.flush
        tty.gets
      end
    rescue File::Error | IO::Error
      nil
    end
  end
end
