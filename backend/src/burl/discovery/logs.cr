module Burl
  module Discovery
    # One line to the includer's `@log`, when it was given one.
    module Logs
      private def log(line : String) : Nil
        io = @log
        return unless io
        io.puts("burl-discovery: #{line}")
        io.flush
      end
    end
  end
end
