require "./app"
require "./app_trust_since"
require "./merge_preview_fit"

module Burl
  module UI
    # A trust change a person saw in the import window and then applied is
    # not said again by the footer or the bell (REVIEW 3080).
    #
    # - Seen means drawn: a trust row the window drew whole. A row behind
    #   "... and N more", or cut at its end, was not seen.
    # - It is kept as seen only after the import has landed, and only when
    #   what landed is the change the row said: the same key, the level
    #   before and after, and the computer that decided it.
    # - The level kept as last seen must be the row's "before". When
    #   another change to that key was waiting to be said, nothing is kept,
    #   and the footer and the bell go on saying it.
    # - Only Apply in this window does it. A sync, a queued import, the
    #   terminal and `burl_merge_report` keep nothing.
    class App
      # The copy the window shows, and the trust changes it drew for it.
      @merge_trust_drawn : {String, Array(Burl::Identity::TrustChanges::Change)}? = nil

      # A frame of the import window drew these trust rows of `path` whole.
      private def merge_trust_drew!(path : String?, rows : Array(Burl::Identity::TrustChanges::Change)) : Nil
        return unless path
        held = @merge_trust_drawn
        drawn = held && held[0] == path ? held[1] : [] of Burl::Identity::TrustChanges::Change
        rows.each { |row| drawn << row unless drawn.any? { |each| each.subject == row.subject } }
        @merge_trust_drawn = {path, drawn}
      end

      # The trust changes drawn for `path`, taken: asked once, at Apply.
      private def merge_trust_take(path : String) : Array(Burl::Identity::TrustChanges::Change)
        held = @merge_trust_drawn
        @merge_trust_drawn = nil
        held && held[0] == path ? held[1] : [] of Burl::Identity::TrustChanges::Change
      end

      # The trust rows among `shown`, in the report's order, that
      # `width` holds whole.
      private def merge_trust_shown(report : Burl::Import::Report, shown : Array(MergePreviewFit::Row),
                                    width : Int32) : Array(Burl::Identity::TrustChanges::Change)
        index = -1
        shown.compact_map do |entry|
          next nil unless entry.is_a?(Tuple) && MergePreviewFit.trust?(entry)
          index += 1
          change = report.identity_trust[index]?
          whole = merge_preview_row(entry[0], entry[1], Int32::MAX) == merge_preview_row(entry[0], entry[1], width)
          whole ? change : nil
        end
      end

      # The import of the copy landed as `result`: each of `drawn` that
      # landed as its row said, and whose level last seen is the row's
      # "before", is kept as seen at what stands now.
      private def merge_trust_keep!(drawn : Array(Burl::Identity::TrustChanges::Change), result : Burl::Import::Result) : Nil
        return if drawn.empty? || !TrustSinceReads.on?
        home = Burl::Import.home_key(@db.path) || return
        store = trust_seen_store
        kept = store.read(home) || return
        given = {} of String => Burl::Identity::TrustChanges::Kept?
        @db.db.using_connection do |conn|
          drawn.each do |row|
            next unless result.identity_trust.any? { |landed| App.merge_trust_same?(landed, row) }
            next unless kept.find { |each| each.subject == row.subject }.try(&.level) == row.before
            now = Burl::Identity::TrustChanges.standing_of(conn, home, row.subject)
            given[row.subject] = now if now.try(&.level) == row.after
          end
        end
        return if given.empty? || !store.saw_some!(home, given)
        @trust_since = trust_since.reject { |change| given.has_key?(change.subject) }
        @trust_since_stamp = nil
        @trust_since_turn += 1
      rescue ex
        STDERR.puts "burl: a trust change applied in the import window could not be kept as seen: #{ex.class}"
      end

      # The change that landed is the one the row said, in everything the
      # row says: the whole key, the level before and after, the computer
      # that decided it and whose key ended.
      def self.merge_trust_same?(landed : Burl::Identity::TrustChanges::Change, row : Burl::Identity::TrustChanges::Change) : Bool
        landed.subject == row.subject && !row.subject.empty? && landed.before == row.before &&
          landed.after == row.after && landed.by == row.by && landed.ended == row.ended && landed.agent == row.agent
      end
    end
  end
end
