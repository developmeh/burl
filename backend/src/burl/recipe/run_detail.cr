require "json"

module Burl
  module Recipe
    # Reading a `recipe_runs` row's detail. A row can arrive from another
    # file, so nothing here raises: what does not read is not there.
    module RunDetail
      # The detail as an object; an empty one for anything else.
      def self.read(detail : String) : Hash(String, JSON::Any)
        JSON.parse(detail).as_h? || {} of String => JSON::Any
      rescue JSON::ParseException
        {} of String => JSON::Any
      end

      # A count or a line's number, from 0 to 999,999,999, or nil. `as_i?`
      # raises for a number past 32 bits.
      def self.number(said : JSON::Any?) : Int32?
        number = said.try(&.as_i64?)
        number.to_i if number && 0 <= number <= 999_999_999
      end

      # A change as the detail lists it: its recipe line and fingerprint.
      def self.change(said : JSON::Any) : {Int32, String}?
        pair = said.as_a?
        return unless pair && pair.size == 2
        line, made = number(pair[0]), pair[1].as_s?
        {line, made} if line && made
      end
    end
  end
end
