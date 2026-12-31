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
      BAND_FIRST  = "read the yellow note to accept"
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

      # What a press did when it wrote and the notebook could not be read
      # afterwards: how many texts it wrote an accept for.
      def self.done_unread(written : Int32) : String
        "#{done(written)} #{READING_AGAIN}"
      end

      READING_AGAIN = "burl is reading the list again."
      # Under the title when the list could not be read at all.
      UNREAD = "burl could not read what waits for your accept. It is trying again."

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
        # The head: a gap, the title, a line under it in one of three inks,
        # and the yellow band's gap, bold line and plain line.
        Pad
        Title
        Intro
        Warn
        Faint
        BandPad
        Band
        BandMore
        # The list.
        Heading
        Row
        # A row's name going on, and what its right side says when that
        # does not fit beside the name.
        RowMore
        RowMeta
        Text
        VerbHead
        Reads
        # The end of an opened row, where its Not now is.
        End
      end

      TITLE_H   = 24
      WORD_H    = 18
      BAND_H    = 19
      HEADING_H = 26
      ROW_H     = 22
      TEXT_H    = 18
      VERB_H    = 22
      END_H     = 24

      # One line of the page. `entry` is the index of the text it belongs
      # to, nil on a heading and in the head; `indent` is in steps, for a
      # verb note's lines under its recipe; `gap` is the height of a gap;
      # `meta` is what a row's right side says when it is on this line.
      record Line, kind : Kind, text : String, entry : Int32? = nil, indent : Int32 = 0,
        gap : Int32 = 0, meta : String = "" do
        def height : Int32
          case kind
          in .pad?, .band_pad?                                then gap
          in .title?                                          then TITLE_H
          in .intro?, .warn?, .faint?, .row_more?, .row_meta? then WORD_H
          in .band?, .band_more?                              then BAND_H
          in .heading?                                        then HEADING_H
          in .row?                                            then ROW_H
          in .text?, .reads?                                  then TEXT_H
          in .verb_head?                                      then VERB_H
          in .end?                                            then END_H
          end
        end

        # Whether a press on this line is a press on its row.
        def of_row? : Bool
          kind.row? || kind.row_more? || kind.row_meta?
        end
      end

      def self.height(lines : Array(Line)) : Int32
        lines.sum(&.height)
      end
    end
  end
end
