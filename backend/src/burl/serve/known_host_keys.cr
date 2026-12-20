require "uri"
require "./known_hosts"
require "./host_key_pair"
require "./host_statement"

module Burl
  module Serve
    # The new key each pinned host has shown, kept beside known_hosts in a
    # file of its own: one line per host,
    #
    #     <host> <old fingerprint> <new fingerprint> <root, ended:<root> or -> <made-at or ->
    #
    # A line counts only while known_hosts holds a line for that host with
    # the same old fingerprint, so this file never pins anything by itself.
    # A line with a root moves to another new key only on that root's
    # statement, made no earlier than the one it holds. A line with none
    # never moves; it gains a root only on that root's statement for the
    # key it already holds, and a line whose root was ended never does.
    # A first line is appended; a change rewrites the file by a temp file
    # and a rename, and drops lines that no longer count.
    module KnownHostKeys
      # `ended` is the root a line had when that root's key was ended
      # (`.drop_root!`): the line no longer moves, and a caller that signed
      # for this host under that root does not sign for it again.
      record Entry, host : String, old_fingerprint : String, fingerprint : String,
        root : String?, made_at : Int64?, ended : String? = nil

      enum Meeting
        # The host offered no new key and none is kept for it.
        NoNewKey
        # A paired asker met a new key with no statement by its root:
        # nothing is kept and the old key goes on being checked.
        OldKeyOnly
        Learned
        Matched
        Moved
      end

      def self.path : String
        File.join(Burl::Paths.config_dir, "known_host_keys")
      end

      # The line for `host` that still counts, or nil.
      def self.entry_for(host : String, known : String = KnownHosts.path, keys : String = self.path) : Entry?
        old = KnownHosts.fingerprint_for(host, known) || return nil
        wanted = Discovery::Lister::Recent.key(host)
        found = nil
        entries(keys).each do |entry|
          found = entry if Discovery::Lister::Recent.key(entry.host) == wanted && entry.old_fingerprint == old
        end
        found
      end

      # `.meet!` for an asker that trusts this host under one root, or
      # under none (`root` nil: an asker with only a code).
      def self.meet!(base_url : String, identity : Client::Identity, root : Identity::Root?,
                     known : String = KnownHosts.path, keys : String = self.path) : Meeting
        meet!(base_url, identity, root ? [root] : [] of Identity::Root, known, keys)
      end

      # What `identity`, which has already matched its pin in `known`,
      # does to the line for its host. `roots` are the roots a paired
      # asker trusts this host under (none for an asker with only a code);
      # a statement is believed only when it verifies for one of them, and
      # a line learned on it is kept under that root. A paired asker with
      # no line learns nothing until one of them has signed. Raises
      # `KnownHosts::Mismatch` when a kept new key is not the one offered
      # and no statement by the line's root moves it, or when the host
      # offers no new key where one is kept.
      def self.meet!(base_url : String, identity : Client::Identity, roots : Array(Identity::Root),
                     known : String = KnownHosts.path, keys : String = self.path) : Meeting
        host = KnownHosts.host_of(base_url) || return Meeting::NoNewKey
        return Meeting::NoNewKey unless KnownHosts.fingerprint_for(host, known) == identity.fingerprint
        entry = entry_for(host, known, keys)
        public_key = identity.public_key
        unless public_key
          raise changed(host, entry.fingerprint, "none", keys) if entry
          return Meeting::NoNewKey
        end
        offered = HostKeyPair.fingerprint_of(public_key)
        statement = identity.statement
        root = statement.try { |sent| roots.find { |candidate| HostStatement.verify?(candidate, public_key, sent) } }
        signed = root && statement
        unless entry
          return Meeting::OldKeyOnly if !roots.empty? && signed.nil?
          append!(keys, Entry.new(host, identity.fingerprint, offered, signed && root.try(&.fingerprint), signed.try(&.made_at)))
          return Meeting::Learned
        end
        same_root = root && entry.root == root.fingerprint
        if entry.fingerprint == offered
          if same_root && signed && signed.made_at > (entry.made_at || 0_i64)
            replace!(keys, known, entry, entry.copy_with(made_at: signed.made_at))
          elsif root && signed && entry.root.nil? && entry.ended.nil?
            # A line with no root gains the root whose statement names the
            # key it already holds; its key stays as it is.
            replace!(keys, known, entry, entry.copy_with(root: root.fingerprint, made_at: signed.made_at))
          end
          return Meeting::Matched
        end
        if same_root && signed && signed.made_at >= (entry.made_at || 0_i64)
          replace!(keys, known, entry, entry.copy_with(fingerprint: offered, made_at: signed.made_at))
          return Meeting::Moved
        end
        raise changed(host, entry.fingerprint, offered, keys)
      end

      # Every line under `root` loses its root, so none of them moves again
      # on a statement.
      def self.drop_root!(root : String, known : String = KnownHosts.path, keys : String = self.path) : Nil
        lines = entries(keys)
        return unless lines.any? { |entry| entry.root == root }
        rewrite!(keys, known, lines.map { |entry| entry.root == root ? entry.copy_with(root: nil, made_at: nil, ended: root) : entry })
      end

      private def self.changed(host : String, kept : String, offered : String, keys : String) : KnownHosts::Mismatch
        KnownHosts::Mismatch.new(
          "the host key for #{host} changed: kept #{kept}, offered #{offered}. " \
          "Nothing was fetched. If this is not the machine you meant, stop; if it is, " \
          "remove the #{host} line from #{keys}")
      end

      private def self.line(entry : Entry) : String
        rooted = entry.root || entry.ended.try { |ended| "ended:#{ended}" } || "-"
        "#{entry.host} #{entry.old_fingerprint} #{entry.fingerprint} #{rooted} #{entry.made_at || "-"}"
      end

      private def self.append!(keys : String, entry : Entry) : Nil
        Dir.mkdir_p(File.dirname(keys))
        File.open(keys, "a") { |file| file.puts(line(entry)) }
      end

      private def self.replace!(keys : String, known : String, was : Entry, now : Entry) : Nil
        rewrite!(keys, known, entries(keys).map { |entry| entry == was ? now : entry })
      end

      # Writes `lines` that still count, through a file of a random name in
      # the same folder, renamed over `keys`. It is opened as known_hosts
      # is, so both files have the same mode.
      private def self.rewrite!(keys : String, known : String, lines : Array(Entry)) : Nil
        kept = lines.select { |entry| KnownHosts.fingerprint_for(entry.host, known) == entry.old_fingerprint }
        Dir.mkdir_p(File.dirname(keys))
        temp = "#{keys}.#{Random::Secure.hex(8)}.new"
        begin
          File.open(temp, "w") { |file| kept.each { |entry| file.puts(line(entry)) } }
          File.rename(temp, keys)
        rescue ex
          File.delete?(temp)
          raise ex
        end
      end

      private def self.entries(keys : String) : Array(Entry)
        found = [] of Entry
        return found unless File.exists?(keys)
        File.each_line(keys) do |raw|
          text = raw.strip
          next if text.empty? || text.starts_with?('#')
          fields = text.split(' ', remove_empty: true)
          next unless fields.size == 5
          ended = fields[3].starts_with?("ended:") ? fields[3].lchop("ended:").presence : nil
          root = fields[3] == "-" || fields[3].starts_with?("ended:") ? nil : fields[3]
          made_at = fields[4] == "-" ? nil : fields[4].to_i64?
          next if fields[4] != "-" && made_at.nil?
          found << Entry.new(fields[0], fields[1], fields[2], root, made_at, ended)
        end
        found
      rescue File::Error | IO::Error
        [] of Entry
      end
    end
  end
end
