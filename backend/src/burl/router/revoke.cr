require "base64"
require "sqlite3"
require "../identity"
require "../identity_link"
require "./settings"
require "./control"
require "./wire"

module Burl
  module Router
    # Ending a machine's key in one attached notebook (plan 411, SLICE F4b,
    # frames f4b-r2r and f4b-r3; this is what plan 1629's Remove link became).
    # `burl-backend router revoke-key` and the router window's Revoke key
    # button both call `.run`, so the checks and the sentences are the same in
    # each.
    #
    # **The service holds no key**, as with `Accept`: the revocation is signed
    # here, with the caller's own agent, over the notebook's id, home's root and
    # the key being ended, and sent over the control socket. The service checks
    # it against the root it reads as home for that notebook's file before it
    # writes the row. The notebook's id is read from the file without opening
    # it, as `router stop` does, so this works on a router that serves it.
    module Revoke
      # Raises `Refused` with a sentence for each way it cannot, and nothing is
      # written. Returns the notebook the key was ended in.
      def self.run(name : String, key : String, identity : Identity::Store, control : Control::Client = Control::Client.new) : String
        notebook = Settings.new.find(name) || raise Refused.new("no notebook is attached as #{name.inspect}")
        id = notebook_id(notebook.path) || raise Refused.new(
          "#{name} has no notebook id yet, so no key can be ended in it: open it once with this version of burl")
        mine = identity.for_file(notebook.path) || raise Refused.new(
          "you have no identity for #{notebook.path}, so your agent has nothing to sign with")
        begin
          signature = identity.signer(mine).sign(Identity::Link.revocation_statement(id, mine.fingerprint, key))
        rescue ex : Identity::KeyNotInAgent
          # Paul's sentence (REVIEW 1097), as the Accept and Link refusals say it.
          raise Refused.new("#{mine.name}'s key is locked in ssh-agent. Run ssh-add, then retry.")
        rescue ex : Identity::SignRefused
          raise Refused.new(ex.message.to_s)
        end
        control.call("revoke-key", {"name" => name, "key" => key, "signature" => Base64.strict_encode(signature)})["notebook"].as_s
      end

      # The id a notebook has for links (ADR-0059), read without opening it the way the router does, which
      # migrates it. nil for a file with none, or one this cannot read. `PairingCLI.notebook_id` reads the
      # same row; the window does not load that file.
      def self.notebook_id(path : String) : String?
        DB.open("sqlite3://#{path}?mode=ro") do |db|
          db.query_one?("SELECT id FROM notebook_identity", as: String)
        end
      rescue DB::Error | SQLite3::Exception
        nil
      end
    end
  end
end
