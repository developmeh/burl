require "json"
require "./socket_path"

module Burl
  module Router
    # What the macOS menu bar item shows (plan 1629, ROUTER-9; frames menu-1 and menu-2 on REVIEW 1679), as
    # one value: the item's title line and the facts the helper draws its icon from. It is built from the
    # same two answers the window reads from the service, `list` and `pairs`, so the helper, written in
    # Objective-C because a menu bar item needs macOS's own toolkit, only asks `burl-backend router menu` and
    # draws what comes back. The words are here, where `crystal spec` can check them on Linux.
    struct Menu
      include JSON::Serializable

      getter title : String
      getter running : Bool
      # Notebooks in the state "serving", not notebooks attached.
      getter serving : Int32
      # Pair requests waiting for a person.
      getter waiting : Int32
      # Whether the item should show its amber dot: someone is waiting.
      getter attention : Bool
      # Where the control socket is, so the helper can send it `stop` without knowing the rules for where it lives
      # ($XDG_RUNTIME_DIR, else the config directory, or BURL_ROUTER_SOCKET).
      getter socket : String

      def initialize(@title : String, @running : Bool, @serving : Int32, @waiting : Int32, @socket : String)
        @attention = @waiting > 0
      end

      # `list` and `pairs` are the service's answers, or nil when none came (the service is not running).
      def self.for(list : JSON::Any?, pairs : JSON::Any?, socket : String = SocketPath.default) : Menu
        return new("burl router - not running", false, 0, 0, socket) unless list
        serving = list.as_a.count { |row| row["state"]?.try(&.as_s?) == "serving" }
        waiting = pairs.try(&.as_a.size) || 0
        title = case serving
                when 0 then "burl router - no notebook is being served"
                when 1 then "burl router - serving 1 notebook"
                else        "burl router - serving #{serving} notebooks"
                end
        title += " - #{waiting} waiting to pair" if waiting > 0
        new(title, true, serving, waiting, socket)
      end
    end
  end
end
