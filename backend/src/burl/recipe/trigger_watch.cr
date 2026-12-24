require "../notes"
require "./trigger_seen"

module Burl
  module Recipe
    module Trigger
      def self.look(notes : Notes, watched : Note) : Seen::Entry
        Seen::Entry.new(watched.stable_id)
      end

      def self.changes(notes : Notes, entry : Seen::Entry) : Hash(String, Seen::Child?)
        {} of String => Seen::Child?
      end

      def self.apply!(entry : Seen::Entry, found : Hash(String, Seen::Child?)) : Nil
      end

      def self.take!(notes : Notes, entry : Seen::Entry, wrote : Array(Int64)) : Nil
      end
    end
  end
end
