require "http/client"

module Burl
  module Serve
    module Client
      # How long a connection may be silent, per read and per write, before
      # the host counts as gone. An inactivity limit, never a total: a
      # transfer that keeps moving bytes never meets it, so a 450 MB fork
      # over a slow link still completes.
      #
      # Without it a host that accepts the connection and never answers
      # held the window for good (burl-support, plan 412 backlog,
      # 2026-11-16). 30 s is well over the longest silence a bound request
      # holds: one that answers from a snapshot waits for `VACUUM INTO`,
      # 1.1 s on a 260 MB notebook (measured 2026-11-16), so roughly 2 s
      # at 450 MB.
      #
      # Two waits are longer and have no sane fixed limit: `#fork`, whose
      # host builds the whole fork before the file (17.3 s for an 81 MB
      # fork of a 409 MB notebook, per `fork_child.cr`, so about 100 s at
      # 450 MB), and the answer to `#send`, which the host gives after
      # merging the file. A host that keeps alive (`host_keepalive.cr`)
      # writes a line every 10 s through both, so this limit binds them
      # from its first byte on (`limit_after_first_byte`). A host that
      # does not says nothing until it is done, and is waited for as
      # before: a limit there would call a slow build "no answer".
      IDLE_TIMEOUT = 30.seconds

      # What the specs shorten. Read once per connection.
      class_property idle_timeout : Time::Span = IDLE_TIMEOUT

      # A host that took the connection and went silent is no host that
      # answers: the same refusal as one that never picked up.
      def self.silent_is_unreachable(base_url : String, &)
        yield
      rescue ex : IO::TimeoutError
        raise Unreachable.new(unreachable_sentence(base_url), waited_for(ex))
      end

      # How long was waited before `ex`, or nil when nothing was: an address
      # that answered at once that nothing is there.
      def self.waited_for(ex : Exception) : Time::Span?
        case ex
        when ConnectTimeout   then CONNECT_TIMEOUT
        when IO::TimeoutError then idle_timeout
        end
      end

      def self.interrupted_sentence(base_url : String) : String
        "#{base_url} closed the connection before the whole file arrived, so nothing " \
        "was merged there. A host turns away a file too large, a wrong code or " \
        "receiving switched off this way, before reading it."
      end

      # The host began answering a Send and then went quiet for the idle
      # limit. It took the whole file, so it may have merged it.
      def self.silent_sentence(base_url : String) : String
        "No answer from #{base_url}: it stopped answering after the whole file was sent. " \
        "It may have merged it: check that notebook before sending again."
      end

      def self.dropped_sentence(base_url : String) : String
        "Sent the whole file to #{base_url}, and the connection dropped before it " \
        "answered. It may have merged it: check that notebook before sending again."
      end
    end
  end
end
