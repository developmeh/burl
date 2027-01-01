require "./app_sync"

module Burl
  module UI
    @[Part("window")]
    class App
      # The computer a scenario pinned: no scenario has one to pair with.
      @sync_pinned : Burl::Serve::SyncRecord::Entry? = nil

      # `sync-pin:<state>` holds the footer's Sync as a sync with "Studio
      # Mac" leaves it, with no computer behind it (plan 411, SYNCBUTTON):
      # ready, running, done, failed, half or waits.
      def pin_sync!(state : String) : Nil
        ended = case state
                when "failed" then Burl::Serve::SyncRecord::Ended::Failed
                when "half"   then Burl::Serve::SyncRecord::Ended::Half
                when "waits"  then Burl::Serve::SyncRecord::Ended::Waits
                else               Burl::Serve::SyncRecord::Ended::Whole
                end
        entry = Burl::Serve::SyncRecord::Entry.new(@db.path, "SHA256:pinned", "Studio Mac",
          "http://192.168.1.40:7373", Time.unix(0), ended)
        @sync_pinned = entry
        case state
        when "ready"   then nil
        when "running" then pin_running_sync!(entry)
        when "done"
          say_status!(Footer.sync_done(entry.name, sync_time, 7, 3))
          follow_awaited_link!
        when "waits" then say_status!(Footer.sync_waits(entry.name, 7, 2))
        when "failed", "half"
          say_refusal!(Footer.sync_unfinished(ended))
        else raise "no sync state #{state.inspect}"
        end
      end
    end
  end
end
