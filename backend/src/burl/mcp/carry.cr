require "json"
require "base64"
require "random/secure"
require "../terminal_text"
require "./recipe_runs"

module Burl
  module MCP
    # The session state a burl-mcp hands to the newer build it execs
    # (MCPSELFUPGRADE, plan 284; design note 2461 lists what is carried and
    # why the rest is not). Written as JSON to a 0600 file named by
    # `BURL_MCP_CARRY`: one environment variable is capped at 128 KiB on
    # Linux, and a pending `set_body` request can be bigger.
    struct Carry
      include JSON::Serializable

      ENV_VAR = "BURL_MCP_CARRY"
      # Bumped when a field changes meaning. A successor refuses a format it
      # does not know and starts as if launched fresh.
      FORMAT = 1

      struct Ask
        include JSON::Serializable

        getter note_id : Int64
        getter stable_id : String
        getter heading : String?
        getter answers : Array(String)?

        def initialize(@note_id, @stable_id, @heading = nil, @answers = nil)
        end
      end

      getter format : Int32 = FORMAT
      getter from_version : String
      # `launch_path` or `newer_file`.
      getter trigger : String
      getter client_name : String?
      getter protocol_version : String?
      getter asks : Array(Ask)
      # The old process saved since its last compaction, so the successor
      # owes one.
      getter compaction_owed : Bool
      # SHA-256 of the tool table the client last listed, nil when it never
      # listed one.
      getter tools_digest : String?
      # Client input read and not handled: the request that prompted the
      # swap, when it is to be answered by the successor, and whatever came
      # after it. Base64.
      getter pending : String

      # The sent runs that can still be taken back.
      getter runs : Array(RecipeRuns::Kept) = [] of RecipeRuns::Kept

      # The ids of the subscriptions that want to hear of new tools.
      getter listens : Array(JSON::Any) = [] of JSON::Any

      def initialize(@from_version, @trigger, @client_name, @protocol_version, @asks,
                     @compaction_owed, @tools_digest, pending : Bytes,
                     @runs = [] of RecipeRuns::Kept, @listens = [] of JSON::Any)
        @pending = Base64.strict_encode(pending)
      end

      def pending_bytes : Bytes
        Base64.decode(@pending)
      end

      # Writes the carry where only this account can read it, and returns
      # the path. `$XDG_RUNTIME_DIR` is per-user and cleared at logout,
      # which also clears a file a successor died before reading.
      def write : String
        dir = ENV["XDG_RUNTIME_DIR"]?.presence.try { |d| Dir.exists?(d) ? d : nil } || Dir.tempdir
        path = File.join(dir, "burl-mcp-carry-#{Process.pid}-#{Random::Secure.hex(8)}.json")
        File.open(path, "w", perm: File::Permissions.new(0o600)) { |f| to_json(f) }
        path
      end

      # The carry named by `BURL_MCP_CARRY`, read once: the file is deleted
      # and the variable unset, so a later exec cannot read it again. Nil
      # when there is none, or when it is not this account's, not this
      # format, or unreadable; that reason goes to `log`.
      def self.take(log : IO = TerminalText::ERROR) : Carry?
        path = ENV.delete(ENV_VAR) || return nil
        begin
          info = File.info(path)
          unless info.owner_id == LibC.getuid.to_s
            log.puts "burl-mcp: carry #{path} is not this account's; starting fresh"
            return nil
          end
          carry = Carry.from_json(File.read(path))
          if carry.format != FORMAT
            log.puts "burl-mcp: carry #{path} is format #{carry.format}, this build reads #{FORMAT}; starting fresh"
            return nil
          end
          carry
        rescue ex : File::Error | JSON::ParseException | JSON::SerializableError
          log.puts "burl-mcp: carry #{path} could not be read (#{ex.class}: #{ex.message}); starting fresh"
          nil
        ensure
          File.delete?(path)
        end
      end
    end
  end
end
