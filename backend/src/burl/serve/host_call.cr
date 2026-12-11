module Burl
  module Serve
    class Host
      # Requests answered so far, refused ones included. burl-ui compares
      # it between frames: a request can change what the Serve panel shows
      # (a pair request, a machine's "last synced"), and it arrives with no
      # key pressed, so an idle window would not draw it otherwise (plan
      # 1509 IDLECPU).
      getter handled : Int64 = 0_i64

      # Answers one request. `bind` and `listen` make this the handler of
      # the host's own server; a router that owns the one port calls it
      # for each request that names this host's mount, with the request
      # untouched, because a signed request signs its path as sent
      # (plan 1629, D5).
      def call(context : HTTP::Server::Context) : Nil
        handle(context)
      ensure
        @handled += 1
      end
    end
  end
end
