require "./footer"

module Burl
  module UI
    # The directory line of the file browser, cut to fit (#248, plan 1607:
    # "long paths elided from the start").
    #
    # A path too wide loses whole leading folders behind `...`, since the
    # folder you are in is the part that matters, and only when the last
    # folder alone is too wide does it lose characters from its front.
    # ASCII, like every string the atlas draws.
    module BrowsePath
      def self.fit(path : String, avail : Int32, & : String -> Int32) : String
        return path if yield(path) <= avail
        parts = path.split('/').reject(&.empty?)
        while parts.size > 1
          parts.shift
          candidate = "#{Footer::ELLIPSIS}/#{parts.join('/')}"
          return candidate if yield(candidate) <= avail
        end
        tail = parts.first? || ""
        while tail.size > 1 && yield("#{Footer::ELLIPSIS}#{tail}") > avail
          tail = tail[1..]
        end
        "#{Footer::ELLIPSIS}#{tail}"
      end
    end
  end
end
