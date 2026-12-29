require "./to_accept"
require "./to_accept_press"
require "./to_accept_writers"

module Burl
  module ToAccept
    # A verb note a recipe reaches, as an opened row shows it under the
    # recipe's own lines.
    record Verb, title : String, about : About, lines : Array(String)

    # One text of the page: its row, what a press would accept for it
    # (`shown`), what its closed row says (`about`), and the lines an opened
    # row shows. A recipe has the verb notes it reaches, each in full, and
    # `reads` when a step of it finds across the notebook.
    record Entry, row : Row, shown : Shown, about : About, lines : Array(String),
      verbs : Array(Verb) = [] of Verb, reads : Bool = false

    # The To accept page from one read (REVIEW 3101): the texts one press
    # can accept, and counts of what waits elsewhere. `removed` is the notes
    # whose guidance was taken away, which is accepted on the note itself;
    # `dated` is the dated todo lines that wait.
    record Page, entries : Array(Entry), removed : Int32, dated : Int32 do
      # How many of the texts have a writer this computer does not know.
      def unknown : Int32
        entries.count { |entry| !entry.about.known }
      end
    end

    # Reads the page for a list. It writes nothing and decides nothing
    # about what counts.
    #
    # For each text, what a press would accept is read before the lines an
    # opened row shows. A write that lands between the two leaves the lines
    # newer than what was read for the press, and the press then leaves the
    # row out (`Press#accept!`).
    class PageRead
      def initialize(@db : DB::Database, @notes : Notes, @device_id : String = DeviceId.current,
                     @draws : Char -> Bool = ALL_DRAWN)
        @press = Press.new(@db, @notes, @device_id)
        @writers = Writers.new(@db, @notes, @device_id)
      end

      def read(list : List) : Page
        entries = [] of Entry
        removed = 0
        list.guidance.each do |row|
          entry = guidance(row)
          entry ? (entries << entry) : (removed += 1)
        end
        list.recipes.each { |row| recipe(row).try { |entry| entries << entry } }
        Page.new(entries, removed, list.lines.sum(&.count))
      end

      # One row's entry as the notebook reads now, or nil when a press has
      # nothing to accept for it.
      def entry(row : Row) : Entry?
        case row.kind
        in .guidance? then guidance(row)
        in .recipe?   then recipe(row)
        in .lines?    then nil
        end
      end

      private def guidance(row : Row) : Entry?
        shown = @press.shown(row) || return nil
        about = @writers.about(row) || return nil
        lines = Guidance.new(@db, @device_id).stored_lines(row.note) || return nil
        Entry.new(row, shown, about, lines.map { |line| PageRead.clean(line, @draws) })
      end

      private def recipe(row : Row) : Entry?
        shown = @press.shown(row) || return nil
        about = @writers.about(row) || return nil
        note = @notes.find(row.note) || return nil
        # Every verb note a press would accept with it is shown, or the
        # recipe is not on the page at all.
        reached = shown.reach.keys.reject(Recipe::Acceptance::READS_NOTEBOOK)
        verbs = reached.compact_map { |stable_id| verb(stable_id) }
        return nil unless verbs.size == reached.size
        Entry.new(row, shown, about, PageRead.lines_of(note.body, @draws), verbs,
          Recipe::Acceptance.reads_notebook?(shown.reach))
      end

      private def verb(stable_id : String) : Verb?
        note = @notes.resolve_stable_id(stable_id).try { |id| @notes.find(id) } || return nil
        lines = PageRead.lines_of(note.body, @draws)
        Verb.new(ToAccept.title(note.title), About.new(lines.size, Writers::NOT_SIGNED, false), lines)
      end

      def self.lines_of(body : String, draws : Char -> Bool = ALL_DRAWN) : Array(String)
        body.lines.map { |line| clean(line, draws) }
      end

      # Said at the end of a line that holds a character the window does
      # not draw as it is.
      HIDDEN = "(this line has characters burl cannot draw)"

      # A caller that names no characters it cannot draw.
      ALL_DRAWN = ->(_char : Char) { true }

      # Control, format, line separator and paragraph separator characters,
      # the tab apart.
      UNSEEN = /(?!\t)[\p{Cc}\p{Cf}\p{Zl}\p{Zp}]/

      # Whether `char` is drawn as it is: a tab, or a character `draws` is
      # true for that is no control, format or separator character.
      def self.draws?(char : Char, draws : Char -> Bool = ALL_DRAWN) : Bool
        char == '\t' || (draws.call(char) && !UNSEEN.matches?(char.to_s))
      end

      # A line as written, the way every text that waits for a press is
      # drawn: `?` for each character that is not drawn as it is.
      def self.drawn(line : String, draws : Char -> Bool = ALL_DRAWN) : String
        line.scrub.gsub { |char| draws?(char, draws) ? char : '?' }
      end

      # Whether the line holds a character that is not drawn as it is.
      def self.marked?(line : String, draws : Char -> Bool = ALL_DRAWN) : Bool
        whole = line.scrub
        whole != line || whole.each_char.any? { |char| !draws?(char, draws) }
      end

      # A line of the notebook as the page draws it: the line as `.drawn`
      # gives it, a tab as one space, its indent kept and its end trimmed.
      # A marked line says so at its end.
      def self.clean(line : String, draws : Char -> Bool = ALL_DRAWN) : String
        shown = drawn(line, draws).tr("\t", " ").rstrip
        return shown unless marked?(line, draws)
        shown.blank? ? HIDDEN : "#{shown}   #{HIDDEN}"
      end
    end
  end
end
