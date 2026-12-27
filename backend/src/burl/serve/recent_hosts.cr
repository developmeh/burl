require "../discovery"
require "./known_hosts"
require "./known_host_keys"
require "./sync_record"
require "../atomic_replace"
require "../terminal_text"

module Burl
  module Serve
    # Where this client last pulled from: one line per host, with the port,
    # when, and the name it had (plan 411 D1b, option J1). The Serve
    # panel's list tries each of these by address, which is the only way
    # it finds a host over a routed VPN such as WiFiman, where mDNS does
    # not reach.
    #
    # A separate file from `known_hosts`, which holds a host and its
    # fingerprint and nothing else, so that a pin file stays a pin file.
    # Unlike a pin, a line here is rewritten: the newest pull from a host
    # wins, port and name included, because a stale port is only a probe
    # that misses.
    #
    # The line is `<host> <port> <pulled-at> <name>`, with the name last
    # because it may hold spaces.
    module RecentHosts
      record Entry, host : String, port : UInt16, pulled_at : Time, name : String

      def self.path : String
        File.join(Burl::Paths.config_dir, "recent_hosts")
      end

      # Read by the reader the panel's listing uses (`Lister::Recent.read`),
      # so a line one of them skips the other skips too.
      def self.entries(path : String = self.path) : Array(Entry)
        Discovery::Lister::Recent.read(path).map do |recent|
          Entry.new(recent.host, recent.port, recent.recorded_at, recent.name)
        end
      end

      # Records a finished pull from `base_url`. `name` is what the person
      # pulled from, when the caller knows it (a row in the list); without
      # one the host stands in, since no route tells a client a host's
      # name (plan 411 D1b, gap J).
      #
      # `log` hears about a lock that was refused or never came, the only
      # failures here that are not a plain unwritable file.
      def self.record!(base_url : String, name : String? = nil,
                       at : Time = Time.utc, path : String = self.path, *,
                       log : IO = TerminalText::ERROR, try_lock : TryLock = TRY_LOCK) : Nil
        uri = URI.parse(base_url)
        host = uri.host.presence
        return unless host
        port = (uri.port || Host::DEFAULT_PORT).to_u16
        label = (name.presence || host).scrub.gsub(/[\r\n]/, " ")
        Dir.mkdir_p(File.dirname(path))
        locked(path, log, try_lock) do
          # `entries` has already folded spellings of one host into one,
          # so rewriting it is what collapses them in the file.
          kept = entries(path).to_h { |entry| {Discovery::Lister::Recent.key(entry.host), entry} }
          key = Discovery::Lister::Recent.key(host)
          # A pull that finished before the one already recorded, whose
          # record arrives late, keeps the newer entry, the same rule the
          # reader applies to two spellings.
          newer = kept[key]?
          kept[key] = Entry.new(host, port, at, label) unless newer && newer.pulled_at > at
          text = String.build do |io|
            kept.each_value do |entry|
              io.puts("#{entry.host} #{entry.port} #{entry.pulled_at.to_rfc3339} #{entry.name}")
            end
          end
          # `AtomicReplace.replace` (plan 186 backlog): a recent_hosts a
          # dotfiles manager linked stays a link, and the temporary is
          # fsynced before the rename. The lock stays this module's own,
          # because a pull that cannot get it is skipped, not refused.
          AtomicReplace.replace(path, text, nil, ->(io : IO, written : String) { io << written; nil })
        end
      rescue URI::Error | File::Error | IO::Error
        # A pull that finished is not failed by its bookkeeping: an
        # unwritable file only means the list will not try this host.
      end

      # How long `record!` waits for another process's write before it
      # gives up on recording this pull. A write holds the lock for a read
      # and a rename of a few lines, so this is only reached when a holder
      # has stopped or slowed to a crawl. Under kcov one did (BUG
      # RECENTFLAKE, 2026-10-30).
      LOCK_WAIT = 2.seconds

      # The end of the line logged when the wait runs out. The two-writer
      # spec reads it to tell a skipped pull from a lost one, so it is
      # spelled once, here.
      NOT_RECORDED = "this pull is not recorded"

      # Holds a `flock` on a lock file beside `path` across the whole
      # read-modify-rename, so that two processes recording at once both
      # land; without it the last rename wins and the other host is lost.
      # A lock file rather than `path` itself, because the rename replaces
      # `path`'s inode and a lock on the old one guards nothing. The lock
      # file stays in the config directory, empty, and that is fine:
      # nothing reads it, and deleting it would race a writer that has it
      # open.
      #
      # Non-blocking attempts in a loop rather than `flock_exclusive`'s
      # blocking form, which polls every 100 ms: two processes recording 200
      # hosts each, contending throughout, finished in about a second
      # (2026-10-17), so that interval would be most of every contended
      # record.
      #
      # Only EWOULDBLOCK means another writer holds the lock. Any other
      # errno (ENOLCK, EINVAL) is a filesystem that refuses `flock`, where
      # waiting would only skip every pull; there the write goes ahead
      # unlocked, as before the lock existed, and says so once.
      private def self.locked(path : String, log : IO, try_lock : TryLock, &) : Nil
        File.open("#{path}.lock", "a", perm: Burl::Paths::PRIVATE_FILE) do |lock|
          Burl::Paths.narrow_lock(lock)
          deadline = Time.instant + LOCK_WAIT
          loop do
            try_lock.call(lock)
            break
          rescue error : IO::Error
            errno = error.os_error
            unless errno.in?(Errno::EAGAIN, Errno::EWOULDBLOCK)
              log.puts("burl: recent_hosts: flock refused (#{errno || error.message}), recording without the lock")
              break
            end
            if Time.instant > deadline
              log.puts("burl: recent_hosts: #{path}.lock still held after #{LOCK_WAIT.total_seconds.to_i} s (#{errno}), #{NOT_RECORDED}")
              return
            end
            sleep 2.milliseconds
          end
          yield
        end
      end

      # One non-blocking attempt at the lock. A spec passes one that
      # raises, standing in for a filesystem without `flock`.
      alias TryLock = Proc(File, Nil)

      TRY_LOCK = ->(lock : File) { lock.flock_exclusive(blocking: false); nil }

      # The live list for the Serve panel. Pass the serving host's
      # fingerprints, its old key's and its key pair's, so its own row is
      # hidden. `launch` has no default: the panel runs on the frame's
      # thread, and a probe's lookup must not (`Lister::Launch`).
      def self.listing(own_fingerprint : String?, log : IO? = nil,
                       path : String = self.path,
                       known_hosts : String = KnownHosts.path,
                       mdns : Bool = true, *,
                       launch : Discovery::Lister::Launch,
                       own_new_fingerprint : String? = nil,
                       keys : String = KnownHostKeys.path,
                       remembered : Array(SyncRecord::Entry) = [] of SyncRecord::Entry) : Discovery::Lister
        Discovery::Lister.new(recent(path, known_hosts, keys), own_fingerprint, log,
          mdns: mdns, launch: launch, own_new_fingerprint: own_new_fingerprint,
          remembered: self.remembered(remembered, known_hosts, keys))
      end

      # The computers the sync record names, as the listing takes them.
      # Each gets the new keys its identity key signed for, which is how a
      # computer found on the network is known to be that one, and the key
      # pinned for its recorded host, which a Pull there must see proved.
      def self.remembered(entries : Array(SyncRecord::Entry), known_hosts : String = KnownHosts.path,
                          keys : String = KnownHostKeys.path) : Array(Discovery::Lister::Remembered)
        entries.map do |entry|
          line = KnownHosts.host_of(entry.url).try { |host| KnownHostKeys.entry_for(host, known_hosts, keys) }
          pinned = line.fingerprint if line && line.root == entry.computer
          held = KnownHostKeys.under_root(entry.computer, known_hosts, keys).map(&.fingerprint)
          held.unshift(pinned) if pinned
          Discovery::Lister::Remembered.new(entry.name, entry.url, entry.used_at, pinned, held.uniq!)
        end
      end

      # Each entry with the fingerprint pinned for its host, if any, and
      # the new key kept for it, if any. A recent row's suffix comes from
      # the new key when one is kept, else from the pin (frame 05).
      def self.recent(path : String = self.path,
                      known_hosts : String = KnownHosts.path,
                      keys : String = KnownHostKeys.path) : Array(Discovery::Lister::Recent)
        entries(path).map do |entry|
          Discovery::Lister::Recent.new(entry.host, entry.port, entry.name, entry.pulled_at,
            KnownHosts.fingerprint_for(entry.host, known_hosts),
            KnownHostKeys.entry_for(entry.host, known_hosts, keys).try(&.fingerprint))
        end
      end
    end
  end
end
