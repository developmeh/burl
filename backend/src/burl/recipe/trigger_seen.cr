require "json"
require "../paths"

module Burl
  module Recipe
    module Trigger
      class Seen
        class Child
          include JSON::Serializable
          property hash : String
          property own : String

          def initialize(@hash : String, @own : String)
          end
        end

        class Entry
          include JSON::Serializable
          property parent : String
          property children = {} of String => Child
          property last_run : Int64? = nil

          def initialize(@parent : String)
          end
        end

        getter path : String

        def initialize(notebook : String, state : String = Paths.state_dir)
          @path = File.join(state, "recipe-trigger-seen.json")
        end

        def read : Hash(String, Entry)
          {} of String => Entry
        end

        def write(entries : Hash(String, Entry)) : Nil
        end

        def locked(&) : Bool
          yield
          true
        end
      end
    end
  end
end
