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
      def self.pairs(args : Array(String), stdout : IO, stderr : IO, usage : Proc(Int32)) : Int32
        return usage.call unless args.empty?
        waiting = service_pairs
        return say(stdout, "no pair request is waiting") if waiting.empty?
        waiting.each do |request|
          words = Identity::Words.for(request.asker) || request.asker
          stdout.puts "#{request.notebook}  #{request.id}  #{words}  #{request.asker}  " \
                      "#{request.asker_name}  #{request.address}  #{request.seconds_left}s left"
        end
        0
      end

      def self.accept(args : Array(String), identity : Identity::Store, stdout : IO, stderr : IO, usage : Proc(Int32)) : Int32
        return usage.call unless args.size == 1
        request = find!(args[0])
        home = request.home || raise Refused.new(
          "the router service reads no identity for #{request.path}, so it has no root to accept as; " \
          "set identity up for that file as the user the service runs as, then try again")
        notebook = request.notebook_id || raise Refused.new(
          "#{request.notebook} has no notebook id yet, so nothing can pair with it: open it once with this version of burl")
        mine = identity.for_file(request.path) || raise Refused.new(
          "you have no identity for #{request.path}, so your agent has nothing to sign with; " \
          "the service reads #{home} for it")
        unless mine.fingerprint == home
          raise Refused.new("the service reads #{home} as home's root for #{request.notebook}, " \
                            "and your key for it is #{mine.fingerprint}; run this as the user the service runs as")
        end
        half = identity.signer(mine).sign(Identity::Link.statement(notebook, home, request.asker))
        answer = Control::Client.new.call("accept", {"id" => request.id, "half" => Base64.strict_encode(half)})
        stdout.puts "accepted #{Identity::Words.for(request.asker) || request.asker} into #{answer["notebook"].as_s}"
        0
      rescue ex : Identity::SignRefused
        raise Refused.new(ex.message.to_s)
      end

      def self.refuse(args : Array(String), stdout : IO, stderr : IO, usage : Proc(Int32)) : Int32
        return usage.call unless args.size == 1
        request = find!(args[0])
        answer = Control::Client.new.call("refuse", {"id" => request.id})
        stdout.puts "refused #{Identity::Words.for(request.asker) || request.asker} for #{answer["notebook"].as_s}"
        0
      end

      # `remove-link NAME KEY` (plan 1629, ROUTER-8): through the running
      # service, which holds the notebook open, so there is no saved-list
      # fallback: a link is removed from a file only by the one that serves it.
      def self.remove_link(args : Array(String), stdout : IO, stderr : IO, usage : Proc(Int32)) : Int32
        return usage.call unless args.size == 2
        name, key = args
        answer = begin
          Control::Client.new.call("remove-link", {"name" => name, "key" => key})
        rescue Control::Down
          raise Refused.new("the router service is not running, and it is the one that holds #{name} open: start it first")
        end
        stdout.puts "removed #{answer["removed"].as_i} link row(s) for #{key} from #{answer["notebook"].as_s}"
        0
      end

      # `stop NOTEBOOK KEY` and `start NOTEBOOK KEY`.
      def self.stop(start : Bool, args : Array(String), stdout : IO, stderr : IO, usage : Proc(Int32)) : Int32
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

      # The one waiting request `text` names: its id, or the start of it.
      private def self.find!(text : String) : Pending
        matches = service_pairs.select(&.id.starts_with?(text))
        raise Refused.new("no pair request starting #{text.inspect} is waiting: it expired, or was answered") if matches.empty?
        raise Refused.new("#{text.inspect} starts more than one waiting request; give more of it") if matches.size > 1
        matches.first
      end
    end
  end
end
