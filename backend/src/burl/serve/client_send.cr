module Burl
  module Serve
    # What `Client.send` returns and reads through, kept beside `client.cr`
    # so that file stays under the 500-line shape limit (plan 412 F3-P2).
    module Client
      # Whether a `/roots` reply says `Host::KEEPS_FILES_HEADER`.
      def self.keeps_files?(headers : HTTP::Headers) : Bool
        headers[Host::KEEPS_FILES_HEADER]? == "on"
      end

      # What the host answered a `#send` with: `POST /receive`'s JSON,
      # field for field. `#line` says no count of applied changes: a host
      # from before 1.85 sends none (`changes` is nil).
      record Sent,
        bytes : Int64,
        nothing_to_do : Bool,
        detail : String?,
        import_id : String?,
        conflict_count : Int32,
        reorders_declined : Int32,
        # Notes and lines the merge changed there, and the tree it made. Nil
        # from a host that does not say.
        changes : Int32? = nil,
        merged_root : String? = nil do
        # What the host did, in its answer's terms: the import id and the
        # conflict count, never a count of changes, because `/receive`
        # returns none. Ruled by Paul, 2026-11-16 (REVIEW note 1317, item
        # 3: "Ship F3 on today's receive"): the merge lands at once and
        # the conflicts wait there for the host's owner. One method, so
        # `burl-backend send` and the Serve panel print the same words.
        # When MR-HOLD lands, the host's answer changes, and this follows.
        def line : String
          if nothing_to_do
            "sent #{bytes} bytes; nothing to do there: #{detail}"
          else
            said = "sent #{bytes} bytes; the host merged it (import #{import_id}), " \
                   "#{conflict_count} conflict(s) queued there for its owner"
            said += ", #{reorders_declined} reordering(s) declined" if reorders_declined > 0
            said
          end
        end
      end

      # A read-only view of `#send`'s file that reports each read to
      # `#send`'s progress hook.
      private class CountingReader < IO
        @count : Int64 = 0

        def initialize(@io : IO, @total : Int64, @hook : Proc(Int64, Int64, Nil))
        end

        def read(slice : Bytes) : Int32
          n = @io.read(slice)
          if n > 0
            @count += n
            @hook.call(@count, @total)
          end
          n
        end

        def write(slice : Bytes) : Nil
          raise IO::Error.new("CountingReader is read-only")
        end
      end
    end
  end
end
