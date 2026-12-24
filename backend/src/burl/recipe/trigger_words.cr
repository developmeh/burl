require "./trigger_seen"

module Burl
  module Recipe
    module Trigger
      # What a person reads of a triggered recipe: the recommended answers of
      # REVIEW 2982, all in one place, so another answer is a change of
      # strings here.
      module Words
        # A note's title and a computer's name are other people's text: cut
        # after this many characters.
        CUT = 40

        def self.cut(text : String) : String
          clean = text.gsub(/\p{C}/, "")
          clean.size > CUT ? "#{clean[0, CUT]}..." : clean
        end

        # On the right of the RUN bar.
        def self.runs(parent : String) : String
          "runs when notes under #{cut(parent)} change"
        end

        # Why a held recipe is held: `ran` runs counted on `held_on`, both
        # dates `YYYY-MM-DD`.
        def self.held(held_on : String, ran : Int32, today : String) : String
          day = held_on == today ? "today" : "on #{Time.parse_utc(held_on, "%F").to_s("%b %-d")}"
          "held: ran #{ran} times #{day}"
        end

        # On the right of the RUN bar when the watched note is put away;
        # `word` as `Note#read_only_word` has it.
        def self.put_away(parent : String, word : String) : String
          "does not run: #{cut(parent)} is #{word}"
        end

        # The sentence more in read and accept.
        def self.accept(parent : String) : String
          "It will also run by itself when anyone who can write under #{cut(parent)} changes a note there, " \
          "a paired phone and an assistant included."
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
