require "burl-backend/burl"

module Burl
  module UI
    # The muted words a question carries where its `{single}` or
    # `{multi}` marker would be: what it asks for, then its state once
    # answered, invalid or stale (plan 308, frame Q1; plan 1303). One home
    # for the words, because the reading view and a search result row
    # (plan 369, frame Q2-r2) both draw them and must not drift apart.
    #
    # No raylib here, so `search_results.cr` can use it under the
    # no-display spec run.
    module QuestionTag
      # "pick one", "pick any - answered", "short answer - invalid",
      # "pick one - stale".
      def self.text(q : BurlMd::Question) : String
        what = what(q)
        case q.state
        when .answered? then "#{what} - answered"
        when .invalid?  then "#{what} - invalid"
        when .stale?    then "#{what} - stale"
        else                 what
        end
      end

      def self.what(q : BurlMd::Question) : String
        fields = !q.items.empty? && q.items.all? { |i| i.field? || i.filled? }
        fields ? "short answer" : (q.kind.single? ? "pick one" : "pick any")
      end

      # The widest `.text` can be for this question, whatever its state.
      def self.longest(q : BurlMd::Question) : String
        what = what(q)
        ["#{what} - answered", "#{what} - invalid", "#{what} - stale"].max_by(&.size)
      end

      # A search result row's tag (plan 369, slice 1): `.text`, then when
      # the question was asked -- "pick one - asked 10-06 16:41". The
      # time is the heading line's id, a UUIDv7 whose first 48 bits are
      # milliseconds since the epoch, shown in local time as remark
      # cards show theirs. A line whose id is not a UUIDv7 says nothing
      # about when, rather than a date it does not hold.
      def self.with_asked(q : BurlMd::Question, line_id : String?) : String
        asked = line_id.try { |id| asked_label(id) }
        asked ? "#{text(q)} - asked #{asked}" : text(q)
      end

      def self.asked_label(line_id : String) : String?
        return nil unless line_id.size == 32 && line_id[12] == '7'
        ms = line_id[0, 12].to_i64?(16) || return nil
        Time.unix_ms(ms).to_local.to_s("%m-%d %H:%M")
      end
    end
  end
end
