require "http/server"
require "http/client"

# The find of a client library for a billing service, called with an id
# from a request. Synthetic: rewritten from the Ruby library's fix for
# CVE-2017-0905 (https://github.com/advisories/GHSA-x27v-x225-gq8g). The
# fix's second part, a check of the host's domain, is left out.
class AccountPage
  include HTTP::Handler

  def call(context : HTTP::Server::Context) : Nil
    context.response.print find(context.request.query_params["account"])
  end

  def member_path(id : String) : String
    "https://api.recurly.com/v2/accounts/#{id}"
  end

  def find(id : String) : String
    uri = id =~ /^http/ ? id : member_path(id)
    HTTP::Client.get(uri).body
  end
end
