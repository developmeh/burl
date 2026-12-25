require "burl-backend/burl/joiners"

module Burl
  module UI
    # The words around a picture sticker (frames pic-4 and pic-5), apart so
    # a spec reaches them with no window.
    module StampPictureLabel
      def self.still(stem : String, size : Int32) : String
        "#{stem} - your picture (#{kilobytes(size)} KB)"
      end

      def self.gif(stem : String, frames : Int32) : String
        "#{stem} - your GIF, #{frames} #{frames == 1 ? "frame" : "frames"}"
      end

      # Whole kilobytes, at least 1.
      def self.kilobytes(size : Int32) : Int32
        {(size / 1024.0).round.to_i, 1}.max
      end

      # `filename`, or `stem (2).ext`, `stem (3).ext` and so on: the first
      # not in `taken`. A control character becomes `-`, since a picture
      # already stored may have one and a new attachment's name cannot.
      def self.free_name(filename : String, taken : Set(String)) : String
        filename = Burl::Joiners.tidy(filename).gsub { |char| char.control? && !Burl::Joiners.joiner?(char) ? '-' : char }
        return filename unless taken.includes?(filename)
        ext = File.extname(filename)
        stem = File.basename(filename, ext)
        n = 2
        while taken.includes?("#{stem} (#{n})#{ext}")
          n += 1
        end
        "#{stem} (#{n})#{ext}"
      end
    end
  end
end
