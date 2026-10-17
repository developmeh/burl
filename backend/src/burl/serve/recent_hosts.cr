require "../discovery"
require "./known_hosts"
require "random/secure"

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
      def self.record!(base_url : String, name : String? = nil,
                       at : Time = Time.utc, path : String = self.path) : Nil
        uri = URI.parse(base_url)
        host = uri.host.presence
        return unless host
        port = (uri.port || Host::DEFAULT_PORT).to_u16
        label = (name.presence || host).gsub(/[\r\n]/, " ")
        Dir.mkdir_p(File.dirname(path))
        locked(path) do
          # `entries` has already folded spellings of one host into one,
          # so rewriting it is what collapses them in the file.
          kept = entries(path).to_h { |entry| {Discovery::Lister::Recent.key(entry.host), entry} }
          kept[Discovery::Lister::Recent.key(host)] = Entry.new(host, port, at, label)
          temp = "#{path}.#{Process.pid}.#{Random::Secure.hex(4)}.tmp"
          begin
            File.open(temp, "w") do |file|
              kept.each_value do |entry|
                file.puts("#{entry.host} #{entry.port} #{entry.pulled_at.to_rfc3339} #{entry.name}")
              end
            end
            File.rename(temp, path)
          ensure
            File.delete?(temp)
          end
        end
      rescue URI::Error | File::Error | IO::Error
        # A pull that finished is not failed by its bookkeeping: an
        # unwritable file only means the list will not try this host.
      end

      # How long `record!` waits for another process's write before it
      # gives up on recording this pull. A write holds the lock for a read
      # and a rename of a few lines, so this is only reached when a holder
      # has stopped.
      LOCK_WAIT = 2.seconds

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
      private def self.locked(path : String, &) : Nil
        File.open("#{path}.lock", "a") do |lock|
          deadline = Time.instant + LOCK_WAIT
          loop do
            lock.flock_exclusive(blocking: false)
            break
          rescue error : IO::Error
            raise error if Time.instant > deadline
            sleep 2.milliseconds
          end
          yield
        end
      end

      # The live list for the Serve panel. Pass the serving host's
      # fingerprint while this session serves, so its own row is hidden.
      # `launch` has no default: the panel runs on the frame's thread, and
      # a probe's lookup must not (`Lister::Launch`).
      def self.listing(own_fingerprint : String?, log : IO? = nil,
                       path : String = self.path,
                       known_hosts : String = KnownHosts.path,
                       mdns : Bool = true, *,
                       launch : Discovery::Lister::Launch) : Discovery::Lister
        Discovery::Lister.new(recent(path, known_hosts), own_fingerprint, log,
          mdns: mdns, launch: launch)
      end

      # Each entry with the fingerprint pinned for its host, if any, which
      # is where a recent row's suffix comes from (frame 05).
      def self.recent(path : String = self.path,
                      known_hosts : String = KnownHosts.path) : Array(Discovery::Lister::Recent)
        entries(path).map do |entry|
          Discovery::Lister::Recent.new(entry.host, entry.port, entry.name, entry.pulled_at,
            KnownHosts.fingerprint_for(entry.host, known_hosts))
        end
      end
    end
  end
end
