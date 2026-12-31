module Burl
  module Serve
    class Host
      # The two routes a page of this host posts to. A browser says which page
      # a post came from, and only this host's own is taken.
      OWN_PAGE_ROUTES = {Web::SESSION_ROUTE, RECEIVE_ROUTE}

      NOT_OWN_PAGE = "This came from another page. Use this notebook's own page."

      # Answers a post that a browser sent from another page, before its code
      # is judged or its body read. The connection is closed, because the unread
      # body is still on it. False when there is nothing to answer.
      private def turned_away_other_page?(context : HTTP::Server::Context, path : String) : Bool
        return false if !OWN_PAGE_ROUTES.includes?(path) || self.class.own_page?(context.request.headers)
        @gate.decided("other_page")
        context.response.headers["Connection"] = "close"
        if path == Web::SESSION_ROUTE
          serve_session_refusal(context, 403, NOT_OWN_PAGE)
        else
          refuse(context, 403, NOT_OWN_PAGE)
        end
        true
      end

      # Whether these headers are of a post from this host's own page, or of
      # one no browser sent: burl and curl send neither header.
      #
      # `Sec-Fetch-Site` goes first, because a web server in front may change
      # `Host`; a browser sends it only over https and to this computer
      # itself, so elsewhere `Origin` is compared with `Host`, port included.
      #
      # The pages with these forms must not ask for `Referrer-Policy:
      # no-referrer`: the browser then says `Origin: null` for them too.
      def self.own_page?(headers : HTTP::Headers) : Bool
        if site = headers["Sec-Fetch-Site"]?
          return site == "same-origin"
        end
        origin = headers["Origin"]? || return true
        host = headers["Host"]? || return false
        _, separator, authority = origin.partition("://")
        !separator.empty? && authority.compare(host, case_insensitive: true) == 0 # rule:ownpage
      end
    end
  end
end
