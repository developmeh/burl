module Muta
  module Runner
    # What a spec run or a build wrote, read as text: the JUnit files,
    # stdout.log and the build log. Every read of them goes through here.
    #
    # A mutant can make a spec print raw bytes, and Crystal's JUnit
    # formatter writes them as they are. Mutant 507 of the first
    # whole-tree run (2026-12-15) made the host answer with a whole SQLite
    # file, which a spec quoted in its error message. Every regex match
    # raises on a string that is not valid UTF-8, so each invalid byte
    # reads as U+FFFD. A killer's name then stays valid text in the
    # results file and in crash.txt.
    module SuiteText
      def self.read(path : String) : String
        text = File.read(path)
        text.valid_encoding? ? text : text.scrub
      end

      def self.lines(path : String) : Array(String)
        read(path).lines
      end
    end
  end
end
