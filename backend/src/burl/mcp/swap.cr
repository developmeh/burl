require "../build_version"
require "../relaunch"
require "../trace"
require "./carry"
require "./protocol"
require "./tools"
require "./idle_compactor"
require "../terminal_text"

module Burl
  module MCP
    # Hands a running session to a newer installed burl-mcp, between
    # requests, by exec in place, so the client keeps its pipes and its
    # pid and notices nothing (MCPSELFUPGRADE, plan 284; design note 2461).
    #
    # Two triggers, both ruled by Paul on 2026-12-10 ("both"):
    #
    # - **`launch_path`**: the command this process was started through
    #   (`~/.nix-profile/bin/burl-mcp`, or `burl-mcp` on PATH) now resolves
    #   to a newer build. Asked on every request; it costs one `realpath`
    #   while the path is unchanged.
    # - **`newer_file`**: the notebook moved past this build, and the launch
    #   path or `burl-mcp` on PATH is a newer build. Asked before a request
    #   once `data_version` moves, and when a call is refused as newer.
    #
    # Only to a strictly newer build, and never onto or from a dev build
    # (`BuildVersion.newer?`), so a chain of swaps always ends.
    #
    # Every decision that finds a candidate emits one `burl.mcp.swap` span:
    # the trigger, the outcome, both versions and what was carried. A
    # request whose launch path is unchanged records nothing.
    class Swap
      alias Resolver = Proc(String?)
      alias Prober = Proc(String, String?)
      alias Execer = Proc(String, Array(String), Nil)

      record Candidate, path : String, version : String

      LAUNCH_PATH = "launch_path"
      NEWER_FILE  = "newer_file"

      # `args` is what the successor is started with: this process's own
      # arguments, with the notebook and attach roots already absolute.
      def initialize(@running_version : String, @args : Array(String), @protocol : Protocol,
                     @tools : Tools, @db : Database, @compactor : IdleCompactor? = nil,
                     @launch_path : Resolver = -> { Relaunch.launch_path },
                     @path_lookup : Resolver = -> { Swap.on_path },
                     @running_path : Resolver = -> { Swap.running_path },
                     @prober : Prober = ->(path : String) { BuildVersion.of_binary(path) },
                     @execer : Execer = ->(path : String, args : Array(String)) { Process.exec(path, args); nil },
                     @flush : Proc(Nil) = -> { },
                     @log : IO = TerminalText::ERROR)
        @versions = {} of String => String?
        @last_launch = @launch_path.call
        @seen_data_version = nil.as(Int64?)
        @tools.no_newer_build = -> { no_newer_sentence }
      end

      # `burl-mcp` as a bare launch would find it: the first on PATH,
      # resolved through symlinks. Only the first counts, as it does for the
      # launch, so a dev build first on PATH hides a release behind it.
      def self.on_path : String?
        found = Process.find_executable("burl-mcp") || return nil
        File.realpath(found)
      rescue File::Error
        nil
      end

      def self.running_path : String?
        Process.executable_path
      rescue
        nil
      end

      # Which build should answer `line`, read and not yet handled: a newer
      # one by either trigger, or nil for this one.
      def before_request : {Candidate, String}?
        if candidate = launch_candidate
          return {candidate, LAUNCH_PATH}
        end
        if file_moved_past? && (candidate = decide(NEWER_FILE, candidates))
          return {candidate, NEWER_FILE}
        end
        nil
      end

      # Trigger 1: a newer build behind the launch path. Decided once per
      # path the launch command resolves to; an unchanged path costs the
      # `realpath` and nothing else.
      def launch_candidate : Candidate?
        launched = @launch_path.call || return nil
        return nil if launched == @last_launch
        @last_launch = launched
        return nil if launched == @running_path.call
        decide(LAUNCH_PATH, [launched])
      end

      # Trigger 2's candidates: the launch path, then `burl-mcp` on PATH,
      # leaving out the build that is running.
      def candidates : Array(String)
        running = @running_path.call
        looked_at.reject { |p| p == running }
      end

      # The launch path, then `burl-mcp` on PATH, each once.
      private def looked_at : Array(String)
        [@launch_path.call, @path_lookup.call].compact.uniq!
      end

      # Trigger 2 asked directly: a newer build for a notebook this one can
      # no longer write. Called when a call was refused as newer.
      def file_candidate : Candidate?
        decide(NEWER_FILE, candidates)
      end

      # Has another process moved the notebook's format past this build?
      # Read only when `data_version` moved, so a quiet notebook costs one
      # PRAGMA per request.
      def file_moved_past? : Bool
        version = @db.data_version
        return false if version == @seen_data_version
        @seen_data_version = version
        @db.db.scalar("PRAGMA user_version").as(Int64) > Migrate::CURRENT_VERSION
      rescue SQLite3::Exception
        false
      end

      # The sentence a refusal ends with when no newer build is installed,
      # or nil when one is.
      def no_newer_sentence : String?
        return nil if decide(NEWER_FILE, candidates)
        running = @running_path.call
        looked = looked_at.map do |p|
          p == running ? "#{p} (#{@running_version}, this build)" : "#{p} (#{version_of(p) || "no version"})"
        end
        "No newer burl-mcp was found to take over (looked at: " \
        "#{looked.empty? ? "nothing on the launch path or PATH" : looked.join(", ")})."
      end

      # The newest of `paths` that `BuildVersion.newer?` allows, or nil.
      # Emits a span when it finds none among paths it did look at.
      private def decide(trigger : String, paths : Array(String)) : Candidate?
        best = nil.as(Candidate?)
        refusals = [] of String
        paths.each do |path|
          version = version_of(path)
          unless version
            refusals << "#{path}: no_version"
            next
          end
          if refusal = BuildVersion.refusal(version, @running_version)
            refusals << "#{path}: #{refusal} #{version}"
            next
          end
          parsed = BuildVersion.parse(version).not_nil!
          if best.nil? || parsed > BuildVersion.parse(best.version).not_nil!
            best = Candidate.new(path, version)
          end
        end
        unless best
          outcome = paths.empty? ? "none_found" : "not_newer"
          span(trigger, outcome) do |attrs|
            attrs["burl.mcp.swap.looked_at"] = refusals.join("; ")
          end
        end
        best
      end

      private def version_of(path : String) : String?
        @versions.fetch(path) { @versions[path] = @prober.call(path) }
      end

      # Hands the session to `candidate`. Never returns when the exec
      # succeeds. When it fails, says why on stderr and returns, and this
      # build answers the request itself: the notebook was saved and left
      # open, so there is nothing to reopen.
      #
      # `pending` is the client input the successor handles before it reads
      # stdin: the request that prompted the swap when the successor is to
      # answer it, and whatever was read after it.
      def swap!(candidate : Candidate, trigger : String, pending : Bytes) : Nil
        started = Time.instant
        begin
          @db.save
        rescue ex : SQLite3::Exception
          # The rows are committed; a save that cannot checkpoint leaves them
          # in the WAL, which the successor opens and reads as its own.
          @log.puts "burl-mcp: saving before the handover: #{ex.message}; handing over anyway"
        end
        asks = @tools.announcer.carried
        owed = @compactor.try(&.owed?) || false
        carry = Carry.new(@running_version, trigger, @protocol.client_name, @protocol.negotiated_version,
          asks, owed, @protocol.listed_digest, pending, @tools.recipe_runs.all, @protocol.listens)
        path = carry.write
        ENV[Carry::ENV_VAR] = path
        span(trigger, "swapped") do |attrs|
          attrs["burl.mcp.swap.to.version"] = candidate.version
          attrs["burl.mcp.swap.to.path"] = candidate.path
          attrs["burl.mcp.swap.carried.asks"] = asks.size
          attrs["burl.mcp.swap.carried.pending_bytes"] = pending.size
          attrs["burl.mcp.swap.carried.client"] = !@protocol.client_name.nil?
          attrs["burl.mcp.swap.carried.listed"] = !@protocol.listed_digest.nil?
          attrs["burl.mcp.swap.carried.compaction_owed"] = owed
          attrs["burl.mcp.swap.decision_ms"] = (Time.instant - started).total_milliseconds
        end
        @flush.call
        @log.puts "burl-mcp: handing this session to #{candidate.path} (#{candidate.version}), " \
                  "newer than this build (#{@running_version}); trigger: #{trigger}"
        @log.flush
        STDOUT.flush
        @tools.announcer.quiet { @execer.call(candidate.path, @args) }
      rescue ex : RuntimeError | IO::Error
        # What a failed `Process.exec` raises (a missing or non-executable
        # file is a `File::Error`, an `IO::Error`), and what writing the
        # carry raises. Anything else is a bug, and is not answered as a
        # failed handover.
        ENV.delete(Carry::ENV_VAR)
        path.try { |p| File.delete?(p) }
        @log.puts "burl-mcp: could not hand over to #{candidate.path} (#{ex.class}: #{ex.message}); " \
                  "carrying on as #{@running_version}"
        span(trigger, "exec_failed") do |attrs|
          attrs["burl.mcp.swap.to.version"] = candidate.version
          attrs["burl.mcp.swap.to.path"] = candidate.path
          attrs["burl.mcp.swap.error"] = ex.class.name
        end
      end

      private def span(trigger : String, outcome : String, & : Burl::OTel::Attributes ->) : Nil
        Burl::Trace.tracer.span("burl.mcp.swap") do |s|
          s.attributes["burl.mcp.swap.trigger"] = trigger
          s.attributes["burl.mcp.swap.outcome"] = outcome
          s.attributes["burl.mcp.swap.from.version"] = @running_version
          @running_path.call.try { |p| s.attributes["burl.mcp.swap.from.path"] = p }
          yield s.attributes
        end
      end
    end
  end
end
