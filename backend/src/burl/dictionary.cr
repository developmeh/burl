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
  # **The words are not hashed and therefore do not sync, and that is
  # decided rather than pending** (#253, closed won't-fix; ADR-0016's
  # 2026-08-25 addendum has the argument and `merkle.cr` the short
  # version beside the format tags). `Merkle.serialize_note` hashes
  # notes, and these words belong to the database rather than to any
  # note, so adding one moves no hash and a drain carries none across
  # (`schema.sql` says the same thing beside the table). A published
  # copy is a copy of the whole file, so it forks with whatever words
  # were there; what does not travel is a word added on either side
  # afterwards.
  #
  # The consequence this class is allowed to keep because of that
  # decision is the one visible in every method below: **no write path
  # here touches `Merkle`.** `Burl::Notes` ends every mutation in a
  # `#touch!` and says that is the whole write-path invariant; this
  # class has no such obligation, deliberately, and a `#learn` that
  # quietly grew one would be the first half of a sync feature nobody
  # decided to build.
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
    #
    # The `Burl::WriteTransaction` window is #322's, and the `OR IGNORE`
    # paragraph above is why this class wanted one as much as any: the
    # two processes ADR-0015 exists to allow are exactly the condition
    # under which a write is refused, and a refusal here used to arrive
    # as a raw `SQLite3::Exception` out of a right-click -- past every
    # `rescue Burl::WriteRefused` the UI has, and leaving the pooled
    # connection answering later reads out of a frozen snapshot (#316,
    # #319). `INSERT OR IGNORE` makes the statement safe against the
    # peer's *row*; it never made the peer's *refusal* legible.
    def learn(word : String) : Bool
      word = word.strip
      return false if word.empty?
      WriteTransaction.open(@db) do |conn|
        conn.exec("INSERT OR IGNORE INTO dictionary (word) VALUES (:word)", word)
          .rows_affected > 0
      end
    end

    # Removes `word`, in any case, and says whether a row went.
    #
    # The screen that calls it is `Mode::Dictionary` (#252,
    # `ui/src/burl_ui/app_dictionary.cr`), and *why* it took a screen is
    # worth keeping here rather than only there: the right-click menu
    # only opens on a *misspelled* word, and a word in this table is by
    # construction never misspelled, so there is nowhere in the body
    # pane to hang "remove" off. Undoing a mistaken add needs a list of
    # the words.
    #
    # `DELETE FROM dictionary WHERE word = '...'` in stock `sqlite3`
    # still works and is still the honest fallback -- ADR-0011's recovery
    # ladder does not stop applying because an affordance arrived.
    def forget(word : String) : Bool
      WriteTransaction.open(@db) do |conn| # #322, for `#learn`'s reason
        conn.exec("DELETE FROM dictionary WHERE word = :word", word.strip)
          .rows_affected > 0
      end
    end

    # Is this word already known, in any case?
    #
    # **Nothing in burl calls this, and the caller it was written for
    # cannot exist** -- which is worth stating plainly rather than
    # leaving as an unused method somebody assumes is wired up. #116
    # wrote it "for a caller deciding whether to offer *add to
    # dictionary* at all", and that decision is never made: the menu
    # holding that entry opens only on a *misspelled* word, and a word
    # in this table is by construction not one. #252 checked the other
    # obvious caller too -- open the same menu on a known word and offer
    # *remove* -- and rejected it there, because such a verb can only
    # reach a word that still occurs in a note.
    #
    # It is kept because it is one line, it is specced
    # (`dictionary_spec.cr`), and it is the question `burl-mcp` would
    # ask first if a dictionary tool ever lands. It is **not** kept as a
    # claim that something is pending; there is no ticket, per the
    # convention that an open ticket means work is owed.
    def knows?(word : String) : Bool
      !!@db.query_one?("SELECT 1 FROM dictionary WHERE word = :word", word.strip, as: Int32)
    end

    # How many words are in it.
    #
    # Read by the File menu, which shows `Dictionary (7)` and hides the
    # row entirely at zero (#252) -- so this is on the path of every
    # menu open, and is a `COUNT(*)` over a table of tens of short rows
    # rather than anything worth caching.
    def size : Int32
      @db.scalar("SELECT COUNT(*) FROM dictionary").as(Int64).to_i32
    end
  end
end
