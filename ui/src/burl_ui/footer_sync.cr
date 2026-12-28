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
      # Sent nothing to an older burl: not to be read as a passing fault.
      SYNC_OLDER = "Not sent: the other computer needs an update. Open Serve."

      # `.sync_ended` for a Sync stopped before an older burl: "Not sent"
      # comes first, whatever their half did to trust.
      def self.sync_older_ended(trust : Array(Burl::Identity::TrustChanges::Change)) : {String, String?, Bool}
        full = sync_with_trust(SYNC_OLDER, trust)
        short = sync_with_trust(SYNC_OLDER, trust, named: false)
        {full, short == full ? nil : short, true}
      end

      # `.sync_older_ended`'s line for one change, fitted to `room`.
      def self.sync_older_fitted(trust : Array(Burl::Identity::TrustChanges::Change), room : Int32, & : String -> Int32) : String
        trust[0].fitted(room, "#{SYNC_OLDER.rchop('.')}. Trust: ", ".") { |text| yield text }
      end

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

      # A sync's line with what it did to whose trust (REVIEW 3054), after a
      # period: `. Trust: Dana trusted by studio-mac.` for one change, and a
      # count for more. `named` false leaves out a name no signature covers
      # and keeps its key, for a footer that cannot hold both. `line` as it
      # is when no level changed.
      def self.sync_with_trust(line : String, changes : Array(Burl::Identity::TrustChanges::Change), named : Bool = true) : String
        said = case changes.size
               when 0 then return line
               when 1 then changes[0].sync_text(named)
               else
                 changes.any?(&.agent) ? "#{changes.size} changes, see Identity" : "#{changes.size} people changed, see Identity"
               end
        "#{line.rchop('.')}. Trust: #{said}."
      end

      # What the footer says when the window finds trust levels that are
      # not as Identity last showed them (REVIEW 3080): one change in
      # `.sync_with_trust`'s words, a count for more. `named` as there.
      def self.trust_since(changes : Array(Burl::Identity::TrustChanges::Change), named : Bool = true) : String
        said = if changes.size == 1
                 changes[0].sync_text(named)
               else
                 changes.any?(&.agent) ? "#{changes.size} changes" : "#{changes.size} people"
               end
        "#{TRUST_SINCE_LEAD}#{said}#{TRUST_SINCE_TAIL}"
      end

      # `.trust_since` for a footer `room` wide, as the block measures: one
      # change is fitted, its name giving way first (`Change#fitted`); a
      # count is as it is.
      def self.trust_since_fitted(changes : Array(Burl::Identity::TrustChanges::Change), room : Int32, & : String -> Int32) : String
        return trust_since(changes) unless changes.size == 1
        changes[0].fitted(room, TRUST_SINCE_LEAD, TRUST_SINCE_TAIL) { |text| yield text }
      end

      TRUST_SINCE_LEAD = "Trust changed since you last looked: "
      TRUST_SINCE_TAIL = ". See Identity."

      # As the standing line for a proposal says it (`#refresh_proposal_footer!`).
      def self.sync_waits(name : String, came_in : Int32, waiting : Int32) : String
        "#{name}: #{sync_changes(came_in)} applied, #{waiting} #{waiting == 1 ? "waits" : "wait"} for you  " \
        "#{PROPOSALS_LINK}  #{SYNC_ANSWER_FIRST}"
      end

      def self.sync_unfinished(ended : Burl::Serve::SyncRecord::Ended) : String
        ended.half? ? SYNC_HALF : SYNC_FAILED
      end

      # What the footer says when a sync is over: the line, the same in
      # fewer words for a footer too narrow for it (nil when there is none),
      # and whether it is said as a refusal. `trust` is what their half did
      # to whose trust here; it landed when their copy was merged, so it is
      # said however the sync ended.
      def self.sync_ended(ended : Burl::Serve::SyncRecord::Ended, name : String, at : String, came_in : Int32,
                          sent : Int32?, waiting : Int32,
                          trust : Array(Burl::Identity::TrustChanges::Change)) : {String, String?, Bool}
        line, refusal = sync_base(ended, name, at, came_in, sent, waiting)
        full = sync_with_trust(line, trust)
        short = sync_with_trust(line, trust, named: false)
        {full, short == full ? nil : short, refusal}
      end

      # The line without its trust half, and whether it is a refusal.
      def self.sync_base(ended : Burl::Serve::SyncRecord::Ended, name : String, at : String, came_in : Int32,
                         sent : Int32?, waiting : Int32) : {String, Bool}
        if ended.whole?
          {sync_done(name, at, came_in, sent), false}
        elsif ended.waits?
          {sync_waits(name, came_in, waiting), false}
        else
          {sync_unfinished(ended), true}
        end
      end

      # `.sync_ended`'s line for a footer `room` wide, as the block measures:
      # with one trust change its name gives way first, then the computer's
      # name, and the level stays (`Change#fitted`).
      def self.sync_ended_fitted(ended : Burl::Serve::SyncRecord::Ended, name : String, at : String, came_in : Int32,
                                 sent : Int32?, waiting : Int32,
                                 trust : Array(Burl::Identity::TrustChanges::Change), room : Int32, & : String -> Int32) : String
        line, _ = sync_base(ended, name, at, came_in, sent, waiting)
        return sync_with_trust(line, trust) unless trust.size == 1
        trust[0].fitted(room, "#{line.rchop('.')}. Trust: ", ".") { |text| yield text }
      end

      private def self.sync_changes(count : Int32) : String
        count == 1 ? "1 change" : "#{count} changes"
      end
    end
  end
end
