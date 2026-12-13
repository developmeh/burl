require "./code_words"
require "./serve"
require "./router"

module Burl
  # `burl-backend code` (N4 part D, REVIEW 2037): the codes of the router's
  # notebooks and of every serve running as this user, asked over their
  # sockets. Off a terminal serve and the router print no codes, so this is
  # how one under a unit is paired from. The router's lines come first, then
  # each serve in port order. A socket nobody answers at is skipped: it is
  # what a server killed without closing leaves.
  #
  # A router notebook's code works only while it shows (plan 2583, PF1 and
  # PF2). With no name this lists the router's notebooks and starts none:
  # it asks `code-state`, never `show-code`. With a name it shows that
  # notebook's code, or starts its span over, and prints the router's words
  # under it; with `--hide` it ends it. A serve's own line is unchanged.
  module CodeCLI
    def self.run(stdout : IO, stderr : IO, name : String? = nil, hide : Bool = false) : Int32
      return named(name, hide, stdout, stderr) if name
      lines = [] of String
      refusals = [] of String
      router(lines, refusals)
      Serve::CodeSocket.all.each do |path|
        code, left, notebook = Serve::CodeSocket.ask(path)
        lines << CodeWords.line(code, left, notebook)
      rescue Serve::CodeSocket::Down
      rescue ex : Serve::CodeSocket::Refused
        refusals << CodeWords.refused(ex.message.to_s)
      end
      lines.each { |line| stdout.puts line }
      refusals.each { |line| stderr.puts line }
      stderr.puts CodeWords::NOTHING_RUNNING if lines.empty? && refusals.empty?
      lines.empty? ? 1 : 0
    end

    # One line per notebook the router is serving, from what it says without
    # starting anything, then how to show one; a paused notebook has no code.
    private def self.router(lines : Array(String), refusals : Array(String)) : Nil
      client = Router::Control::Client.new(Router::SocketPath.default)
      names = serving(client)
      return if names.empty?
      column = column_for(names)
      names.each do |notebook|
        state = Router::CodeState.from_json(client.call("code-state", {"name" => notebook}).to_json)
        lines << line_for(notebook, state, column)
      end
      lines << CodeWords.show_hint(Serve::Gate::SHOW_FOR.total_minutes.to_i)
    rescue Router::Control::Down | Router::Control::Slow
    rescue ex : Router::Refused
      refusals << CodeWords.refused(ex.message.to_s)
    end

    # `code NAME` shows NAME's code and `code NAME --hide` ends it.
    private def self.named(name : String, hide : Bool, stdout : IO, stderr : IO) : Int32
      client = Router::Control::Client.new(Router::SocketPath.default)
      column = column_for(serving(client) | [name])
      state = Router::CodeState.from_json(client.call(hide ? "hide-code" : "show-code", {"name" => name}).to_json)
      stdout.puts line_for(name, state, column)
      if state.showing && (words = state.home.try { |home| Identity::Words.for(home) })
        stdout.puts CodeWords.words_line(words)
      end
      0
    rescue Router::Control::Down | Router::Control::Slow
      stderr.puts CodeWords::NOTHING_RUNNING
      1
    rescue ex : Router::Refused
      stderr.puts CodeWords.refused(ex.message.to_s)
      1
    end

    private def self.serving(client : Router::Control::Client) : Array(String)
      client.call("list").as_a.compact_map do |row|
        row["name"].as_s if row["state"]?.try(&.as_s?) == "serving"
      end
    end

    # Names are padded to the longest, plus two spaces, so the words after
    # them line up down the list.
    private def self.column_for(names : Array(String)) : Int32
      names.max_of(&.size) + 2
    end

    private def self.line_for(notebook : String, state : Router::CodeState, column : Int32) : String
      code = state.code
      seconds_left = state.seconds_left
      showing_left = state.showing_left
      return CodeWords.not_showing(notebook, column) unless state.showing && code && seconds_left && showing_left
      CodeWords.showing_line(code, seconds_left, notebook, showing_left)
    end
  end
end
