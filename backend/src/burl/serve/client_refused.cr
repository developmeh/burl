require "http/client"

module Burl
  module Serve
    # How the client reads a host's refusal: the host's own sentence, and a
    # stopped machine's refusal told apart by its header (plan 1507, SLICE
    # DROID-KEY, REVIEW 1625 Q3). Kept beside `client.cr` so that file stays
    # under the 500-line shape limit, as `client_signed.cr` is.
    module Client
      # The host answered, and the answer was no.
      #
      # `status` is the HTTP status when the refusal was one, so a caller
      # can tell "your link was already used" (401 on a bearer) from the
      # host's other sentences without parsing them (#520).
      #
      # `detail` is the host's sentence alone, without "the host answered
      # N:", so a surface can put it after a name of its own: the Serve
      # panel's "<host> refused it: <sentence>" (plan 412 F3-P2). Nil on a
      # refusal this side wrote.
      class Refused < Error
        getter status : Int32?
        getter detail : String?
        # The kind home named in `Host::REFUSAL_HEADER` ("stopped",
        # "unlinked", "receive-off", "no-common-root"), or nil when it named
        # none (FIX B3, REVIEW 1628). The phone draws a banner per kind.
        getter refusal : String?
        # The host sent no sentence: its answer had no body, so `detail` is
        # the HTTP reason phrase, which no person wrote (plan 2542, WORDS).
        getter? said_nothing : Bool
        # A router notebook's gate answered that it is not showing a code,
        # with `Host::CODE_STATE_HEADER` (plan 2542, WORDS).
        getter? not_showing : Bool
        # The new key the connection was answered under, when the refusal
        # came over one that shows it. Nil at an `https://` address.
        property answered_key : String?

        def initialize(message : String, @status : Int32? = nil, @detail : String? = nil, @refusal : String? = nil,
                       *, @said_nothing : Bool = false, @not_showing : Bool = false)
          super(message)
        end
      end

      # Home refused this machine's signed request because its key is on
      # home's Stop list (plan 1507, SLICE DROID-KEY, REVIEW 1625 Q3). Home
      # says so only after the signature verified, with `Host::REFUSAL_HEADER`.
      class Stopped < Refused; end

      # The computer serves another notebook than the eight characters asked
      # for (`.authenticate`'s `notebook_hint`).
      class OtherNotebook < Unverified; end

      OTHER_NOTEBOOK = "That computer's notebook is not the one the link names. Nothing was kept."

      # The most of a host's answer this client holds in memory when the
      # answer is a JSON document or a sentence (L3, security pass 1). A
      # `/host`, `/roots` or refusal body is tens of bytes; a megabyte is
      # generous, and a host that sends more is refused rather than
      # buffered. Fork and tree bodies stream to disk and are not capped
      # by this.
      MAX_ANSWER_TEXT = 1_048_576

      # `io` read to its end, refusing at `MAX_ANSWER_TEXT`.
      private def self.read_capped(io : IO) : String
        held = IO::Memory.new
        IO.copy(io, held, MAX_ANSWER_TEXT + 1)
        if held.bytesize > MAX_ANSWER_TEXT
          raise Corrupt.new("the host's answer is over #{MAX_ANSWER_TEXT} bytes; it was not read further")
        end
        held.to_s
      end

      # `GET target`, its body read to the cap instead of to the end (L3).
      # The proof is checked after `get` returns, so a host not yet proven
      # must not choose how much memory its answer takes.
      private def self.get_capped(http : HTTP::Client, target : String, headers : HTTP::Headers) : HTTP::Client::Response
        http.get(target, headers: headers) { |answer| capped(answer) }
      end

      # `POST target`, its body read to the cap, as `get_capped` does for a
      # GET (L3 follow-up).
      private def self.post_capped(http : HTTP::Client, target : String, headers : HTTP::Headers,
                                   body : String | Bytes | IO) : HTTP::Client::Response
        http.exec("POST", target, headers, body) { |answer| capped(answer) }
      end

      # `answer` with its body read to the cap. The pair and nonce routes
      # and the send path all answer a host not yet proven, so none may
      # buffer what that host chooses to send.
      private def self.capped(answer : HTTP::Client::Response) : HTTP::Client::Response
        HTTP::Client::Response.new(answer.status, answer.body_io? ? read_whole(answer) : nil, answer.headers)
      end

      # The body of `answer`, read to the cap. One that ends before the
      # length its headers give is a lost connection, as headers that end
      # early are: Crystal hands over what there was and says nothing.
      private def self.read_whole(answer : HTTP::Client::Response) : String
        text = read_capped(answer.body_io)
        length = answer.headers["Content-Length"]?.try(&.to_i64?)
        if length && text.bytesize < length && !answer.headers.has_key?("Transfer-Encoding")
          raise IO::EOFError.new("Unexpected end of http response") # rule:cutanswer
        end
        text
      end

      # A notebook id a host states, or nil. Home's id is 32 lowercase hex
      # digits; anything else is not an id, and the phone builds a file
      # name from it (I2, security pass 2), so a host cannot choose a
      # path. `/host` and `/pair` both read it through here.
      def self.notebook_id(stated : String?) : String?
        stated if stated && stated.matches?(/\A[0-9a-f]{32}\z/)
      end

      private def self.refusal(response : HTTP::Client::Response, answered_by : Bytes? = nil) : Refused
        code, reason = settled(response.status_code, response.status.description, response.headers)
        refused = refused(code, reason, response.body?.try(&.strip) || "", response.headers)
        refused.answered_key = answered_by.try { |key| HostKeyPair.fingerprint_of(key) }
        refused
      end

      # The most characters of a host's sentence that a refusal keeps.
      MAX_SAID = 1000

      # `text` as one line of at most `MAX_SAID` characters: a run of
      # control characters, line breaks included, is one space.
      private def self.said_line(text : String) : String
        line = text.scrub.gsub(/[\p{Cc}\p{Zl}\p{Zp}]+/, " ").strip
        line.size > MAX_SAID ? "#{line[0, MAX_SAID]}..." : line
      end

      # The host's own sentence, not a status code translated back into
      # one. `Host#refuse` writes plain text for exactly this reason: the
      # message a person needs ("wait for it to change") is a thing only
      # the host knows. A refusal carrying home's stopped header is a
      # `Stopped`, so the phone can say "stopped on home" without reading
      # the sentence.
      private def self.refused(status_code : Int32, description : String?, detail : String,
                               headers : HTTP::Headers? = nil) : Refused
        detail = said_line(detail)
        said = detail.empty? ? said_line(description || "") : detail
        message = "the host answered #{status_code}: #{said}"
        kind = headers.try(&.[Host::REFUSAL_HEADER]?)
        return Stopped.new(message, status_code, said, kind) if kind == Host::REFUSED_STOPPED
        not_showing = headers.try(&.[Host::CODE_STATE_HEADER]?) == Host::CODE_NOT_SHOWING
        Refused.new(message, status_code, said, kind, said_nothing: detail.empty?, not_showing: not_showing)
      end
    end
  end
end
