require "system/user"
require "./terminal_text"

module Burl
  # Where burl's per-user files live, for every base directory it uses
  # (ticket #94).
  #
  # Before this, eight call sites across `backend/` and `ui/` each
  # answered the question for themselves, in two different spellings of
  # one idiom -- `ENV["XDG_CONFIG_HOME"]?.presence || ...` in `ui/`, and
  # a three-line `base = nil if base.try(&.empty?)` version in
  # `backend/`. They agreed, which is exactly why it was worth fixing
  # now: `Burl::UI::Platform`'s own header makes the argument for the
  # launcher half, that a *second* place making a platform decision is
  # how one decision becomes two habits that can disagree, and this is
  # that argument at five call sites for `XDG_CONFIG_HOME` alone.
  #
  # ## Why this is in the backend and not in `Burl::UI::Platform`
  #
  # The seam #94 describes is a UI module, and half its callers cannot
  # reach it. `ui/shard.yml` depends on `burl-backend`; `backend/`
  # depends on neither `ui/` nor raylib, and must not -- so a
  # `Platform.config_dir` in `ui/` could never have served
  # `Burl::DeviceId.path`, which is one of the two call sites the ticket
  # itself names. `Burl::UI::Platform` forwards to this module for the
  # UI's benefit; the decision is here, once.
  #
  # ## `XDG_*` is honoured on every platform. Only the fallback branches
  #
  # **This is a correctness rule, not a convention.** Every spec suite
  # and every render scenario sandboxes itself by setting
  # `XDG_CONFIG_HOME` (and the `BURL_UI_*` overrides beside it), which is
  # the only thing standing between a check and somebody's real
  # `~/.config/burl`. A platform branch that stopped consulting the
  # variable -- the obvious shape, `{% if flag?(:darwin) %} Library/...
  # {% else %} ENV[...] {% end %}` -- would silently start writing a
  # developer's home directory during `nix flake check`, **and the check
  # would still pass.** So the environment is read first, on every
  # platform, and the compile-time branch decides only what to fall back
  # to.
  #
  # ## The policy, restated from `Burl::UI::Platform`
  #
  # burl claims a platform when someone has run it there, not when the
  # code compiles for it. `meta.platforms = lib.platforms.linux` stays.
  # The darwin arms below make macOS *possible* and are unverified:
  # nothing here has ever run on a Mac. A later reader should not mistake
  # the branch for a claim.
  #
  # ## A directory is a compatibility surface
  #
  # `Database.lock_dir`'s comment says it plainly -- two burl versions
  # that disagree about where the lock lives do not exclude each other --
  # and the same holds more quietly for the rest: a version that moved
  # `device_id` would mint a new device identity rather than read the old
  # one. So #94 changed no answer on Linux. Every function here returns
  # exactly the string its call sites returned before, and the darwin
  # arms are new ground rather than a migration.
  module Paths
    # The directory name under each base. One constant because the three
    # bases differ and this does not.
    APP = "burl"

    # `${XDG_CONFIG_HOME:-~/.config}/burl` -- `settings.json`,
    # `device_id`, `serve_host_key`, `known_hosts`, `shader_trust.json`.
    #
    # macOS: `~/Library/Application Support/burl`.
    def self.config_dir : String
      File.join(config_base, APP)
    end

    # `${XDG_CACHE_HOME:-~/.cache}/burl` -- `Database`'s save locks, and
    # the one base whose *contents* are regenerable rather than merely
    # replaceable.
    #
    # macOS: `~/Library/Caches/burl`.
    def self.cache_dir : String
      File.join(cache_base, APP)
    end

    # `${XDG_STATE_HOME:-~/.local/state}/burl` -- the shader failure log
    # and the crash reports.
    #
    # macOS: `~/Library/Logs/burl`, and that mapping is the least certain
    # of the three. Apple has no state directory as such; the choice is
    # between `~/Library/Logs` and `~/Library/Application Support`, and
    # both of today's callers write logs -- `ShaderLog` literally, and a
    # crash report in all but name -- so `Logs` is what they are. **A
    # future non-log user of `#state_dir` should revisit this rather than
    # inherit it**, because "state" is broader than "logs" and this
    # answer was chosen for the two callers that exist.
    def self.state_dir : String
      File.join(state_base, APP)
    end

    # The three bases, environment first. `.presence` rather than a bare
    # `?`: an `XDG_CONFIG_HOME=""` in the environment means "unset" to
    # every other XDG consumer, and `backend/`'s three call sites spelled
    # that out longhand (`base = nil if base.try(&.empty?)`) while
    # `ui/`'s two used `.presence`. Same rule, one spelling now.
    private def self.config_base : String
      ENV["XDG_CONFIG_HOME"]?.presence || default_config_base
    end

    private def self.cache_base : String
      ENV["XDG_CACHE_HOME"]?.presence || default_cache_base
    end

    # `#state_dir`'s `recovered` folder, for text burl-ui could not write
    # because its notebook was replaced on disk (plan 285, A1). An
    # `XDG_STATE_HOME` set in the environment wins here as everywhere.
    #
    # macOS: `~/Library/Application Support/burl/recovered`, not under
    # `~/Library/Logs`, where `#state_dir` falls back to: this is a
    # person's text, not a log (burl-fb's ruling, 2026-10-17).
    def self.recovered_dir : String
      base = ENV["XDG_STATE_HOME"]?.presence
      {% if flag?(:darwin) %}
        base ||= File.join(Path.home.to_s, "Library", "Application Support")
      {% else %}
        base ||= default_state_base
      {% end %}
      File.join(base, APP, "recovered")
    end

    private def self.state_base : String
      ENV["XDG_STATE_HOME"]?.presence || default_state_base
    end

    # Compile-time rather than a runtime `case`, for the reason
    # `Burl::UI::Platform` gives about the launcher: a build for one
    # platform should not carry another's fallbacks, and a compile-time
    # branch is the only kind that is *checked* -- the arm not taken
    # still has to parse and typecheck.
    private def self.default_config_base : String
      {% if flag?(:darwin) %}
        File.join(Path.home.to_s, "Library", "Application Support")
      {% else %}
        File.join(Path.home.to_s, ".config")
      {% end %}
    end

    private def self.default_cache_base(home : String = Path.home.to_s) : String
      {% if flag?(:darwin) %}
        File.join(home, "Library", "Caches")
      {% else %}
        File.join(home, ".cache")
      {% end %}
    end

    # `#cache_dir` as it would be with no environment at all: the cache
    # directory under the home the system's user database gives this
    # account, whatever `HOME` and `XDG_CACHE_HOME` say. nil when the
    # account has no entry or no home there.
    #
    # **One caller, on purpose: the save lock's second site (#416).**
    # Every other caller *should* follow the environment -- a process
    # given another `XDG_CONFIG_HOME` should read other settings. Two
    # processes that lock one `.burl` must not, or they take two locks
    # on one file, which is no lock. This answers "where would a process
    # with no overrides put it", which every process of one account can
    # compute alike.
    def self.account_cache_dir : String?
      home = account_home
      home && !home.empty? ? File.join(default_cache_base(home), APP) : nil
    end

    # The account's home in the user database. A seam rather than a
    # constant so a spec can stand in for an account whose home is
    # writable: the box's build sandbox gives the builder a home that
    # does not exist.
    class_property account_home_override : String? = nil

    # The user-database lookup itself, a seam so a spec can make it fail
    # (`lock_site_followup_spec.cr`). Setting it forgets the remembered
    # answer.
    @@account_home_lookup : Proc(String?) = -> { System::User.find_by(id: LibC.getuid.to_s).home_directory.as(String?) }

    def self.account_home_lookup : Proc(String?)
      @@account_home_lookup
    end

    def self.account_home_lookup=(lookup : Proc(String?)) : Proc(String?)
      @@account_home_looked_up = nil
      @@account_home_lookup = lookup
    end

    # The lookup's answer, remembered (support2's Low 2 on #416): a
    # process's account cannot change its home, and every save and every
    # handoff `follow` asks, which with sssd or systemd-userdb is an IPC
    # round trip each time. Wrapped so a remembered nil is told apart from
    # nothing remembered yet.
    @@account_home_looked_up : {String?}? = nil

    # **A lookup that fails is a site that cannot be made, and is skipped**
    # (support2's Low 1 on #416), as ADR-0021's amendment says. Crystal's
    # `getpwuid_r` wrapper answers nil only for "no such user"; for ERANGE
    # past its buffer cap, or an NSS error (EIO, EMFILE, ENOMEM), it raises
    # `RuntimeError`, which escaped into `#save` and into the handoff's
    # `follow` on the frame. Now it is said once on stderr and the site is
    # left out.
    private def self.account_home : String?
      if override = account_home_override
        return override
      end
      if remembered = @@account_home_looked_up
        return remembered[0]
      end
      # Remembered only when the lookup answered: a home, or "no such
      # user". A `RuntimeError` is mostly transient (EMFILE at a busy
      # moment, sssd restarting), so it is not remembered and the next
      # save asks again; remembered, one hiccup on the first save would
      # turn the third lock off for the rest of the session (burl-support2,
      # 2026-11-20). The warning is still once per process.
      home = begin
        @@account_home_lookup.call
      rescue System::User::NotFoundError
        nil
      rescue ex : RuntimeError
        warn_account_site_once("the account's home could not be looked up (#{ex.message})")
        return nil
      end
      @@account_home_looked_up = {home}
      home
    end

    # Where `.warn_account_site_once` writes: stderr, never stdout, which
    # is burl-mcp's protocol stream. A spec swaps it.
    class_property account_site_warning_io : IO = TerminalText::ERROR
    class_property? account_site_warned : Bool = false

    # Says once per process that the account's lock site (#416) is not
    # being used, and why. Silently skipping it loses exclusion against a
    # burl whose `XDG_CACHE_HOME` differs, and this is the one place that
    # can be read afterwards to explain that. Once, because a save asks
    # every few seconds.
    def self.warn_account_site_once(reason : String) : Bool
      return false if account_site_warned?
      self.account_site_warned = true
      account_site_warning_io.puts "burl: the account's lock site is not in use: #{reason}. " \
                                   "A burl or burl-mcp whose XDG_CACHE_HOME differs from this one's " \
                                   "will not wait for this one's saves (#416)."
      true
    end

    # `path` and every missing parent, as `Dir.mkdir_p` makes them, except
    # that a directory another process makes between the check and the
    # `mkdir` is that process's success and not an error. `Dir.mkdir_p`
    # checks each component and then makes it, so two burls making one
    # shared lock directory at once could have one of them raise EEXIST:
    # parallel render scenarios sharing the sandbox's account home did,
    # and one took its account lock site for "could not be made"
    # (`lock_dir_race_spec.cr`). A component that is not a directory still
    # raises.
    #
    # `mode` is given to each directory this call makes, before the umask;
    # one that already exists keeps its own, except that `path` asked for
    # as PRIVATE_DIR is narrowed to it (`.narrow_once`).
    def self.make_dirs(path : String, mode : Int32 = 0o777) : Nil
      if Dir.exists?(path)
        narrow_once(path) if mode == PRIVATE_DIR
        return
      end
      Path.new(path).each_parent { |parent| make_dir(parent.to_s, mode) }
      make_dir(path, mode)
    end

    # The lock and handoff-socket directories, and the lock files in them,
    # are this user's alone: a lock file another user can open is one they
    # can hold.
    PRIVATE_DIR  = 0o700
    PRIVATE_FILE = File::Permissions.new(0o600)

    # A private directory an older build made wider (0755 under the
    # umask) is set to 0700, once per process: only a directory itself,
    # never one reached through a link, and only this user's. The files
    # in it keep their modes; at 0700 no one else can reach them. One that
    # cannot be changed is left as it is.
    private def self.narrow_once(path : String) : Nil
      return unless @@narrowed.add?(path)
      info = File.info?(path, follow_symlinks: false) || return
      return unless info.directory? && info.owner_id == LibC.getuid.to_s
      File.chmod(path, PRIVATE_DIR) if info.permissions.value & 0o077 != 0
    rescue File::Error
    end

    @@narrowed = Set(String).new

    # A lock file an older build left readable by others, opened here as
    # `lock`, is set to 0600 when it is this user's. The open handle is
    # changed, not the path, so it is the file this process holds.
    def self.narrow_lock(lock : File) : Nil
      info = lock.info
      return unless info.owner_id == LibC.getuid.to_s
      lock.chmod(PRIVATE_FILE) if info.permissions.value & 0o077 != 0
    rescue File::Error | IO::Error
    end

    private def self.make_dir(path : String, mode : Int32) : Nil
      return if Dir.exists?(path)
      Dir.mkdir(path, mode)
    rescue ex : File::AlreadyExistsError
      raise ex unless Dir.exists?(path)
    end

    private def self.default_state_base : String
      {% if flag?(:darwin) %}
        File.join(Path.home.to_s, "Library", "Logs")
      {% else %}
        File.join(Path.home.to_s, ".local", "state")
      {% end %}
    end
  end
end
