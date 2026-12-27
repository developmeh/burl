require "./trigger_seen"

module Burl
  module Recipe
    module Trigger
      # What a person reads of a triggered recipe: Paul's answers to REVIEW
      # 2982, all in one place.
      module Words
        # A note's title and a computer's name are other people's text: cut
        # after this many characters.
        CUT = 40

        def self.cut(text : String) : String
          clean = Joiners.tidy(text).scrub.gsub(/(?![\x{200C}\x{200D}])\p{C}/, "")
          clean.size > CUT ? "#{clean[0, CUT]}..." : clean
        end

        STOPPED = "stopped by you"

        # On the right of the RUN bar.
        def self.runs(parent : String) : String
          "runs when notes under #{cut(parent)} change"
        end

        # Why a held recipe is held: `ran` runs counted on `held_on`, both
        # dates `YYYY-MM-DD`.
        def self.held(held_on : String, ran : Int32, today : String) : String
          day = held_on == today ? "today" : "on #{Time.parse_utc(held_on, "%F").to_s("%b %-d")}"
          ran == 1 ? "held: ran once #{day}" : "held: ran #{ran} times #{day}"
        end

        def self.failing(times : Int32) : String
          "held: failed #{times} times in a row"
        end

        # On the right of the RUN bar when the watched note is put away;
        # `word` as `Note#read_only_word` has it.
        def self.put_away(parent : String, word : String) : String
          "does not run: #{cut(parent)} is #{word}"
        end

        # The sentence more in read and accept.
        def self.accept(parent : String) : String
          "It will also run by itself when a note under #{cut(parent)} changes."
        end

        # How long it waits and how often it may run, in the numbers in force.
        # A recipe that raises a limit says them once, in a second sentence.
        def self.pace(wait : Time::Span, spacing : Time::Span, per_day : Int32) : Array(String)
          waits = wait.zero? ? "It does not wait after a change" : "It waits #{duration(wait)} after the last change"
          unless spacing < FLOOR_SECONDS.seconds || per_day > DAY_CEILING
            return ["#{waits}, and runs at most #{once(spacing)}, #{times(per_day)}."]
          end
          count = unreached?(spacing, per_day) ? "any number of times a day" : times(per_day)
          ["#{waits}.",
           "This recipe raises its limits: it may start every #{each(spacing)}, #{count}. " \
           "burl's usual is #{once(FLOOR_SECONDS.seconds)}, #{times(DAY_CEILING)}."]
        end

        # Whether the spacing alone keeps a day under `per_day` runs.
        private def self.unreached?(spacing : Time::Span, per_day : Int32) : Bool
          per_day == BurlRecipe::Trigger::ANY_NUMBER ||
            per_day.to_i64 * spacing.total_milliseconds >= 1.day.total_milliseconds
        end

        private def self.once(spacing : Time::Span) : String
          return "once a second" if spacing == 1.second
          "once every #{each(spacing)}"
        end

        # "second" for a spacing of one, "1 ms" for a millisecond.
        private def self.each(spacing : Time::Span) : String
          said = duration(spacing)
          said.ends_with?(" ms") ? said : said.lchop("1 ")
        end

        private def self.times(per_day : Int32) : String
          return "any number of times a day" if per_day == BurlRecipe::Trigger::ANY_NUMBER
          per_day == 1 ? "once a day" : "#{per_day} times a day"
        end

        private def self.duration(span : Time::Span) : String
          ms = span.total_milliseconds.to_i64
          return "#{ms} ms" if ms % 1000 != 0
          seconds = ms // 1000
          count, unit = if seconds % 3600 == 0
                          {seconds // 3600, "hour"}
                        elsif seconds % 60 == 0 && seconds >= 120
                          {seconds // 60, "minute"}
                        else
                          {seconds, "second"}
                        end
          "#{count} #{unit}#{"s" unless count == 1}"
        end

        # One changed note under a history row. `title` is nil for a note
        # that is gone for good. `own` when the row is this computer's: only
        # then does "written here" mean here.
        def self.change_line(title : String?, change : Seen::Change, own : Bool) : String
          note = title ? %("#{cut(title)}") : "a deleted note"
          what = case change.kind
                 when "text"             then "text changed"
                 when "name or place"    then "renamed or moved"
                 when "added", "removed" then change.kind
                 else                         "changed"
                 end
          "#{note} #{what}, #{who(change.writer, own)}"
        end

        # "and 2 more", under the notes a row lists.
        def self.more(count : Int32) : String
          "and #{count} more"
        end

        private def self.who(writer : Seen::Writer?, own : Bool) : String
          return "writer not recorded" unless writer
          return "written here" if writer.here && own
          on = writer.unsure ? "a computer named #{cut(writer.host)}" : cut(writer.host)
          case writer.client
          when "import" then writer.from ? "from synced copy #{cut(writer.from.to_s)}" : "from a synced copy"
          when "mcp"    then "from an assistant on #{on}"
          else               "#{writer.unsure ? "on" : "from"} #{on}"
          end
        end
      end
    end
  end
end
