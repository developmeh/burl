require "./build_version"
require "./version"
require "./terminal_text"

module Burl
  # Swapping a stale process for the build its launch path now points at
  # (#563, Paul's ruling 2026-09-24).
  #
  # ## The problem this is for
  #
  # An MCP server is started once by a client and lives for days. It
  # pins the store path it was launched from, so after
  # `nix profile upgrade` the *symlink* somebody launched it through
  # points at a new build while the running process is still the old
  # one. That is not a nuisance: an older build opening a newer notebook
  # used to rewrite the whole live tree backwards into its own
  # serialisation, and an older build is by definition the one that
  # cannot be taught otherwise.
  #
  # So when such a process meets a file it must not touch, and the path
  # it was launched through has since become a *different* build, it
  # hands the process over to that build.
  #
  # ## `argv[0]`, never `/proc/self/exe`
  #
  # This is the whole trick and it is easy to get backwards.
  # `Process.executable_path` resolves `/proc/self/exe`, which is the
  # store path of the binary **now running** -- it can only ever point
  # at itself, so a comparison against it is always equal and the swap
  # never happens. `argv[0]` is the path the launcher *typed*, which for
  # a profile install is `~/.nix-profile/bin/burl-mcp`: a symlink whose
  # target moves on upgrade. Resolving that is how a process discovers
  # it has been superseded.
  #
  # Measured on this machine while chasing #563: the profile symlink
  # resolved to `burl-mcp-1.53.0` while the current build was 1.55.0,
  # and three such processes had been running for days.
  #
  # ## Why this cannot loop
  #
  # Only a strictly newer release is handed to, never a dev build and
  # never from one (`BuildVersion.newer?`), so every exec moves the version
  # up and a chain of them ends, even with a symlink flipping underneath.
  # A dev build can carry a format no release writes, and handing it a real
  # notebook migrates the file one way (the 2026-11-18 incident in
  # CLAUDE.md). The same rule governs a swap mid-session (`MCP::Swap`).
  module Relaunch
    # The build `argv[0]` resolves to, when that is a *different* program
    # from the one running and a newer release than `running_version` --
    # otherwise nil.
    #
    # Nil for every ordinary launch, which is the common case and costs
    # one `realpath`. Only a different path is asked its version, which
    # runs it once with `--version`.
    def self.superseding_build(running_version : String = VERSION,
                               prober : Proc(String, String?) = ->(path : String) { BuildVersion.of_binary(path) }) : String?
      launched = launch_path || return nil
      running = begin
        Process.executable_path
      rescue
        nil
      end
      return nil unless running
      return nil if launched == running
      version = prober.call(launched) || return nil
      BuildVersion.newer?(version, running_version) ? launched : nil
    end

    # `argv[0]`, resolved through symlinks, or nil when it names nothing
    # this process can find.
    #
    # A bare name -- `burl-mcp`, found on `PATH` by the launcher -- is
    # searched for the same way, because that is exactly how a profile
    # install is normally started and it is the case the swap exists
    # for.
    def self.launch_path : String?
      argv0 = PROGRAM_NAME
      return nil if argv0.empty?
      candidate =
        if argv0.includes?(File::SEPARATOR)
          argv0
        else
          Process.find_executable(argv0)
        end
      return nil unless candidate
      begin
        File.realpath(candidate)
      rescue
        nil
      end
    end

    # Replaces this process with `path`, passing `args` through.
    #
    # **Nothing may be written to stdout on the way**, here or in any
    # caller: for `burl-mcp` stdout is the JSON-RPC stream, and a byte
    # of prose in it corrupts the session the swap exists to preserve.
    # Stderr is where a client is willing to see anything at all.
    #
    # Never returns when it succeeds. When the exec fails -- the file
    # went away between the `realpath` and here, or is not executable --
    # it says so and returns, so the caller can carry on as the build it
    # already is rather than dying of the repair.
    def self.exec!(path : String, args : Array(String)) : Nil
      TerminalText::ERROR.puts "burl: handing this session over to #{path}, which is what " \
                               "this process was launched through and is now a newer build."
      Process.exec(path, args)
    rescue exception
      TerminalText::ERROR.puts "burl: could not hand over to #{path} (#{exception.class}); " \
                               "carrying on as this build."
    end
  end
end
