require "./phone_engine"

module Burl
  # Stubs: the spec goes red on these before the code is written.
  class PhoneEngine
    record Kept, note : String

    def kept_untold : {Int32, Array(String)}
      {0, [] of String}
    end

    def self.kept_at(path : String) : Array(Kept)
      [] of Kept
    end

    def self.set_aside_at(path : String) : Nil
    end

    def self.empty_log!(path : String) : Nil
    end
  end
end
