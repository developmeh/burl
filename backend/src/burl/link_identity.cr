require "digest/sha256"

module Burl
  # What makes two spellings of a `[[link]]` target *the same target*,
  # and the identity a target has before anyone writes its note
  # (ADR-0030, ticket #274).
  #
  # ## One normalization, stated once
  #
  # Link resolution has always been `Notes#resolve_title`'s
  # `title = :title COLLATE NOCASE` — and SQLite's NOCASE folds exactly
  # the 26 ASCII letters `A-Z` to lower case, nothing else. `[[Beamlet]]`
  # and `[[beamlet]]` are one target; `[[École]]` and `[[école]]` are
  # two, and always have been. `.resolution_key` is that fold, spelled in
  # Crystal, and it is deliberately **not** `String#downcase`: Crystal's
  # downcase is a Unicode fold, which agrees with NOCASE on every ASCII
  # title and silently disagrees on the accented ones —
  # `backend/src/burl/migrate.cr`'s step-9 comment is where that trap was
  # first written down.
  #
  # ADR-0030 makes this function load-bearing twice over, which is why it
  # gets a module instead of staying an implicit property of a SQL
  # clause:
  #
  #   - **Resolution.** `Notes#resolve_title` keeps its NOCASE query for
  #     the index (`notes_title_nocase_idx`; `dangling_links_bench.cr`
  #     is why that lookup must stay indexed), but the candidates it
  #     returns are *judged* by `.resolution_key` — the Crystal function
  #     is the definition, the SQL clause is the accelerator.
  #   - **Derivation.** A virtual note's stable id is
  #     `.derived_stable_id`, a hash **of the resolution key**. Whatever
  #     makes two spellings one target is exactly what must make them one
  #     virtual note, or `[[Beamlet]]` and `[[beamlet]]` would resolve to
  #     one note once written and be *two* shadow nodes until then.
  #
  # Same normalization, both places, by construction — the ADR's
  # "specify them as one function, not two agreeing ones".
  #
  # ## The derived namespace: `virtual:1:<32 lowercase hex>`
  #
  # Minted stable ids are 32 lowercase hex characters (UUIDv7 through
  # `Notes.new_stable_id`), so a derived id must be impossible to read as
  # one — a derived id is a pure function of a title and carries no
  # creation time, no device, no authorship. The marked prefix makes the
  # difference inspectable, and it buys two properties for free:
  #
  #   - it can never collide with a minted id (wrong length, and `:` is
  #     not a hex character), so `notes.stable_id`'s UNIQUE constraint,
  #     `resolve_stable_id`, and every content hash are structurally out
  #     of reach;
  #   - it can never be written into a `[[Text::id]]` link, because
  #     `WikiLinks` only reads a bound id as exactly 32 lowercase hex —
  #     a body that quotes a derived id stays prose.
  #
  # The `1` is the version, per ADR-0030's instruction to version the
  # namespace from day one: the hash and the fold are effectively frozen
  # (changing either re-identifies every unpromoted shadow), so if they
  # ever must change, the new scheme mints `virtual:2:` ids and the old
  # ones stay recognisably old rather than silently wrong.
  #
  # The hash is SHA-256 over the UTF-8 bytes of the resolution key,
  # truncated to its first 16 bytes (32 hex characters). SHA-256 because
  # the stdlib has it and `SortKey` already links it; 128 bits because
  # that matches the minted ids' width, collisions at notebook scale are
  # out of the question, and the id stays short enough to read in a tool
  # result.
  module LinkIdentity
    # The derived namespace's marker, version included. `.derived?` and
    # the specs read it from here; nothing else spells it out.
    DERIVED_PREFIX = "virtual:1:"

    # The one casefold link resolution applies: ASCII `A-Z` to `a-z`,
    # every other character untouched — SQLite NOCASE's exact semantics.
    # Two titles are the same link target iff their keys are equal.
    #
    # No whitespace handling here, deliberately: trimming is the
    # *grammar*'s job (`WikiLinks.parse` strips a target before anyone
    # sees it), and resolution has never trimmed the note-title side —
    # a title with a stray trailing space genuinely does not match, and
    # folding that in here would quietly change what resolves.
    def self.resolution_key(title : String) : String
      return title unless title.each_char.any?(&.ascii_uppercase?)
      String.build(title.bytesize) do |io|
        title.each_char { |c| io << (c.ascii_uppercase? ? c + 32 : c) }
      end
    end

    # Whether two link targets, or a target and a title, are the same
    # target: the sentence above, as the one predicate every "is this the
    # same link" answer outside resolution asks (#395, #393).
    #
    # It exists because three UI sites each wrote their own -- two with
    # `String#compare(case_insensitive: true)`, one with `#downcase`, both
    # Unicode folds -- and a Unicode fold agrees with this one on every
    # ASCII title and calls `École` and `école` one target, which
    # resolution does not. So a working link drew dangling and a dangling
    # one vanished from LINKS OUT, on exactly the titles nobody tested.
    def self.same_target?(a : String, b : String) : Bool
      resolution_key(a) == resolution_key(b)
    end

    # The stable id a virtual note carries: pure function of the
    # resolution key, so any device, any session, derives the same id
    # for the same target with zero coordination and zero storage
    # (ADR-0030's whole mechanism — derivation closes the race that
    # random-mint-plus-sync only narrows).
    def self.derived_stable_id(target : String) : String
      DERIVED_PREFIX + Digest::SHA256.hexdigest(resolution_key(target))[0, 32]
    end

    # Is `stable_id` in the derived namespace (any version)?
    def self.derived?(stable_id : String) : Bool
      stable_id.starts_with?("virtual:")
    end
  end
end
