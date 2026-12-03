module Burl
  module UI
    # Every word burl-ui shows about the Deleted section, in one place:
    # REVIEW 2078 item 2, approved as written (Q5). A change to any of
    # them is Paul's to approve, with a new frame.
    module DeletedWords
      # The context menu row on a note at the top of Deleted.
      RESTORE = "Restore"
      # The context menu row on the Deleted section.
      EMPTY = "Empty Deleted"

      # The footer after a delete into Deleted.
      def self.moved(title : String) : String
        %("#{title}" moved to Deleted)
      end

      # The footer after Restore, to a parent or to the top of the tree.
      def self.restored(title : String, parent_title : String?) : String
        parent_title ? %("#{title}" restored to "#{parent_title}") : %("#{title}" restored to the top)
      end

      # The footer after Restore on a saved view, which goes back to the
      # views band wherever its note sits in the tree.
      def self.restored_view(title : String) : String
        %("#{title}" restored to Views)
      end

      # The footer after Empty Deleted.
      def self.emptied(count : Int32) : String
        "Deleted emptied: #{notes(count)}"
      end

      # The question on a note in Deleted, which deletes it for good. The
      # longest form first; the row takes the first that fits.
      def self.purge_question(title : String, under : Int32) : Array(String)
        forms = [] of String
        forms << %(Delete "#{title}" and #{under} under it for good? Enter) if under > 0
        forms << %(Delete "#{title}" for good? Enter)
        forms
      end

      # The question on the Deleted section, which empties it for good.
      def self.empty_question(count : Int32) : Array(String)
        ["Empty Deleted: #{notes(count)}, for good? Enter", "Empty Deleted? Enter"]
      end

      # The suffix `Footer.truncate_keeping` keeps when a purge question's
      # title is cut.
      PURGE_SUFFIX = %(" for good? Enter)

      def self.notes(count : Int32) : String
        count == 1 ? "1 note" : "#{count} notes"
      end
    end
  end
end
