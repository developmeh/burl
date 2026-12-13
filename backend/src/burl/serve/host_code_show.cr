module Burl
  module Serve
    class Host
      # Said on a 401 when a router notebook's code arrives while none
      # shows (plan 2583, PF1), so a client can tell it from a wrong code
      # without reading the sentence. No attempt was counted.
      CODE_STATE_HEADER = "X-Burl-Code-State"
      CODE_NOT_SHOWING  = "not-showing"

      # The phone's drawn sentence (REVIEW 2558, f1-phone-add-code-not-showing),
      # with the notebook named as its address names it.
      def not_showing_sentence : String
        name = @mount.empty? ? File.basename(@database.path, ".burl") : @mount.split('/').last
        "#{name} is not showing a code. Press Show a code on the router, then type the code it shows."
      end

      private def refuse_not_showing(context : HTTP::Server::Context) : Nil
        context.response.headers[CODE_STATE_HEADER] = CODE_NOT_SHOWING
        refuse(context, 401, not_showing_sentence)
      end
    end
  end
end
