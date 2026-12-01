require "http/client"

module Burl
  module Serve
    # The client's half of the host's keep-alive (plan 412; the design and
    # its measurements are in `host_keepalive.cr`). `#fork` and `#send`
    # both ask for it, and both wait on a host that may be building or
    # merging for minutes.
    module Client
      # Waits for the host's first byte with no limit, then puts the idle
      # limit on every read after it.
      #
      # **The limit starts when the host shows it keeps alive, and not
      # before.** A host from before the keep-alive says nothing until
      # the work is done, and an idle limit from the first read would call
      # its slow build "no answer" (the regression `IDLE_TIMEOUT`'s
      # comment warns of). A host with the keep-alive writes its 200 line
      # before it starts, so its first byte is the signal, and past it
      # silence longer than the limit is a host that went quiet. This
      # needs no switch from `/roots` and cannot go stale against a host
      # that was replaced: the answer itself says which kind it is.
      #
      # `peek` fills the socket's own read buffer, so no byte is consumed
      # and the parse that follows reads it from there.
      private def self.limit_after_first_byte(socket : TCPSocket) : Nil
        socket.read_timeout = nil
        socket.peek
        socket.read_timeout = idle_timeout
      end

      # The request header that asks the host to keep answering while it
      # works. An older host ignores it.
      private def self.ask_keepalive(request_headers : HTTP::Headers) : HTTP::Headers
        request_headers[Host::KEEPALIVE_HEADER] = "1"
        request_headers
      end

      # The host's answer to a Send, or nil when the connection closed with
      # none. Read even after a failed write: a host that refused early has
      # usually written its answer before it closed. A host that began
      # answering and then went quiet for the idle limit leaves a file it
      # took whole in an unknown state, as a dropped connection does.
      private def self.read_answer(socket : TCPSocket, whole : Bool, base_url : String) : HTTP::Client::Response?
        limit_after_first_byte(socket)
        # The block form hands over the answer with its body still on the
        # socket; without a block the whole body is buffered first.
        HTTP::Client::Response.from_io?(socket) { |answer| answer.try { |held| capped(held) } }
      rescue IO::TimeoutError
        raise Dropped.new(silent_sentence(base_url)) if whole
        nil
      rescue IO::Error
        nil
      end

      # The status and reason a response means. A host that began
      # answering before its work was done has spent its status line on
      # `200 OK` and says the real one in `X-Burl-Status`; that wins, but
      # only over a `200`. Any other status line is the answer as it stands.
      private def self.settled(response_status : Int32, reason : String?, headers : HTTP::Headers) : {Int32, String?}
        if response_status == 200 && (said = headers[Host::STATUS_HEADER]?)
          pieces = said.split(' ', 2)
          if code = pieces[0].to_i?
            return {code, pieces[1]?}
          end
        end
        {response_status, reason}
      end

      private def self.settled_success?(response : HTTP::Client::Response) : Bool
        code, _ = settled(response.status_code, nil, response.headers)
        (200..299).includes?(code)
      end
    end
  end
end
