require "db"

module Burl
  # The personal dictionary: the words this `.burl` says are words
  # (ADR-0022, ticket #116).
  #
  # Beside `Notes` rather than inside it, and a class rather than a module
  # of functions, for `Tasks`' reason one level over: it holds a
  # `DB::Database` and every method here is a query over it. Unlike
  # `Tasks` it *does* own something in the schema -- the `dictionary`
  # table -- and it is the only thing in burl that writes it.
  #
  # ## Why the words are in the file
  #
  # [ADR-0010](../../docs/adr/0010-single-portable-file.md) makes a
  # `.burl` one portable file you can mail to somebody, and the words that
  # make *your* notes spell-clean are part of what those notes mean. A
  # file that travels carries the reason its own jargon is not
  # misspelled; a `settings.json` on the machine you last opened it from
  # does not, and would inherit the macOS config-dir gap burl's settings
  # already have (HANDOFF.md) into a feature that has no need of it.
  #
  # ## What it deliberately does not do
  #
  # **Nothing here knows what hunspell is.** These are rows; feeding them
  # to a spellchecker is `ui/`'s half (`Burl::UI::Spell::Checker#learn`),
  # which is the same split every parse half in this project keeps -- the
  # backend has no idea a squiggle exists. That is also why this ships
  # `#forget` with no caller in the UI yet: the *storage* verb costs one
  # method and one example, and the affordance that would use it is a
  # screen nobody has designed.
  #
  # **The words are not hashed and therefore do not sync.**
  # `Merkle.serialize_note` hashes notes, and these words belong to the
  # database rather than to any note, so adding one moves no hash and a
  # drain carries none across (`schema.sql` says the same thing beside
  # the table). A published copy is a copy of the whole file, so it forks
  # with whatever words were there; what does not travel is a word added
  # on either side afterwards.
  class Dictionary
    def initialize(@db : DB::Database)
    end

    # Every word, in the case it was added in, sorted for a reader.
    #
    # `COLLATE NOCASE` on the ORDER BY as well as on the column: the key's
    # collation makes the *rows* unique case-insensitively, and without
    # it here a `Burl` added before an `apple` would sort ahead of it
    # under BINARY, which is only ever surprising. The order is for
    # people -- nothing downstream depends on it, since `#load_into` on
    # the UI side feeds every word regardless.
    def words : Array(String)
      result = [] of String
      @db.query("SELECT word FROM dictionary ORDER BY word COLLATE NOCASE") do |rs|
        rs.each { result << rs.read(String) }
      end
      result
    end

    # Adds `word`, and says whether that changed anything.
    #
    # `INSERT OR IGNORE` rather than a `#knows?` and then an insert: two
    # processes may hold this file open at once (ADR-0015 -- burl and
    # `burl-mcp` are *meant* to), and a check-then-write would be a race
    # whose loser raises a constraint violation out of a right-click.
    #
    # The return value is what a caller uses to decide whether the file
    # is now dirty -- ADR-0011's lean ZIP tail has to be rebuilt after a
    # write and must not be rebuilt after a no-op.
    #
    # **Case is preserved here and folded by the key.** The column is
    # `COLLATE NOCASE`, so adding `Burl` when `burl` is present keeps the
    # `burl` that was there rather than replacing it -- SQLite's
    # `OR IGNORE` drops the incoming row, and the first spelling somebody
    # chose is the one the file records. What makes that enough rather
    # than a compromise is on the reading side: hunspell accepts the
    # capitalised form of a lowercase entry, so the two spellings do not
    # need two rows. See `Checker#learn`.
    #
    # A blank word is refused rather than stored. Nothing in the UI can
    # produce one -- `Spell.emit_word` needs two letters -- and a row
    # holding `''` would be fed to `Hunspell_add` on every open forever.
    def learn(word : String) : Bool
      word = word.strip
      return false if word.empty?
      @db.exec("INSERT OR IGNORE INTO dictionary (word) VALUES (:word)", word)
        .rows_affected > 0
    end

    # Removes `word`, in any case, and says whether a row went.
    #
    # No UI reaches this yet, and that is stated where somebody will look
    # for it rather than left implicit: the right-click menu only opens
    # on a *misspelled* word, and a word in this table is by construction
    # never misspelled, so there is nowhere in the body pane to hang
    # "remove" off. Undoing a mistaken add needs a list of the words,
    # which is a screen, which is a ticket. Until then this is what that
    # screen will call, what `dictionary_spec.cr` exercises, and what
    # `DELETE FROM dictionary WHERE word = '...'` in stock `sqlite3` does
    # -- ADR-0011's recovery ladder applying to a feature the day it
    # ships rather than later.
    def forget(word : String) : Bool
      @db.exec("DELETE FROM dictionary WHERE word = :word", word.strip)
        .rows_affected > 0
    end

    # Is this word already known, in any case? For a caller deciding
    # whether to offer "add to dictionary" at all.
    def knows?(word : String) : Bool
      !!@db.query_one?("SELECT 1 FROM dictionary WHERE word = :word", word.strip, as: Int32)
    end

    # How many words are in it.
    def size : Int32
      @db.scalar("SELECT COUNT(*) FROM dictionary").as(Int64).to_i32
    end
  end
end
