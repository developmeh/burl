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
    # statement, made later than the one it holds. A line with none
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
        # A paired asker met a new key no trusted root has signed for:
        # nothing is kept, and the asker stops (`Client.meet_new_key!`).
        OldKeyOnly
        Learned
        Matched
        Moved

        # Whether the new key the host offered is the one kept for it now. A
        # caller with no code goes on only then; a meeting added later
        # stops it until it is named here.
        def new_key? : Bool
          learned? || matched? || moved?
        end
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

      # Every line that still counts and that `root` signed for: each new
      # key that computer is pinned by, at any address.
      def self.under_root(root : String, known : String = KnownHosts.path, keys : String = self.path) : Array(Entry)
        entries(keys).select do |entry|
          entry.root == root && KnownHosts.fingerprint_for(entry.host, known) == entry.old_fingerprint
        end
      end

      # The new key kept for a computer, with the root that signed for it and
      # when, as a key line or a phone's pairing record holds it.
      record Held, fingerprint : String, root : String?, made_at : Int64?

      # `identity` under the fingerprint `pin`, the one a computer was pinned
      # by, when `identity` is that computer by the new key it proved: the
      # key in `held`, or a later one the root in `held` signed for. With
      # nothing held, `pin` may be that new key itself (a computer that had
      # no old key when it was pinned), and a computer that sends no old key
      # is the pinned one on a statement by one of `roots`. Any other
      # `identity` comes back as it is, and then does not match `pin`.
      # Nothing is written here: the pin keeps the value it has, and
      # `.meet!` decides what is kept (plan 2622, CH3).
      def self.recognized(identity : Client::Identity, pin : String, held : Held?,
                          roots : Array(Identity::Root)) : Client::Identity
        return identity if identity.fingerprint == pin
        public_key = identity.public_key || return identity
        same = if held
                 held.fingerprint == HostKeyPair.fingerprint_of(public_key) ||
                   signed_later?(identity, public_key, held, roots)
               else
                 pin == HostKeyPair.fingerprint_of(public_key) ||
                   (identity.key.nil? && signed_by_any?(identity, public_key, roots))
               end
        same ? identity.copy_with(fingerprint: pin) : identity
      end

      # `.recognized` for the host at `base_url`, by its lines in `known`
      # and `keys`. `roots` count only for a kept key line, which names the
      # one root it moves on. With an old key pinned and no line, they are
      # every computer this file is linked with, and a statement by one of
      # them does not say that computer is the one pinned here. So a host
      # that sends no old key does not match such a pin.
      def self.recognized_at(base_url : String, identity : Client::Identity, roots : Array(Identity::Root),
                             known : String = KnownHosts.path, keys : String = self.path) : Client::Identity
        host = KnownHosts.host_of(base_url) || return identity
        pin = KnownHosts.fingerprint_for(host, known) || return identity
        held = entry_for(host, known, keys).try { |entry| Held.new(entry.fingerprint, entry.root, entry.made_at) }
        recognized(identity, pin, held, held ? roots : [] of Identity::Root)
      end

      private def self.signed_later?(identity : Client::Identity, public_key : Bytes, held : Held,
                                     roots : Array(Identity::Root)) : Bool
        statement = identity.statement || return false
        root = roots.find { |candidate| candidate.fingerprint == held.root } || return false
        statement.made_at > (held.made_at || 0_i64) && HostStatement.verify?(root, public_key, statement)
      end

      private def self.signed_by_any?(identity : Client::Identity, public_key : Bytes, roots : Array(Identity::Root)) : Bool
        statement = identity.statement || return false
        roots.any? { |root| HostStatement.verify?(root, public_key, statement) }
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
      # offers no new key where one is kept. With `signed_only`, for an
      # asker that types no code, a key is kept, or matches, only under a
      # root: a line a code made counts once one of `roots` signs for it.
      # With `keep` false, for a host behind a web server, nothing is
      # written, and a kept key that differs always stops.
      def self.meet!(base_url : String, identity : Client::Identity, roots : Array(Identity::Root),
                     known : String = KnownHosts.path, keys : String = self.path, *, signed_only : Bool = false, keep : Bool = true) : Meeting
        host = KnownHosts.host_of(base_url) || return Meeting::NoNewKey
        return Meeting::NoNewKey unless KnownHosts.fingerprint_for(host, known) == identity.fingerprint
        entry = entry_for(host, known, keys)
        public_key = identity.public_key
        unless public_key
          raise changed(host, entry.fingerprint, "none", removed_from(entry, known, keys)) if entry
          return Meeting::NoNewKey
        end
        offered = HostKeyPair.fingerprint_of(public_key)
        statement = identity.statement
        root = statement.try { |sent| roots.find { |candidate| HostStatement.verify?(candidate, public_key, sent) } }
        signed = root && statement
        unless entry
          return Meeting::OldKeyOnly if (signed_only || !roots.empty?) && signed.nil?
          append!(keys, Entry.new(host, identity.fingerprint, offered, signed && root.try(&.fingerprint), signed.try(&.made_at))) if keep
          return Meeting::Learned
        end
        same_root = root && entry.root == root.fingerprint
        if entry.fingerprint == offered
          if same_root && signed && signed.made_at > (entry.made_at || 0_i64)
            replace!(keys, known, entry, entry.copy_with(made_at: signed.made_at)) if keep
          elsif root && signed && entry.root.nil? && entry.ended.nil?
            # A line with no root gains the root whose statement names the
            # key it already holds; its key stays as it is.
            replace!(keys, known, entry, entry.copy_with(root: root.fingerprint, made_at: signed.made_at)) if keep
          elsif signed_only && signed.nil? && roots.none? { |held| held.fingerprint == entry.root } # rule:lineroot
            return Meeting::OldKeyOnly
          end
          return Meeting::Matched
        end
        if keep && same_root && signed && signed.made_at > (entry.made_at || 0_i64) # rule:laterstatement
          replace!(keys, known, entry, entry.copy_with(fingerprint: offered, made_at: signed.made_at))
          return Meeting::Moved
        end
        raise changed(host, entry.fingerprint, offered, removed_from(entry, known, keys))
      end

      # Every line under `root` loses its root, so none of them moves again
      # on a statement.
      def self.drop_root!(root : String, known : String = KnownHosts.path, keys : String = self.path) : Nil
        lines = entries(keys)
        return unless lines.any? { |entry| entry.root == root }
        rewrite!(keys, known, lines.map { |entry| entry.root == root ? entry.copy_with(root: nil, made_at: nil, ended: root) : entry })
      end

      # The file whose line for a host is removed to meet it again: its key
      # line, unless the pin beside it is that new key too.
      private def self.removed_from(entry : Entry, known : String, keys : String) : String
        entry.old_fingerprint.starts_with?(HostKeyPair::FINGERPRINT_PREFIX) ? known : keys
      end

      # The stop at a host that offers another new key than the one kept.
      def self.changed(host : String, kept : String, offered : String, keys : String) : KnownHosts::Mismatch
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
        HostKeyFile.replace(keys, kept.join { |entry| "#{line(entry)}\n" })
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
