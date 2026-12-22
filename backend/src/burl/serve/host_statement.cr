require "base64"
require "digest/sha256"
require "json"
require "../identity"
require "../identity_host_statement"
require "../paths"
require "../ssh_agent"
require "./host_key_file"
require "./host_key_pair"

module Burl
  module Serve
    # Home's root saying that this machine serves with its host key pair
    # (plan 2622, HK2): the SSH strings `TAG`, the root's fingerprint, the
    # host key's v2 fingerprint and when it was made, in whole seconds
    # since the epoch, signed by the root as a link half is (SSHSIG under
    # Identity's namespace). `GET /pair` and the accepted poll carry it,
    # and the asker checks it against the host key `/host` proved in the
    # same meeting.
    module HostStatement
      TAG = Identity::HostStatementText::TAG

      # A statement as it is sent: when it was made, and the root's
      # signature. The two fingerprints are the asker's to know.
      record Sent, made_at : Int64, signature : Bytes

      # A statement a host holds, and the root that made it.
      record Held, root : String, sent : Sent

      # One stored in the config folder, as read back.
      record Stored, root : String, host : String, sent : Sent do
        # `sent` when it is `root`'s, for `public_key`, and verifies.
        def sent_for?(root : Identity::Root, public_key : Bytes) : Sent?
          return nil unless self.root == root.fingerprint && host == HostKeyPair.fingerprint_of(public_key)
          HostStatement.verify?(root, public_key, sent) ? sent : nil
        end
      end

      # The bytes signed, built in one place for the serve tree and a router's client alike.
      def self.statement(root_fingerprint : String, host_fingerprint : String, made_at : Int64) : Bytes
        Identity::HostStatementText.statement(root_fingerprint, host_fingerprint, made_at)
      end

      # `signer`'s root's statement for `pair`, made at `made_at`. Raises
      # `Identity::SignRefused` as `Signs#sign` does.
      def self.make(signer : Identity::Signs, pair : HostKeyPair, made_at : Int64) : Sent
        Sent.new(made_at, signer.sign(statement(signer.root.fingerprint, pair.fingerprint, made_at)))
      end

      # Whether `sent` is `root`'s statement for the host key whose public
      # half is `host_public_key`.
      def self.verify?(root : Identity::Root, host_public_key : Bytes, sent : Sent) : Bool
        Identity.verify?(root.public_key, statement(root.fingerprint, HostKeyPair.fingerprint_of(host_public_key), sent.made_at), sent.signature)
      end

      # Where the statement for the root `root_fingerprint` is kept, beside
      # the host key: one file per root.
      def self.path(root_fingerprint : String) : String
        File.join(Burl::Paths.config_dir, "serve_host_statement_#{Digest::SHA256.hexdigest(root_fingerprint)[0, 16]}")
      end

      # `signer`'s root's statement for `pair`: the one stored at `path`
      # when it verifies for this root and host key, read without signing.
      # Otherwise a new one is signed, made later than any stored there,
      # and stored: created whole by `HostKeyFile` when nothing is at
      # `path`, and written over a stored one that does not verify, which
      # is never answered. What is answered is what is on disk when it
      # verifies, so two processes making one at once answer the same.
      def self.load(signer : Identity::Signs, pair : HostKeyPair, path : String = self.path(signer.root.fingerprint),
                    now : Time = Time.utc) : Sent
        root = signer.root
        stored = read(path)
        if kept = stored.try(&.sent_for?(root, pair.public_key))
          return kept
        end
        made = make(signer, pair, Math.max(now.to_unix, (stored.try(&.sent.made_at) || 0_i64) + 1))
        store(path, root, pair, made)
      end

      # Keeps `sent`, signed elsewhere, as `root`'s statement for `pair`: the
      # router service holds no key, so the person's own `burl-backend
      # router` verb signs it and sends it over the control socket (HK5).
      # Stored only when it verifies for `root` and `pair` and is later than
      # the one stored at `path`; otherwise `ArgumentError` with a sentence,
      # and nothing is written. Returns what is then on disk, as `.load`
      # does.
      def self.keep(root : Identity::Root, pair : HostKeyPair, sent : Sent, path : String = self.path(root.fingerprint)) : Sent
        unless verify?(root, pair.public_key, sent)
          raise ArgumentError.new("that signature is not #{root.fingerprint}'s statement for this computer's key, so nothing was kept")
        end
        if (stored = read(path)) && sent.made_at <= stored.sent.made_at
          raise ArgumentError.new("a statement made at #{stored.sent.made_at} is already kept for #{root.fingerprint}, " \
                                  "and this one is not later, so nothing was kept")
        end
        store(path, root, pair, sent)
      end

      # Writes `sent` at `path`: created whole when nothing is there, written
      # over what is. What is answered is what is on disk when it verifies,
      # so two processes storing at once answer the same.
      private def self.store(path : String, root : Identity::Root, pair : HostKeyPair, sent : Sent) : Sent
        content = file_json(root.fingerprint, pair.fingerprint, sent)
        if File.exists?(path) || File.symlink?(path)
          HostKeyFile.replace(path, content)
        else
          HostKeyFile.create(path, content)
        end
        read(path).try(&.sent_for?(root, pair.public_key)) || sent
      end

      # The statement stored for `root` when it verifies for `pair`, read and
      # never signed: nil when there is none, or one for another root or
      # host key.
      def self.stored(root : Identity::Root, pair : HostKeyPair, path : String = self.path(root.fingerprint)) : Sent?
        read(path).try(&.sent_for?(root, pair.public_key))
      end

      # The statement stored at `path`, or nil for none or one that cannot
      # be read.
      def self.read(path : String) : Stored?
        return nil unless File.file?(path)
        json = JSON.parse(File.read(path))
        sent = from_json(json) || return nil
        Stored.new(json["root"].as_s, json["host"].as_s, sent)
      rescue File::Error | IO::Error | JSON::ParseException | KeyError | TypeCastError
        nil
      end

      # A statement as `GET /pair` and the poll carry it.
      def self.write(json : JSON::Builder, sent : Sent) : Nil
        json.object do
          json.field "made_at", sent.made_at
          json.field "signature", Base64.strict_encode(sent.signature)
        end
      end

      # The statement in `json`, or nil for none or one that is not whole.
      def self.from_json(json : JSON::Any?) : Sent?
        json = json.try(&.as_h?) || return nil
        made_at = json["made_at"]?.try(&.as_i64?) || return nil
        signature = Base64.decode(json["signature"]?.try(&.as_s?) || return nil)
        Sent.new(made_at, signature)
      rescue Base64::Error
        nil
      end

      private def self.file_json(root : String, host : String, sent : Sent) : String
        {root: root, host: host, made_at: sent.made_at, signature: Base64.strict_encode(sent.signature)}.to_json + "\n"
      end
    end
  end
end
