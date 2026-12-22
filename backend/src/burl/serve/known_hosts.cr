module Burl
  module Serve
    # The client's half of the SSH model: which fingerprint each host
    # answered with the first time, so a different one later is loud.
    #
    # ## What it holds, and what it must not
    #
    # One line per host: `<host> <fingerprint>`, and nothing else. **No
    # key, no code, no address it was fetched into.** A fingerprint is a
    # hash of a secret and not the secret, so this file is not a
    # credential store and does not want the permissions or the anxiety
    # of one -- which is exactly the property `~/.ssh/known_hosts` has and
    # the reason it is the model.
    #
    # It is keyed on the **host**, port excluded, for the same reason SSH
    # keys on a host: a machine that moves from 7373 to 7374 is the same
    # machine, and a pin that failed over a port number would teach
    # somebody to ignore the failure.
    #
    # ## Why it is outside the `.burl`
    #
    # ADR-0034 already argued this in its rejected alternatives, about a
    # different thing carried in the same direction: what a client may
    # reasonably keep is "the address it fetched from", because "that is a
    # fact about the client's own history and evidence about nothing".
    # Anything written *into* the served bytes is inherited by every `cp`
    # of them (#224), so a pin inside the database would be a claim every
    # copy of that database made about a machine most of them had never
    # met. It is machine state, so it lives where machine state lives.
    module KnownHosts
      class Mismatch < Exception; end

      # `${XDG_CONFIG_HOME:-~/.config}/burl/known_hosts`, beside
      # `device_id` and `serve_host_key` -- through `Burl::Paths` since
      # #94, which is what makes "beside" structural rather than a
      # coincidence three functions maintained separately.
      def self.path : String
        File.join(Burl::Paths.config_dir, "known_hosts")
      end

      # The host part of a base URL, which is what a pin is keyed on. A
      # URL with no host at all is not a thing to pin, so it comes back
      # `nil` and the caller declines to pin rather than inventing a key.
      def self.host_of(base_url : String) : String?
        URI.parse(base_url).host.presence
      rescue URI::Error
        nil
      end

      # The fingerprint pinned for `host`, however either side spells it:
      # `Nixos.local`, `nixos.local.` and `nixos.local` are one machine, and
      # a lookup that missed one would pin that machine again, on first
      # use, under a second line that agrees with whatever answers. The
      # rule is `Discovery::Lister::Recent.key`, the one `recent_hosts`
      # uses, so a recent row and its pin cannot disagree about which host
      # is which.
      def self.fingerprint_for(host : String, path : String = self.path) : String?
        pins_for(host, path).first?.try(&.[1])
      end

      # Every line naming `host`, as `{spelling, fingerprint}`, in file
      # order. The first is the pin rather than the exact spelling's: a
      # file written before spellings folded can hold a second line for one
      # host, pinned on first use of the second spelling, and that is the
      # line with no history behind it.
      private def self.pins_for(host : String, path : String) : Array({String, String})
        key = Discovery::Lister::Recent.key(host)
        pins = [] of {String, String}
        each_line(path) do |name, fingerprint|
          pins << {name, fingerprint} if Discovery::Lister::Recent.key(name) == key
        end
        pins
      end

      # Append a pin. Never rewrites an existing line: a pin that changed
      # itself would be a pin that cannot fail, and this file's only job
      # is to fail.
      def self.pin!(host : String, fingerprint : String, path : String = self.path) : Nil
        return unless pins_for(host, path).empty?
        Dir.mkdir_p(File.dirname(path))
        File.open(path, "a") { |file| file.puts("#{host} #{fingerprint}") }
      end

      # Drops every line naming `host`, so its next meeting is a first one.
      # Written through a file renamed over `path`; every other line stays as
      # it is.
      def self.unpin!(host : String, path : String = self.path) : Nil
        return if pins_for(host, path).empty?
        key = Discovery::Lister::Recent.key(host)
        kept = File.read_lines(path).reject do |line|
          name = line.strip.partition(' ').first
          !name.empty? && !name.starts_with?('#') && Discovery::Lister::Recent.key(name) == key
        end
        temp = "#{path}.#{Random::Secure.hex(8)}.new"
        begin
          File.open(temp, "w") { |file| kept.each { |line| file.puts(line) } }
          File.rename(temp, path)
        rescue ex
          File.delete?(temp)
          raise ex
        end
      end

      # What a first-time or a repeat connection did. The caller prints
      # it; nothing here writes to a terminal.
      enum Verdict
        # There was no pin, and there is now.
        Pinned
        # There was a pin, and it matched.
        Matched
        # There is no host to key on, so nothing was pinned. A raw IPv6
        # literal or a malformed URL -- rare, and better than a pin under
        # the empty string that every such URL would then share.
        Unpinnable
        # There was no pin, and the caller asked for none yet: the phone
        # meets a home whose word a person has still to type, and pins it
        # only once the word matches (REVIEW 2611 N1).
        Unpinned
      end

      # Pin on first use, refuse on a change. The whole model, in one
      # method, so that every caller gets the same answer and the same
      # sentence. `pin` false still refuses a change against a pin already
      # kept; it only leaves a first use unpinned. `shown` is the new key
      # kept for the host and the one it offers now, when it has both: a
      # refusal then names those two, as "kept" and "offered".
      def self.check!(base_url : String, fingerprint : String,
                      path : String = self.path, *, pin : Bool = true,
                      shown : {String, String}? = nil) : Verdict
        host = host_of(base_url)
        return Verdict::Unpinnable unless host

        pins = pins_for(host, path)
        if pins.empty?
          return Verdict::Unpinned unless pin
          pin!(host, fingerprint, path)
          return Verdict::Pinned
        end
        known = pins.first[1]
        return Verdict::Matched if known == fingerprint

        # SSH's shape, and its tone. The sentence has to carry three
        # things a person needs at once: that nothing was fetched, both
        # fingerprints so they can be compared against the host's screen,
        # and where the pin lives -- because accepting a legitimate change
        # (a reinstalled machine, a lost config directory) means editing
        # that file, and a refusal that does not say how to proceed is a
        # refusal somebody works around by deleting something larger. Lines
        # are named as the file spells them, which may not be how this URL
        # spelled the host, and all of them: removing only the first would
        # hand the host to the next, silently.
        spellings = pins.map(&.[0])
        remove = spellings.size == 1 ? "the #{spellings[0]} line" : "all #{spellings.size} lines for it (#{spellings.join(", ")})"
        both = shown ? "kept #{shown[0]}, offered #{shown[1]}" : "pinned #{known}, offered #{fingerprint}"
        raise Mismatch.new(
          "the host key for #{host} changed: #{both}. " \
          "Nothing was fetched. If this is not the machine you meant, stop; if it is, " \
          "remove #{remove} from #{path}")
      end

      private def self.each_line(path : String, &)
        return unless File.exists?(path)
        File.each_line(path) do |line|
          text = line.strip
          next if text.empty? || text.starts_with?('#')
          name, _, fingerprint = text.partition(' ')
          next if name.empty? || fingerprint.strip.empty?
          yield name, fingerprint.strip
        end
      rescue File::Error | IO::Error
        # An unreadable pin file is a missing pin file. It fails open in
        # the direction that matters: a first-use pin is attempted, and a
        # real mismatch is only missed for somebody who could already
        # write the file.
      end
    end
  end
end
