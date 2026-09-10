require "./spec_helper"
require "../src/burl"

# A generated notebook, big enough to be a size test.
#
# #491: "measure on something bigger than `burl.burl` -- 59 notes is
# not a size test". This builds one to order, and it exists as its own
# file rather than inside `search_size_spec.cr` for the reason the
# playground harness gives: what must not rot is the assertion, and
# what must stay reusable is the world.
#
# ## The reference is the plan, not a second matcher
#
# Every corpus comes back with a `Plan` saying **exactly which lines
# the needle was planted on**. That is what `search_size_spec.cr`
# asserts against, rather than a brute-force scan written beside the
# engine -- a second implementation of "does this line match" could
# share a bug with the first, and a table of what was written down
# cannot.
#
# The filler is therefore held to one promise: `NEEDLE` appears
# nowhere the plan does not say it does. Titles included.
#
# ## `synchronous = OFF` on the fixture, deliberately
#
# Building 900 notes is 900 commits, and `Burl::Database` sets no
# `synchronous` pragma, so each one fsyncs the WAL -- #379 measured
# that exact cost and found these builds I/O-bound rather than
# CPU-bound. Turning it off here cut the fixture build 2.6x when
# measured on this machine (400 notes: 2523ms to 959ms).
#
# It is safe because of *what* is under measurement: the thing being
# timed is a read, on a database this process just wrote and will
# delete. Durability across a crash is the only property given up and
# no assertion depends on it.
module SearchCorpus
  # The string planted on hit lines, and nowhere else. Three
  # characters that occur in no English word, so the filler cannot
  # produce one by accident.
  NEEDLE = "zqx"

  # How many top-level folders the notes are spread across, so a scope
  # can select or exclude a known fraction of the corpus.
  FOLDERS = 4

  # What to build. `density` is the percentage of a note's lines that
  # carry the needle, rounded up to at least one line per note.
  record Shape, notes : Int32, lines : Int32, density : Int32 do
    def to_s(io : IO) : Nil
      io << notes << " notes x " << lines << " lines @ " << density << "%"
    end
  end

  # What was built: the ground truth the spec asserts against.
  record Plan,
    shape : Shape,
    hits : Hash(Int64, Array(Int32)),
    folders : Array(Burl::Note),
    folder_of : Hash(Int64, Int64) do
    def hit_lines : Int32
      hits.values.sum(&.size)
    end

    def hit_notes : Int32
      hits.size
    end

    # The note ids inside one folder, root included.
    def in_folder(index : Int32) : Set(Int64)
      root = folders[index]
      ids = Set{root.id}
      folder_of.each { |note, folder| ids << note if folder == root.id }
      ids
    end
  end

  # Builds the corpus and returns both the reader and the plan.
  #
  # Deterministic by construction rather than by a seeded `Random`:
  # every line's content is a function of its indices, so the plan is
  # arithmetic and two runs build byte-identical notebooks.
  def self.build(db : Burl::Database, shape : Shape) : {Burl::Notes, Plan}
    db.db.exec("PRAGMA synchronous = OFF")
    notes = Burl::Notes.new(db.db)

    folders = (0...FOLDERS).map { |f| notes.create(nil, "Folder #{f}") }
    hits = {} of Int64 => Array(Int32)
    folder_of = {} of Int64 => Int64

    step = [100 // {shape.density, 1}.max, 1].max
    shape.notes.times do |i|
      folder = folders[i % FOLDERS]
      planted = [] of Int32
      body = String.build do |io|
        shape.lines.times do |l|
          io << '\n' if l > 0
          if l % step == 0
            planted << l
            io << "line " << l << " mentions " << NEEDLE << " in note " << i
          else
            io << "line " << l << " of note " << i << " with ordinary filler"
          end
        end
      end
      note = notes.create(folder.id, "Note #{i}", body: body)
      hits[note.id] = planted unless planted.empty?
      folder_of[note.id] = folder.id
    end

    {notes, Plan.new(shape: shape, hits: hits, folders: folders, folder_of: folder_of)}
  end

  # One measured run, printed in a shape a person can grep out of
  # `nix log`.
  #
  # **Nothing here is asserted.** This box runs several
  # `nix flake check`s at once by design, and #233's lesson is that
  # load produces failures that do not look like load -- a wall-clock
  # assertion would be a coin toss exactly when the machine is
  # busiest. Correctness is asserted; cost is reported.
  def self.report(label : String, shape : Shape,
                  &) : Burl::Search::Document
    started = Time.instant
    document = yield
    elapsed = (Time.instant - started).total_milliseconds
    puts "  search-cost #{label.ljust(24)} #{shape} -> " \
         "#{document.hit_count} hits in #{elapsed.round(1)}ms"
    document
  end
end
