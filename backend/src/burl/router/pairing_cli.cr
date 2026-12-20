require "base64"
require "json"
require "sqlite3"
require "../identity"
require "../identity_link"
require "../identity_words"
require "../serve/stopped"
require "./settings"
require "./control"
require "./service"
require "./accept"
require "./revoke"
require "./sign_in_cli"

module Burl
  module Router
    # `burl-backend router pairs|accept|refuse|stop|start` (plan 1629,
    # ROUTER-3): pairing a phone with one notebook of a router from a
    # terminal, and Stop per notebook.
    #
    # **The service holds no key.** `accept` is the one verb that signs: it
    # reads the waiting request from the service, signs home's half with
    # the *caller's* own agent, and sends the half back, where the service
    # checks it against the root it reads for that notebook's file before
    # writing anything. So the caller must be the user the service reads
    # identity as (`identity.json` in the same config directory, plan 1629
    # D11); anyone else is refused here, in words, before the agent is
    # asked.
    #
    # `stop` and `start` write `stopped.json` directly, as `attach` writes
    # `router.json` with no service running: the service reads the file as
    # it changes, so a Stop takes effect on the next request.
    module PairingCLI
      # Each waiting request: a phone's, then a browser's sign-in (plan 2583, PF5), one line each.
      def self.pairs(args : Array(String), stdout : IO, stderr : IO, usage : Proc(Int32)) : Int32
        return usage.call unless args.empty?
        waiting = service_pairs
        browsers = service_sign_ins
        return say(stdout, "no pair request or browser's sign-in is waiting") if waiting.empty? && browsers.empty?
        waiting.each do |request|
          words = Identity::Words.for(request.asker) || request.asker
          stdout.puts "#{request.notebook}  #{request.id}  #{words}  #{request.asker}  " \
                      "#{request.asker_name}  #{request.address}  #{request.seconds_left}s left"
        end
        browsers.each { |request| stdout.puts SignInCLI.line(request) }
        0
      end

      # A phone's request is signed with your agent; a browser's sign-in is allowed, and signs nothing.
      # Then, when the notebook serves none, home's root's statement for this computer's key: its line follows.
      def self.accept(args : Array(String), identity : Identity::Store, stdout : IO, stderr : IO, usage : Proc(Int32)) : Int32
        return usage.call unless args.size == 1
        request = find!(args[0])
        return SignInCLI.allow(request, stdout) if request.is_a?(SignInRequest)
        accepted = Accept.run(request, identity)
        stdout.puts "accepted #{Identity::Words.for(request.asker) || request.asker} into #{accepted.notebook}"
        accepted.key_line.try { |line| stdout.puts line }
        0
      end

      # `sign-key [NAME]` (plan 2622, HK5b): home's root's statement for this
      # computer's key, signed with your agent, for NAME's root, or for every
      # root among the notebooks being served that your key is.
      def self.sign_key(args : Array(String), identity : Identity::Store, stdout : IO, stderr : IO, usage : Proc(Int32)) : Int32
        return usage.call unless args.size <= 1
        if name = args.first?
          stdout.puts Statement.run(name, identity).line
        else
          Statement.all(identity).each { |line| stdout.puts line }
        end
        0
      end

      def self.refuse(args : Array(String), stdout : IO, stderr : IO, usage : Proc(Int32)) : Int32
        return usage.call unless args.size == 1
        request = find!(args[0])
        return SignInCLI.reject(request, stdout) if request.is_a?(SignInRequest)
        answer = Control::Client.new.call("refuse", {"id" => request.id})
        stdout.puts "Pairing rejected: #{Identity::Words.for(request.asker) || request.asker} for #{answer["notebook"].as_s}"
        0
      end

      # `revoke-key NAME KEY` (plan 411, SLICE F4b, in place of plan 1629's
      # remove-link): through the running service, which holds the notebook
      # open, so there is no saved-list fallback: a key is ended in a file only
      # by the one that serves it. Signs with your own agent (`Revoke.run`).
      def self.revoke_key(args : Array(String), identity : Identity::Store, stdout : IO, stderr : IO, usage : Proc(Int32)) : Int32
        return usage.call unless args.size == 2
        name, key = args
        notebook = begin
          Revoke.run(name, key, identity)
        rescue Control::Down
          raise Refused.new("the router service is not running, and it is the one that holds #{name} open: start it first")
        end
        stdout.puts "ended #{key}'s key in #{notebook}"
        0
      end

      # `stop` alone stops the router service itself: the `stop` control
      # command the router window and the macOS helper send. With a
      # notebook and a key, `stop NOTEBOOK KEY` and `start NOTEBOOK KEY` are
      # one key's Stop. Any other count is a usage error that stops
      # nothing, so a mistyped `stop NOTEBOOK` cannot take the router down.
      def self.stop(start : Bool, args : Array(String), stdout : IO, stderr : IO, usage : Proc(Int32)) : Int32
        return stop_service(stdout) if !start && args.empty?
        return usage.call unless args.size == 2
        name, key = args
        notebook = Settings.new.find(name) || raise Refused.new("no notebook is attached as #{name.inspect}")
        id = notebook_id(notebook.path) || raise Refused.new(
          "#{name} has no notebook id, so a Stop cannot be kept for it: open it once with this version of burl")
        list = Serve::Stopped.new
        begin
          start ? list.start!(key, id) : list.stop!(key, id)
        rescue ex : Serve::Stopped::Unreadable
          raise Refused.new(ex.message.to_s)
        end
        stdout.puts start ? "started #{key} in #{name}" : "stopped #{key} in #{name}"
        0
      end

      private def self.stop_service(stdout : IO) : Int32
        begin
          Control::Client.new.call("stop")
        rescue Control::Down
          raise Refused.new("the router service is not running, so there is nothing to stop")
        end
        stdout.puts "stopping the router service; the notebooks stay attached"
        0
      end

      # The id a notebook has for links (ADR-0059), read without opening
      # it the way the router does, which migrates it. nil for a file with
      # none, or one this cannot read.
      def self.notebook_id(path : String) : String?
        DB.open("sqlite3://#{path}?mode=ro") do |db|
          db.query_one?("SELECT id FROM notebook_identity", as: String)
        end
      rescue DB::Error | SQLite3::Exception
        nil
      end

      private def self.say(stdout : IO, text : String) : Int32
        stdout.puts text
        0
      end

      private def self.service_pairs : Array(Pending)
        Array(Pending).from_json(Control::Client.new.call("pairs").to_json)
      rescue Control::Down
        raise Refused.new("the router service is not running, and pair requests wait in the service: start it first")
      end

      private def self.service_sign_ins : Array(SignInRequest)
        SignInCLI.waiting
      rescue Control::Down
        raise Refused.new("the router service is not running, and pair requests wait in the service: start it first")
      end

      # The one waiting request `text` names, a phone's or a browser's: its id, or the start of it.
      private def self.find!(text : String) : SignInCLI::Waiting
        SignInCLI.pick(text, service_pairs, service_sign_ins)
      end
    end
  end
end
