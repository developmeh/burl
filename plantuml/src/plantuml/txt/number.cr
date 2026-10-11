module PlantUML
  module Txt
    class Classic
      @numbers : Hash(Int32, AutonumberFold::Number)? = nil

      # The number each message and return takes (`AutonumberFold`), by
      # element index.
      private def numbers : Hash(Int32, AutonumberFold::Number)
        @numbers ||= AutonumberFold.fold(@diagram)
      end

      # `AbstractMessage.getLabelNumbered` as
      # `ComponentTextArrow.cleanAndManageBoldNumber` draws it: the
      # number, a space, then the label's first line, on one line.
      private def label_lines(text : String?, at : Int32) : Array(String)
        lines = Classic.display(text)
        n = numbers[at]? || return lines
        markup = begin
          n.markup
        rescue e : AutonumberFold::NotImplemented
          raise NotDrawn.new("autonumber: #{e.message}")
        end
        [Classic.number_text(markup) + " " + lines[0]] + lines[1..]
      end

      # `removeTagAndManageBoldNumber` in utxt: digits inside
      # `<b>...</b>` become `toInternalBoldNumber`'s private-use digits,
      # one cell each, printed as U+1D7CE onwards (`CharArea#lines`); then
      # every tag goes. `<b>[000]`
      # has no closing tag, so its digits stay plain (06, measured).
      def self.number_text(markup : String) : String
        markup.gsub(/<b>([0-9]+)<\/b>/) { |_, m| m[1].chars.map { |c| (0xE100 + c.to_i).chr }.join }
          .gsub(/<[^<>]+>/, "")
      end
    end
  end
end
