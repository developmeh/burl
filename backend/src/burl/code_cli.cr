require "./code_words"
require "./serve"
require "./router"

module Burl
  # `burl-backend code` (N4 part D, REVIEW 2037): the current code of every
  # router notebook and every serve running as this user, asked over their
  # sockets. Off a terminal serve and the router print no codes, so this is
  # how one under a unit is paired from. The router's lines come first, then
  # each serve in port order. A socket nobody answers at is skipped: it is
  # what a server killed without closing leaves.
  module CodeCLI
    def self.run(stdout : IO, stderr : IO) : Int32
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

    # One line per notebook the router is serving; a paused one has no code.
    private def self.router(lines : Array(String), refusals : Array(String)) : Nil
      client = Router::Control::Client.new(Router::SocketPath.default)
      client.call("list").as_a.each do |row|
        next unless row["state"]?.try(&.as_s?) == "serving"
        name = row["name"].as_s
        answer = client.call("code", {"name" => name})
        lines << CodeWords.line(answer["code"].as_s, answer["seconds_left"].as_i, name)
      end
    rescue Router::Control::Down | Router::Control::Slow
    rescue ex : Router::Refused
      refusals << CodeWords.refused(ex.message.to_s)
    end
  end
end
