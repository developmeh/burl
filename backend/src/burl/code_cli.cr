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
  # A notebook's code works only while it shows (plan 2583, PF1 and PF2;
  # REVIEW 2939 for a serve). With no name this lists the notebooks and
  # starts none. With a router notebook's name it shows that one's code, or
  # starts its span over; with a notebook's file it does the same at every
  # serve of that file. `--hide` ends a router notebook's.
  module CodeCLI
    def self.run(stdout : IO, stderr : IO, name : String? = nil, hide : Bool = false) : Int32
      if name
        return file(name, hide, stdout, stderr) if File.file?(name)
        return named(name, hide, stdout, stderr)
      end
      lines = [] of String
      refusals = [] of String
      router(lines, refusals)
      hinted = !lines.empty?
      silent = false
      Serve::CodeSocket.all.each do |path|
        answer = Serve::CodeSocket.ask(path)
        silent = true unless answer.code
        lines << serve_line(answer)
        answer.asked.try { |sentence| lines << sentence }
      rescue Serve::CodeSocket::Down
      rescue ex : Serve::CodeSocket::Refused
        refusals << CodeWords.refused(ex.message.to_s)
      end
      lines << CodeWords.show_hint(Serve::Gate::SHOW_FOR.total_minutes.to_i) if silent && !hinted
      lines.each { |line| stdout.puts line }
      refusals.each { |line| stderr.puts line }
      stderr.puts CodeWords::NOTHING_RUNNING if lines.empty? && refusals.empty?
      lines.empty? ? 1 : 0
    end

    private def self.serve_line(answer : Serve::CodeSocket::Answer) : String
      code = answer.code
      seconds_left = answer.seconds_left
      return CodeWords.not_showing(answer.notebook) unless code && seconds_left
      if showing_left = answer.showing_left
        CodeWords.showing_line(code, seconds_left, answer.notebook, showing_left)
      else
        CodeWords.line(code, seconds_left, answer.notebook)
      end
    end

    # `code notes.burl`: shows the code of every serve of that file.
    private def self.file(name : String, hide : Bool, stdout : IO, stderr : IO) : Int32
      if hide
        stderr.puts CodeWords.refused(CodeWords.serve_no_hide(Serve::Gate::SHOW_FOR))
        return 1
      end
      notebook = File.realpath(name)
      shown = 0
      refusals = [] of String
      Serve::CodeSocket.all.each do |path|
        next unless Serve::CodeSocket.ask(path).notebook == notebook
        answer = Serve::CodeSocket.ask(path, "show")
        stdout.puts serve_line(answer)
        answer.asked.try { |sentence| stdout.puts sentence }
        shown += 1
      rescue Serve::CodeSocket::Down
      rescue ex : Serve::CodeSocket::Refused
        refusals << CodeWords.refused(ex.message.to_s)
      end
      refusals.each { |line| stderr.puts line }
      stderr.puts CodeWords.no_serve_of(notebook) if shown == 0 && refusals.empty?
      shown == 0 ? 1 : 0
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
        state.asked.try { |sentence| lines << sentence }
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
      state.asked.try { |sentence| stdout.puts sentence }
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
