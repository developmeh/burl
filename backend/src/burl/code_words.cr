module Burl
  # Every sentence `burl-backend code` and the sockets it asks can print
  # (N4 part D, REVIEW 2037 item 5). They are kept together because Paul
  # rules on them as one set.
  module CodeWords
    NOTHING_RUNNING = "no burl serve or router is running as you"
    SERVE_OTHER     = "this serve runs as another user"
    ROUTER_OTHER    = "this router runs as another user"
    ONLY_CODE       = "serve answers only code here"

    # One code: `code 482913  (18s)  /home/me/notes.burl` for a serve, or
    # `code 551204  (18s)  recipes` for one of the router's notebooks.
    def self.line(code : String, seconds_left : Int32, notebook : String) : String
      "code #{code}  (#{seconds_left}s)  #{notebook}"
    end

    # A router notebook whose code is not showing (plan 2583, PF1; REVIEW
    # 2558, f1-terminal-code-today-and-proposed): `recipes    no code showing`.
    def self.not_showing(notebook : String) : String
      "#{notebook}    no code showing"
    end

    # A router notebook's code while it shows, with the whole minutes it
    # goes on showing, rounded up: `code 551204  (18s)  recipes  shows 5 min more`.
    def self.showing_line(code : String, seconds_left : Int32, notebook : String, showing_left : Int32) : String
      "#{line(code, seconds_left, notebook)}  shows #{(showing_left / 60.0).ceil.to_i} min more"
    end

    def self.refused(reason : String) : String
      "refused: #{reason}"
    end
  end
end
