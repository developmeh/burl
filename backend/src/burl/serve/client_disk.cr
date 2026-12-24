module Burl
  module Serve
    module Client
      # What arrived could not be written here, a full disk most often. Not
      # an `Incomplete`, whose sentence blames the transfer. A partial keeps
      # what reached it, as for an interrupted download.
      class NotWritten < Error
        getter os_error : Errno?

        def initialize(path : String?, cause : IO::Error)
          error = cause.os_error.as?(Errno)
          @os_error = error
          reason = error.try(&.message) || cause.message
          super("could not write #{path || "what arrived"}: #{reason}", cause: cause)
        end
      end

      # One piece of a download into `sink`. Its failure is not an
      # `IO::Error`, which `stream_body` reads as the transfer's.
      private def self.keep(sink : IO, slice : Bytes) : Nil
        sink.write(slice)
      rescue ex : IO::Error
        raise NotWritten.new(sink.as?(File).try(&.path), ex)
      end
    end
  end
end
