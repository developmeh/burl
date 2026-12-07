require "json"
require "base64"
require "http/client"

module Burl
  module Serve
    # The asker's half of pairing (plan 411, SLICE ID1-PAIR, design
    # sections 1 and 2 on note 1556): home's root for today's code, the
    # request, the poll, and the halves recorded here. Kept beside
    # `client.cr` so that file stays under the 500-line shape limit, as
    # `client_send.cr` and `client_phone.cr` are.
    module Client
      # A pair request's handle on the asker (plan 411, SLICE ID1-PAIR,
      # design sections 1 and 2 on note 1556): what to poll with, and the
      # half this machine signed for home.
      record PairTicket, id : String, poll : String, home : Burl::Identity::Root, half : Bytes,
        # The notebook home said it serves (`GET /pair`, ADR-0059): the half is signed for it. nil for
        # a home that names none (an older build), whose half is the v1 statement.
        notebook : String? = nil

      # What `GET /pair` answered: home's root, and the notebook it serves.
      record PairHome, root : Burl::Identity::Root, notebook : String? do
        # Home's root as it was before `GET /pair` named a notebook: a caller that wants only the
        # root reads it from here.
        delegate fingerprint, public_key, name, to: root
      end

      # What a poll read: `status` is waiting, refused or accepted; home's
      # half comes with accepted.
      record PairAnswer, status : String, home_half : Bytes?

      # Home's root, for today's code (`GET /pair`). Its key must have the
      # fingerprint it claims.
      def self.pair_home(base_url : String, code : String, route : String = Host::PAIR_ROUTE) : PairHome
        response = get(base_url, route, code)
        json = JSON.parse(response.body)
        root = parse_pair_root(json)
        raise Error.new("#{base_url} answered /pair with a key that does not have its fingerprint") unless root
        notebook = notebook_id(json["notebook"]?.try(&.as_s?))
        PairHome.new(root, notebook)
      end

      # Asks home to link with `signer`'s root, for today's code: signs
      # this machine's half for `home` and sends it. Nothing is written
      # here until home accepts.
      def self.pair_request(base_url : String, code : String, signer : Burl::Identity::Signs,
                            home : PairHome) : PairTicket
        me = signer.root
        half = begin
          signer.sign(link_statement(home.notebook, me.fingerprint, home.root.fingerprint))
        rescue ex : Burl::Identity::SignRefused
          raise Error.new("could not sign the pair request: #{ex.message}")
        end
        body = {root: {fingerprint: me.fingerprint, public_key: Base64.strict_encode(me.public_key), name: me.name},
                half: Base64.strict_encode(half)}.to_json
        uri = URI.parse(base_url)
        response = begin
          HTTP::Client.new(uri) do |http|
            http.connect_timeout = CONNECT_TIMEOUT
            Client.bound(http)
            post_capped(http, at(base_url, Host::PAIR_ROUTE), HTTP::Headers{Host::CODE_HEADER => code, "Content-Type" => "application/json"}, body)
          end
        rescue Socket::ConnectError | Socket::Addrinfo::Error | IO::TimeoutError
          raise Unreachable.new(unreachable_sentence(base_url))
        end
        raise refusal(response) unless response.success?
        parsed = JSON.parse(response.body)
        PairTicket.new(parsed["id"].as_s, parsed["poll"].as_s, home.root, half, home.notebook)
      end

      # One poll. An accepted answer's half must verify as home's signature
      # for this machine, or the answer is refused here.
      def self.pair_poll(base_url : String, ticket : PairTicket, me : String) : PairAnswer
        uri = URI.parse(base_url)
        response = begin
          HTTP::Client.new(uri) do |http|
            http.connect_timeout = CONNECT_TIMEOUT
            Client.bound(http)
            get_capped(http, at(base_url, "#{Host::PAIR_PREFIX}#{ticket.id}"), HTTP::Headers{Host::PAIR_POLL_HEADER => ticket.poll})
          end
        rescue Socket::ConnectError | Socket::Addrinfo::Error | IO::TimeoutError
          raise Unreachable.new(unreachable_sentence(base_url))
        end
        raise refusal(response) unless response.success?
        parsed = JSON.parse(response.body)
        status = parsed["status"].as_s
        return PairAnswer.new(status, nil) unless status == "accepted"
        half = Base64.decode(parsed["half"].as_s)
        statement = link_statement(ticket.notebook, ticket.home.fingerprint, me)
        unless Burl::Identity.verify?(ticket.home.public_key, statement, half)
          raise Error.new("#{base_url} accepted, but its half is not #{ticket.home.fingerprint}'s signature for this machine")
        end
        PairAnswer.new(status, half)
      end

      # Writes a sent pair request into this machine's file: home's root,
      # this machine's root, and this machine's half, in one transaction.
      # Home then reads as pending in the Identity dialog, so a Cancel, or
      # an answer that never comes, leaves the link to complete whenever
      # home's half arrives by any route (approved frame
      # pair-client-waiting, mark 2).
      def self.record_asked!(db : DB::Database, me : Burl::Identity::Root, ticket : PairTicket) : Nil
        WriteTransaction.open(db) do |conn|
          Burl::Identity.record_root!(conn, ticket.home)
          Burl::Identity.record_root!(conn, me)
          insert_half(conn, me.fingerprint, ticket.home.fingerprint, ticket.half)
        end
      end

      # Writes home's half, from an accepted answer `#pair_poll` verified.
      # The link then reads as linked here as it already does on home.
      def self.record_accepted!(db : DB::Database, me : Burl::Identity::Root, ticket : PairTicket, home_half : Bytes) : Nil
        WriteTransaction.open(db) do |conn|
          Burl::Identity.record_root!(conn, ticket.home)
          insert_half(conn, ticket.home.fingerprint, me.fingerprint, home_half)
        end
      end

      # The statement a half signs: for the notebook home named, or, for a home that named none
      # (an older build, which verifies the v1 statement), the v1 one. A v2 home refuses a v1
      # half with a sentence that says to update burl and pair again (ADR-0059 section 5).
      private def self.link_statement(notebook : String?, signer : String, signed : String) : Bytes
        notebook ? Burl::Identity::Link.statement(notebook, signer, signed) : Burl::Identity::Link.legacy_statement(signer, signed)
      end

      private def self.insert_half(conn : DB::Connection, signer : String, signed : String, signature : Bytes) : Nil
        conn.exec(<<-SQL, signer, signed, signature)
          INSERT OR IGNORE INTO cross_signatures (signer_fingerprint, signed_fingerprint, signature)
          VALUES (?, ?, ?)
          SQL
      end

      private def self.parse_pair_root(json : JSON::Any) : Burl::Identity::Root?
        fingerprint = json["fingerprint"].as_s
        key = Base64.decode(json["public_key"].as_s)
        return nil unless key.size == 32 && Burl::Identity.fingerprint(key) == fingerprint
        Burl::Identity::Root.new(fingerprint, key, json["name"].as_s, "")
      rescue KeyError | TypeCastError | Base64::Error
        nil
      end
    end
  end
end

require "./client_person_pair"
