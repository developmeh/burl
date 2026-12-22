module Burl
  module Serve
    # What a host's log prints. A request's path and what else it names go
    # into the log as text, so a log line is always one line of printable
    # text, and of a bounded length.
    module LogLine
      # The most characters of a line, and of a request's path in it. No
      # route's own path comes near the second.
      MAX      = 1000
      MAX_PATH =  200

      # `text` with each control character as its escape, `\e` or `\n`, and
      # cut after `max` characters. A byte that is not UTF-8 is shown as
      # U+FFFD.
      def self.of(text : String, max : Int32 = MAX) : String
        kept = text.size > max ? "#{text[0, max]}..." : text
        String.build do |io|
          kept.each_char { |char| char.control? ? io << char.to_s.inspect_unquoted : io << char }
        end
      end

      def self.path(path : String) : String
        of(path, MAX_PATH)
      end
    end
  end
end
