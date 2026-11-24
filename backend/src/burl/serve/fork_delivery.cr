require "http/server"

module Burl
  module Serve
    # How `serve_fork` streams a fork's body and knows how much of it got
    # out (plan 1507, orphaned forks). Home records and pins a fork before
    # it sends the body, so a download that broke used to leave a fork no
    # device holds. `copy` counts the bytes the response took; when a
    # write is refused part-way it raises `Short` with that count, and
    # `serve_fork` forgets the fork only then, since fewer bytes written
    # than the body's length means the phone cannot hold it (its digest
    # check would refuse what it got). A failure after every byte was
    # taken -- the last flush, the close -- is not `Short`: the phone may
    # have it all, so the fork is kept (burl-coordinator, 2026-11-23).
    module ForkDelivery
      # A write `copy` could not finish, with the bytes taken before it.
      class Short < Exception
        getter written : Int64

        def initialize(@written : Int64, cause : Exception)
          super("the download broke after #{@written} bytes: #{cause.message}", cause)
        end
      end

      CHUNK = 64 * 1024

      # Copies `from` to `to` and returns the bytes written, or raises
      # `Short` when `to` refuses a write.
      def self.copy(from : IO, to : IO) : Int64
        buffer = Bytes.new(CHUNK)
        written = 0_i64
        while (read = from.read(buffer)) > 0
          begin
            to.write(buffer[0, read])
          rescue ex : IO::Error | HTTP::Server::ClientError
            # A server response wraps the socket's refusal in ClientError
            # ("Error while writing data to the client"), not IO::Error.
            raise Short.new(written, ex)
          end
          written += read
        end
        written
      end
    end
  end
end
