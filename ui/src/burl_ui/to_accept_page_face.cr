require "burl-backend/burl"
require "./to_accept_face"
require "./bell_face"
require "./shown_line"

module Burl
  module UI
    # The To accept page in words and lines (REVIEW 3101, frames au-03 to
    # au-07): every text one press can accept on this computer, each row
    # opening in place to its lines. Every word here is burl's but a note's
    # title and the lines of an opened row, which come cleaned from
    # `Burl::ToAccept`.
    module ToAcceptPageFace
      TITLE = "To accept on this computer"
      INTRO = {"Accepting lets a text act on this computer. Guidance tells an assistant what to do here.",
               "These recipes start by themselves, on a schedule or when a note changes."}
      BANNER_READ = "If this notebook came from somebody else, read each one before you accept."
      CHANGED     = "changed while this list was open. Open it to read it again."
      VERB_HEAD   = "A VERB NOTE IT USES:"
      READS       = "Reads the whole notebook."
      NOT_NOW     = ToAcceptFace::NOT_NOW
      NOT_NOW_W   = ToAcceptFace::NOT_NOW_W
      OPEN_MARK   = "v"
      CLOSED_MARK = ">"

      # The yellow band's first line, or nil when burl knows the writer of
      # every text.
      def self.banner(unknown : Int32, total : Int32) : String?
        return nil if unknown <= 0
        return "burl does not know who wrote this text." if total == 1
        "burl does not know who wrote #{unknown.format} of these #{total.format} texts."
      end

      def self.button(count : Int32) : String
        count == 1 ? "Accept this text" : "Accept these #{count.format}"
      end

      # The line beside the button. `left` is the titles of the rows the
      # button leaves out because they changed while the list was open.
      def self.accepts(count : Int32, left : Array(String)) : String
        if left.empty?
          return count == 1 ? "Accepts this text as it reads here now." : "Accepts these #{count.format} texts as they read here now."
        end
        text = count == 1 ? "Accepts 1 text as it reads here now." : "Accepts #{count.format} texts as they read here now."
        text + (left.size == 1 ? " #{left.first} is left out." : " #{left.size.format} are left out.")
      end

      # The foot's line about the rows put off, while the list is shown.
      def self.put_off(count : Int32) : String
        if count == 1
          "1 put off with Not now is not in this list and is not accepted."
        else
          "#{count.format} put off with Not now are not in this list and are not accepted."
        end
      end

      def self.show(count : Int32) : String
        count == 1 ? "Show it" : "Show them"
      end

      # What waits elsewhere, or nil when nothing does.
      def self.also(removed : Int32, dated : Int32) : String?
        parts = [] of String
        parts << "#{removed.format} removed guidance" if removed > 0
        parts << (dated == 1 ? "1 dated todo line" : "#{dated.format} dated todo lines") if dated > 0
        parts.empty? ? nil : "Also waiting, each on its own note: #{parts.join(", ")}."
      end

      # What a press did: how many texts it accepted, and how many it left
      # because they changed in the moment before it.
      def self.done(accepted : Int32, left : Int32 = 0) : String
        text = accepted.zero? ? "Nothing was accepted on this computer." : "#{accepted.format} accepted on this computer."
        left.zero? ? text : "#{text} #{left.format} changed and still #{left == 1 ? "waits" : "wait"}."
      end

      # A closed row's right side: "schedule · 3 lines and 1 verb note · not signed".
      def self.meta(row : Burl::ToAccept::Row, about : Burl::ToAccept::About) : String
        parts = [about.size, about.words]
        parts.unshift(row.word) unless row.word.empty?
        parts.join(BellFace::SEP)
      end

      def self.verb_head(verb : Burl::ToAccept::Verb) : String
        "#{VERB_HEAD}  #{verb.title}#{BellFace::SEP}#{verb.about.size}#{BellFace::SEP}#{verb.about.words}"
      end

      enum Kind
        Heading
        Row
        Text
        VerbHead
        Reads
        # The end of an opened row, where its Not now is.
        End
      end

      HEADING_H = 26
      ROW_H     = 22
      TEXT_H    = 18
      VERB_H    = 22
      END_H     = 24

      # One line of the page's list. `entry` is the index of the text it
      # belongs to, nil on a heading; `indent` is in steps, for a verb
      # note's lines under its recipe.
      record Line, kind : Kind, text : String, entry : Int32? = nil, indent : Int32 = 0 do
        def height : Int32
          case kind
          in .heading?       then HEADING_H
          in .row?           then ROW_H
          in .text?, .reads? then TEXT_H
          in .verb_head?     then VERB_H
          in .end?           then END_H
          end
        end
      end

      # The list, top to bottom: a heading over each kind that has texts,
      # a row for each text, and under an opened row its lines, each wrapped
      # by the block into the pieces that fit. A recipe's lines are followed
      # by each verb note it reaches, in full.
      def self.lines(entries : Array(Burl::ToAccept::Entry), opened : Set(Int32), & : String, Int32 -> Array(String)) : Array(Line)
        lines = [] of Line
        last = nil
        entries.each_with_index do |entry, i|
          kind = entry.row.kind
          if kind != last
            lines << Line.new(Kind::Heading, kind.guidance? ? ToAcceptFace::GUIDANCE : ToAcceptFace::RECIPES)
            last = kind
          end
          lines << Line.new(Kind::Row, entry.row.title, i)
          next unless opened.includes?(i)
          own = entry.lines
          own.each { |text| yield(text, 0).each { |piece| lines << Line.new(Kind::Text, piece, i) } }
          lines << Line.new(Kind::Reads, READS, i) if entry.reads
          entry.verbs.each do |verb|
            lines << Line.new(Kind::VerbHead, verb_head(verb), i)
            inner = verb.lines
            inner.each { |text| yield(text, 1).each { |piece| lines << Line.new(Kind::Text, piece, i, 1) } }
          end
          lines << Line.new(Kind::End, "", i)
        end
        lines
      end

      def self.height(lines : Array(Line)) : Int32
        lines.sum(&.height)
      end
    end
  end
end
