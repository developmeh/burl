# Written for this set.
require "http/client"

# Sets up a context the caller made.
class ContextSetup
  def prepare(context : OpenSSL::SSL::Context::Client) : Nil
    context.verify_mode = OpenSSL::SSL::VerifyMode::PEER
  end
end
