require "./footer"

module Burl::UI
  # The conflict panel's refusal, wrapped to the panel (plan 284).
  #
  # Its own raylib-free module so the decision can be specced with a
  # measure that is not zero: with no window every word measures 0 px, so
  # an `App` spec could never see a line run past the panel.
  #
  # **Words too wide for a line are broken at the edge**, as the file
  # browser's hint has been since slice 4. "the copy did not carry the
  # bytes of FILENAME" names an attachment, and a long filename with no
  # space in it used to get a line of its own that ran past the panel's
  # right edge, at the 500x300 minimum above all. Nothing is lost: the
  # render harness compares the drawn lines with the whole sentence,
  # whitespace removed (`rules.cr`'s conflict-refusal invariant).
  module ConflictRefusal
    def self.lines(reason : String, width : Int32, max_lines : Int32, & : String -> Int32) : Array(String)
      Footer.wrap(reason, width, max_lines, break_words: true) { |s| yield s }
    end
  end
end
