module RaylibWidgets
  # The file picker: which directory is being looked at, what
  # subdirectories and (depending on the mode) files are in it, which
  # one is selected, and what activating that selection means.
  #
  # Named for "Open database", which was its only caller for a long
  # time; it now serves every purpose in burl's `App::BrowsePurpose`,
  # which is what `Listing` below exists to express.
  #
  # Deliberately free of every `Raylib` reference -- the rule every
  # widget in this shard follows: the whole point is that the
  # interesting part -- listing, filtering, navigating in and back out,
  # and turning a selection into a path to open -- is checkable with a
  # bare `crystal spec`, no nix, no GPU and no display. The caller owns
  # drawing, as everywhere here; in burl that caller is
  # `app_file_menu.cr`, which paints this and routes clicks into it,
  # and nothing in this class knows that.
  #
  # One deliberate simplification, stated rather than hidden: this lists
  # the filesystem eagerly on every navigation (`Dir.each_child` +
  # `Dir.exists?`/`File.file?` per entry). A directory with tens of
  # thousands of children would be noticeably slow, and nothing here
  # caches or paginates -- the same single-user-desktop scale `TreeView`
  # and `Scrollbar` already assume.
  class FileBrowser
    # The extensions `Listing::Pictures` admits.
    PICTURE_EXTENSIONS = {".gif", ".png", ".jpg", ".jpeg", ".bmp"}

    # The extension `Listing::Databases` filters on: burl's
    # one-file-per-database extension (ADR-0011). Everything else in a
    # directory is filtered out entirely rather than shown greyed out,
    # because a listing full of things that cannot be opened is noise,
    # not information.
    #
    # The one caller-shaped constant left in this class, and it stays a
    # constant rather than becoming a constructor parameter on purpose:
    # generalising it is a behaviour change, not a boundary move. The
    # day a second consumer wants a different extension is the day it
    # earns a parameter.
    EXTENSION = ".burl"

    # The synthetic "go to the parent directory" row. A real entry in
    # `entries` rather than a separate button, so keyboard navigation,
    # click handling and `#activate` all treat "up" as just another row
    # instead of each needing its own special case.
    PARENT_NAME = ".."

    # Which files, if any, join the subdirectories in a listing.
    #
    # An enum and not the `Bool` this used to be, because there are
    # genuinely three answers and a `Bool` can only hold two. It was
    # `directories_only : Bool` while burl's only two pickers were
    # "open a database" and "choose a place to write one"; D5's
    # "attach a file to this note" is a third, and squeezing it in
    # would have meant either a second boolean whose two `true`s are
    # mutually exclusive, or overloading `EXTENSION` with an "or
    # anything" sentinel.
    #
    # The filter is expressed as three named states rather than as a
    # predicate parameter (`->(name : String) { ... }`) on purpose:
    # every caller is an `App::BrowsePurpose`, the set is closed, and a
    # closed set that a `case ... in` can be exhaustive over is what
    # makes a fourth mode a compile error instead of a silently
    # unfiltered listing.
    enum Listing
      # Subdirectories plus `.burl` files (ADR-0011's one-file-per-
      # database extension). Everything else is filtered out entirely
      # rather than shown greyed out: this mode exists to open a burl
      # database, and a listing full of things that cannot be opened is
      # noise, not information.
      Databases
      # Subdirectories only -- the picker is choosing a *destination*
      # rather than a file to open ("New database...", "Save a copy...",
      # the two exports), and the caller names the file itself.
      #
      # Hiding the files in that mode is not tidiness. With no text
      # field in this panel (adding one is its own piece of work), a
      # destination is a directory plus a name burl derives -- so a
      # listed file is a row that cannot be chosen, and a picker whose
      # rows do nothing when you press Enter on them is worse than one
      # that only lists what it can act on.
      # Enter therefore means exactly one thing there (go into this
      # directory) and the panel's button means the other (write it
      # here).
      Directories
      # Subdirectories plus every file, `.burl` or not -- "attach a
      # file to this note" (D5), where the whole point is that the file
      # is *not* one of burl's own. No extension filter at all, because
      # burl has no opinion about what can be attached: the storage
      # tier is chosen by size (`Burl::Attachments#add_file`), never by
      # type.
      AnyFile
      # Subdirectories plus pictures a sticker can be made of: GIF, PNG,
      # JPEG and BMP by extension, any case (burl plan 1857 S1d, frame
      # pic-2-choose: "Lists folders and pictures only"). The extension is
      # only the listing; what is added is decided by the file's bytes.
      Pictures
    end

    record Entry, name : String, path : String, directory : Bool

    getter directory : String
    getter entries : Array(Entry)
    getter selected : Int32

    # Which files this browser lists alongside the subdirectories --
    # see `Listing`. Read by `app_file_menu.cr` (`Listing#directories?`
    # is what decides whether Enter can pick a file at all) as well as
    # by `#refresh` below.
    getter listing : Listing

    def initialize(directory : String, @listing : Listing = Listing::Databases)
      @directory = File.expand_path(directory)
      @entries = [] of Entry
      @selected = 0
      refresh
    end

    # Re-reads `directory`. Order is fixed and total -- ".." first, then
    # subdirectories, then whichever files `listing` admits, each group
    # sorted by name -- so the same directory always produces the same
    # list. That is
    # ordinary good listing behaviour, and it is also what lets the
    # render harness commit a golden image of this at all: `Dir`'s own
    # iteration order is the filesystem's, which is not stable.
    def refresh : Nil
      listed = [] of Entry
      if parent = parent_directory
        listed << Entry.new(PARENT_NAME, parent, true)
      end

      directories = [] of Entry
      files = [] of Entry
      begin
        Dir.each_child(@directory) do |name|
          # Dotfiles stay hidden, the platform convention. A `.burl`
          # deliberately named `.something.burl` is unreachable from
          # here as a result; opening it is what a command-line
          # argument is for.
          next if name.starts_with?('.')
          full = File.join(@directory, name)
          if Dir.exists?(full)
            directories << Entry.new(name, full, true)
          elsif lists_file?(name) && File.file?(full)
            files << Entry.new(name, full, false)
          end
        end
      rescue File::Error
        # An unreadable or vanished directory leaves just the way back
        # out (".."), rather than raising into the frame loop. Losing a
        # listing is not worth taking the app down over, and the user
        # can always navigate somewhere else -- same call
        # `Settings.load` makes about a corrupt preferences file.
      end

      listed.concat(directories.sort_by(&.name))
      listed.concat(files.sort_by(&.name))
      @entries = listed
      @selected = @selected.clamp(0, {listed.size - 1, 0}.max)
    end

    # Whether a file named `name` belongs in this listing. Exhaustive
    # `case ... in`, so a fourth `Listing` member fails to compile here
    # rather than silently listing nothing.
    #
    # Name only, never a `File.file?` call: the caller has already
    # established the entry is not a directory and does that check
    # itself, and asking the filesystem twice per entry is the one
    # thing that would make this method's cost visible on a large
    # directory (see this class's own note on eager listing).
    private def lists_file?(name : String) : Bool
      case @listing
      in Listing::Databases   then name.ends_with?(EXTENSION)
      in Listing::Directories then false
      in Listing::AnyFile     then true
      in Listing::Pictures    then PICTURE_EXTENSIONS.includes?(File.extname(name).downcase)
      end
    end

    # The parent directory, or `nil` at the filesystem root --
    # `File.dirname("/")` is `"/"`, so "the parent is myself" is what
    # "there is no parent" looks like here.
    def parent_directory : String?
      parent = File.dirname(@directory)
      parent == @directory ? nil : parent
    end

    def selected_entry : Entry?
      @entries[@selected]?
    end

    # `select_index`, not `select`: `select` is a Crystal keyword (the
    # channel construct), and a bare `select(i)` call parses as the
    # start of a `select ... when ... end` block rather than as a method
    # call -- found by the compiler, not guessed. The name matches
    # `TreeView#select_index` anyway, which is what the note tree next
    # to this list already uses.
    def select_index(index : Int32) : Nil
      return if @entries.empty?
      @selected = index.clamp(0, @entries.size - 1)
    end

    # Clamped rather than wrapping: at the top of the list, "up" should
    # do nothing, not jump to the bottom -- the same thing
    # `TreeView#move_selection` does for the note tree, so the two
    # lists behave alike under the same arrow keys.
    def move_selection(delta : Int32) : Nil
      select_index(@selected + delta)
    end

    def navigate_to(path : String) : Nil
      return unless Dir.exists?(path)
      @directory = File.expand_path(path)
      @selected = 0
      refresh
    end

    # Up one level, leaving the directory just left *selected* in the
    # new listing rather than resetting to the top. Navigating in and
    # straight back out then returns the cursor to where it was, which
    # is what makes "look inside, come back, look inside the next one"
    # a sequence of single keystrokes.
    def go_up : Nil
      return unless parent = parent_directory
      came_from = File.basename(@directory)
      navigate_to(parent)
      if index = @entries.index { |e| e.directory && e.name == came_from }
        @selected = index
      end
    end

    # Activates the current selection, which is the one operation with
    # two outcomes: a directory navigates into it and returns `nil`; a
    # file returns its full path, which is the caller's cue to do
    # whatever it opened this browser to do with it (open that
    # database, attach that file). Returning the path rather than
    # acting on it is what keeps this class free of `Database`,
    # `App`, and everything else with side effects -- and it is why
    # one `#activate` serves both `Listing::Databases` and
    # `Listing::AnyFile` without knowing the difference.
    #
    # ".." goes through `#go_up`, not through `#navigate_to` like any
    # other directory, so that stepping out of a directory leaves the
    # cursor on the directory just left. Found by actually using the
    # picker rather than by reading this: `#go_up` had no caller in the
    # app at all -- only in its own spec -- so activating ".." reset the
    # selection to the top of the parent listing, and "look inside,
    # come back, look inside the next one" meant scrolling back down
    # every single time.
    def activate : String?
      return nil unless entry = selected_entry
      if entry.name == PARENT_NAME
        go_up
        nil
      elsif entry.directory
        navigate_to(entry.path)
        nil
      else
        entry.path
      end
    end
  end
end
