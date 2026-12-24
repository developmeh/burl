require "base64"
require "openssl"
require "http/client"
require "uri"

module Burl
  module Serve
    # The headers a credential sends, and for a `Signed` one (plan 411,
    # SLICE ID1-PAIR, design section 3 on note 1556) a nonce from home,
    # the request signature, and for a push the head signature. Kept
    # beside `client.cr` so that file stays under the 500-line shape
    # limit.
    module Client
      # `route` at `base_url`: a base URL that carries a path, such as
      # `http://nixos:7374/n/recipes/` for one notebook on a router, puts
      # that path in front of every route, and what is signed is this
      # whole path, so a signature made for one notebook is no good to
      # another (plan 1629, D1). A bare address adds nothing.
      private def self.at(base_url : String, route : String) : String
        "#{URI.parse(base_url).path.rstrip('/')}#{route}"
      end

      # The headers that authenticate `method path` at `base_url`, and the
      # key the request they are for must meet: `expected`, or with none for
      # a `Signed` credential the key that gave the nonce, which is the one
      # the signature names. A
      # `Signed` credential costs a round trip for the nonce and a
      # signature from the agent, per request; `body_sha256` is what a
      # signed `POST` covers, and `content_length`, when given, is signed
      # in the head signature home checks before it reads the body.
      private def self.headers(base_url : String, code : Credential, method : String, path : String,
                               expected : Expected?,
                               nonce : String? = nil,
                               body_sha256 : String = SignedRequest::EMPTY_BODY,
                               content_length : Int64? = nil) : {HTTP::Headers, Expected?}
        built = case code
                in Bearer then HTTP::Headers{"Authorization" => "Bearer #{code.token}"}
                in String then HTTP::Headers{Host::CODE_HEADER => code}
                in Signed
                  signed, expected = signed_headers(base_url, code, method, path, expected, body_sha256, content_length)
                  signed
                end
        built[Host::NONCE_HEADER] = nonce if nonce
        {built, expected}
      end

      # Whether two addresses name the same host and port.
      def self.same_address?(a : String, b : String) : Bool
        one = URI.parse(a)
        two = URI.parse(b)
        one.host.try(&.downcase) == two.host.try(&.downcase) && one.port == two.port && one.scheme == two.scheme
      rescue URI::Error
        false
      end

      private def self.signed_headers(base_url : String, code : Signed, method : String, path : String, expected : Expected?,
                                      body_sha256 : String, content_length : Int64?) : {HTTP::Headers, Expected?}
        if (made_for = code.address) && !same_address?(made_for, base_url)
          raise ArgumentError.new("a credential made for #{made_for} signs nothing for #{base_url}")
        end
        response = begin
          connected(base_url, expected) do |http, answered_by|
            # What is signed names the key that answered, so it is good at
            # no other host.
            expected ||= answered_by.try { |key| Expected.of(key, code.home_name || KnownHosts.host_of(base_url) || base_url) } # rule:signsanswered
            get_capped(http, at(base_url, Host::SIGNED_NONCE_ROUTE), HTTP::Headers.new)
          end
        rescue ex : Socket::ConnectError | Socket::Addrinfo::Error | IO::TimeoutError
          raise Unreachable.new(unreachable_sentence(base_url), waited_for(ex))
        end
        raise refusal(response) unless response.success?
        signed_nonce = response.body.strip
        web_server = https?(base_url)
        named = expected.try(&.fingerprint) || (kept_name(base_url, code) if web_server) || code.host_fingerprint
        statement = SignedRequest.statement(method, path, body_sha256, named, signed_nonce, web_server: web_server)
        built = SignedRequest.headers(code.signer.root.fingerprint, signed(base_url, code, statement), signed_nonce)
        if length = content_length
          head = SignedRequest.head_statement(method, path, length, named, signed_nonce, web_server: web_server)
          built[SignedRequest::HEAD_SIGNATURE_HEADER] = Base64.strict_encode(signed(base_url, code, head))
        end
        {built, expected}
      end

      # The host fingerprint a paired machine's credential carries, or nil
      # for a code or a bearer, which name no host.
      private def self.paired_host(code : Credential) : String?
        code.host_fingerprint if code.is_a?(Signed)
      end

      # Refuses the host that answered unless it is the one named: by
      # `expect`, or with none by a paired credential. A paired credential's
      # host is the one its record, or this machine's pin, recognized: a home
      # that moved to a later key its root signed for keeps the name it was
      # paired under.
      private def self.check_named!(base_url : String, code : Credential, expect : String?, identity : Identity) : Nil
        named = expect || paired_host(code) || return
        return if expect.nil? && identity.fingerprint == named # rule:recognizedname
        if expect.nil? && code.is_a?(Signed) && (home = code.home_name) && not_signed_yet?(base_url, code, identity)
          raise HomeNotSigned.new(home) # rule:notsignedyet
        end
        offered = offered_as(identity, named)
        raise OtherHost.new(other_host_sentence(base_url, code, expect, offered, named)) unless named == offered
      end

      # Whether nothing can tell yet that `identity` is the home `code`'s
      # pairing is with: the record holds no new key and names home by an old
      # one, and the answer has neither an old key nor a statement, as an
      # updated home's has until its owner signs its key. This picks what a
      # person reads. It does not say that home answered: any computer that
      # sends no statement comes here, and nothing is sent to it or kept.
      private def self.not_signed_yet?(base_url : String, code : Signed, identity : Identity) : Bool
        pairing = code.pairing || return false
        return false if code.host_fingerprint.starts_with?(HostKeyPair::FINGERPRINT_PREFIX) || pairing.met?(base_url)
        identity.key.nil? && identity.statement.nil?
      end

      # What `identity` offered, in the spelling of the fingerprint
      # `named`: its new key's for a name that starts "v2:", and "none"
      # there when `/host` offered no new key; else its old key's.
      private def self.offered_as(identity : Identity, named : String) : String
        return identity.fingerprint unless named.starts_with?(HostKeyPair::FINGERPRINT_PREFIX)
        identity.new_fingerprint || "none"
      end

      # Said by a paired machine that knows home's name, when another
      # machine answers at home's address: the address, then the name.
      NOT_HOME = "%s is not %s. Nothing was fetched."

      # What `.authenticate` says when the machine at `base_url` offered a
      # key other than the one `named`. A fingerprint a person named
      # (`expect`) reads beside the one offered. A paired machine named
      # nobody: with home's name in its credential it says `NOT_HOME`,
      # and with none it says the same line as for a named fingerprint.
      private def self.other_host_sentence(base_url : String, code : Credential, expect : String?,
                                           offered : String, named : String) : String
        home = code.home_name if code.is_a?(Signed) && expect.nil?
        return NOT_HOME % {base_url, home} if home
        "#{base_url} offered #{offered} and you named #{named}. Nothing was fetched"
      end

      private def self.signed(base_url : String, code : Signed, statement : Bytes) : Bytes
        code.signer.sign(statement)
      rescue ex : Burl::Identity::SignRefused
        raise Error.new("could not sign the request to #{base_url}: #{ex.message}")
      end

      # The lowercase-hex SHA-256 of the file at `path`, read in pieces.
      # A file that changes between this and the upload is refused by the
      # host, whose hash of what arrived will differ.
      private def self.file_sha256(path : String) : String
        digest = OpenSSL::Digest.new("SHA256")
        File.open(path, "rb") do |io|
          buffer = Bytes.new(64 * 1024)
          while (read = io.read(buffer)) > 0
            digest.update(buffer[0, read])
          end
        end
        digest.final.hexstring
      end
    end
  end
end
