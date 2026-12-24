require "./phone_engine"
require "./phone_pair"

module Burl
  # **The phone asks home for its code** (PHONECODE). The phone shows one
  # sheet for every outcome, so a failure is named here, not left as a
  # sentence for the app to read.
  class PhoneEngine
    # Asks the home the notebook in `dir` is paired with for its code, as
    # JSON. With `show`, home shows one when none does; without, it only
    # reads. An answer has home's fields; no answer is `{"no":, "said":}`,
    # where "no" is one of the names `CodeSheet.No` has. "no_answer" also
    # has "waited", the seconds home was given.
    def self.code_json(dir : String, store : String, show : Bool, signer : Identity::Signs) : String
      paired = paired(dir, store) || return code_none("unpaired", "")
      code_asked(paired.address, credential(dir, store, signer, paired.address), show)
    rescue ex : Refused
      code_none("other", ex.message || "")
    end

    # `.code_json` for a home and a credential already in hand.
    def self.code_asked(url : String, credential : Serve::Client::Signed, show : Bool) : String
      identity, _ = reach(url) { Serve::Client.authenticate(url, credential) }
      return code_none("not_signed", "") unless identity.public_key && identity.statement
      answer = reach(url) do
        show ? Serve::Client.show_code(url, credential, identity) : Serve::Client.read_code(url, credential, identity)
      end
      {code: answer.code, changes_in: answer.changes_in, shows_for: answer.shows_for,
       browser_waits: answer.browser_waits, pairing: answer.pairing, ended: answer.ended}.to_json
    rescue ex : Serve::Client::Stopped
      code_none("stopped", ex.detail || "")
    rescue ex : Serve::Client::Refused
      code_none(code_refusal(ex), ex.detail || ex.message || "")
    rescue ex : Serve::Client::Unreachable
      waited = ex.waited || Serve::Client::CONNECT_TIMEOUT
      {no: "no_answer", said: ex.message || "", waited: waited.total_seconds.to_i}.to_json
    rescue ex : Serve::Client::HomeNotSigned
      code_none("not_signed", ex.message || "")
    rescue ex : Serve::Client::HomeNeedsUpdate | Serve::Client::OlderHome
      code_none("too_old", ex.message || "")
    rescue ex : Serve::Client::Error
      code_none("other", ex.message || "")
    end

    # Which `CodeSheet.No` home's refusal is. A 404 that names no kind is a
    # computer with no `/code` at all.
    private def self.code_refusal(ex : Serve::Client::Refused) : String
      case
      when ex.refusal == Serve::Host::REFUSED_UNLINKED    then "unpaired"
      when ex.refusal == Serve::Host::REFUSED_NOT_SERVED  then "not_served"
      when ex.detail == Serve::Host::CODE_VIA_WEB_SERVER  then "web_server"
      when ex.detail == Serve::Host::CODE_HOME_NOT_SIGNED then "not_signed"
      when ex.status == 404                               then "too_old"
      else                                                     "other"
      end
    end

    private def self.code_none(why : String, said : String) : String
      {no: why, said: said}.to_json
    end
  end
end
