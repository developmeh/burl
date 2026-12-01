module Burl
  module Serve
    class Host
      # The merge half of `POST /receive`: drains the spooled file into the
      # notebook and saves it, returning what the drain did, or nil after
      # answering a refusal itself. Kept beside `host_keepalive.cr` because
      # `#serve_receive` runs it under the filler, and so that `host.cr`
      # stays under the 500-line shape limit.
      private def drain_received(context : HTTP::Server::Context, spool_path : String) : Import::Result?
        begin
          merged = @database.import_from!(spool_path, from_network: true)
        rescue ex : Import::Refused | Merkle::Error | UnknownSchemaRefused | NewerFileRefused | HeldElsewhereRefused | SortKey::Error
          # A notebook here that this build may not write -- its schema has
          # objects this build does not know, a newer burl wrote it, or
          # another process holds it -- refuses the drain before anything is
          # read, with the refusal's own sentence (plan 285, UNKNOWNSCHEMA).
          #
          # A store here that the drain cannot read refuses it, nothing
          # written, with the engine's own sentence. A note this build cannot
          # read is named (`Merkle::UnreadableNote`; Paul, 2026-10-31,
          # "Refuse, naming the note"; lane-unreadactions), and any other
          # `Merkle::Error` -- a missing object, a block in a note's slot,
          # `Merkle::Diff::NoProgress` -- says what it is (burl-coordinator,
          # 2026-10-31; lane-pullrescue). Theirs is validated before this and
          # refuses as `Import::Refused`. Both used to reach `#handle`'s
          # 500, "the host could not answer that".
          return refuse_drain(context, ex)
        ensure
          File.delete(spool_path) if File.exists?(spool_path)
        end

        # An ordinary write, exactly as `#import_from!` documents --
        # and, like `cli.cr`'s own `merge` verb, this route cannot
        # assume a next frame will save it. The process embedding this
        # `Host` might be the headless `serve` verb, which has no
        # autosave loop at all, or it might be `burl-ui`, which does --
        # `#save` is cheap and idempotent when there is nothing new to
        # checkpoint, so calling it unconditionally is correct under
        # both rather than a guess about which one is listening.
        #
        # The drain has committed by now. A replacement seen at the save
        # means it landed in the notebook the host opened, so the answer
        # says that, rather than the plain refusal `#handle` would give.
        refused_before = @database.commits_refused
        away_before = @database.commits_refused_away
        begin
          @database.save unless merged.nothing_to_do
        rescue ex
          answer = if replaced?(ex, refused_before)
                     RECEIVED_THEN_REPLACED
                   elsif away?(ex, away_before)
                     RECEIVED_THEN_AWAY
                   end
          raise ex unless answer
          log("error #{ex.class}: #{ex.message}")
          return refuse(context, 409, answer)
        end
        merged
      end
    end
  end
end
