require "base64"
require "digest/sha256"
require "./identity"
require "./identity_device_signer"

module Burl
  module Identity
    # Agent aliases (plan 411, SLICE ID1-ALIAS, note 1106). An agent started
    # with `--as NAME` writes under an alias: an Ed25519 key burl mints for
    # that name, which this machine's root certifies once. The alias signs
    # the agent's writes, so a reader can tell "burl-44 on lenovo" from any
    # other process on lenovo, with the root's certificate in the file to
    # prove whose alias it is.
    #
    # **What an alias proves.** On one machine, only "some process on this
    # machine, that this root certified": every agent runs as the person and
    # can reach the ssh-agent socket (note 419). Nothing here claims more.
    #
    # **Where things live.**
    # - The private half: `aliases/<hash of name>.key` in the config
    #   directory, 32 bytes of seed in base64, mode 0600. A file any wider is
    #   refused at its next use (`BadMode`), because a key others can read
    #   is not this agent's alone.
    # - The root's certificate over it, cached beside the key as
    #   `<hash of name>.<hash of root>.cert`, so a later session with the
    #   same name needs neither the agent nor a second signature.
    # - The public half, and the certificate, in the `.burl`
    #   (`identity_keys`, `alias_certificates`), so any copy verifies with
    #   no network and no key file.
    #
    # **Not here.** Renaming or revoking an alias, and the Settings list
    # (ALIAS-2). Two sessions minting one new name at the same moment can
    # race to write the key file; both certificates are then valid and each
    # session's writes verify under its own key, so nothing is wrong, only
    # one key survives on disk.
    module Alias
      # The first field of what a certificate covers, so it can never be
      # read as an attribution or a cross-signature, which use the same
      # SSHSIG namespace.
      TAG = "burl alias certificate v1"

      DIR = "aliases"

      # The key file is wider than 0600.
      class BadMode < SignRefused
        getter path : String

        def initialize(@path : String, mode : Int32)
          super("the alias key #{@path} has mode 0#{mode.to_s(8)}; it needs 0600, so that no one else can read it")
        end
      end

      # The key file is there and is not a 32-byte Ed25519 seed.
      class BadKey < SignRefused
      end

      # What the root signs to certify an alias: who certifies, whom, under
      # what name, and the alias's public key. SSH wire strings, so no field
      # runs into the next.
      def self.statement(root_fingerprint : String, alias_public_key : Bytes, name : String) : Bytes
        SshAgent::Writer.build do |w|
          w.string(TAG)
          w.string(root_fingerprint)
          w.string(Identity.fingerprint(alias_public_key))
          w.string(name)
          w.string(alias_public_key)
        end
      end

      def self.name_hash(name : String) : String
        Digest::SHA256.hexdigest(name)[0, 32]
      end

      def self.key_path(config_dir : String, name : String) : String
        File.join(config_dir, DIR, "#{name_hash(name)}.key")
      end

      private def self.cert_path(config_dir : String, name : String, root_fingerprint : String) : String
        File.join(config_dir, DIR, "#{name_hash(name)}.#{name_hash(root_fingerprint)}.cert")
      end

      # The alias key as a signer: its root is the alias's own key, named for
      # the alias, so a write's statement names the alias's fingerprint.
      class Signer
        include Signs

        getter root : Root

        def initialize(@root : Root, @seed : Bytes)
        end

        # The alias's signature over `statement`, in SSHSIG form, verified
        # against its public key before it is returned.
        def sign(statement : Bytes) : Bytes
          key = OpenSSL::PKey::Ed25519.from_raw_private_key(@seed)
          signature = key.sign(Identity.signed_data(statement))
          raise BadSignature.new("the alias key's signature does not verify against #{@root.fingerprint}; nothing was written") unless Identity.verify?(@root.public_key, statement, signature)
          signature
        end
      end

      # The signer for alias `name` when it writes into the file `file`, or
      # nil when identity is off for that file (the write is then unsigned,
      # as an agent's is). Mints the key on first use, has the file's root
      # certify it once through `store`, and puts the alias's public key and
      # that certificate into this write's connection, so they commit or
      # roll back with the lines they sign for. Raises a `SignRefused` (the
      # root's key not in ssh-agent, a key file too wide) before anything of
      # the write is stored.
      def self.prepare!(conn : DB::Connection, store : Store, file : String?, name : String) : Signer?
        return nil unless root = store.for_file(file)
        seed, public_key = load_or_mint(store.dir, name)
        certificate = certificate_for(store, root, name, public_key)
        Identity.record_root!(conn, root)
        alias_fingerprint = Identity.fingerprint(public_key)
        conn.exec(<<-SQL, alias_fingerprint, public_key, name)
          INSERT OR IGNORE INTO identity_keys (fingerprint, public_key, name, kind)
          VALUES (?, ?, ?, 'alias')
          SQL
        conn.exec(<<-SQL, alias_fingerprint, root.fingerprint, name, certificate)
          INSERT OR IGNORE INTO alias_certificates (alias_fingerprint, root_fingerprint, alias_name, signature)
          VALUES (?, ?, ?, ?)
          SQL
        Signer.new(Root.new(alias_fingerprint, public_key, name, key_path(store.dir, name)), seed)
      end

      # The root fingerprints in this file that certify the alias `name`
      # under `alias_fingerprint`: each has a certificate whose signature
      # verifies against a key this file holds under the root's fingerprint,
      # over the alias's own key. A junk row neither certifies nor blocks.
      def self.certified_roots(db : DB::Database | DB::Connection, alias_fingerprint : String, name : String) : Array(String)
        alias_keys = Identity.keys_for(db, alias_fingerprint)
        return [] of String if alias_keys.empty?
        rows = db.query_all(<<-SQL, alias_fingerprint, name, as: {String, Bytes})
          SELECT root_fingerprint, signature FROM alias_certificates
          WHERE alias_fingerprint = ? AND alias_name = ?
          SQL
        certifying = rows.compact_map do |(root_fingerprint, signature)|
          roots = Identity.keys_for(db, root_fingerprint)
          certifies = alias_keys.any? do |alias_key|
            bytes = statement(root_fingerprint, alias_key, name)
            roots.any? { |root_key| Identity.verify?(root_key, bytes, signature) }
          end
          root_fingerprint if certifies
        end
        certifying.uniq!
        certifying
      end

      # One alias a root certified, as the Identity dialog lists it:
      # `certified_at` is the certificate row's time as the file recorded it
      # (UTC, ISO 8601), which the dialog shows as a clock time.
      record Listed, name : String, fingerprint : String, certified_at : String

      # The aliases `root_fingerprint` certified in this file, by when each
      # was certified and then by name. Only a certificate that verifies is
      # listed, by the rule `certified_roots` reads one by, so a junk row
      # lists nothing and hides nothing. An alias certified twice, by two
      # rows for one key, is listed once, at its earliest.
      def self.list(db : DB::Database | DB::Connection, root_fingerprint : String) : Array(Listed)
        rows = db.query_all(<<-SQL, root_fingerprint, as: {String, String, Bytes, String})
          SELECT alias_fingerprint, alias_name, signature, created_at FROM alias_certificates
          WHERE root_fingerprint = ? ORDER BY created_at, alias_name
          SQL
        root_keys = Identity.keys_for(db, root_fingerprint)
        return [] of Listed if root_keys.empty?
        seen = Set({String, String}).new
        rows.compact_map do |(alias_fingerprint, name, signature, at)|
          next unless seen.add?({alias_fingerprint, name})
          certifies = Identity.keys_for(db, alias_fingerprint).any? do |alias_key|
            bytes = statement(root_fingerprint, alias_key, name)
            root_keys.any? { |root_key| Identity.verify?(root_key, bytes, signature) }
          end
          Listed.new(name, alias_fingerprint, at) if certifies
        end
      end

      # The alias's seed and public key, from its key file, or newly made.
      private def self.load_or_mint(config_dir : String, name : String) : {Bytes, Bytes}
        path = key_path(config_dir, name)
        if File.exists?(path)
          mode = File.info(path).permissions.value.to_i & 0o777
          raise BadMode.new(path, mode) unless (mode & 0o077) == 0
          seed = Base64.decode(File.read(path).strip)
          raise BadKey.new("the alias key #{path} is not a 32-byte Ed25519 seed") unless seed.size == 32
          {seed, OpenSSL::PKey::Ed25519.from_raw_private_key(seed).raw_public_key}
        else
          key = OpenSSL::PKey::Ed25519.generate
          Dir.mkdir_p(File.dirname(path), 0o700)
          File.write(path, Base64.strict_encode(key.raw_private_key) + "\n", perm: 0o600)
          {key.raw_private_key, key.raw_public_key}
        end
      rescue ex : File::Error | Base64::Error | OpenSSL::Error
        raise BadKey.new("the alias key #{path} could not be read: #{ex.message}")
      end

      # The root's certificate over this alias: the cached one when it still
      # verifies, else a new one signed through `store` and cached.
      private def self.certificate_for(store : Store, root : Root, name : String, public_key : Bytes) : Bytes
        path = cert_path(store.dir, name, root.fingerprint)
        bytes = statement(root.fingerprint, public_key, name)
        if File.exists?(path)
          cached = Base64.decode(File.read(path).strip) rescue nil
          return cached if cached && Identity.verify?(root.public_key, bytes, cached)
        end
        signature = begin
          store.signer(root).sign(bytes)
        rescue ex : KeyNotInAgent
          # The frame's words (REVIEW 1097, j2-identity-aliases mark 3), which say
          # "locked" for a key the agent does not hold, as the signer's own
          # message says it cannot tell the two apart. Same class and key path,
          # so whatever handles a refused sign handles this one.
          raise KeyNotInAgent.new(ex.key_path, "#{root.name}'s key is locked in ssh-agent. Run ssh-add, then retry.")
        end
        File.write(path, Base64.strict_encode(signature) + "\n")
        signature
      end
    end
  end
end
