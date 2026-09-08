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

      def self.fingerprint_for(host : String, path : String = self.path) : String?
        each_line(path) do |name, fingerprint|
          return fingerprint if name == host
        end
        nil
      end

      # Append a pin. Never rewrites an existing line: a pin that changed
      # itself would be a pin that cannot fail, and this file's only job
      # is to fail.
      def self.pin!(host : String, fingerprint : String, path : String = self.path) : Nil
        return if fingerprint_for(host, path)
        Dir.mkdir_p(File.dirname(path))
        File.open(path, "a") { |file| file.puts("#{host} #{fingerprint}") }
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
      end

      # Pin on first use, refuse on a change. The whole model, in one
      # method, so that every caller gets the same answer and the same
      # sentence.
      def self.check!(base_url : String, fingerprint : String,
                      path : String = self.path) : Verdict
        host = host_of(base_url)
        return Verdict::Unpinnable unless host

        known = fingerprint_for(host, path)
        unless known
          pin!(host, fingerprint, path)
          return Verdict::Pinned
        end
        return Verdict::Matched if known == fingerprint

        # SSH's shape, and its tone. The sentence has to carry three
        # things a person needs at once: that nothing was fetched, both
        # fingerprints so they can be compared against the host's screen,
        # and where the pin lives -- because accepting a legitimate change
        # (a reinstalled machine, a lost config directory) means editing
        # that file, and a refusal that does not say how to proceed is a
        # refusal somebody works around by deleting something larger.
        raise Mismatch.new(
          "the host key for #{host} changed: pinned #{known}, offered #{fingerprint}. " \
          "Nothing was fetched. If this is not the machine you meant, stop; if it is, " \
          "remove the #{host} line from #{path}")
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
