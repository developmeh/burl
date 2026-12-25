module BurlRecipe
  # The `Wait:` and `Limit:` lines beside `Trigger:` (note 2997).
  #
  #     Wait: 15 seconds
  #     Limit: once every 10 seconds
  #     Limit: 1000 runs a day
  module Trigger
    # The keys of the two lines.
    PACE_KEYS = %w[Wait Limit]

    WAIT_FORM = "A wait says how long, as in \"Wait: 15 seconds\": no longer than 1 hour."

    LIMIT_FORM = "A limit is \"Limit: once every 10 seconds\", \"Limit: 100 runs a day\" or " \
                 "\"Limit: 500 found notes\": a whole number above 0, of at most 9 digits."

    ONE_WAIT  = "A recipe has one Wait: line."
    ONE_LIMIT = "A recipe has one Limit: line of each kind."

    # What a recipe says of its pace; nil for what it leaves to burl.
    record Limits, wait : Time::Span?, spacing : Time::Span?, per_day : Int32?

    # How long `count unit` is, nil when either does not read.
    private def self.span(count : String, unit : String) : Time::Span?
      return unless count.matches?(NUMBER)
      number = count.to_i64
      case unit
      when "ms"                then number.milliseconds
      when "second", "seconds" then number.seconds
      when "minute", "minutes" then number.minutes
      when "hour", "hours"     then number.hours
      end
    end

    # What a `Wait:` line says after the colon, nil when it does not read.
    def self.wait_of(value : String) : Time::Span?
      words = value.split
      return unless words.size == 2
      said = span(words[0], words[1]) || return
      said <= LONGEST_WAIT ? said : nil
    end

    # How many notes a recipe that finds across the notebook may change in a
    # run nobody pressed (note 3044), as `Limit: 500 found notes` says it.
    record Found, notes : Int32

    # What it may change with no such line.
    FOUND_NOTES = 100

    # A recipe's `Limit: N found notes`, nil when it has none.
    def self.found_of(note : NoteModule) : Int32?
      note.blocks.first?.try(&.lines.compact_map(&.as?(Meta)).each do |meta|
        said = limit_of(meta.value) if meta.key == "Limit"
        return said.notes if said.is_a?(Found)
      end)
      nil
    end

    # What a `Limit:` line says after the colon: a spacing, a count a day or
    # a count of found notes, nil when it says none of them.
    def self.limit_of(value : String) : Time::Span | Int32 | Found | Nil
      words = value.split
      if words.size == 3 && words[1] == "found" && words[2].in?("note", "notes")
        count = words[0].matches?(NUMBER) ? words[0].to_i : 0
        return count > 0 ? Found.new(count) : nil
      end
      return ANY_NUMBER if words == %w[any number of runs a day]
      if words.size == 4 && words[0] == "once" && words[1] == "every"
        said = span(words[2], words[3]) || return
        return said > Time::Span.zero ? said : nil
      end
      return unless words.size == 4 && (words[1] == "run" || words[1] == "runs") && words[2] == "a" && words[3] == "day"
      count = words[0].matches?(NUMBER) ? words[0].to_i : 0
      count > 0 ? count : nil
    end

    # What the first block says, nil when any of its lines is wrong: burl
    # runs a recipe by the numbers it says or not at all.
    def self.limits_of(note : NoteModule) : Limits?
      wait = spacing = per_day = found = nil
      block = note.blocks.first?
      block.lines.compact_map(&.as?(Meta)).each do |meta|
        case meta.key
        when "Wait"
          return if wait
          wait = wait_of(meta.value) || return
        when "Limit"
          case said = limit_of(meta.value)
          in Time::Span
            return if spacing
            spacing = said
          in Int32
            return if per_day
            per_day = said
          in Found
            return if found
            found = said
          in Nil
            return
          end
        end
      end if block
      Limits.new(wait, spacing, per_day)
    end
  end
end
