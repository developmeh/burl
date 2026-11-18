module Burl
  module UI
    # The footer's words for a caret that landed where the view cannot
    # show it: a calendar, a matrix, a shown reference, a line drawn
    # nowhere (plan 1501's K1 and K2; burl-coordinator, 2026-11-18: "the
    # footer names the item"). Shared by Accel+] (`app_next_action.cr`)
    # and by TASKCARET's landings, through `App#announce_unseen_target`
    # in `app_unseen_target.cr`. It is raylib-free, so the wording is
    # specced headless.
    module UnseenTarget
      # How many characters of the item's words the footer shows.
      WORDS = 48

      # "line 7: call the printer": the line is 1-based, as Ctrl+G's `:n`
      # counts, and the words are cut to fit the footer.
      def self.named(line : Int32, words : String) : String
        words = words.strip
        words = "#{words[0, WORDS - 3]}..." if words.size > WORDS
        "line #{line + 1}: #{words}"
      end

      # "open item on line 7: call the printer", or, with a prefix, the
      # prefix's own words first: "wrapped to the first open item, line 1:
      # call the printer". `what` is the caller's noun ("open item",
      # "remark", "question").
      def self.message(what : String, line : Int32, words : String, prefix : String? = nil) : String
        prefix ? "#{prefix}, #{named(line, words)}" : "#{what} on #{named(line, words)}"
      end
    end
  end
end
