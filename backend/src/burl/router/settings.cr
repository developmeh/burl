require "json"
require "../paths"
require "../atomic_replace"
require "../migrate"

module Burl
  # One machine serving several notebooks on one port (plan 1629). This
  # file is the router's list of attached notebooks, which both the
  # service and the router window read.
  #
  # It requires no socket and no serve code, so a program that only lists
  # and edits the attached notebooks can link it without gaining a
  # listening socket (ADR-0034 §6, amended 2026-11-21).
  module Router
    # A sentence for the person: what was refused and what to change.
    class Refused < Exception; end

    # A notebook left unopened for its format, which an upgrade can change
    # while the service runs.
    class OtherFormat < Refused; end

    # A service that answers already holds the control socket. Not a failure of the one that found out: it has nothing
    # to start (REVIEW 1693: launchd's copy exited 1 and was started again, forever).
    class AlreadyRunning < Refused; end

    # The address prefix every notebook is answered under.
    PREFIX = "/n/"

    # One attached notebook. `path` is the file's real path, so two names
    # for one file are one notebook.
    struct Notebook
      include JSON::Serializable

      getter name : String
      getter path : String
      getter paused : Bool = false
      # Whether a phone may send changes back into this notebook (plan 1702): the
      # window's Receiving tick. Off until someone ticks it, and for a file that
      # says nothing, so a list written before this existed reads as off.
      getter receive : Bool = false

      def initialize(@name : String, @path : String, @paused : Bool = false, @receive : Bool = false)
      end

      # Where its requests go, as the clients write it: `/n/recipes/`.
      def address_path : String
        "#{PREFIX}#{name}/"
      end

      def with_paused(value : Bool) : Notebook
        Notebook.new(@name, @path, value, @receive)
      end

      def with_receive(value : Bool) : Notebook
        Notebook.new(@name, @path, @paused, value)
      end
    end

    # `router.json` in `Paths.config_dir`: which notebooks are attached,
    # kept the way the Stop list and `identity.json` are, in one small
    # file written under a lock and replaced whole.
    #
    # It never opens an attached notebook for writing. Attaching reads the
    # file's header to check it is a notebook this build can read, as
    # `serve --no-migrate` does, because opening a notebook migrates it
    # (`Migrate.no_migrate_refusal`).
    class Settings
      FILE          = "router.json"
      FORMAT        = 1
      NAME          = /\A[a-z0-9][a-z0-9-]{0,62}\z/
      NEW_FILE_MODE = File::Permissions.new(0o600)

      LOCK_WAIT = 500.milliseconds
      TRY_LOCK  = ->(lock : File) { lock.flock_exclusive(blocking: false); nil }

      # The file exists and this build cannot use it. Nothing is written
      # over it, so a person can read what is in it.
      class Unreadable < Exception; end

      struct Data
        include JSON::Serializable

        getter version : Int32 = FORMAT
        getter notebooks : Array(Notebook) = [] of Notebook
        # Whether the service reaches the LAN when it starts with no --bind
        # (plan 1629, D10): saved here, read at start, loopback when absent.
        getter lan : Bool = false

        def initialize(@notebooks : Array(Notebook) = [] of Notebook, @lan : Bool = false)
        end

        def with_notebooks(list : Array(Notebook)) : Data
          Data.new(list, @lan)
        end

        def with_lan(on : Bool) : Data
          Data.new(@notebooks, on)
        end
      end

      getter dir : String

      def initialize(@dir : String = Paths.config_dir, *,
                     @lock_wait : Time::Span = LOCK_WAIT, @try_lock : Proc(File, Nil) = TRY_LOCK)
      end

      def path : String
        File.join(@dir, FILE)
      end

      # The attached notebooks, in the order they were attached. Empty
      # when there is no file.
      def notebooks : Array(Notebook)
        read.notebooks
      end

      # Whether the router is to reach the LAN when started with no --bind.
      # False for a file that says nothing, so loopback is the default
      # (ADR-0034 §6).
      def lan? : Bool
        read.lan
      end

      # Saves the choice; it takes effect when the service next starts.
      def lan!(on : Bool) : Bool
        change! { |current| {current.with_lan(on), on} }
      end

      def find(name : String) : Notebook?
        notebooks.find { |notebook| notebook.name == name }
      end

      # Attaches the notebook at `file`, under `name` or, by default, its
      # file name made into an address part: "My Recipes.burl" is
      # `my-recipes`.
      def attach(file : String, name : String? = nil) : Notebook
        real = notebook_path(file)
        change! do |current|
          chosen = name || default_name(real)
          check_name!(chosen)
          refuse_taken!(current.notebooks, chosen, real)
          attached = Notebook.new(chosen, real)
          {current.with_notebooks(current.notebooks + [attached]), attached}
        end
      end

      # Forgets the notebook, and returns what was forgotten. The file and
      # the keys inside it are not touched.
      def detach(name : String) : Notebook
        change! do |current|
          gone = named(current.notebooks, name)
          {current.with_notebooks(current.notebooks.reject { |notebook| notebook.name == name }), gone}
        end
      end

      def pause!(name : String, paused : Bool = true) : Notebook
        change! do |current|
          changed = named(current.notebooks, name).with_paused(paused)
          {current.with_notebooks(current.notebooks.map { |notebook| notebook.name == name ? changed : notebook }), changed}
        end
      end

      # Saves whether a phone may send changes back into notebook `name`; it takes
      # effect when the service serves the notebook again.
      def receive!(name : String, on : Bool) : Notebook
        change! do |current|
          changed = named(current.notebooks, name).with_receive(on)
          {current.with_notebooks(current.notebooks.map { |notebook| notebook.name == name ? changed : notebook }), changed}
        end
      end

      private def read : Data
        return Data.new unless File.exists?(path)
        raise Unreadable.new("#{path} is not a file, so the router cannot read its list of notebooks") unless File.file?(path)
        data = Data.from_json(File.read(path))
        if data.version > FORMAT
          raise Unreadable.new("#{path} was written by a newer burl (format #{data.version}); this one reads format #{FORMAT}")
        end
        data
      rescue ex : JSON::ParseException | JSON::SerializableError
        raise Unreadable.new("#{path} could not be read (#{ex.message.to_s.lines.first}); fix or remove it, then try again")
      rescue ex : File::Error | IO::Error
        raise Unreadable.new("#{path} could not be read (#{ex.message}); fix or remove it, then try again")
      end

      private def change!(& : Data -> {Data, T}) : T forall T
        Dir.mkdir_p(@dir)
        result = nil
        AtomicReplace.locked(path, "the router's list of notebooks", @lock_wait, @try_lock) do
          updated, result = yield read
          AtomicReplace.replace(path, updated.to_pretty_json, NEW_FILE_MODE, ->(io : IO, text : String) { io << text; nil })
        end
        result.as(T)
      end

      private def named(notebooks : Array(Notebook), name : String) : Notebook
        notebooks.find { |notebook| notebook.name == name } ||
          raise Refused.new("no notebook named #{name} is attached; `burl-backend router list` shows the names")
      end

      # The file's real path, once it is a notebook this build can read.
      private def notebook_path(file : String) : String
        raise Refused.new("#{file} is not a file") unless File.file?(file)
        real = File.realpath(file)
        if refusal = Migrate.no_migrate_refusal(real, "burl-backend upgrade #{real}")
          raise Refused.new(refusal)
        end
        real
      end

      # The address part a file name makes, or nil when it has no letters or digits to make one from.
      # Public so the router window can show the name it will send before it sends it (ROUTER-4b).
      def self.suggested_name(file : String) : String?
        base = File.basename(file, ".burl").downcase.gsub(/[^a-z0-9]+/, "-").strip('-')
        base = base[0, 63].strip('-')
        base.empty? ? nil : base
      end

      private def default_name(real : String) : String
        base = Settings.suggested_name(real)
        if base.nil?
          raise Refused.new("#{File.basename(real)} has no letters or digits to make an address from; " \
                            "give it a name: attach #{real}=NAME")
        end
        base
      end

      private def check_name!(name : String) : Nil
        return if name.matches?(NAME)
        raise Refused.new("#{name.inspect} cannot be part of an address: use 1 to 63 lowercase letters, digits " \
                          "and hyphens, starting with a letter or digit")
      end

      private def refuse_taken!(attached : Array(Notebook), name : String, real : String) : Nil
        if same = attached.find { |notebook| notebook.name == name }
          raise Refused.new("a notebook named #{name} is already attached (#{same.path}); give this one another name: attach #{real}=NAME")
        end
        if same = attached.find { |notebook| notebook.path == real }
          raise Refused.new("#{real} is already attached as #{same.name}")
        end
      end
    end
  end
end
