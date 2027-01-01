module Burl
  module UI
    @[Part("window")]
    class App
      # Script steps that give a render scenario a history to show (plan
      # 285 HV2). Each writes through the same `Notes` calls the app's
      # own writers use, so the rows are the ones a person's changes
      # leave, and then pins their times to the harness's clock:
      #
      # - `history-do:<verb>:<title>[:<arg>]`: `save` (arg is the body,
      #   `|` for a new line), `rename` (arg is the new title), `move`
      #   (arg is the new parent's title, or `top`), `trash`.
      # - `history-seed:<title>`: a `create` row for a note the demo seed
      #   made, at the version it has now. The seed writes no log, so
      #   without it a scenario's first save or rename has nothing to
      #   count against: no line count, and "renamed" with no old title.
      #   A script step rather than rows in `demo_seed.cr`, which every
      #   scenario opens, so only the scenarios that ask move.
      # - `history-by:<who>`: who the next changes are by, as burl-mcp
      #   names its client (`mcp:claude`); `-` is the person again.
      # - `history-stamp:<D.HH.MM>/<D.HH.MM>/...`: the times of the
      #   newest rows, newest first, D days before `BURL_UI_TODAY`.
      # - `history-thin`: the thinning compaction runs (HV1), at the
      #   harness's clock.
      private def run_history_step?(step : String) : Bool
        case step
        when .starts_with?("history-do:")
          verb, _, rest = step[11..].partition(':')
          title, _, arg = rest.partition(':')
          script_history_do!(verb, title, arg)
        when .starts_with?("history-seed:")
          title = step[13..]
          @notes.log!(@notes.resolve_title(title) || raise("no note titled #{title.inspect}"), "create")
        when .starts_with?("history-by:")
          who = step[11..]
          Burl::NoteLog.by = who == "-" ? nil : who
        when .starts_with?("history-stamp:")
          script_history_stamp!(step[14..].split('/'))
          forget_history_items!
        when "history-thin"
          Burl::NoteLog.thin!(@db.db, history_now, history_now.location)
          forget_history_items!
        else
          return false
        end
        reload_note_after_virtual_write!(@body_note_id || 0_i64)
        true
      end

      private def script_history_do!(verb : String, title : String, arg : String) : Nil
        id = @notes.resolve_title(title) || raise "no note titled #{title.inspect}"
        case verb
        when "save"   then @notes.set_body(id, arg.gsub('|', '\n'))
        when "rename" then @notes.rename(id, arg)
        when "move"
          parent = arg == "top" ? nil : (@notes.resolve_title(arg) || raise "no note titled #{arg.inspect}")
          @notes.move(id, parent, @notes.next_sort_key(parent))
        when "trash" then Burl::Deleted.trash!(@notes, id)
        else              raise "history-do: unknown verb #{verb.inspect}"
        end
      end

      private def script_history_stamp!(times : Array(String)) : Nil
        now = history_now
        seqs = @db.db.query_all("SELECT seq FROM note_log ORDER BY seq DESC LIMIT ?", times.size, as: Int64)
        seqs.zip(times).each do |seq, spec|
          days, hours, minutes = spec.split('.').map(&.to_i)
          at = Time.local(now.year, now.month, now.day, hours, minutes, location: now.location).shift(days: -days)
          @db.db.exec "UPDATE note_log SET at = ? WHERE seq = ?", at.to_utc.to_s("%Y-%m-%dT%H:%M:%S.%LZ"), seq
        end
      end
    end
  end
end
