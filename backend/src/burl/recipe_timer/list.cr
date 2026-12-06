require "json"
require "../paths"

module Burl
  module RecipeTimer
    # The notebooks the timer covers on this computer: only the ones the
    # person turned on, one by one (REVIEW 2188 item 2). Kept beside
    # `device_id`, outside every notebook, because a recipe writes to
    # notes and should run only where the person said so. A copy or a fork
    # of a notebook carries its accepted recipes but not this list.
    #
    #     {"notebooks": ["/home/me/notes.burl"]}
    #
    # Paths are absolute, as the person spelled them, not resolved through
    # links: `timer off` with the same spelling finds them again.
    #
    # home-manager's `services.burl-recipes` (plan 430 RECIPE-TIMERS T4,
    # `nix/recipes-unit/home-module.nix`) writes this file itself, read-only,
    # with `"set_by": "home-manager"`. Then the list and the timer's units
    # belong to that configuration: `add` and `remove` raise `Declared`, and
    # nothing here installs, removes or re-points the timer.
    module List
      FILE        = "recipe-timer.json"
      SET_BY_HOME = "home-manager"

      class Declared < Exception
        def initialize
          super("The recipe timer is set in your home-manager configuration. " \
                "Change services.burl-recipes there")
        end
      end

      # Whether home-manager wrote the list (see above).
      def self.declared? : Bool
        return false unless File.exists?(path)
        JSON.parse(File.read(path))["set_by"]?.try(&.as_s?) == SET_BY_HOME
      rescue JSON::ParseException
        false
      end

      class Unreadable < Exception
        def initialize(path : String, why : String)
          super("#{path} can't be read (#{why}), so the timer checked nothing. " \
                "Fix or remove the file, then turn the timer on again")
        end
      end

      def self.path : String
        File.join(Paths.config_dir, FILE)
      end

      def self.read : Array(String)
        return [] of String unless File.exists?(path)
        notebooks = JSON.parse(File.read(path))["notebooks"]?.try(&.as_a?)
        raise Unreadable.new(path, "no \"notebooks\" list") unless notebooks
        notebooks.map { |each| each.as_s? || raise Unreadable.new(path, "a notebook that is not a path") }
      rescue ex : JSON::ParseException
        raise Unreadable.new(path, ex.message || "not JSON")
      end

      # Adds `notebook`; false when it was already listed.
      def self.add(notebook : String) : Bool
        raise Declared.new if declared?
        list = read
        key = File.expand_path(notebook)
        return false if list.includes?(key)
        write(list << key)
        true
      end

      # Removes `notebook`; false when it was not listed. An empty list
      # removes the file, so turning the last one off leaves nothing behind.
      def self.remove(notebook : String) : Bool
        raise Declared.new if declared?
        list = read
        key = File.expand_path(notebook)
        return false unless list.delete(key)
        list.empty? ? File.delete?(path) : write(list)
        true
      end

      private def self.write(list : Array(String)) : Nil
        Store.write_atomically(path, {notebooks: list}.to_json)
      end
    end

    # What the last check found in each notebook, kept on this computer
    # only (REVIEW 2188 item 5): `timer status` prints it, and burl-ui says
    # it when the notebook next opens. Never written into a notebook, so a
    # notebook the timer could not write stays untouched.
    #
    # It also remembers which reasons were already sent as a desktop
    # notification, so a notebook that stays busy or stays newer does not
    # notify every 5 minutes (item 6).
    module Checks
      FILE = "recipe-timer-checks.json"

      # One notebook's last check.
      #
      # `outcome` is `ran`, `nothing`, `skipped` (burl has it open) or
      # `not_run`; `reason` says why for the last two. `ran` and `failed`
      # name the recipes, `failed` with what went wrong. `standing` is the
      # reason last notified and not yet cleared by a good check, and
      # `notified_at` when each reason was last notified.
      class Entry
        include JSON::Serializable

        property at : String
        property outcome : String
        property reason : String?
        property detail : String?
        property due : Int32?
        property ran : Array(String) = [] of String
        property failed : Array(String) = [] of String
        property standing : String?
        property notified_at : Hash(String, String) = {} of String => String

        def initialize(@at : String, @outcome : String, @reason : String? = nil)
        end
      end

      def self.path : String
        File.join(Paths.state_dir, FILE)
      end

      # A missing or unreadable file reads as no checks yet: it holds only
      # what the next check writes again.
      def self.read : Hash(String, Entry)
        return {} of String => Entry unless File.exists?(path)
        Hash(String, Entry).from_json(File.read(path))
      rescue JSON::ParseException | JSON::SerializableError
        {} of String => Entry
      end

      def self.write(entries : Hash(String, Entry)) : Nil
        Store.write_atomically(path, entries.to_json)
      end
    end

    module Store
      # Written beside the target and renamed over it, so a reader never
      # sees half a file.
      def self.write_atomically(path : String, text : String) : Nil
        Dir.mkdir_p(File.dirname(path))
        temporary = "#{path}.#{Process.pid}.tmp"
        File.write(temporary, text)
        File.rename(temporary, path)
      end
    end
  end
end
