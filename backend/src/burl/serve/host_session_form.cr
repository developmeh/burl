require "http/server"

module Burl
  module Serve
    # Reading the sign-in form's body, kept beside `host.cr` so that file
    # stays under the 500-line shape limit.
    class Host
      # The most a `POST /session` body may be. A code form is tens of
      # bytes; the route is open to anyone, so the body is capped before
      # anything is read from it (security pass 1, S2).
      MAX_SESSION_FORM_BYTES = 1024

      # The body of a sign-in post, or nil when it is over the cap. The
      # body was once read whole before the code was looked at: 200 MB in
      # held about 800 MB resident. A declared length over the cap is
      # refused unread, and a body that declares none (chunked) is cut at
      # the cap. The connection is closed on a refusal, because the unread
      # rest of the body is still on it.
      private def read_session_form(context : HTTP::Server::Context) : String?
        declared = context.request.content_length
        buffer = IO::Memory.new
        if declared.nil? || declared <= MAX_SESSION_FORM_BYTES
          if source = context.request.body
            IO.copy(source, buffer, MAX_SESSION_FORM_BYTES + 1)
          end
          return buffer.to_s if buffer.size <= MAX_SESSION_FORM_BYTES
        end
        context.response.headers["Connection"] = "close"
        nil
      end
    end
  end
end
