require "json"

module Burl
  # A whole number out of parsed JSON, for text that another program or
  # another person's file wrote. `JSON::Any#as_i` and `#as_i?` raise
  # `OverflowError` for a number past 32 bits; this gives nil for it, as for
  # anything else that is not a whole number `within` the range.
  module JsonWhole
    # An offset or a count burl can hold, with room to add to it.
    COUNT = 0..1_000_000_000

    def self.of(said : JSON::Any?, within : Range(Int32, Int32) = COUNT) : Int32?
      whole = said.try(&.as_i64?)
      whole.to_i if whole && within.includes?(whole)
    end
  end
end
