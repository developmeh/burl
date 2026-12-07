require "./platform"
require "./settings"
require "burl-backend/burl/atomic_replace"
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
      # `trusted` is a `Hash` from file key to digest, and its insertion
      # order is load-bearing: Crystal's `Hash` preserves it, JSON objects
      # preserve it, and `#trim!` evicts from the front. So the oldest
      # decision is the one that goes when the cap is reached.
      #
      # ## Per shader (plan 411, REVIEW 2247, SHADER-TRUST)
      #
      # Paul's item 1 A: trust is per shader, so a stranger's edit stops
      # only the shader it changed. `allowed` keeps, per file, the content
      # hash (`Shader.content_hash_of`) of each source this person allowed
      # with Enable, and `trusted` keeps the whole set's digest beside it,
      # which is what an older burl reads. A shader draws when its hash is
      # allowed, when the file's whole digest is trusted (a record written
      # before per-shader allows), or when a signature lets it
      # (`Burl::ShaderWrites`), none of which is decided here.
      #
      # `off` (item 3 A) is the files this person turned off in Settings:
      # nothing draws there, whoever signed it, until Enable. `stopped`
      # (item 4 A) is, per file, the shaders burl was drawing when it
      # died, which stay off until turned on. `drawn` is the hashes that
      # have finished a frame on this machine, so a shader is marked only
      # the first time it draws (`FirstDraw`). All of it is this machine's
      # and never the file's, for the reason the header gives.
      class Store
        include JSON::Serializable

        @[JSON::Field(key: "trusted")]
        property trusted : Hash(String, String) = {} of String => String

        @[JSON::Field(key: "allowed")]
        property allowed : Hash(String, Array(String)) = {} of String => Array(String)

        @[JSON::Field(key: "off")]
        property off : Array(String) = [] of String

        @[JSON::Field(key: "stopped")]
        property stopped : Hash(String, Array(String)) = {} of String => Array(String)

        @[JSON::Field(key: "drawn")]
        property drawn : Array(String) = [] of String

        # The most hashes `drawn` keeps, oldest first out. A shader evicted
        # from it is marked again the next time it draws, which costs one
        # small write: the safe direction.
        MAX_DRAWN = 1024

        # The most allowed hashes one file keeps.
        MAX_ALLOWED = 256

        # What this process decided since it loaded or last saved, in
        # order, each as the edit it makes to a store. `#save` replays
        # these onto the file as it is on disk now, rather than writing
        # this process's whole snapshot over it (plan 186, TR2). A
        # snapshot would bring back a record another burl revoked after
        # this one loaded. A conditional decision (`#reauthor!`) checks
        # its condition again against the store it is replayed onto.
        @[JSON::Field(ignore: true)]
        @changes = [] of Proc(Store, Nil)

        def initialize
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
        # and the answer to not knowing is to ask. A file a newer burl
        # wrote with keys this one does not know reads the same way
        # (`JSON::Serializable` ignores them), and is merged, not lost,
        # because a save replays decisions onto what is on disk.
        def self.load(path : String = ShaderTrust.default_path) : Store
          return new unless File.exists?(path)
          from_json(File.read(path))
        rescue JSON::ParseException | File::Error | IO::Error
          new
        end

        # Nilable digest, because the caller's digest is nil for a file
        # with no shaders and "no shaders" must never read as trusted --
        # there would be nothing for the trust to be *of*, and a stored
        # record matching `nil` would be a file trusted into the future
        # for whatever it later grows.
        def trusted?(file_key : String, digest : String?) : Bool
          return false unless digest
          @trusted[file_key]? == digest
        end

        # Whether this person allowed the source with content hash `hash`
        # in this file with Enable.
        def allowed?(file_key : String, hash : String) : Bool
          @allowed[file_key]?.try(&.includes?(hash)) || false
        end

        def off?(file_key : String) : Bool
          @off.includes?(file_key)
        end

        # The shaders burl died drawing in this file, by content hash.
        def stopped_in(file_key : String) : Array(String)
          @stopped[file_key]? || [] of String
        end

        def drawn?(hash : String) : Bool
          @drawn.includes?(hash)
        end

        # Enable: the whole set's digest, as before, and each of `hashes`,
        # the sources that were waiting. It also turns the file back on
        # and clears what was stopped in it (item 3 A: Enable is the way
        # back from Turn off). Deleted before inserted, so a re-grant
        # moves the record to the back of the insertion order rather than
        # leaving it where it first landed -- otherwise `#trim!` would
        # evict the file the person uses every day in favor of one they
        # trusted once.
        def trust!(file_key : String, digest : String, hashes : Enumerable(String) = [] of String) : Nil
          list = hashes.to_a
          decide do |store|
            store.put_digest(file_key, digest)
            store.allow(file_key, list)
            store.off.delete(file_key)
            store.stopped.delete(file_key)
          end
        end

        # Turn off: this file draws nothing, whoever signed it. The whole
        # digest goes too, so an older burl reading this store agrees.
        def revoke!(file_key : String) : Nil
          decide do |store|
            store.put_digest(file_key, nil)
            store.off.delete(file_key)
            store.off << file_key
            store.trim_off
          end
        end

        # Item 4: burl died while drawing `hash` in this file.
        def stop!(file_key : String, hash : String) : Nil
          decide do |store|
            list = (store.stopped[file_key] ||= [] of String)
            list << hash unless list.includes?(hash)
          end
        end

        # Turn it on: `hash` draws again, and is marked again the first
        # time it does.
        def unstop!(file_key : String, hash : String) : Nil
          decide do |store|
            next unless list = store.stopped[file_key]?
            list.delete(hash)
            store.stopped.delete(file_key) if list.empty?
          end
        end

        # These hashes finished a frame here, so they are not marked again.
        def drawn!(hashes : Enumerable(String)) : Nil
          list = hashes.to_a
          decide do |store|
            list.each { |hash| store.drawn << hash unless store.drawn.includes?(hash) }
            store.drawn.shift(store.drawn.size - MAX_DRAWN) if store.drawn.size > MAX_DRAWN
          end
        end

        # Applies `change` here now, and keeps it to replay at `#save`.
        private def decide(&change : Store -> Nil) : Nil
          change.call(self)
          @changes << change
        end

        protected def put_digest(file_key : String, digest : String?) : Nil
          @trusted.delete(file_key)
          return unless digest
          @trusted[file_key] = digest
          trim!
        end

        protected def allow(file_key : String, hashes : Array(String)) : Nil
          return if hashes.empty?
          list = @allowed.delete(file_key) || [] of String
          hashes.each { |hash| list << hash unless list.includes?(hash) }
          list.shift(list.size - MAX_ALLOWED) if list.size > MAX_ALLOWED
          @allowed[file_key] = list
          @allowed.shift if @allowed.size > MAX_RECORDS
        end

        protected def trim_off : Nil
          @off.shift(@off.size - MAX_RECORDS) if @off.size > MAX_RECORDS
        end

        # ADR-0024 §3's authored path: a shader you saved in burl's own
        # editor keeps its trust instead of asking again. Without it every
        # save from the editor would re-prompt you for trust in your own
        # code.
        #
        # It only ever *carries* trust, never grants it. Per shader, the
        # new source `after_hash` is allowed only if the one it replaced,
        # `before_hash`, was allowed, or the whole set was trusted at
        # `before`. A file you never trusted stays untrusted, and so does
        # a shader somebody else changed since you allowed it (a peer's
        # write you have not answered). Without that check, saving one
        # shader would quietly trust whatever somebody else put in the
        # file (coordinator's ruling m1, REVIEW 1506). The whole digest
        # moves from `before` to `after` the same way, as it always did.
        # A new shader (`before_hash` nil) is carried only by the whole
        # digest. A peer's write is another hash, and is never carried.
        #
        # `App#commit_authored_shader!` is the one caller. Anything that
        # writes a shader another way (`burl_shader_set`, a drain, an
        # outside `sqlite3`) is received and waits, since its hash was
        # never allowed. ADR-0024 §3 names the risk: reached from
        # anywhere else, this is a trust bypass with a friendly name.
        #
        # Replayed at `#save` as a condition, not a result: if another
        # burl turned the file off after this one loaded, nothing moves.
        # True when anything moved here.
        def reauthor!(file_key : String, before : String?, after : String?,
                      before_hash : String? = nil, after_hash : String? = nil) : Bool
          moved = false
          decide do |store|
            whole = store.trusted?(file_key, before)
            one = before_hash ? store.allowed?(file_key, before_hash) : false
            next unless whole || one
            if whole && after
              store.put_digest(file_key, after)
              moved = true
            end
            if after_hash
              store.allow(file_key, [after_hash])
              moved = true
            end
          end
          moved
        end

        private def trim! : Nil
          while @trusted.size > MAX_RECORDS
            break unless oldest = @trusted.first_key?
            @trusted.delete(oldest)
          end
        end

        # Takes the merged store's records as this process's view, so it
        # sees the other burls' decisions from here on.
        private def adopt!(merged : Store) : Nil
          @trusted = merged.trusted
          @allowed = merged.allowed
          @off = merged.off
          @stopped = merged.stopped
          @drawn = merged.drawn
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
            @changes.each &.call(merged)
            Store.replace(path, merged.to_json)
            adopt!(merged)
            @changes.clear
          end
        end

        # How long a save waits for another burl's save to finish.
        LOCK_WAIT = 500.milliseconds

        # Runs the block holding an exclusive lock on `.<name>.lock` beside
        # the store's real file (through any symlink, `AtomicReplace.resolve`).
        # A lock file that cannot be opened, or a filesystem that refuses
        # `flock` (NFS without a lock daemon, ENOLCK), saves without it
        # and says so on stderr, as `Settings.locked` does: the merge then
        # narrows the window to one read and one rename but no longer
        # closes it. A lock held past `.lock_wait` raises, and the caller
        # reports it. The mechanics are `AtomicReplace.locked`, shared with
        # `Settings`.
        protected def self.locked(path : String, &) : Nil
          AtomicReplace.locked(path, "shader trust", lock_wait,
            ->(lock : File) { lock.flock_exclusive(blocking: false); nil }) { yield }
        end

        protected def self.lock_wait : Time::Span
          LOCK_WAIT
        end

        # Writes `text` to a temporary file beside the store's real file,
        # fsyncs it, and renames it over that file, through
        # `AtomicReplace.replace`, the one `Settings` uses too (a first copy
        # here lost three things, which burl-support's break pass found):
        #
        # - **Through symlinks.** The target is `AtomicReplace.resolve(path)`,
        #   so a trust file a dotfiles manager linked stays a link, and
        #   the managed copy is still the one burl reads.
        # - **The file's mode.** An existing file's permissions are put on
        #   the temporary, so a trust file set to 0600 stays 0600.
        # - **A directory that refuses a temporary**, with the file itself
        #   writable, falls back to writing in place.
        #
        # A temporary left by a write that raised is deleted. One left by
        # a kill between the write and the rename stays until the next
        # save sweeps it (`AtomicReplace.sweep_temporaries`), and the store
        # itself is untouched either way.
        protected def self.replace(path : String, text : String) : Nil
          AtomicReplace.replace(path, text, nil,
            ->(io : IO, written : String) { io.print(written); nil },
            ->(temp : String) { before_rename(temp) })
        end

        # Does nothing. A spec reopens it to stop a save between the
        # temporary and the rename.
        protected def self.before_rename(temp : String) : Nil
        end
      end
    end
  end
end
