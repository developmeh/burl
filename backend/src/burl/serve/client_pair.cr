require "json"
require "base64"
require "http/client"
require "random/secure"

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
        notebook : String? = nil,
        # The host key `/host` proved when home was met, and the statement `GET /pair` carried for it
        # (plan 2622, HK2): the accepted poll's statement is checked against both.
        host_public_key : Bytes? = nil, statement : HostStatement::Sent? = nil,
        # The key the channel was answered under when home sent its root: it answers every poll too.
        answered_by : Bytes? = nil

      # What `GET /pair` answered: home's root, and the notebook it serves.
      # `ask` is the token a request to this home rides on, and
      # `position` which of home's five words (0 to 4) a person is asked
      # to type first (`Confirmed`). A home that sent no token shows its
      # words nowhere before a request exists, so nothing can be sent to
      # it (`#checks?`). `nonce` is the number a person's proof names
      # (`GET /pair?kind=person`), which a machine's asker is never sent.
      struct PairHome
        getter root : Burl::Identity::Root
        getter notebook : String?
        getter ask : String?
        getter position : Int32
        getter nonce : String?
        # Home's root saying it serves with the host key that answered (plan 2622, HK2), or nil
        # from a home that sent none (`Client.check_statement!`).
        getter statement : HostStatement::Sent?
        # The key the channel was answered under, nil behind a web server: the request and every poll
        # of this pairing must meet it again.
        getter answered_by : Bytes?

        def initialize(@root : Burl::Identity::Root, @notebook : String?, @ask : String? = nil,
                       @position : Int32 = Random::Secure.rand(Burl::Identity::Words::COUNT),
                       *, @nonce : String? = nil, @statement : HostStatement::Sent? = nil,
                       @answered_by : Bytes? = nil)
        end

        # This home, with the word at `position` asked for.
        def asking(position : Int32) : PairHome
          PairHome.new(root, notebook, ask, position, nonce: nonce, statement: statement, answered_by: answered_by)
        end

        # Home's root as it was before `GET /pair` named a notebook: a caller that wants only the
        # root reads it from here.
        delegate fingerprint, public_key, name, to: root

        # Whether this home shows its words beside its code, so a person
        # can be asked for one.
        def checks? : Bool
          !ask.nil?
        end

        # The word a person must type: home's own, at `position`. Nil for
        # a home with no token or a fingerprint that has no words. Private,
        # so no caller can type it for the person.
        private def word : String?
          return nil unless checks?
          Burl::Identity::Words.list(root.fingerprint).try(&.[position]?)
        end

        # `typed` as a person might type it: any case, spaces around it.
        def word?(typed : String) : Bool
          expected = word || return false
          typed.strip.downcase == expected
        end

        # This home, once `typed` is its word; nil for any other word.
        def confirm(typed : String) : Confirmed?
          Confirmed.new(self, typed)
        rescue WordMismatch
          nil
        end
      end

      # The word typed is not the one home shows.
      class WordMismatch < Error; end

      # A home a person has checked: they read one of its five words off
      # home's own screen and typed it here. `.pair_request` takes only
      # this, so nothing is signed for or sent to a machine nobody
      # checked. A machine that answers in home's place with its own key
      # has other words.
      struct Confirmed
        getter home : PairHome

        def initialize(@home : PairHome, typed : String)
          # Said with a line home already says when it cannot take a pair
          # (REVIEW 2584): an older home shows no words to check.
          raise Error.new(Host::PAIR_HEADLESS) unless @home.checks?
          raise WordMismatch.new("that is not the word #{Burl::Identity::Link.display_name(@home.name)} shows") unless @home.word?(typed)
        end
      end

      # What a poll read: `status` is waiting, refused or accepted; home's
      # half comes with accepted.
      # `statement` is the statement the accepted poll carried, checked.
      record PairAnswer, status : String, home_half : Bytes?, statement : HostStatement::Sent? = nil

      # Home's root, for today's code (`GET /pair`). Its key must have the
      # fingerprint it claims. `met` is the host `/host` proved just before,
      # which must answer this too.
      def self.pair_home(base_url : String, code : String, *, met : Identity) : PairHome
        read_pair_home(base_url, code, Host::PAIR_ROUTE, met_under(base_url, met.public_key, home_name(base_url, met)))
      end

      private def self.read_pair_home(base_url : String, code : String, route : String, expected : Expected?) : PairHome
        response, answered_by = asked(base_url, route, code, expected)
        json = JSON.parse(response.body)
        root = parse_pair_root(json)
        raise Error.new("#{base_url} answered /pair with a key that does not have its fingerprint") unless root
        notebook = notebook_id(json["notebook"]?.try(&.as_s?))
        ask = json["ask"]?.try(&.as_s?) if json["check"]?.try(&.as_bool?)
        nonce = json["nonce"]?.try(&.as_s?).try { |given| given if given.matches?(/\A[0-9a-f]{32}\z/) }
        PairHome.new(root, notebook, ask, nonce: nonce, statement: HostStatement.from_json(json["host_statement"]?),
          answered_by: answered_by)
      end

      # Asks home to link with `signer`'s root: signs this machine's half
      # for the home a person checked and sends it on that home's token,
      # which outlives the code typed. Nothing is written here until home
      # accepts.
      def self.pair_request(base_url : String, signer : Burl::Identity::Signs, checked : Confirmed,
                            host_public_key : Bytes? = nil) : PairTicket
        home = checked.home
        ask = home.ask || raise Error.new(Host::PAIR_HEADLESS)
        me = signer.root
        half = begin
          signer.sign(link_statement(home.notebook, me.fingerprint, home.root.fingerprint))
        rescue ex : Burl::Identity::SignRefused
          raise Error.new("could not sign the pair request: #{ex.message}")
        end
        body = {root: {fingerprint: me.fingerprint, public_key: Base64.strict_encode(me.public_key), name: me.name},
                half: Base64.strict_encode(half)}.to_json
        response = begin
          connected(base_url, met_under(base_url, home.answered_by, home.name)) do |http|
            post_capped(http, at(base_url, Host::PAIR_ROUTE), HTTP::Headers{Host::PAIR_ASK_HEADER => ask, "Content-Type" => "application/json"}, body)
          end
        rescue Socket::ConnectError | Socket::Addrinfo::Error | IO::TimeoutError
          raise Unreachable.new(unreachable_sentence(base_url))
        end
        raise refusal(response) unless response.success?
        parsed = JSON.parse(response.body)
        PairTicket.new(parsed["id"].as_s, parsed["poll"].as_s, home.root, half, home.notebook, host_public_key, home.statement,
          home.answered_by)
      end

      # One poll. An accepted answer's half must verify as home's signature
      # for this machine, or the answer is refused here.
      def self.pair_poll(base_url : String, ticket : PairTicket, me : String) : PairAnswer
        response = begin
          connected(base_url, met_under(base_url, ticket.answered_by, ticket.home.name)) do |http|
            get_capped(http, at(base_url, "#{Host::PAIR_PREFIX}#{ticket.id}"), HTTP::Headers{Host::PAIR_POLL_HEADER => ticket.poll})
          end
        rescue Socket::ConnectError | Socket::Addrinfo::Error | IO::TimeoutError
          raise Unreachable.new(unreachable_sentence(base_url))
        end
        raise refusal(response) unless response.success?
        parsed = JSON.parse(response.body)
        status = parsed["status"].as_s
        return PairAnswer.new(status, nil) unless status == "accepted"
        polled = HostStatement.from_json(parsed["home"]?.try { |home| home["host_statement"]? })
        check_polled_statement!(ticket, polled)
        half = Base64.decode(parsed["half"].as_s)
        statement = link_statement(ticket.notebook, ticket.home.fingerprint, me)
        unless Burl::Identity.verify?(ticket.home.public_key, statement, half)
          raise Error.new("#{base_url} accepted, but its half is not #{ticket.home.fingerprint}'s signature for this machine")
        end
        PairAnswer.new(status, half, polled)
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

      # What a person reads when home's statement does not name the host key
      # that answered (plan 2622, HK2). `<home>` is home's name.
      STATEMENT_REFUSED = "Pairing stopped. Only the code was sent. The machine at this address is not one <home> signed for."

      # The statement did not name the host key that answered.
      class StatementRefused < Error; end

      # What a person reads when home accepted, but the statement in its
      # answer does not name the host key that answered, or is older than
      # the one `GET /pair` sent (plan 2622, HK6b; Paul, question 4). The
      # asker kept its own half and nothing of home's.
      POLL_REFUSED_HEADING = "Pairing stopped. Nothing was kept here."
      POLL_REFUSED         = "<home> approved it, but the machine at this address is not one <home> signed for."

      def self.poll_refused(home_name : String) : String
        POLL_REFUSED.gsub("<home>", Burl::Identity::Link.display_name(home_name))
      end

      def self.statement_refused(home_name : String) : String
        STATEMENT_REFUSED.sub("<home>", Burl::Identity::Link.display_name(home_name))
      end

      # Raises `StatementRefused` unless the statement `home` sent at
      # `GET /pair` is its root's for the host key whose public half is
      # `host_public_key`, the one `/host` proved in the same meeting. A
      # home that sent none passes, as before.
      def self.check_statement!(home : PairHome, host_public_key : Bytes?) : Nil
        sent = home.statement || return
        return if host_public_key && HostStatement.verify?(home.root, host_public_key, sent)
        raise StatementRefused.new(statement_refused(home.name))
      end

      # The accepted poll's statement: when `GET /pair` sent one, it must
      # be there, be the same root's for the same host key, and be made no
      # earlier; any statement it carries must verify.
      private def self.check_polled_statement!(ticket : PairTicket, polled : HostStatement::Sent?) : Nil
        expected = ticket.statement
        return if expected.nil? && polled.nil?
        key = ticket.host_public_key
        good = polled && key && HostStatement.verify?(ticket.home, key, polled) &&
               (expected.nil? || polled.made_at >= expected.made_at)
        raise StatementRefused.new(statement_refused(ticket.home.name)) unless good
      end

      # The statement a half signs: for the notebook home named, or, for a home that named none
      # (an older build, which verifies the v1 statement), the v1 one. A v2 home refuses a v1
      # half with a sentence that says to update burl and pair again (ADR-0059 section 5).
      private def self.link_statement(notebook : String?, signer : String, signed : String) : Bytes
        notebook ? Burl::Identity::Link.statement(notebook, signer, signed) : Burl::Identity::Link.legacy_statement(signer, signed)
      end

      private def self.insert_half(conn : DB::Connection, signer : String, signed : String, signature : Bytes) : Nil
        Burl::Identity::Link.store_half!(conn, signer, signed, signature)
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
