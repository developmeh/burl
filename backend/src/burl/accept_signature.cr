require "digest/sha256"
require "./identity"
require "./ssh_agent"
require "./serve/host_key"

module Burl
  # An accept is this computer's word that a person here read a text and
  # agreed to it, or that a burl on this computer wrote a todo.txt line.
  # The row that records one carries a signature by this computer's host
  # key (`Serve::HostKeyPair`) over a statement that names what the row is
  # for. A row counts only when its signature verifies under the key in
  # this computer's config folder, so a row that arrived inside a notebook
  # file counts for nothing here.
  #
  # The key is read from the config folder and from nowhere else: no
  # notebook holds a key that a check would use.
  module AcceptSignature
    # The first string of every statement. Burl's other signed statements
    # each start with a tag of their own, so an accept's signature can
    # never be read as one of them, nor one of theirs as an accept.
    TAG = "burl accept v1"

    # What a row is. It is part of the statement, so a signature made for a
    # row of one kind never counts for a row of another. What is signed is
    # the word (`#word`), so a kind added here later changes no signature
    # already made, and a word is never used again for another meaning.
    enum Kind
      # A person accepted a note's guidance text, or its removal.
      Guidance
      # A person accepted a recipe's text and the verb notes it reaches.
      Recipe
      # A burl on this computer wrote one todo.txt line that asks for a recipe.
      Line
      # A person's typed save in the window accepted a recipe (`Recipe`'s
      # row, by another way). A burl that does not know the word reads such
      # a row as no accept, and asks.
      Typed

      def word : String
        to_s.downcase
      end
    end

    # What one row says, as its signature covers it.
    #
    # - `notebook`: the notebook's own id, so a row copied into another
    #   notebook does not count there.
    # - `subject`: the note's stable id, or the line's id.
    # - `hash`: the text that was accepted, by its hash.
    # - `detail`: what else the row decides by. Each kind says what it puts
    #   here; an empty string when there is nothing.
    # - `device`: this computer's device id, as the row holds it.
    # - `at`: the row's time, as the row holds it.
    record Claim, kind : Kind, notebook : String, subject : String, hash : Bytes,
      detail : String, device : String, at : String

    # The bytes a signature covers: the claim and the fingerprint of the key
    # that signs it, each written with its length, so no part can take
    # bytes from the one beside it.
    def self.statement(claim : Claim, fingerprint : String) : Bytes
      SshAgent::Writer.build do |w|
        w.string(TAG)
        w.string(claim.kind.word)
        w.string(claim.notebook)
        w.string(claim.subject)
        w.string(claim.hash)
        w.string(claim.detail)
        w.string(claim.device)
        w.string(fingerprint)
        w.string(claim.at)
      end
    end

    # Where the key comes from. Specs give a folder of their own.
    abstract class Keys
      # The pair to sign with. Makes the key file when there is none, and
      # raises `Serve::HostKey::Error` when it can be neither read nor made.
      abstract def signing : Serve::HostKeyPair

      # The pair to check with, or nil when there is no key file or it
      # cannot be used. Never makes one: a program that only reads writes
      # nothing into the config folder.
      abstract def checking : Serve::HostKeyPair?
    end

    # The host key file in the config folder.
    class FileKeys < Keys
      def initialize(@path : String? = nil)
      end

      def path : String
        @path || Serve::HostKeyPair.path
      end

      def signing : Serve::HostKeyPair
        Serve::HostKeyPair.load(path)
      end

      def checking : Serve::HostKeyPair?
        Serve::HostKeyPair.existing(path)
      rescue Serve::HostKey::Error
        nil
      end
    end

    class_property keys : Keys = FileKeys.new

    # A signing that could not be made. Its message is for the person: it
    # says that their press was not accepted, and names the key file.
    class NoKey < Serve::HostKey::Error; end

    # The time a row is given, as SQLite's own default writes it. It is
    # made here and not by the database, because the signature covers it.
    def self.now : String
      Time.utc.to_s("%Y-%m-%dT%H:%M:%S.%3NZ")
    end

    # Signs `claim` with this computer's key. Raises `NoKey`, which names the
    # file, when there is no key
    # and none can be made: the caller then records nothing.
    def self.sign(claim : Claim) : Bytes
      pair = begin
        keys.signing
      rescue ex : Serve::HostKey::Error
        raise NoKey.new("Not accepted: burl #{ex.message}")
      end
      pair.sign(statement(claim, pair.fingerprint))
    end

    # Sees that this computer has a key to sign with, and makes it when it
    # has none, so that a caller can do it before its write window opens.
    # Raises `NoKey` as `.sign` does.
    def self.ready! : Nil
      keys.signing
    rescue ex : Serve::HostKey::Error
      raise NoKey.new("Not accepted: burl #{ex.message}")
    end

    # Signs `claim` with the key this computer already has, or nil when it
    # has none. It never makes a key: this is for a row that goes on from one
    # that verified, which no program may turn into this computer's first
    # signature.
    def self.sign_again(claim : Claim) : Bytes?
      pair = keys.checking || return nil
      pair.sign(statement(claim, pair.fingerprint))
    end

    # Whether `signature` is this computer's key's signature of `claim`.
    # False for no signature and when this computer has no key.
    def self.signed?(claim : Claim, signature : Bytes?) : Bool
      return false unless signature && signature.size == Serve::HostKeyPair::SIGNATURE_BYTES
      pair = keys.checking || return false
      bytes = statement(claim, pair.fingerprint)
      VERDICTS.verified?(pair.public_key, bytes, signature) do
        Identity.verify?(pair.public_key, bytes, signature)
      end
    end

    # The signatures that verified, so a row read again costs no second
    # verification. An entry is the key, the statement and the signature
    # together, and whether those three verify never changes: a row for
    # another note, notebook or kind, a changed row and a replaced key all
    # give other bytes, which are verified afresh. Only a yes is kept.
    # Bounded: past `CAP` it starts over, which costs verifications again
    # and never a wrong answer. Nothing is kept on disk.
    class Verdicts
      CAP = 20_000

      def initialize
        @verified = Set(Bytes).new
        @computed = 0_i64
        @mutex = Mutex.new
      end

      def verified?(public_key : Bytes, statement : Bytes, signature : Bytes, & : -> Bool) : Bool
        entry = entry_of(public_key, statement, signature)
        return true if @mutex.synchronize { @verified.includes?(entry) }
        valid = yield
        @mutex.synchronize do
          @computed += 1
          if valid
            @verified.clear if @verified.size >= CAP
            @verified << entry
          end
        end
        valid
      end

      # How many signatures were verified, for the spec that checks a
      # second read verifies none.
      def computed : Int64
        @mutex.synchronize { @computed }
      end

      def clear : Nil
        @mutex.synchronize { @verified.clear }
      end

      # One digest of the three. The key and the signature have fixed
      # lengths and stand first, so no two triples give the same input.
      private def entry_of(public_key : Bytes, statement : Bytes, signature : Bytes) : Bytes
        digest = Digest::SHA256.new
        digest.update(public_key)
        digest.update(signature)
        digest.update(statement)
        digest.final
      end
    end

    VERDICTS = Verdicts.new
  end
end
