require "./notes"
require "./recipe"
require "./guidance"
require "./paths"
require "digest/sha256"

module Burl
  # What waits for an accept on this machine, for the bell to list: notes
  # whose guidance is not accepted here, recipes that would start by
  # themselves and are not accepted here, and due todo.txt lines that wait
  # for a press. It decides nothing about what counts: guidance is asked
  # through `Guidance#accepted?` by the text read, a recipe through
  # `Recipe::Acceptance` by the texts of one read (`Recipe::AcceptedRead`),
  # and a line through `Recipe::TodoLines#yours?`. It writes nothing.
  #
  # A row is a note's title and one word of burl's. The title is text from
  # the file, so it is cut, and its control, format and line or paragraph
  # separator characters become spaces.
  module ToAccept
    enum Kind
      Guidance
      Recipe
      Lines
    end

    TITLE_MAX = 60
    UNTITLED  = "(untitled)"

    # `open` is the note a press on the row shows: the note itself, or for
    # dated lines the first note that holds one.
    # `lines` is a digest of the lines that wait, on a dated-lines row.
    # `count` is how many lines wait, on a dated-lines row.
    record Row, note : Int64, stable_id : String, title : String, word : String, open : Int64,
      kind : Kind = Kind::Recipe, lines : String = "", count : Int32 = 0

    record List, guidance : Array(Row), recipes : Array(Row), lines : Array(Row) do
      # How many rows wait; the lines that wait under one recipe are one.
      def count : Int32
        guidance.size + recipes.size + lines.size
      end
    end

    # `guided` is the notes whose own guidance is not accepted here, as
    # `.unaccepted_guidance` gives them. A note in Archive or Deleted is on no list, and
    # nor is a recipe that only runs by hand: it asks when it is run.
    # Every note is read once, and the recipes are asked of that read.
    def self.read(notes : Notes, guided : Set(Int64), acceptance : Recipe::Acceptance, today : String,
                  draws : Char -> Bool = PageRead::ALL_DRAWN) : List
      once = Recipe::AcceptedRead.new(acceptance, notes)
      all = once.all
      place = Place.new(all)
      guidance = all.select { |note| guided.includes?(note.id) && !note.read_only? }
      recipes = Recipe::Schedule.unaccepted(notes, acceptance, once)
      List.new(
        place.sorted(guidance).map { |note| row(note, "", note.id, draws, Kind::Guidance) },
        place.sorted(recipes).map { |note| row(note, scheduled?(note) ? "schedule" : "trigger", note.id, draws) },
        waiting_lines(notes, acceptance, today, place, once, draws))
    end

    # The notes of `guided` whose own guidance is not accepted here, each
    # asked by the text this file holds for it (`Guidance#hash_for`). A
    # note leaves only when an accept of that text is found: one with no
    # guidance to read, or whose read fails, stays. `guided` is the notes
    # that carry guidance or whose removal waits, as the tree has them.
    #
    # The tree marks most notes by the name stored for their guidance and
    # reads no line of them, since it runs after every write. This runs
    # when the list is asked for, so it reads them all.
    def self.unaccepted_guidance(notes : Notes, guidance : Guidance, guided : Set(Int64)) : Set(Int64)
      guided.select { |id| !guidance_accepted?(notes, guidance, id) }.to_set
    end

    private def self.guidance_accepted?(notes : Notes, guidance : Guidance, id : Int64) : Bool
      hash = guidance.hash_for(id) || return false
      note = notes.find(id) || return false
      guidance.accepted?(note.stable_id, hash)
    rescue
      false
    end

    def self.title(text : String) : String
      text = text.scrub
      text = text[0, TITLE_MAX - 3] + "..." if text.size > TITLE_MAX
      text = Joiners.tidy(text).gsub(/(?![\x{200C}\x{200D}])[\p{Cc}\p{Cf}\p{Zl}\p{Zp}]/, " ").strip
      text.empty? ? UNTITLED : text
    end

    # A note's title as a row of the lists shows it: cut like `.title`,
    # and drawn by the rule for every text that waits for a press
    # (`PageRead.drawn`), so a character that is not drawn as it is shows
    # as `?`.
    def self.row_title(text : String, draws : Char -> Bool = PageRead::ALL_DRAWN) : String
      text = text.scrub
      text = text[0, TITLE_MAX - 3] + "..." if text.size > TITLE_MAX
      text = PageRead.drawn(text, draws).tr("\t", " ").strip
      text.empty? ? UNTITLED : text
    end

    private def self.row(note : Note, word : String, open : Int64, draws : Char -> Bool, kind : Kind = Kind::Recipe,
                         lines : String = "", count : Int32 = 0) : Row
      Row.new(note.id, note.stable_id, row_title(note.title, draws), word, open, kind, lines, count)
    end

    private def self.scheduled?(note : Note) : Bool
      !BurlRecipe::Schedule.rule_of(BurlRecipe::Parser.note(note.body)).nil?
    end

    # The due lines no person here wrote, counted under the recipe each
    # links; only an accepted recipe has any (`TodoSchedule.due_lines`).
    private def self.waiting_lines(notes : Notes, acceptance : Recipe::Acceptance, today : String, place : Place,
                                   once : Recipe::AcceptedRead, draws : Char -> Bool) : Array(Row)
      held = {} of Int64 => {Note, Int32, Note}
      texts = Hash(Int64, Array(String)).new { |hash, id| hash[id] = [] of String }
      Recipe::TodoSchedule.due_lines(notes, acceptance, today, once).each do |entry|
        next if acceptance.lines.yours?(entry.id, entry.text)
        was = held[entry.recipe.id]?
        held[entry.recipe.id] = {entry.recipe, (was ? was[1] : 0) + 1, was ? was[2] : entry.note}
        texts[entry.recipe.id] << "#{entry.id}\n#{entry.text}"
      end
      place.sorted(held.values.map(&.[0])).map do |recipe|
        _, count, first = held[recipe.id]
        digest = Digest::SHA256.hexdigest(texts[recipe.id].sort!.join("\n\n"))
        row(recipe, count == 1 ? "1 line waits" : "#{count} lines wait", first.id, draws, Kind::Lines, digest, count)
      end
    end

    # What a row asks for now, as one name: a row put off under this name
    # stays put off until the name changes. Guidance is named by its text,
    # a removal by the text it took away and where it waits, a recipe by
    # its text and what it reaches, dated lines by their recipe and the
    # lines themselves. Nil when the note is gone.
    #
    # Asked only for a row that was put off, and on the press: a recipe's
    # name reads what it reaches, which is not work to do for every row.
    def self.key(row : Row, notes : Notes, guidance : Guidance, acceptance : Recipe::Acceptance) : String?
      note = notes.find(row.note) || return nil
      basis = case row.kind
              in .guidance?
                text = guidance.hash_for(note.id)
                text ? "text #{text}" : "removed #{guidance.removal_mark(note.stable_id) || "-"}"
              in .recipe? then recipe_basis(acceptance, note)
              in .lines?  then "#{recipe_basis(acceptance, note)}\n#{row.lines}"
              end
      Digest::SHA256.hexdigest("#{row.kind}\n#{basis}")
    end

    private def self.recipe_basis(acceptance : Recipe::Acceptance, note : Note) : String
      hash, reach = acceptance.fingerprint(note.body)
      "#{hash}\n#{reach.to_a.sort!.map { |(id, at)| "#{id} #{at}" }.join('\n')}"
    end

    record Visible, list : List, hidden : Array(Row), stale : Array(NotNow::Entry)

    # `list` less the rows put off in `notebook` under the name they have
    # now, by the block's answer for a row. A row put off under another
    # name is shown, and its entry is `stale`, for the next write to drop.
    def self.visible(list : List, store : NotNow, notebook : String, &name : Row -> String?) : Visible
      held = {} of {String, Kind} => NotNow::Entry
      store.entries.each { |entry| held[{entry.stable_id, entry.kind}] = entry if entry.notebook == notebook }
      hidden = [] of Row
      stale = [] of NotNow::Entry
      keep = ->(row : Row) do
        entry = held[{row.stable_id, row.kind}]? || return true
        if name.call(row) == entry.key
          hidden << row
          false
        else
          stale << entry
          true
        end
      end
      shown = List.new(list.guidance.select(&keep), list.recipes.select(&keep), list.lines.select(&keep))
      Visible.new(shown, hidden, stale)
    end

    # The rows a person put off on this machine, in a file of burl's state
    # folder: one line an entry, the notebook's id, the note's stable id,
    # the kind and the name the row had. It is not in the notebook, so no
    # notebook arrives with rows put off, and it is never an accept:
    # nothing that decides what counts reads it.
    #
    # A file that is missing, too big, or holds a line that is not an
    # entry puts nothing off, and is left as it is until the next press
    # writes a new one.
    class NotNow
      FILE        = "to-accept-not-now"
      MAX_ENTRIES =    2000
      MAX_BYTES   = 400_000
      LINE        = /\A([0-9a-f]{32})\t([0-9a-f]{32})\t([grl])\t([0-9a-f]{64})\z/
      LETTERS     = {Kind::Guidance => 'g', Kind::Recipe => 'r', Kind::Lines => 'l'}

      record Entry, notebook : String, stable_id : String, kind : Kind, key : String

      def initialize(@path : String = File.join(Paths.state_dir, FILE))
      end

      def self.line(entry : Entry) : String
        "#{entry.notebook}\t#{entry.stable_id}\t#{LETTERS[entry.kind]}\t#{entry.key}\n"
      end

      def entries : Array(Entry)
        none = [] of Entry
        return none unless File.file?(@path) && File.size(@path) <= MAX_BYTES
        text = File.read(@path)
        return none unless text.valid_encoding? && (text.empty? || text.ends_with?('\n'))
        lines = text.split('\n', remove_empty: false)
        lines.pop
        return none if lines.size > MAX_ENTRIES
        found = lines.map do |line|
          match = LINE.match(line) || return none
          Entry.new(match[1], match[2], LETTERS.key_for(match[3][0]), match[4])
        end
        found
      rescue
        [] of Entry
      end

      def find(notebook : String, stable_id : String, kind : Kind) : Entry?
        entries.find { |entry| entry.notebook == notebook && entry.stable_id == stable_id && entry.kind == kind }
      end

      # Puts `entry` last, in place of the one for its notebook, note and
      # kind, without the entries in `drop`; the oldest go when there are
      # too many. Written beside the file and renamed over it. False, and
      # the file as it was, when it cannot be written.
      def put!(entry : Entry, drop : Array(Entry) = [] of Entry) : Bool
        kept = entries.reject do |old|
          drop.includes?(old) ||
            (old.notebook == entry.notebook && old.stable_id == entry.stable_id && old.kind == entry.kind)
        end
        kept << entry
        kept = kept.last(MAX_ENTRIES)
        Dir.mkdir_p(File.dirname(@path))
        beside = "#{@path}.#{Process.pid}.tmp"
        File.write(beside, kept.join { |each| NotNow.line(each) }, perm: 0o600)
        File.rename(beside, @path)
        true
      rescue
        false
      end
    end

    # The tree's order from one read of the notes: a note's place is the
    # sort keys from its root down to it.
    private class Place
      def initialize(notes : Array(Note))
        @by_id = {} of Int64 => Note
        notes.each { |note| @by_id[note.id] = note }
        @paths = {} of Int64 => Array(String)
      end

      def sorted(notes : Array(Note)) : Array(Note)
        notes.sort_by { |note| path(note.id, 0) }
      end

      private def path(id : Int64, depth : Int32) : Array(String)
        @paths[id]? || begin
          note = @by_id[id]?
          found = if note.nil? || depth > 512
                    [] of String
                  elsif parent = note.parent_id
                    path(parent, depth + 1) + [note.sort_key]
                  else
                    [note.sort_key]
                  end
          @paths[id] = found
        end
      end
    end
  end
end
