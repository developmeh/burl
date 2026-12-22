require "./footer"
require "burl-backend/burl/serve/sync_record"

module Burl
  module UI
    # What the footer says of a sync (plan 411, SLICE SYNCBUTTON; the words
    # are Paul's review 2927).
    module Footer
      SYNC_FAILED       = "Sync did not finish. Open Serve for details."
      SYNC_HALF         = "Got their changes. Yours were not sent. Open Serve for details."
      SYNC_ANSWER_FIRST = "Yours are sent after you answer."

      def self.sync_running(name : String) : String
        "Syncing with #{name}..."
      end

      # `sent` nil: that computer does not say how much it changed.
      def self.sync_done(name : String, at : String, came_in : Int32, sent : Int32?) : String
        moved = if sent.nil?
                  "#{sync_changes(came_in)} came in, yours were sent"
                elsif came_in.zero? && sent.zero?
                  "no changes"
                else
                  "#{sync_changes(came_in)} came in, #{sent} sent"
                end
        "Synced with #{name} at #{at}: #{moved}"
      end

      # As the standing line for a proposal says it (`#refresh_proposal_footer!`).
      def self.sync_waits(name : String, came_in : Int32, waiting : Int32) : String
        "#{name}: #{sync_changes(came_in)} applied, #{waiting} #{waiting == 1 ? "waits" : "wait"} for you  " \
        "#{PROPOSALS_LINK}  #{SYNC_ANSWER_FIRST}"
      end

      def self.sync_unfinished(ended : Burl::Serve::SyncRecord::Ended) : String
        ended.half? ? SYNC_HALF : SYNC_FAILED
      end

      private def self.sync_changes(count : Int32) : String
        count == 1 ? "1 change" : "#{count} changes"
      end
    end
  end
end
