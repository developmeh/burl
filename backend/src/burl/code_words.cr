module Burl
  # Every sentence `burl-backend code` and the sockets it asks can print
  # (N4 part D, REVIEW 2037 item 5). They are kept together because Paul
  # rules on them as one set.
  module CodeWords
    NOTHING_RUNNING = "no burl serve or router is running as you"
    SERVE_OTHER     = "this serve runs as another user"
    ROUTER_OTHER    = "this router runs as another user"
    ONLY_CODE       = "serve answers only code and show here"

    # One code: `code 482913  (18s)  /home/me/notes.burl` for a serve, or
    # `code 551204  (18s)  recipes` for one of the router's notebooks.
    def self.line(code : String, seconds_left : Int32, notebook : String) : String
      "code #{code}  (#{seconds_left}s)  #{notebook}"
    end

    # A router notebook whose code is not showing (plan 2583, PF1; REVIEW
    # 2558, f1-terminal-code-today-and-proposed): `recipes    no code showing`.
    # Given a `column`, the name is padded to it, so a list of names lines
    # up as the frame draws it: `dev-guide  no code showing` under
    # `recipes    no code showing`.
    def self.not_showing(notebook : String, column : Int32? = nil) : String
      return "#{notebook}    no code showing" unless column
      "#{notebook.ljust(column)}no code showing"
    end

    # Under the router's list, how to show a notebook's code (plan 2583, PF2).
    def self.show_hint(minutes : Int32) : String
      "burl-backend code <notebook> shows one for #{minutes} minutes"
    end

    # Under a code shown by name, the router's words for its key (plan 2583,
    # PF2): `words  expose . machine . warrior . list . water`.
    def self.words_line(words : String) : String
      "words  #{words}"
    end

    # A router notebook's code while it shows, with the whole minutes it
    # goes on showing, rounded up: `code 551204  (18s)  recipes  shows 5 min more`.
    def self.showing_line(code : String, seconds_left : Int32, notebook : String, showing_left : Int32) : String
      "#{line(code, seconds_left, notebook)}  shows #{(showing_left / 60.0).ceil.to_i} min more"
    end

    # A serve's notebook with no code showing, on its own line in serve's
    # output (REVIEW 2939).
    NO_CODE = "no code showing"

    # What serve says at its start where Enter shows a code, and where it
    # does not.
    def self.enter_hint(show_for : Time::Span) : String
      "#{NO_CODE}; press Enter to show one for #{show_for.total_minutes.to_i} minutes"
    end

    def self.ask_hint : String
      "#{NO_CODE}; run burl-backend code <notebook> to show one"
    end

    # Serve's log line for a showing started `how`. No digits.
    def self.shown_log(show_for : Time::Span, how : String) : String
      "burl-serve: a code shows for #{show_for.total_minutes.to_i} minutes, asked #{how}"
    end

    def self.no_serve_of(path : String) : String
      "no serve of #{path} is running as you"
    end

    def self.serve_no_hide(show_for : Time::Span) : String
      "a serve's code ends by itself after #{show_for.total_minutes.to_i} minutes"
    end

    def self.refused(reason : String) : String
      "refused: #{reason}"
    end
  end
end
