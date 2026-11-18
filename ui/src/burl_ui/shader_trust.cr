require "./platform"
require "./settings"
require "json"
require "digest/sha256"

module Burl
  module UI
    # Which `.burl` files this person has agreed to run GLSL from
    # (ADR-0023 §5, ticket #124).
    #
    # ## What this is defending against, precisely
    #
    # Not a macro virus. GLSL cannot read a file, open a socket, or see
    # anything outside the quad it is painting. What it *can* do is loop
    # without bound, and a fragment shader that never returns hangs the
    # GPU — whereupon a modern driver resets, and the compositor goes
    # with it. Every window on the desktop, from opening a note file
    # somebody mailed you. That is a denial of service with a document as
    # its delivery mechanism, and it is why the default here is "no"
    # rather than "warn once": the blast radius is the whole session, and
    # a user handed a page of GLSL cannot make an informed choice about
    # it anyway. There is no version of this where reading the shader is
    # the answer.
    #
    # ## Why trust cannot live in the `.burl`
    #
    # A file that certifies itself is not a trust decision; it is a
    # request rendered in the second person. Whatever a document says
    # about its own trustworthiness was written by whoever sent it. So
    # this lives in the user's own config directory, on exactly the line
    # `Settings` draws in its header ("a setting should follow the
    # person, not travel with whichever database they happen to have
    # open") and `Burl::DeviceId` draws again for machine identity.
    #
    # ## Why a file of its own rather than a field on `Settings`
    #
    # `Settings` makes the opposite call for `recent_paths` and gives
    # four reasons, all of which apply here too. The one that does not is
    # decisive: `Settings` is a long-lived mutable object that six
    # unrelated code paths call `#save` on — a font step, a wrap-column
    # change, `#record_recent_database!` on every single launch — and
    # each of those writes the *whole* file from whatever the in-memory
    # object happens to hold. Trust records must be written at the moment
    # of the decision and at no other moment, and must never be a side
    # effect of something else being saved. A separate file with a
    # separate write path is what makes "what can rewrite my trust
    # decisions" a one-file answer. `Burl::DeviceId` is the precedent for
    # a sibling file in the same directory with its own override, and it
    # is the closer analogue anyway: neither is a preference.
    module ShaderTrust
      # The testability override, matching `BURL_UI_SETTINGS`. Not
      # optional politeness: without it every spec that grants trust, and
      # every render scenario that ever dispatches `"trust-shaders"`,
      # would write into the developer's real `~/.config/burl`.
      ENV_VAR = "BURL_UI_SHADER_TRUST"

      # How many files stay trusted. Bounded for the same reason
      # `Settings::MAX_RECENT_PATHS` is — nothing ever removes an entry,
      # so an unbounded map grows for the life of the config file — and
      # evicting is safe in a way evicting a recent path is not: the
      # worst a dropped record can do is ask again.
      #
      # 64 rather than the recents list's 8 because this is not a menu
      # and nothing renders it. It is about as many separate notebooks as
      # anyone plausibly keeps shader icons in, and the file is a few
      # kilobytes at that size.
      MAX_RECORDS = 64

      # Prefix folded into every digest, so that the hash of a shader set
      # is not the hash of anything else that might one day be hashed the
      # same way, and so that a future change to the canonical form can
      # be told apart from this one instead of silently colliding with
      # it. Bumping it invalidates every stored record, which re-prompts
      # — the safe direction.
      DIGEST_TAG = "burl-shader-set-v1"

      # `${XDG_CONFIG_HOME:-~/.config}/burl/shader_trust.json`, the same
      # directory `Settings` puts `settings.json` and `Burl::DeviceId`
      # puts `device_id` in.
      def self.default_path : String
        ENV[ENV_VAR]?.presence || File.join(config_dir, "shader_trust.json")
      end

      # `Platform`'s since #94 -- see `Burl::Paths`. `ENV_VAR` above
      # still overrides the whole path, which is what keeps a spec out
      # of a developer's real trust store.
      private def self.config_dir : String
        Platform.config_dir
      end

      # What identifies a `.burl` for trust purposes.
      #
      # `File.realpath`: two openers that reached one file by different
      # names, or through a symlink, are looking at one file and must get
      # one answer. It is not device and inode, as the save lock is
      # (`Burl::Database#lock_path`), because a trust record is kept
      # across sessions: a sync tool or an editor that replaces the file
      # gives it a new inode, and the trust would be lost with every
      # replace. What realpath gives up is that two hard links to one
      # inode read as two files, so the second is asked about again.
      #
      # Falls back to `File.expand_path` for a path with nothing at it
      # yet (an in-memory session's notional path, which is never
      # trusted anyway because it carries no shaders).
      def self.file_key(path : String) : String
        File.realpath(path)
      rescue File::Error
        File.expand_path(path)
      end

      # The digest of everything `sources` would run, or `nil` when it
      # would run nothing.
      #
      # ## Why the digest is over the shaders and not over the file
      #
      # This is the whole design decision of ticket #124 and it has three
      # candidate answers, two of which are traps.
      #
      # **A path alone** is trusted-forever. You trust a notebook in
      # March; in August the sender mails you a new copy with a new icon
      # in it, you save it over the old one, and it runs — you never
      # agreed to *that* code, you agreed to the code that used to be at
      # that path. The one decision this boundary exists to take is
      # exactly the one it would stop taking.
      #
      # **A hash of the whole file** re-prompts constantly. burl rewrites
      # a `.burl` on every autosave, and ADR-0011's lean tail is rebuilt
      # each time, so the bytes move when a person types a word. A
      # security prompt that fires on every edit is a security prompt
      # people learn to click through, which is strictly worse than not
      # asking.
      #
      # **A hash of the executable content**, which is what this is, asks
      # exactly when there is new code and never otherwise. Edit your
      # notes all day: the digest does not move. Add an icon, change an
      # icon, or receive a file whose icons changed: it moves, and burl
      # asks again. That is one prompt per genuinely new decision, which
      # is the only rate at which a prompt carries information.
      #
      # The stored record is the **pair** (`file_key`, digest), not the
      # digest alone — ADR-0023 §5 says trust is per file, and a bare
      # digest would mean agreeing to a diamond in your own notebook
      # silently agreed to the identical diamond in the next file anyone
      # sends you. Same code, but not the same decision.
      #
      # ## The canonical form
      #
      # Sorted (by the caller, see `ShaderInventory.sources`), and each
      # source length-prefixed. The length prefix is not decoration:
      # without it, two shaders concatenated are indistinguishable from
      # one shader containing the same bytes, and "add a shader whose
      # source is the tail of the trusted one" would be a way to change
      # what runs without changing the digest.
      def self.digest(sources : Array(String)) : String?
        return nil if sources.empty?
        canonical = String.build do |io|
          io << DIGEST_TAG << '\n'
          sources.each do |source|
            io << source.bytesize << '\n'
            io << source << '\n'
          end
        end
        Digest::SHA256.hexdigest(canonical)
      end

      # The stored records, as they ride on disk.
      #
      # A `Hash` from file key to digest, and its insertion order is
      # load-bearing: Crystal's `Hash` preserves it, JSON objects
      # preserve it, and `#trim!` evicts from the front. So the oldest
      # decision is the one that goes when the cap is reached.
      class Store
        include JSON::Serializable

        @[JSON::Field(key: "trusted")]
        property trusted : Hash(String, String) = {} of String => String

        # What this process decided since it loaded or last saved, in
        # order: a digest trusted, nil for a revoke, or a move that holds
        # only if the file still says what it said (`#reauthor!`). `#save` applies
        # these to the file as it is on disk now, rather than writing this
        # process's whole snapshot over it (plan 186, TR2). A snapshot
        # would bring back a record another burl revoked after this one
        # loaded.
        @[JSON::Field(ignore: true)]
        @changes = [] of Change

        # One decision. `digest` nil revokes. A `conditional` change is a
        # move: at save it applies only if the record on disk still equals
        # `expected`, and is dropped otherwise.
        record Change, file_key : String, digest : String?, conditional : Bool = false,
          expected : String? = nil

        def initialize
          @trusted = {} of String => String
        end

        # A missing file (nobody has ever trusted anything), an
        # unreadable one, or a corrupt one all read as "trust nothing".
        #
        # `Settings.load` extends the same tolerance to `settings.json`
        # and calls it "losing a remembered font size is a minor
        # annoyance". The reasoning is different here even though the
        # code looks the same: falling back to empty is not a *tolerable*
        # outcome, it is the *correct* one. Every way this file can fail
        # to be understood is a way of not knowing what was agreed to,
        # and the answer to not knowing is to ask.
        def self.load(path : String = ShaderTrust.default_path) : Store
          return new unless File.exists?(path)
          from_json(File.read(path))
        rescue JSON::ParseException | File::Error | IO::Error
          new
        end

        # Nilable digest, because the caller's digest is nil for a file
        # with no shaders and "no shaders" must never read as trusted —
        # there would be nothing for the trust to be *of*, and a stored
        # record matching `nil` would be a file trusted into the future
        # for whatever it later grows.
        def trusted?(file_key : String, digest : String?) : Bool
          return false unless digest
          @trusted[file_key]? == digest
        end

        # Deleted before it is inserted, so a re-grant moves the record
        # to the back of the insertion order rather than leaving it where
        # it first landed — otherwise `#trim!` would evict the file the
        # person uses every day in favour of one they trusted once.
        def trust!(file_key : String, digest : String) : Nil
          apply(file_key, digest)
          @changes << Change.new(file_key, digest)
        end

        def revoke!(file_key : String) : Nil
          apply(file_key, nil)
          @changes << Change.new(file_key, nil)
        end

        # One decision, to these records: a digest trusts, nil revokes.
        private def apply(file_key : String, digest : String?) : Nil
          @trusted.delete(file_key)
          if digest
            @trusted[file_key] = digest
            trim!
          end
        end

        # ADR-0024 §3's authored path: a shader you saved in burl's own
        # editor moves the file's digest, and this moves the stored
        # record with it instead of revoking it. Without it every save
        # from the editor would re-prompt you for trust in your own code.
        #
        # It only ever *carries* trust, never grants it. The record moves
        # only when it matches `before`, the digest the file had just
        # before the save. A file you never trusted stays untrusted, and
        # so does one whose shaders changed since you trusted them (a
        # peer's write you have not answered). Without that check, saving
        # one shader would quietly trust every shader somebody else put
        # in the file (coordinator's ruling m1, REVIEW 1506).
        #
        # `App#commit_authored_shader!` is the one caller. Anything that
        # writes a shader another way (`burl_shader_set`, a sync, an
        # outside `sqlite3`) is received and goes through the ordinary
        # re-check, which revokes. ADR-0024 §3 names the risk: reached
        # from anywhere else, this is a trust bypass with a friendly name.
        #
        # True when the record moved.
        def reauthor!(file_key : String, before : String?, after : String?) : Bool
          return false unless after
          return false unless trusted?(file_key, before)
          apply(file_key, after)
          # A move, not a trust: if another burl revoked this file (or
          # moved it elsewhere) after this one loaded, the save drops it.
          # A plain trust here would bring the revoked record back with a
          # new digest, which is TR2 itself (burl-shaderedit's catch).
          @changes << Change.new(file_key, after, conditional: true, expected: before)
          true
        end

        private def trim! : Nil
          while @trusted.size > MAX_RECORDS
            break unless oldest = @trusted.first_key?
            @trusted.delete(oldest)
          end
        end

        # Written whole, at the moment of the decision. Unlike
        # `Settings#save`, which rescues its own failure, a failure here is
        # **not** swallowed by this method: granting trust is something
        # the user just explicitly asked for, and silently not recording
        # it would leave them re-answering the same prompt every launch
        # with no idea why. The caller decides what to do with the
        # exception (see `App#trust_shaders!`, which reports it and keeps
        # the grant for the session).
        #
        # **Merged, not written whole (plan 186, TR2).** Several burls can
        # hold this file at once, one per open notebook, each loaded at
        # its own launch. Writing this process's snapshot would bring back
        # a record that another burl revoked after this one loaded, and a
        # revoke that another process can undo is not a revoke. So, under
        # a lock file beside the store, the file is read again as it is on
        # disk now, only this process's own decisions since load (in
        # order) are applied to it, and the result is written. The merged
        # records then become this process's view too, so it sees the
        # other burls' decisions from here on.
        #
        # A save that raises keeps this process's decisions, and the next
        # save applies them then. A trust or revoke applied late can
        # override a later decision another process made about the same
        # notebook. That is harmless only because one burl decides about a
        # given notebook (one instance per realpath; burl-mcp never
        # trusts). A second writer for one notebook would have to record
        # when it decided (burl-support's break pass).
        #
        # **Replaced, not rewritten in place.** The result goes to a
        # temporary file in the same directory, is fsynced, and is renamed
        # over the store, so an interrupted save leaves the previous file
        # whole. `File.write` truncated first, and a crash or full disk
        # mid-write lost every record (it failed closed, as `.load` reads
        # a corrupt file as "trust nothing", but everything had to be
        # agreed to again). This is `Settings`'s lock and replace
        # (`settings_lock.cr`, `Settings.replace`), written again here
        # because those are `Settings`' own protected methods with its own
        # spec seams.
        def save(path : String = ShaderTrust.default_path) : Nil
          dir = File.dirname(path)
          Dir.mkdir_p(dir) unless Dir.exists?(dir)
          Store.locked(path) do
            merged = Store.load(path)
            @changes.each { |change| merged.apply_change(change) }
            Store.replace(path, merged.to_json)
            @trusted = merged.trusted
            @changes.clear
          end
        end

        protected def apply_change(change : Change) : Nil
          return if change.conditional && @trusted[change.file_key]? != change.expected
          apply(change.file_key, change.digest)
        end

        # How long a save waits for another burl's save to finish.
        LOCK_WAIT = 500.milliseconds

        # Runs the block holding an exclusive lock on `.<name>.lock` beside
        # the store's real file (through any symlink, `Settings.resolve`).
        # A lock file that cannot be opened, or a filesystem that refuses
        # `flock` (NFS without a lock daemon, ENOLCK), saves without it
        # and says so on stderr, as `Settings.locked` does: the merge then
        # narrows the window to one read and one rename but no longer
        # closes it. A lock held past `.lock_wait` raises, and the caller
        # reports it.
        protected def self.locked(path : String, &) : Nil
          target = Settings.resolve(path)
          lock_path = File.join(File.dirname(target), ".#{File.basename(target)}.lock")
          lock = begin
            File.open(lock_path, "a")
          rescue error : File::Error
            if File::Info.writable?(File.dirname(lock_path))
              STDERR.puts "burl: could not open #{lock_path} (#{error.os_error || error.message}), saving shader trust without it"
            end
            return yield
          end
          begin
            deadline = Time.instant + lock_wait
            loop do
              lock.flock_exclusive(blocking: false)
              break
            rescue error : IO::Error
              errno = error.os_error
              unless errno.in?(Errno::EAGAIN, Errno::EWOULDBLOCK)
                STDERR.puts "burl: flock refused on #{lock_path} (#{errno || error.message}), saving shader trust without it"
                break
              end
              if Time.instant > deadline
                raise IO::TimeoutError.new("another burl held #{lock_path} for #{lock_wait.total_milliseconds.to_i} ms")
              end
              sleep 2.milliseconds
            end
            yield
          ensure
            lock.close
          end
        end

        protected def self.lock_wait : Time::Span
          LOCK_WAIT
        end

        # Writes `text` to a temporary file beside the store's real file,
        # fsyncs it, and renames it over that file. It mirrors
        # `Settings.replace` (burl-support's break pass found three things
        # a first copy lost):
        #
        # - **Through symlinks.** The target is `Settings.resolve(path)`,
        #   so a trust file a dotfiles manager linked stays a link, and
        #   the managed copy is still the one burl reads.
        # - **The file's mode.** An existing file's permissions are put on
        #   the temporary, so a trust file set to 0600 stays 0600.
        # - **A directory that refuses a temporary**, with the file itself
        #   writable, falls back to writing in place.
        #
        # A temporary left by a write that raised is deleted. One left by
        # a kill between the write and the rename stays, and the store
        # itself is untouched either way.
        protected def self.replace(path : String, text : String) : Nil
          target = Settings.resolve(path)
          mode = nil
          if existing = File.info?(target).try(&.permissions)
            raise File::AccessDeniedError.new("#{target} is not writable", file: target) unless File::Info.writable?(target)
            mode = existing
          end
          temp = File.join(File.dirname(target),
            ".#{File.basename(target)}.#{Process.pid}.#{Random::Secure.hex(4)}.tmp")
          begin
            File.open(temp, "w") do |file|
              File.chmod(temp, mode) if mode
              file.print(text)
              file.fsync
            end
            before_rename(temp)
            File.rename(temp, target)
          rescue ex : File::AccessDeniedError
            raise ex if existing.nil? || File.exists?(temp)
            File.open(target, "w", &.print(text))
          ensure
            File.delete?(temp)
          end
        end

        # Does nothing. A spec reopens it to stop a save between the
        # temporary and the rename.
        protected def self.before_rename(temp : String) : Nil
        end
      end
    end
  end
end
