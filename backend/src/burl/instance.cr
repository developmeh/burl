require "socket"
require "./database"
require "./peer_uid"

module Burl
  # Reaching the burl that already has a given `.burl` open (#520).
  #
  # `burl://open/<path>` works from a cold start -- `ui.cr` resolves the
  # path and the rest of the program cannot tell how it arrived. What it
  # could not do until this file is reach a burl that is **already
  # running**, so clicking the link with burl open on that same database
  # opened a *second window* on it. `63209d89`'s close named that the
  # only defective outcome of the four a click can have.
  #
  # ## Transport only, and that split is this codebase's own rule
  #
  # Nothing here knows about raylib, windows or focus. `app_burl_links.cr`
  # states the principle for the address grammar -- *"`NoteRef` owns the
  # spelling ... and it is deliberately raylib-free so the grammar is
  # specced without a window. This file owns the other half"* -- and the
  # same split applies one layer down: **delivering a line between two
  # processes is specifiable with two fibers and no display**, and
  # raising a window is not. So the transport is here, in `backend/`,
  # where `backend/spec` can drive both ends; the action lives in `ui/`.
  #
  # That is also what keeps the hard half testable. A seam whose only
  # test is a desktop pass is a seam that gets tested once.
  #
  # ## The socket sits in the save lock's directory, under its own name
  #
  # The socket is named by the file's device and inode (`.identity`), so
  # a symlink and a hard link to the open notebook both reach it. The
  # save lock beside it is named by the same key and hash, with `.lock`
  # in place of `.sock` (`Database.lock_path_for`).
  #
  # **The shared directory inherits #416 exactly, and that is an argument
  # for the placement rather than against it.** Two burls running with different
  # `XDG_CACHE_HOME` take different save locks on one `.burl` today;
  # with this, they would also fail to find each other's socket and both
  # open a window. One directory, one bug, one fix -- where a socket
  # under `XDG_RUNTIME_DIR` would have had the same failure for a
  # *different* reason and needed its own.
  #
  # ## What a stale socket is, and why connecting is the test
  #
  # A socket file outlives the process that bound it -- a crash, a kill,
  # a reboot with a cache directory that survived. Its **presence proves
  # nothing**, so nothing here reads the directory to decide whether
  # burl is running. The test is a connect: refused means nobody is
  # listening and the file is debris, and debris is unlinked and
  # replaced. This is the same shape as `.parse_note` refusing to probe
  # a reader -- ask the question whose answer is the fact, not the one
  # whose answer correlates with it.
  module Instance
    class Error < Exception; end

    # One line, newline-terminated, UTF-8. Deliberately not JSON: the
    # only messages this carries are a verb and a path that has already
    # been resolved and checked by the sender, and a format with a
    # parser is a format with a second implementation.
    #
    # A newline is the terminator, so a path containing one cannot be
    # sent. `Database.database_file?` has already refused anything that
    # is not a real `.burl` by the time a caller gets here, and a
    # filename holding a newline is rejected below rather than truncated
    # -- silently delivering half a path would open the wrong file.
    MAX_REQUEST_BYTES = 4096

    # What a listener hands back to say it took the request. The sender
    # waits for it before exiting, so a click that reported success is a
    # click the running burl has actually queued.
    #
    # **Without this the sender cannot tell "delivered" from "connected
    # to a process that then died"**, and the difference decides whether
    # it should fall back to opening a window of its own.
    ACK = "ok"

    # What a listener hands back to say **this request is not for me**
    # (#520): the listener's `vet` looked at it and declined, and it was
    # not queued. To the sender it means what a refused connect means --
    # nobody took it -- so `.deliver_to_most_recent` moves on to the next
    # socket. That is the whole of how a `burl://note/<stable_id>` link
    # finds the one running burl whose notebook holds the note, rather
    # than the most recent one.
    NAK = "no"

    # "Is anybody holding this file" as a question that **changes
    # nothing**. Acked like any request and deliberately *not* queued, so
    # asking cannot raise somebody's window.
    #
    # It exists because a caller that must not hand off still has to be
    # able to find out that it would have. `ui.cr`'s harness guard is
    # that caller: a render run against a file somebody has open must
    # fail loudly rather than proceed quietly, and "loudly" needs the
    # fact without the side effect.
    PING = "ping"

    # In `Database.lock_dir`, named by a hash of `.identity`.
    def self.socket_path_for(path : String) : String
      socket_path_for_identity(identity(path))
    end

    def self.socket_path_for_identity(identity : String) : String
      key = Digest::SHA256.hexdigest(identity)[0, 32]
      File.join(Database.lock_dir, "#{key}.sock")
    end

    # Where a handoff socket can live, in the order they are tried: the
    # environment's `Database.lock_dir`, then the account's site (#416's,
    # `Database.account_lock_dir`).
    #
    # **Two sites because the first is per process** (plan 284). A burl
    # whose `XDG_CACHE_HOME` differs from the running one's looked in
    # another directory, found no socket, and opened a second window on a
    # notebook that was already open. The account's site is the same for
    # every process of the account, so a listener binds there too and a
    # sender asks there too. Where it is the same directory as the first
    # (no override set), cannot be made, or would make a socket path past
    # `SOCKET_PATH_MAX`, it is left out and nothing changes.
    def self.socket_dirs : Array(String)
      first = Database.lock_dir
      account = Database.account_lock_dir
      return [first] unless account
      return [first] if same_dir?(first, account)
      [first, account]
    end

    private def self.same_dir?(a : String, b : String) : Bool
      return File.expand_path(a) == File.expand_path(b) unless Dir.exists?(a) && Dir.exists?(b)
      File.same?(a, b)
    end

    # `.socket_path_for`'s name in every `.socket_dirs` directory that
    # can hold it, first site first.
    def self.socket_paths_for(path : String) : Array(String)
      name = File.basename(socket_path_for(path))
      socket_dirs.map { |dir| File.join(dir, name) }.select { |socket| socket.bytesize <= SOCKET_PATH_MAX }
    end

    # The name of a `.burl` that **both ends of a handoff will spell the
    # same way**: its device and inode, as `<dev>:<ino>`.
    #
    # The socket is keyed on this and the receiver compares the `open`
    # line against it, so the two always agree about what "the same
    # file" means. If they disagree, the socket matches and the message
    # is then silently discarded: the handoff appears to do nothing, with
    # no error on either side.
    #
    # A spelling cannot be the key. A hard link has its own realpath, so
    # a launch through one found no socket and started a second burl on
    # the open notebook (plan 285 backlog). A file replaced at the path,
    # by a sync tool's rename, is a new inode: a later launch on it opens
    # a window on the new file instead of raising the one still showing
    # the old.
    #
    # Raises `File::Error` when nothing is at `path`. `.deliver` and
    # `.holder?` answer false for that; any other caller must rescue it.
    def self.identity(path : String) : String
      key = Database.file_key(path) || raise File::NotFoundError.new("Unable to stat", file: path)
      "#{key[0]}:#{key[1]}"
    end

    # The kernel's limit on an `AF_UNIX` path, and it is **107 bytes of
    # the whole path**, not of a component.
    #
    # Found by running, not by reading: the first spec run raised
    # `ArgumentError: Path size exceeds the maximum size of 107 bytes`
    # out of `UNIXServer.new` -- **through `listen`, out of `ui.cr`, and
    # burl would not have opened at all.** A cache directory is user
    # controlled and unbounded; this socket sits under it; so the
    # feature could stop the program starting for a configuration that
    # has nothing to do with the feature.
    #
    # Measured: `/home/paulscoder/.cache/burl/locks/<32 hex>.sock` is
    # **72 bytes**, so an ordinary Linux home has 35 bytes of margin. A
    # longer user name, a deeper `XDG_CACHE_HOME`, or a spec harness
    # whose `TMPDIR` is already 143 characters (this repo's, under a
    # nix-shell) all cross it.
    #
    # ## `XDG_RUNTIME_DIR` was considered and lost, knowing this number
    #
    # The obvious response to a 107-byte cap is to move the socket to
    # `/run/user/<uid>`, which is short by design and is what that
    # directory exists for. **It was rejected deliberately, and the
    # reason is not the one that first suggested `cache_dir`.**
    #
    # The socket and the save lock both answer *"which file is this"*.
    # Taken from **one derivation in one directory**, `#416` -- two burls
    # with different `XDG_CACHE_HOME` failing to see each other -- is one
    # bug with one fix. Split them, and there is a new class: two burls
    # that agree about the lock and disagree about the socket, or the
    # reverse. **A feature quietly unavailable on an exotic path is a
    # smaller problem than two identity mechanisms that can disagree**,
    # and this file already spent a defect on exactly that (see
    # `.identity`, which says what a socket and a message that spell one
    # file two ways do).
    #
    # So the trade is: shared fate with the lock, bought with a cap that
    # an ordinary home clears by 35 bytes, and a degradation that is
    # announced rather than silent.
    SOCKET_PATH_MAX = 107

    # Is a handoff even addressable for this database?
    #
    # `false` degrades every caller to **exactly the behaviour before
    # this file existed**: `deliver` reports nobody home, `listen` takes
    # nothing, and burl opens its own window.
    #
    # **It is not silent, and that was a correction.** The first version
    # degraded quietly on the argument that the status quo needs no
    # announcement. That is the reasoning behind every
    # silently-unavailable feature this project has lost days to --
    # #205's missing `.rules`, #233's Xvfb probe, and the harness
    # opt-out in this very branch, all of which were *correct* states
    # that said nothing. A person whose handoff never works deserves one
    # sentence about why, and the next reader deserves it more.
    #
    # The sentence is `ui.cr`'s, printed once per launch. This stays a
    # predicate: called from `deliver`, `listen` and the guard, it would
    # otherwise say the same thing three times for one start.
    def self.addressable?(db_path : String) : Bool
      socket_path_for(db_path).bytesize <= SOCKET_PATH_MAX
    rescue File::Error
      # `socket_path_for` stats the file, which raises for a file that went
      # away between a caller's check and this one.
      false
    end

    # Whether a live burl is holding `db_path` right now.
    #
    # A connect, never a directory read: a socket file outlives the
    # process that bound it, so its presence is not the fact being asked
    # about. Same debris handling as `.deliver`, which is why they are
    # one function underneath.
    def self.holder?(db_path : String) : Bool
      exchange(db_path, PING)
    end

    # `.holder?` by `.identity` rather than by path, for a file that may
    # not exist: a spec asks whether anything answers for an inode that
    # has been freed, without waiting for the kernel to reuse it
    # (`instance_spec.cr`).
    def self.holder_of?(identity : String) : Bool
      exchange_at(socket_path_for_identity(identity), PING)
    end

    # Hand `request` to a burl already holding `db_path`, and say whether
    # one took it.
    #
    # `false` means *nobody is listening* -- no socket, a refused
    # connect, or a listener that went away mid-exchange. Every one of
    # those is the same instruction to the caller: carry on starting.
    # **A raise here would be a link that reported an error when the
    # honest answer is "open it yourself".**
    def self.deliver(db_path : String, request : String) : Bool
      exchange(db_path, request)
    end

    # Deliver `request` to the MOST RECENTLY OPENED running burl, whatever
    # file it has open; true when one acknowledged (#520 S2).
    #
    # For a request that names no file -- an import link names a SOURCE on
    # another machine, and whoever made it cannot know which notebook is
    # open here -- so there is no per-file socket to address. **This is a
    # deliberate guess, and Paul picked it over the alternative** (fork A,
    # 2026-09-23): a picker whenever a burl is running would always ask
    # which notebook, and he chose not to be asked, with the stated cost
    # that with two notebooks open the import prompt can land in the
    # window he did not mean. The prompt still asks before anything is
    # merged, so the wrong window costs a Cancel, not a merge.
    #
    # "Most recently opened" is the socket file's mtime: a socket is
    # bound when its burl opens a file, and nothing touches it after.
    # The directory is read only to ORDER the candidates; whether one is
    # running is still the connect, on this file's own rule -- a stale
    # socket fails to answer and the next newest is tried.
    def self.deliver_to_most_recent(request : String, dir : String? = nil) : Bool
      sockets_newest_first(dir).any? { |path| exchange_at(path, request) }
    end

    # The sockets in `dir`, or in every `.socket_dirs` site when it is nil,
    # most recently bound first. A burl that bound at both sites is listed
    # twice and asked twice at worst, which is two connects, not two
    # windows: the second ask is the same listener's same answer.
    private def self.sockets_newest_first(dir : String?) : Array(String)
      dirs = dir ? [dir] : socket_dirs
      sockets = dirs.flat_map { |each| Dir.glob(File.join(each, "*.sock")) }.compact_map do |path|
        {path, File.info(path).modification_time}
      rescue File::Error
        nil
      end
      sockets.sort_by { |(_, mtime)| mtime }.reverse!.map(&.first)
    end

    # How long a silent socket gets on its second chance (#520). Long
    # against `EXCHANGE_TIMEOUT` on purpose: this is paid only when a burl
    # has already failed to answer once, and what it buys is not opening a
    # second window on a notebook that burl may be holding.
    NOTE_PATIENCE = 10.seconds

    # A socket that stayed silent through the retry: a burl that is alive
    # and may hold the note, so the caller must not open a window on the
    # notebook it serves. `waited` is how long each attempt waited before
    # giving up (first, then the retry), measured, for the refusal's span.
    record BusySocket, path : String, waited : Array(Time::Span) do
      # The socket's name without `.sock`: a hash of the notebook's
      # device and inode. What a span may carry where a path may not
      # (ADR-0044).
      def path_hash : String
        File.basename(path, ".sock")
      end
    end

    # The outcome of offering a `note` link to every running burl.
    record NoteDelivery, taken : Bool, busy : Array(BusySocket)

    # Offer `request` (a `note <url>` line) newest first, like
    # `.deliver_to_most_recent`, except that **silence is not a no**
    # (Paul, 2026-09-25: never a second window on a notebook that is
    # already open). A silent socket is asked once more with
    # `patience`; one that is still silent is reported in `busy` rather
    # than skipped.
    #
    # A retry can deliver twice: the first request may still be read and
    # queued after this side gave up on it. For a note link that is two
    # moves to the same note, which is the same as one.
    def self.deliver_note(request : String, dir : String? = nil,
                          patience : Time::Span = NOTE_PATIENCE) : NoteDelivery
      busy = [] of BusySocket
      sockets_newest_first(dir).each do |path|
        waited = [] of Time::Span
        started = Time.instant
        answer = ask(path, request)
        if answer.silent?
          waited << Time.instant - started
          started = Time.instant
          answer = ask(path, request, patience)
        end
        return NoteDelivery.new(true, busy) if answer.ack?
        if answer.silent?
          waited << Time.instant - started
          busy << BusySocket.new(path, waited)
        end
      end
      NoteDelivery.new(false, busy)
    end

    # The one round trip both public questions are made of. Connect,
    # send a line, wait for the ack.
    #
    # **One function rather than two that agree**, because the debris
    # handling and the failure-is-`false` rule have to be identical: a
    # `.holder?` that answered differently from `.deliver` about the same
    # socket would send a caller down the wrong branch for a reason
    # nothing in either answer names.
    # Asked at each `.socket_dirs` site in turn, so a holder that bound
    # only at the account's site, because its environment named another
    # cache, is still found (plan 284).
    private def self.exchange(db_path : String, request : String) : Bool
      return false unless addressable?(db_path)
      socket_paths_for(db_path).any? { |path| exchange_at(path, request) }
    rescue File::Error
      # The file went after `addressable?` stat'ed it: nobody is holding it.
      false
    end

    # How long to wait for a peer that has accepted the connection to
    # answer.
    #
    # **This is not tuning, it is the difference between a slow start and
    # a hung one.** Without it, `#gets` waits forever, and the peer on
    # the other end of a socket in a cache directory is not guaranteed to
    # be a burl -- a path collision, a leftover from something else, or a
    # burl wedged in a debugger all read as "connected, saying nothing".
    # burl would then hang at startup rather than opening, which is worse
    # than every outcome the handoff exists to improve on.
    #
    # Generous against what it measures: both ends are on this machine
    # and the exchange is one line each way, so a peer that needs two
    # seconds is a peer that is not going to answer.
    EXCHANGE_TIMEOUT = 2.seconds

    # The user a socket's listener must run as for a request to be sent to
    # it: this process's own. A socket another user's process accepted is
    # answered as nobody being there. A seam so a spec can stand in for
    # another user.
    class_property expected_uid : UInt32 = PeerUid.own

    # The round trip, against a socket path rather than a database path,
    # because `.bind` has to ask the same question about a socket it is
    # *failing to bind* and there is no database handy to derive it from.
    private def self.exchange_at(path : String, request : String) : Bool
      ask(path, request).ack?
    end

    # What came back from one round trip (#520). `exchange_at` folds all
    # but `Ack` into `false`, which is right for every question except
    # one: for a `note` link, **a burl too busy to answer in time is not
    # a burl that declined** -- it may be the holder, and treating its
    # silence as a no is what opens a second window on its notebook.
    #
    #   - `Ack`    took it.
    #   - `Nak`    answered, and declined (its vet said no).
    #   - `Silent` connected, and said nothing before the timeout: alive
    #              and busy, or wedged. Only this one is worth a retry.
    #   - `Absent` nobody there: no file, a refused connect (debris), or a
    #              peer that hung up.
    enum Answer
      Ack
      Nak
      Silent
      Absent
    end

    private def self.ask(path : String, request : String, timeout : Time::Span = EXCHANGE_TIMEOUT) : Answer
      raise Error.new("a request cannot contain a newline: #{request.inspect}") if request.includes?('\n')
      return Answer::Absent unless File.exists?(path)

      socket = begin
        UNIXSocket.new(path)
      rescue Socket::ConnectError
        # Debris: the file is there and nobody is behind it. **Not
        # unlinked here**, deliberately -- a connect that fails and a
        # delete that follows it are two moments, and another burl can
        # bind in between, in which case this would delete a live
        # socket. `.bind` is the one place that clears debris, because
        # it is the only caller that needs it gone and it holds the
        # outcome either way.
        return Answer::Absent
      rescue IO::Error
        # Anything else the connect itself can fail with -- a path that
        # is not a socket, a permission change -- and it means what the
        # refusal means: carry on starting.
        return Answer::Absent
      end

      begin
        return Answer::Absent unless PeerUid.allowed?(socket, expected_uid)
        socket.read_timeout = timeout
        socket.write_timeout = timeout
        socket.puts(request)
        socket.flush
        case socket.gets.try(&.chomp)
        when ACK then Answer::Ack
        when NAK then Answer::Nak
        else          Answer::Absent
        end
      rescue IO::TimeoutError
        # Connected and said nothing in time. Its own answer, because
        # for a note link it is the one that must not read as a no.
        Answer::Silent
      rescue IO::Error
        # The peer went away mid-exchange: nobody took it.
        Answer::Absent
      ensure
        socket.close rescue nil
      end
    end

    # Whether a process is listening on the socket at `path`.
    def self.accepting?(path : String) : Bool
      return false unless File.exists?(path)
      UNIXSocket.new(path).close
      true
    rescue Socket::ConnectError | IO::Error
      false
    end

    # Listen for requests aimed at `db_path`, or `nil` when another burl
    # already holds it.
    #
    # `nil` is not a failure: it is the answer that says this process
    # should have handed off rather than started, and the only caller
    # has already tried `.deliver` before reaching here.
    #
    # `vet`, when given, is asked about every request except a ping before
    # it is queued, and a `false` answers `NAK` instead (#520). It runs in
    # the listener's own fiber -- see `Listener#handle` for why that is
    # safe for a read and would not be for anything that acts.
    def self.listen(db_path : String, vet : Proc(String, Bool)? = nil) : Listener?
      # Before anything else, because the alternative is an
      # `ArgumentError` out of `UNIXServer.new` that reaches `ui.cr` and
      # stops burl opening. See `SOCKET_PATH_MAX`.
      return nil unless addressable?(db_path)
      bind_all(socket_paths_for(db_path), vet)
    end

    # Bind at every path, or at none: `nil` when any is held by a live
    # burl, with what this call had bound already closed again. A holder
    # at the account's site alone is a burl of this account with another
    # cache directory, and it holds the file as surely as one at the first
    # site does (plan 284).
    private def self.bind_all(paths : Array(String), vet : Proc(String, Bool)?) : Listener?
      bound = [] of {UNIXServer, String}
      paths.each do |path|
        unless server = bind(path)
          bound.each do |(held, at)|
            held.close rescue nil
            File.delete(at) rescue nil
          end
          return nil
        end
        # 0700: the socket is this user's, and a mode a second user could
        # connect to would let them tell this burl which file to open.
        File.chmod(path, 0o700) rescue nil
        bound << {server, path}
      end
      bound.empty? ? nil : Listener.new(bound, vet)
    end

    # The socket a burl with **no file** listens on (#520 N4): an import
    # link is for whichever burl was opened most recently, and a burl that
    # has no file yet -- the cold-start picker above all -- is one. Before
    # this, a second link clicked while the picker was up found no socket
    # and started another burl beside it.
    #
    # One fixed name rather than one per process: a name per pid would be
    # debris nobody can tell from a live socket after a crash, and one
    # no-file burl at a time is plenty to be found. A second one gets
    # `nil` from `#bind` like any second opener of a held file, and keeps
    # its window.
    NO_FILE_SOCKET = "no-file.sock"

    # Listen as the burl with no file, or `nil` when another has that
    # socket. Requests arrive and are vetted exactly as `.listen`'s do.
    def self.listen_without_file(vet : Proc(String, Bool)? = nil, dir : String? = nil) : Listener?
      paths = (dir ? [dir] : socket_dirs).map { |each| File.join(each, NO_FILE_SOCKET) }
      return nil if paths.first.bytesize > SOCKET_PATH_MAX
      bind_all(paths.select { |path| path.bytesize <= SOCKET_PATH_MAX }, vet)
    end

    # Take the socket, or `nil` when a live burl already has it.
    #
    # ## Bind first, and only then ask why it failed
    #
    # **The obvious version unlinks any existing socket and then binds,
    # and it is wrong in a way that hides itself**: it can never report
    # "already held", because it removes the evidence before looking.
    # The `Socket::BindError` branch it appears to have is unreachable,
    # and the spec for the held case passes by *rebinding* -- two burls
    # then both believe they own the file and the first one's socket is
    # orphaned with its process still running.
    #
    # So the order is: bind, and if that fails, **ask the socket whether
    # anybody is behind it**. A live holder means this process should not
    # have got here and answers `nil`. A refused connect means debris,
    # which is the only case where unlinking is safe -- because "nobody
    # is listening" is the fact that makes the file meaningless rather
    # than somebody else's.
    private def self.bind(path : String) : UNIXServer?
      Paths.make_dirs(File.dirname(path), Paths::PRIVATE_DIR)
      begin
        return UNIXServer.new(path)
      rescue Socket::BindError
        # Fall through: in use, or debris, and only a connect tells them
        # apart.
      end

      return nil if exchange_at(path, PING)

      File.delete(path) rescue nil
      begin
        UNIXServer.new(path)
      rescue Socket::BindError
        # Somebody bound in the moment between the probe and this line.
        # They win; this process keeps its own window. Two clicks racing
        # to open one file is an ordinary thing for two clicks to do.
        nil
      end
    rescue ArgumentError
      # The backstop for `SOCKET_PATH_MAX`. `#listen` checks the length
      # before calling here, so this should be unreachable -- and it is
      # here anyway because the consequence of being wrong about that is
      # **burl not starting**, which is a great deal worse than a
      # handoff that does not happen. A guard whose failure mode is the
      # program not opening gets two.
      nil
    end

    # A burl's end of the handoff, **following whichever file it has open**
    # (#520).
    #
    # It used to be a `Listener` bound once, to the file burl was launched
    # on, and kept for the life of the process. File > Open, File > New,
    # Save as and the cold-start picker all change the file without
    # touching it, so a burl that had moved from X to Y went on answering
    # for X -- a double-click on X raised a window showing Y, and a click
    # on Y opened a second window beside the one already holding it.
    # Measured on master's binary before this: after a switch X -> Y, X
    # probed HELD and Y probed free; after File > New, X probed HELD.
    #
    # `#follow` is called with the path the app has open now, every frame;
    # it is a string comparison until the path changes, and then the old
    # socket is closed (and unlinked) before the new one is bound. `nil`
    # is "no file on disk", which binds `NO_FILE_SOCKET` (N4): a burl with
    # no file is still the most recent burl, and an import link is for it.
    #
    # `held` is `Database#holding?`. It turns false when another file was
    # renamed onto the path and the database let its key go; the socket
    # then closes and nothing is bound. Kept open, it would go on answering
    # for an inode that can be freed and given to a later notebook, whose
    # launch would then raise this window (plan 285 backlog).
    class Handoff
      getter identity : String? = nil
      @listener : Listener? = nil
      @followed : String? = nil
      @followed_held = true
      @started = false
      # Set while another burl answers where this one would listen.
      @waiting = false
      @ask_again = Time.instant

      # How often a waiting handoff looks for that burl to have gone.
      ASK_AGAIN_EVERY = 1.second

      def initialize(@vet : Proc(String, Bool)? = nil)
      end

      def follow(db_path : String?, held : Bool = true) : Nil
        if @started && db_path == @followed && held == @followed_held
          take_over if @waiting
          return
        end
        @started = true
        @followed = db_path
        @followed_held = held
        @listener.try(&.close)
        @listener = nil
        listen_to_followed
      end

      private def listen_to_followed : Nil
        @identity = nil
        @waiting = false
        db_path = @followed
        unless db_path && File.exists?(db_path)
          @listener = Instance.listen_without_file(@vet)
          wait_unless_bound
          return
        end
        return unless @followed_held
        # `nil` when another burl already holds the file: two windows on one
        # file is what File > Open did before the handoff existed, and this
        # one keeps its window rather than answering for a file somebody
        # else answers for, until that burl stops.
        @listener = Instance.listen(db_path, @vet)
        wait_unless_bound if Instance.addressable?(db_path)
        @identity = Instance.identity(db_path) if @listener
      rescue File::Error
        # The file went between the check and `identity`. Nothing bound.
        @identity = nil
      end

      private def wait_unless_bound : Nil
        @waiting = @listener.nil?
        @ask_again = Time.instant + ASK_AGAIN_EVERY
      end

      # A connect and nothing sent: a busy burl must not hold this window's
      # frame up waiting for an answer.
      private def take_over : Nil
        return if Time.instant < @ask_again
        @ask_again = Time.instant + ASK_AGAIN_EVERY
        db_path = @followed
        paths = if db_path && File.exists?(db_path)
                  Instance.socket_paths_for(db_path)
                else
                  Instance.socket_dirs.map { |dir| File.join(dir, NO_FILE_SOCKET) }
                end
        return if paths.any? { |path| Instance.accepting?(path) }
        listen_to_followed
      rescue File::Error
        # The file went: the next change of path binds afresh.
      end

      # Requests since the last call, from whichever socket is bound now.
      def take : Array(String)
        @listener.try(&.take) || [] of String
      end

      def close : Nil
        @listener.try(&.close)
        @listener = nil
      end
    end

    # The accepting half. Requests are queued rather than acted on, so
    # that the thing acting on them is the main loop rather than a fiber
    # holding a socket -- raylib is not reentrant and a window raised
    # from a fiber mid-frame is a different bug for somebody else to
    # find.
    #
    # One listener may own a socket at each `Instance.socket_dirs` site
    # (plan 284); every one feeds the one queue, and `path` is the first.
    class Listener
      getter path : String
      getter paths : Array(String)

      # The file made at each path, so that closing deletes no other.
      @made : Array(File::Info?)

      def initialize(@servers : Array({UNIXServer, String}), @vet : Proc(String, Bool)? = nil)
        @paths = @servers.map(&.[1])
        @made = @paths.map { |path| File.info?(path, follow_symlinks: false) }
        @path = @paths.first
        @queue = [] of String
        @mutex = Mutex.new
        @servers.each { |(server, _)| spawn { accept_loop(server) } }
      end

      # Every request queued since the last call, oldest first, and the
      # queue emptied.
      #
      # **Drained rather than peeked**, so a caller that takes one and
      # crashes does not replay it forever. The main loop calls this once
      # a frame; an empty array is the ordinary answer.
      def take : Array(String)
        @mutex.synchronize do
          taken = @queue
          @queue = [] of String
          taken
        end
      end

      def close : Nil
        @servers.each_with_index do |(server, at), index|
          ours = own_file?(at, @made[index])
          server.close(delete: false) rescue nil
          File.delete(at) rescue nil if ours
        end
      end

      private def own_file?(path : String, made : File::Info?) : Bool
        now = File.info?(path, follow_symlinks: false)
        !now.nil? && !made.nil? && now.same_file?(made)
      end

      private def accept_loop(server : UNIXServer) : Nil
        while socket = server.accept?
          spawn handle(socket)
        end
      rescue IO::Error
        # `#close` raced us. Ordinary shutdown.
      end

      private def handle(socket : UNIXSocket) : Nil
        # The sender's own timeout's mirror. A client that connects and
        # says nothing would otherwise hold this fiber for the life of
        # the process -- harmless one at a time and unbounded in
        # aggregate, which is the shape that only shows up under
        # something deliberate.
        socket.read_timeout = EXCHANGE_TIMEOUT
        socket.write_timeout = EXCHANGE_TIMEOUT
        line = socket.gets(MAX_REQUEST_BYTES, chomp: true)
        return unless line
        return if line.empty?
        # A ping is answered and **not queued**. Asking whether somebody
        # is holding the file must not be a way to raise their window --
        # see `PING`.
        unless line == PING
          # Declined requests are answered `NAK` and never queued (#520).
          #
          # **`vet` runs here, in this fiber, and that is safe only because
          # it reads.** The default execution context has one scheduler
          # (`Burl::Runtime` asserts it; on Crystal 1.21 the missing
          # `-Dpreview_mt` flag is no longer the reason), so this fiber runs
          # only while the frame loop is parked at its one `Fiber.yield`,
          # between frames, with no statement of its own in flight. Asking
          # a question there is the same as asking it at the top of the
          # next frame, and answers inside this exchange rather than a
          # frame later: queueing the question for the main loop to answer
          # would cost up to two frames, and at the 1 fps idle floor that
          # is the whole of `EXCHANGE_TIMEOUT`. Acting stays the main
          # loop's, which is what the class comment is about.
          #
          # A `vet` that raises declines: the sender then tries the next
          # burl, which is the direction to be wrong in.
          if (vet = @vet) && !(vet.call(line) rescue false)
            socket.puts(NAK)
            socket.flush
            return
          end
          @mutex.synchronize { @queue << line }
        end
        # Acked **after** queueing, so the sender's `true` means the
        # request is held by this process rather than merely received by
        # it.
        socket.puts(ACK)
        socket.flush
      rescue IO::Error
        # The sender went away. Nothing to do and nothing to report: the
        # request is either queued already or was never complete.
      ensure
        socket.close rescue nil
      end
    end
  end
end
