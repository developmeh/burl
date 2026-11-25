require "http/client"

module Burl
  module Serve
    # How the client reads a host's refusal: the host's own sentence, and a
    # stopped machine's refusal told apart by its header (plan 1507, SLICE
    # DROID-KEY, REVIEW 1625 Q3). Kept beside `client.cr` so that file stays
    # under the 500-line shape limit, as `client_signed.cr` is.
    module Client
      # Home refused this machine's signed request because its key is on
      # home's Stop list (plan 1507, SLICE DROID-KEY, REVIEW 1625 Q3). Home
      # says so only after the signature verified, with `Host::REFUSAL_HEADER`.
      class Stopped < Refused; end

      private def self.refusal(response : HTTP::Client::Response) : Refused
        code, reason = settled(response.status_code, response.status.description, response.headers)
        refused(code, reason, response.body?.try(&.strip) || "", response.headers)
      end

      # The host's own sentence, not a status code translated back into
      # one. `Host#refuse` writes plain text for exactly this reason: the
      # message a person needs ("wait for it to change") is a thing only
      # the host knows. A refusal carrying home's stopped header is a
      # `Stopped`, so the phone can say "stopped on home" without reading
      # the sentence.
      private def self.refused(status_code : Int32, description : String?, detail : String,
                               headers : HTTP::Headers? = nil) : Refused
        said = detail.empty? ? (description || "") : detail
        message = "the host answered #{status_code}: #{said}"
        kind = headers.try(&.[Host::REFUSAL_HEADER]?)
        return Stopped.new(message, status_code, said, kind) if kind == Host::REFUSED_STOPPED
        Refused.new(message, status_code, said, kind)
      end
    end
  end
end
