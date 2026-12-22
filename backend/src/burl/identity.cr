require "json"
require "file_utils"
require "digest/sha512"
require "openssl_ext/pkey/ed25519"
require "./atomic_replace"
require "./paths"
require "./ssh_agent"
require "./write_transaction"
require "./key_mode"
require "./terminal_text"

module Burl
  # Turning identity on (plan 411, SLICE ID1-ROOT, note 1105): which SSH
  # key signs this machine's writes, kept per machine, and the signing
  # itself. Off by default (Q2). The private half stays in `~/.ssh` and
  # ssh-agent, and burl never reads it: signing goes through
  # `SshAgent::Client`, and every signature is verified against the
  # public key before anything is stored.
  #
  # **Nothing here reads `~/.ssh` unless asked to.** The choice lives in
  # `identity.json` in `Paths.config_dir`, public half included, so a
  # write never needs `~/.ssh`. Only `.local_keys`, `.make_key!` and
  # `.add_to_agent!` touch it, and only the walkthrough calls them
  # (`identity_spec` watches the directory's opens to hold this).
  module Identity
    FILE = "identity.json"

    # The key "Make a new key for burl" writes: a key for burl alone, kept
    # apart from the keys that open servers (Paul, 2026-11-06).
    BURL_KEY = "burl_ed25519"

    # What a signature covers is tagged with this, in SSHSIG's form, so a
    # signature over a write can never stand in for an SSH login or a git
    # commit signed by the same key (`ssh-keygen -Y check-novalidate -n
    # burl-attribution` accepts one).
    NAMESPACE = "burl-attribution"

    # burl-ui's deadline for one sign (burl-coordinator, F2): a save waits
    # this long at most, where the CLI keeps the agent's own 60 s.
    UI_SIGN_TIMEOUT = 10.seconds

    # burl-ui's deadline for listing the agent's keys (burl-coordinator,
    # burl-fable item 2): the walkthrough opens rather than wait out 60 s.
    UI_LIST_TIMEOUT = 2.seconds

    # Every refusal to sign is a refused write: the transaction rolls back,
    # nothing is written, and every caller that already keeps the text and
    # tries again on a refused write does so here too.
    class SignRefused < WriteRefused
      def initialize(message : String)
        @message = message
        @code = 0
      end
    end

    # The key is not in the agent, or the agent is locked, which looks the
    # same from outside (OpenSSH lists no keys while locked).
    class KeyNotInAgent < SignRefused
      getter key_path : String

      def initialize(@key_path : String, detail : String)
        super(detail)
      end
    end

    # No agent answers, or none is named.
    class NoAgent < SignRefused
      getter key_path : String

      def initialize(@key_path : String, detail : String)
        super(detail)
      end
    end

    # The agent did not answer within the sign's deadline: most often a
    # passphrase or confirmation prompt nobody can see (F2).
    class AgentSilent < SignRefused
      # The sign's whole deadline, as its store was configured (burl-ui's
      # 10 s, the CLI's 60 s), named in the message too.
      getter deadline : Time::Span
      # What the request that ran out was given. One deadline covers the
      # key listing and the sign together (F2), so this is the deadline
      # itself when the listing went unanswered, and only what was left of
      # it when the sign did: never more. A spec asserts that instead of
      # timing the refusal (plan 281 LOADBOUNDS-3).
      getter request_budget : Time::Span

      def initialize(message : String, @deadline : Time::Span, @request_budget : Time::Span)
        super(message)
      end
    end

    # The agent failed some other way: it hung up mid-answer, or sent
    # something burl cannot read (F1). The reason stays on stderr.
    class AgentFailed < SignRefused
    end

    # The agent signed, and the signature does not verify against the key
    # identity names. Nothing is stored.
    class BadSignature < SignRefused
    end

    # This machine's root as identity.json records it: the public half and
    # where its private half lives, never the private half.
    struct Root
      include JSON::Serializable

      getter fingerprint : String
      @[JSON::Field(converter: Burl::Identity::Base64Bytes)]
      getter public_key : Bytes
      getter name : String
      getter key_path : String

      def initialize(@fingerprint : String, @public_key : Bytes, @name : String, @key_path : String)
      end

      # Read off a public key file (`<key>.pub`), which is what the
      # walkthrough lists. Nil for anything that is not Ed25519.
      def self.from_pub(pub_path : String, name : String) : Root?
        fields = File.read(pub_path).split
        return nil unless fields[0]? == SshAgent::ED25519 && (encoded = fields[1]?)
        identity = SshAgent::Identity.new(Base64.decode(encoded), fields[2]? || "")
        new(identity.fingerprint, identity.public_key, name, pub_path.rchop(".pub"))
      rescue Base64::Error | SshAgent::Error | IndexError
        nil
      end

      def ==(other : Root) : Bool
        {fingerprint, public_key, name, key_path} == {other.fingerprint, other.public_key, other.name, other.key_path}
      end
    end

    module Base64Bytes
      def self.to_json(value : Bytes, json : JSON::Builder) : Nil
        json.string(Base64.strict_encode(value))
      end

      def self.from_json(pull : JSON::PullParser) : Bytes
        Base64.decode(pull.read_string)
      end
    end

    # The fingerprint a 32-byte Ed25519 public key has, spelled as
    # `ssh-keygen -l` and `ssh-add -l` spell it, so it is the string a
    # person compares. This is the spelling ID1-SCHEMA left to this slice.
    def self.fingerprint(public_key : Bytes) : String
      SshAgent::Identity.ed25519(public_key).fingerprint
    end

    # identity.json: the global choice (git's global config) and the
    # per-file pins, keyed by the file's real path (git's local config:
    # kept on this machine, never in the file; Paul, REVIEW 1097 item 1).
    class Config
      include JSON::Serializable

      property global : Root?
      property pins : Hash(String, Root) = {} of String => Root

      # The path of an identity.json this build could not read, or nil.
      # Such a file is identity off, and is never written over (F3):
      # `Store#update!` moves it aside first.
      @[JSON::Field(ignore: true)]
      getter unreadable : String? = nil

      def initialize(@global : Root? = nil, @pins = {} of String => Root, @unreadable : String? = nil)
      end

      def self.load(dir : String = Paths.config_dir) : Config
        path = File.join(dir, FILE)
        return new unless File.exists?(path)
        # A directory or anything else that is not a file (residual A).
        return unreadable!(path) unless File.file?(path)
        from_json(File.read(path))
      rescue JSON::ParseException | JSON::SerializableError | Base64::Error | File::Error | IO::Error
        # Identity off, said on stderr, never a refused write: the person
        # turned identity on through a file, and can turn it on again
        # through the walkthrough. A newer burl's file is one of these.
        unreadable!(File.join(dir, FILE))
      end

      private def self.unreadable!(path : String) : Config
        TerminalText::ERROR.puts "burl: #{path} could not be read; identity is off until it is set up again"
        new(unreadable: path)
      end

      # A new identity.json's mode; an existing one keeps its own.
      NEW_FILE_MODE = File::Permissions.new(0o600)

      # Written whole to a temporary file and renamed over the old one, so
      # a reader sees the old choice or the new one and never half of one.
      # Through `AtomicReplace.replace` (plan 186 backlog, from burl-support2's
      # break pass on lane-atomic): an identity.json a dotfiles manager
      # linked stays a link; the temporary has a random part and is fsynced
      # before the rename, so a crash cannot leave an empty file, which
      # would read as identity off; and an existing file keeps its mode.
      def save!(dir : String = Paths.config_dir) : Nil
        Dir.mkdir_p(dir)
        AtomicReplace.replace(File.join(dir, FILE), to_pretty_json, NEW_FILE_MODE,
          ->(io : IO, text : String) { io << text; nil })
      end

      # The root a write to `file` signs with: its pin, else the global
      # choice, else nil, which is identity off for that file.
      def for_file(file : String?) : Root?
        return global unless file
        pins[Identity.file_key(file)]? || global
      end

      def pinned?(file : String) : Bool
        pins.has_key?(Identity.file_key(file))
      end

      def pin!(file : String, root : Root) : Nil
        pins[Identity.file_key(file)] = root
      end

      def unpin!(file : String) : Nil
        pins.delete(Identity.file_key(file))
      end
    end

    # Moves `path` to `<path>.unreadable-<UTC ms>-<pid>`, never over a
    # file already there: a second keep in the same millisecond, even from
    # this process, takes `-2`, `-3` and on (residual B). A file is linked,
    # which refuses an existing name, then unlinked; a directory, which
    # cannot be linked, is renamed after the name is checked. Nil when
    # `path` was already gone: another store kept it first.
    def self.keep_aside!(path : String) : String?
      stamp = "#{path}.unreadable-#{Time.utc.to_s("%Y%m%dT%H%M%S.%LZ")}-#{Process.pid}"
      (1..).each do |n|
        moved = n == 1 ? stamp : "#{stamp}-#{n}"
        begin
          if File.directory?(path)
            next if File.exists?(moved)
            File.rename(path, moved)
          else
            File.link(path, moved)
            File.delete(path)
          end
          return moved
        rescue File::AlreadyExistsError
          next
        rescue File::NotFoundError
          return nil
        rescue File::Error
          # No hard links on this filesystem: check, then rename.
          next if File.exists?(moved)
          File.rename(path, moved)
          return moved
        end
      end
      nil
    end

    # How a file is named in identity.json: its real path, so two spellings
    # of one file share a pin. A file that does not exist yet keeps the path
    # it was given, made absolute.
    def self.file_key(file : String) : String
      File.realpath(file)
    rescue File::Error
      File.expand_path(file)
    end

    # identity.json, read once and again whenever it changes on disk, so a
    # walkthrough finished in one window reaches a write in another. The
    # binaries make one (`Attribution.identity`); a spec makes its own over
    # a directory of its own, and one that makes none never signs.
    class Store
      getter dir : String
      getter agent_socket : String?

      @config : Config? = nil
      @stamp : {Time, Int64}? = nil

      getter sign_timeout : Time::Span

      # How long `#update!` waits for another burl's update of identity.json
      # before refusing its own with `IO::TimeoutError`. An update holds the
      # lock for a read, a change in memory and the replace of one small
      # file, as a settings save does, so `Settings::LOCK_WAIT`'s wait.
      LOCK_WAIT = 500.milliseconds

      # One non-blocking attempt at the lock. A spec passes one that raises
      # EWOULDBLOCK, standing in for another burl holding it.
      TRY_LOCK = ->(lock : File) { lock.flock_exclusive(blocking: false); nil }

      def initialize(@dir : String = Paths.config_dir, @agent_socket : String? = ENV[SshAgent::ENV_VAR]?,
                     @sign_timeout : Time::Span = SshAgent::TIMEOUT, *,
                     @lock_wait : Time::Span = LOCK_WAIT, @try_lock : Proc(File, Nil) = TRY_LOCK,
                     @file_fallback : Bool = true)
      end

      def config : Config
        path = File.join(@dir, FILE)
        info = File.info?(path)
        stamp = info.try { |i| {i.modification_time, i.size} }
        if @config.nil? || stamp != @stamp
          @config = Config.load(@dir)
          @stamp = stamp
        end
        @config.not_nil!
      end

      # Changes identity.json through the block. A file `Config.load` could
      # not read is renamed to `identity.json.unreadable-<UTC time>` first,
      # never written over, and that new path is returned so the caller
      # can say where it went (F3); nil otherwise.
      #
      # The read, the move aside, the change and the write all happen under
      # one `flock` (`AtomicReplace.locked`), so the Settings dialog in one
      # burl and an update in another cannot each write back what they read
      # and drop the other's pin or root. Another burl holding the lock past
      # `LOCK_WAIT` refuses this update with `IO::TimeoutError`, and nothing
      # is written. So the block must not wait on anything: every caller
      # only sets a field of the `Config` it is handed.
      def update!(&) : String?
        Dir.mkdir_p(@dir)
        moved = nil
        AtomicReplace.locked(File.join(@dir, FILE), "identity", @lock_wait, @try_lock) do
          current = Config.load(@dir)
          if unreadable = current.unreadable
            # The file a link names, not the link (burl-support2, I3): the
            # link then dangles at the same target, so a second burl's
            # `locked` resolves to this lock while it is held, and the save
            # lands in the target's directory with the link still a link.
            # A target in a read-only directory (a home-manager store path)
            # refuses here, as `.replace` would refuse writing it.
            path = AtomicReplace.resolve(unreadable)
            if moved = Identity.keep_aside!(path)
              TerminalText::ERROR.puts "burl: #{path} could not be read; kept as #{moved}"
            end
            current = Config.new
          end
          yield current
          current.save!(@dir)
        end
        @config = nil
        moved
      end

      def for_file(file : String?) : Root?
        config.for_file(file)
      end

      # The agent first, then the key file when the key has no passphrase
      # (REVIEW 1686 Q5; `identity_file_signer.cr`).
      #
      # `file_fallback: false` is the router service's (ROUTER-3: the service holds
      # no key): it signs through an agent or not at all, whatever files exist.
      #
      # `timeout` is how long this signer waits for the agent: the store's
      # own, unless a caller that does not hold the window gives a longer
      # one (burl-ui's Sign button, which signs on the jobs thread).
      def signer(root : Root, timeout : Time::Span = @sign_timeout) : Signs
        return Signer.new(root, @agent_socket, timeout) unless @file_fallback
        AgentOrFileSigner.new(Signer.new(root, @agent_socket, timeout), FileSigner.new(root))
      end
    end

    # One signature per write transaction (burl-coordinator's ruling,
    # 2026-11-01): `#sign` is called once with the whole statement.
    class Signer
      getter root : Root

      def initialize(@root : Root, @agent_socket : String? = ENV[SshAgent::ENV_VAR]?,
                     @timeout : Time::Span = SshAgent::TIMEOUT)
      end

      # The agent's signature over `statement`, in SSHSIG form, verified
      # against the root's public key before it is returned. Nothing but a
      # `SignRefused` leaves it (F1), so the write that asked rolls back and
      # its caller keeps the text: the key not in the agent, no agent, an
      # agent silent past `@timeout` (one deadline for the listing and the
      # sign together, F2), or one that failed some other way.
      def sign(statement : Bytes) : Bytes
        data = Identity.signed_data(statement)
        identity = SshAgent::Identity.ed25519(@root.public_key)
        deadline = Time.instant + @timeout
        signature = with_agent do |client|
          unless held?(client)
            raise KeyNotInAgent.new(@root.key_path, "ssh-agent does not hold #{@root.key_path} (#{@root.fingerprint}). Run ssh-add #{@root.key_path}, or ssh-add -X if the agent is locked.") unless reload_from_keychain!(client)
          end
          left = deadline - Time.instant
          raise SshAgent::Timeout.new("ssh-agent did not answer within #{@timeout.total_seconds} s", Time::Span.zero) unless left.positive?
          client.timeout = left
          client.sign(identity, data)
        end
        raise BadSignature.new("ssh-agent's signature does not verify against #{@root.fingerprint}; nothing was written") unless Identity.verify?(@root.public_key, statement, signature)
        signature
      end

      # Rescued in this order because `Timeout` is a `Refused`.
      private def with_agent(&)
        SshAgent::Client.open(@agent_socket, @timeout) { |client| yield client }
      rescue ex : SshAgent::Timeout
        raise AgentSilent.new("ssh-agent did not answer within #{@timeout.total_seconds} s; is it waiting for a confirmation?", @timeout, ex.budget)
      rescue ex : SshAgent::Refused
        raise KeyNotInAgent.new(@root.key_path, ex.message || "ssh-agent would not sign")
      rescue ex : SshAgent::NoAgent
        raise NoAgent.new(@root.key_path, ex.message || "no ssh-agent")
      rescue ex : SshAgent::Error
        raise AgentFailed.new(ex.message || "ssh-agent failed")
      end

      private def held?(client : SshAgent::Client) : Bool
        client.ed25519_identities.any? { |held| held.public_key == @root.public_key }
      end

      # On a Mac the agent starts empty at each login, so before refusing,
      # burl puts the key back from the Keychain once (Paul, REVIEW 1163
      # item 2). Elsewhere there is no Keychain and this does nothing.
      private def reload_from_keychain!(client : SshAgent::Client) : Bool
        {% if flag?(:darwin) %}
          Process.run("ssh-add", ["--apple-load-keychain"], output: Process::Redirect::Close, error: Process::Redirect::Close)
          held?(client)
        {% else %}
          false
        {% end %}
      rescue File::Error | IO::Error
        false
      end
    end

    # The bytes the agent signs for `statement`: SSHSIG's preamble, the
    # namespace, and the statement's SHA-512 (PROTOCOL.sshsig).
    def self.signed_data(statement : Bytes) : Bytes
      SshAgent::Writer.build do |w|
        w.raw("SSHSIG".to_slice)
        w.string(NAMESPACE)
        w.string("")
        w.string("sha512")
        w.string(Digest::SHA512.digest(statement))
      end
    end

    def self.verify?(public_key : Bytes, statement : Bytes, signature : Bytes) : Bool
      return false unless public_key.size == 32 && signature.size == 64
      OpenSSL::PKey::Ed25519.from_raw_public_key(public_key).verify(signature, signed_data(statement))
    rescue OpenSSL::Error
      false
    end

    # The public keys this file holds under `fingerprint` that really have
    # that fingerprint. A row's key is the whole statement, so a junk row
    # from any copy can sit beside the true one under the same fingerprint
    # (1103's AC); nothing checked it on arrival, so it is checked here,
    # every time.
    def self.keys_for(conn : DB::Connection | DB::Database, fingerprint : String) : Array(Bytes)
      conn.query_all("SELECT DISTINCT public_key FROM identity_keys WHERE fingerprint = ?", fingerprint, as: Bytes)
        .select { |key| key.size == 32 && fingerprint(key) == fingerprint }
    end

    # The name this file records for the root `fingerprint`: the name on a
    # `root` row whose key really has that fingerprint, the earliest such
    # row if there are several. A junk row, a key under a fingerprint it
    # does not have, never names a root (`.keys_for`'s reason). Nil when the
    # file holds no such row.
    def self.root_name(conn : DB::Connection | DB::Database, fingerprint : String) : String?
      rows = conn.query_all(<<-SQL, fingerprint, as: {Bytes, String})
        SELECT public_key, name FROM identity_keys WHERE fingerprint = ? AND kind = 'root' ORDER BY rowid
        SQL
      rows.find { |(key, _)| key.size == 32 && fingerprint(key) == fingerprint }.try(&.[1])
    end

    # The root `fingerprint` as this file records it (`.root_name`'s rule:
    # the earliest row whose key really has that fingerprint), or nil.
    def self.root_held(conn : DB::Connection | DB::Database, fingerprint : String) : Root?
      rows = conn.query_all(<<-SQL, fingerprint, as: {Bytes, String})
        SELECT public_key, name FROM identity_keys WHERE fingerprint = ? AND kind = 'root' ORDER BY rowid
        SQL
      found = rows.find { |(key, _)| key.size == 32 && fingerprint(key) == fingerprint } || return nil
      Root.new(fingerprint, found[0], found[1], "")
    end

    # This machine's root, recorded in the file it signs into, so a reader
    # of any copy can verify. A statement, so a second write of it is one row.
    def self.record_root!(conn : DB::Connection, root : Root) : Nil
      conn.exec(<<-SQL, root.fingerprint, root.public_key, root.name)
        INSERT OR IGNORE INTO identity_keys (fingerprint, public_key, name, kind)
        VALUES (?, ?, ?, 'root')
        SQL
    end

    # ------------------------------------------------ the walkthrough's half

    # One key the walkthrough offers, from `~/.ssh`.
    record LocalKey, root : Root, in_agent : Bool, file_signs : Bool = false, file_wide : Bool = false

    # What `~/.ssh` holds that the walkthrough could offer, and what it
    # cannot: Ed25519 keys first, then the count of others, which it names
    # rather than hides (j1-walkthrough-key mark 4).
    record LocalKeys, ed25519 : Array(LocalKey), others : Int32

    def self.ssh_dir : String
      File.join(Path.home.to_s, ".ssh")
    end

    # Every `<name>.pub` in `dir` whose private half sits beside it.
    # `held` is the agent's Ed25519 keys, so each key says whether a save
    # would find it there.
    def self.local_keys(dir : String, held : Array(Bytes), name : String) : LocalKeys
      keys = [] of LocalKey
      others = 0
      return LocalKeys.new(keys, others) unless Dir.exists?(dir)
      Dir.children(dir).sort.each do |child|
        next unless child.ends_with?(".pub")
        pub = File.join(dir, child)
        next unless File.file?(pub) && File.file?(pub.rchop(".pub"))
        if root = Root.from_pub(pub, name)
          keys << LocalKey.new(root, held.includes?(root.public_key), key_file_signs?(root), KeyMode.wide_file?(root.key_path))
        else
          others += 1
        end
      end
      LocalKeys.new(keys, others)
    end

    # The agent's Ed25519 public keys, or none when no agent answers.
    def self.held_keys(agent_socket : String? = ENV[SshAgent::ENV_VAR]?) : Array(Bytes)
      SshAgent::Client.open(agent_socket) { |client| client.ed25519_identities.map(&.public_key) }
    rescue SshAgent::Error
      [] of Bytes
    end

    # The same list within `timeout`, or nil when the agent did not answer
    # in time, so a caller can say so rather than read it as "holds none".
    def self.held_keys?(agent_socket : String?, timeout : Time::Span) : Array(Bytes)?
      SshAgent::Client.open(agent_socket, timeout) { |client| client.ed25519_identities.map(&.public_key) }
    rescue ex : SshAgent::Timeout
      @@last_held_keys_timeout = ex.budget
      nil
    rescue SshAgent::Error
      [] of Bytes
    end

    # What the last `held_keys?` that timed out had been given, nil until
    # one does. Written on that path only. A spec reads it to see which
    # deadline governed a silent agent's list, instead of timing the wait
    # (plan 281 LOADBOUNDS-3).
    # It exists only so a spec can witness that event: nothing in the app
    # reads it, and no behaviour should be built on it.
    @@last_held_keys_timeout : Time::Span? = nil

    def self.last_held_keys_timeout : Time::Span?
      @@last_held_keys_timeout
    end

    def self.forget_last_held_keys_timeout! : Nil
      @@last_held_keys_timeout = nil
    end

    class KeygenFailed < Exception
    end

    # Writes `dir/burl_ed25519` with ssh-keygen and returns its root. Never
    # over a key that is already there: that key is offered as an existing
    # one instead, so this refuses.
    def self.make_key!(dir : String, passphrase : String, name : String, comment : String) : Root
      path = File.join(dir, BURL_KEY)
      raise KeygenFailed.new("#{path} already exists; pick it from the list instead") if File.exists?(path) || File.exists?("#{path}.pub")
      Dir.mkdir_p(dir, 0o700)
      output = IO::Memory.new
      args = ["-q", "-t", "ed25519", "-C", comment, "-f", path]
      # A passphrase goes through the askpass, never argv, where any
      # process can read it (F4). ssh-keygen asks twice, the second time to
      # confirm. An empty one is no secret, and -N says so.
      status = if passphrase.empty?
                 Process.run("ssh-keygen", args + ["-N", ""], output: output, error: output)
               else
                 with_askpass(passphrase, 2) do |env|
                   Process.run("ssh-keygen", args, env: env, input: Process::Redirect::Close, output: output, error: output)
                 end
               end
      raise KeygenFailed.new("ssh-keygen failed: #{output.to_s.strip}") unless status.success?
      Root.from_pub("#{path}.pub", name) || raise KeygenFailed.new("ssh-keygen wrote #{path}.pub, and it is not an Ed25519 key")
    rescue ex : File::Error | IO::Error
      raise KeygenFailed.new("ssh-keygen could not run: #{ex.message}")
    end

    # Adds the key at `key_path` to the agent with ssh-add, which reads the
    # private half itself, so it never passes through burl. On a Mac its
    # passphrase goes into the Keychain too (REVIEW 1163 item 2). The
    # passphrase reaches ssh-add through an askpass script that prints an
    # environment variable only ssh-add's process holds. Returns ssh-add's
    # own message on a refusal, nil on success.
    #
    # ssh-add gets one answer: it asks again after a wrong passphrase, and
    # gives up only on an empty one.
    def self.add_to_agent!(key_path : String, passphrase : String,
                           agent_socket : String? = ENV[SshAgent::ENV_VAR]?) : String?
      args = {% if flag?(:darwin) %} ["--apple-use-keychain", key_path] {% else %} [key_path] {% end %}
      output = IO::Memory.new
      status = with_askpass(passphrase, 1) do |env|
        env["SSH_AUTH_SOCK"] = agent_socket
        Process.run("ssh-add", args, env: env, input: Process::Redirect::Close, output: output, error: output)
      end
      return nil if status.success?
      # ssh-add exits 1 and prints nothing when the askpass passphrase is
      # wrong, which left an empty error on screen (PAIRCHECK real-display
      # pass, 2026-11-23). Outcomes read "<thing> <outcome>" (Paul, 1685 C4).
      output.to_s.strip.presence || "Passphrase rejected: it does not unlock #{File.basename(key_path)}."
    rescue ex : File::Error | IO::Error
      "ssh-add could not run: #{ex.message}"
    end

    # The environment for an OpenSSH tool that asks for `secret` through
    # SSH_ASKPASS: a script in a private temporary directory that prints
    # it, from a variable only that tool's process holds, `answers` times
    # and then answers empty, so a wrong secret cannot loop for good. The
    # directory is removed after the block.
    private def self.with_askpass(secret : String, answers : Int32, &)
      dir = File.tempname("burl-askpass")
      Dir.mkdir(dir, 0o700)
      script = File.join(dir, "askpass")
      File.write(script, <<-SH, perm: 0o700)
        #!/bin/sh
        echo >> "$0.used"
        [ "$(wc -l < "$0.used")" -gt #{answers} ] && exit 0
        printf '%s\\n' "$BURL_ASKPASS_SECRET"
        SH
      yield({"SSH_ASKPASS" => script, "SSH_ASKPASS_REQUIRE" => "force",
             "BURL_ASKPASS_SECRET" => secret, "DISPLAY" => nil} of String => String?)
    ensure
      FileUtils.rm_rf(dir) if dir
    end
  end
end

require "./identity_file_signer"
