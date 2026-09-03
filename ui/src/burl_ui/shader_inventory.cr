require "burl-backend/burl"
require "./shader_feature"

module Burl
  module UI
    # **The one question the shader-trust boundary asks a `.burl`:** what
    # GLSL would this file run if it were allowed to?
    #
    # It is a module of its own, with exactly one public method, because
    # it is a *seam* rather than a feature. ADR-0023 is being built as six
    # separate landable units and this one (#124, the trust boundary) is
    # deliberately landing before the `shaders` table it asks about
    # (#121). So the question has to be askable now and answerable later,
    # and it has to be answerable in exactly one place — a second reader
    # of that table somewhere else in the UI would be a second definition
    # of "what this file would run", and the trust digest would then be
    # computed over one of them while the renderer ran the other.
    #
    # ## What #121 wired up
    #
    # `.by_name` became the real reader — `Burl::Shaders#all` against
    # schema v7, whose spelling this file previously *guessed* at from
    # ADR-0023 §1 (the guess was right, and the guessed `SOURCE_COLUMN`
    # constant is gone with it: the backend owns the column list now, so
    # there is one definition of it rather than two that can drift).
    # `.sources` is derived from `.by_name` and did not change shape,
    # which is what keeps every trust record written before #121 valid.
    #
    # The names are new. The digest does not use them and must not — it
    # is over what would *run* — but the compile cache needs them,
    # because `notes.icon` names a shader and something has to resolve
    # that to source. Reading them here rather than in a second query is
    # the same one-reader rule stated above: two readers would be two
    # definitions of what this file carries, and the digest would then be
    # computed over one while the renderer ran the other.
    #
    # ## Every failure here fails closed
    #
    # An empty array means "this file carries nothing executable", which
    # means there is nothing to offer, nothing to trust, and nothing that
    # can run. That is the safe direction for every way this can go
    # wrong: no table, a table this build does not understand, a query
    # that raises. The cost of being wrong in that direction is that a
    # legitimate file's icons stay text; the cost of being wrong in the
    # other direction is ADR-0023 §5's whole failure mode — a driver
    # reset taking the compositor down — so the asymmetry is not close.
    module ShaderInventory
      # Schema v7's shader table. Named here only so `#table_present?`
      # can ask `sqlite_master` about it before `Burl::Shaders` is
      # pointed at a file that may predate the migration; the columns
      # themselves belong to the backend.
      TABLE = "shaders"

      # A directory of GLSL files that stands in for the `shaders` table.
      #
      # The same testability-override pattern `BURL_UI_SETTINGS`,
      # `BURL_UI_CLOCK`, `BURL_UI_SCRIPT` and `BURL_DEVICE_ID` already
      # use, and here it is not a convenience: without it the offer this
      # ticket adds is **unreachable in a running burl**, because no
      # `.burl` in existence has a `shaders` table yet. A security
      # surface nobody can put on screen is a security surface nobody has
      # tested, and `BURL_UI_SCRIPT` does not help — it dispatches
      # straight into `App#build_actions` and never touches raylib's real
      # keyboard/mouse pipeline, which is exactly where a dismissible
      # offer lives.
      #
      # Each regular file in the directory is one shader source, and its
      # **file name is the shader's name** — what a `notes.icon` would
      # hold, extension included, since nothing strips one. The names are
      # still not part of the digest, which is over what would run; they
      # exist so that the same stand-in that made #124's offer reachable
      # also makes #121's compile path reachable, in a running burl,
      # against a real driver, before any `.burl` in existence carries a
      # shader worth compiling.
      #
      # The sources come back sorted by their own contents, exactly as
      # the database path sorts them, so that a set reached one way and
      # the same set reached the other hash identically. A directory
      # rather than a delimited string in the variable itself because
      # GLSL contains newlines, semicolons and colons, so every obvious
      # delimiter is a character a real shader has in it.
      #
      # It fabricates *executable content*, which sounds alarming and is
      # not: sources reached this way go through the identical
      # digest-and-trust path as sources from the file, so an untrusted
      # session compiles them exactly as often as it compiles a real
      # file's — never.
      ENV_VAR = "BURL_UI_SHADER_SOURCES"

      # Every shader `db` would run, name => GLSL, or an empty map for a
      # file that carries none.
      #
      # The one read of the `shaders` table in the whole UI — see the
      # module comment for why that is a rule and not a coincidence.
      #
      # **Dormant, and this is the first of `ShaderFeature`'s three
      # seams.** The paragraph above — "every failure here fails
      # closed", an empty answer meaning nothing to offer, nothing to
      # trust and nothing that can run — was written about accidents,
      # and the whole of it holds just as well on purpose. So the
      # feature is switched off by making the safe answer the *only*
      # answer, at the one place the question is asked, rather than by
      # a flag at each of the places that would act on it.
      #
      # It is above the `ENV_VAR` branch rather than below it on
      # purpose. `BURL_UI_SHADER_SOURCES` is an *on* switch — it
      # fabricates executable content so that the trust offer is
      # reachable in a running burl before any `.burl` carries a
      # shader — and a dormancy that an environment variable could
      # step around would be no dormancy at all for the one property
      # that matters most: nothing may ask the person at the screen to
      # trust anything.
      #
      # `.inventory` below still answers truthfully, and is still
      # tested, so what dormancy costs is one call rather than a
      # reader.
      def self.by_name(db : Burl::Database) : Hash(String, String)
        return {} of String => String unless ShaderFeature::ENABLED
        inventory(db)
      end

      # What `.by_name` would answer if the feature were on: the real
      # reader, kept whole and kept under spec so that the thing being
      # switched back on later is a thing that still works.
      def self.inventory(db : Burl::Database) : Hash(String, String)
        if dir = ENV[ENV_VAR]?.presence
          return from_directory(dir)
        end
        from_database(db)
      end

      # Every distinct GLSL source `db` would run, or an empty array for
      # a file that carries none. What `ShaderTrust.digest` is taken over.
      def self.sources(db : Burl::Database) : Array(String)
        sources_of(by_name(db))
      end

      # The same answer for a caller that already has the map and does
      # not want a second query for it (`App#refresh_shader_trust!`
      # needs both halves and reads the table once).
      #
      # Sorted, so that two readers of the same file agree byte for byte
      # on what they hand the digest. The sort is here rather than in
      # `ShaderTrust.digest` because this is the module that knows the
      # order is arbitrary — a `SELECT` is entitled to any order it
      # likes, and SQLite has changed its mind about that across versions
      # for exactly this kind of query.
      def self.sources_of(by_name : Hash(String, String)) : Array(String)
        by_name.values.sort!
      end

      private def self.from_directory(dir : String) : Hash(String, String)
        found = {} of String => String
        return found unless Dir.exists?(dir)
        Dir.children(dir).sort!.each do |name|
          path = File.join(dir, name)
          found[name] = File.read(path) if File.file?(path)
        end
        found
      rescue ex : File::Error | IO::Error
        STDERR.puts "burl: could not read #{ENV_VAR}=#{dir} (#{ex.message}); shader icons stay off"
        {} of String => String
      end

      private def self.from_database(db : Burl::Database) : Hash(String, String)
        found = {} of String => String
        return found unless table_present?(db)
        Burl::Shaders.new(db.db).all.each { |shader| found[shader.name] = shader.source }
        found
      rescue ex : Exception
        # A `shaders` table whose shape this build does not understand is
        # a *build* mismatch — a `.burl` written by a newer burl — and
        # not anything the person who opened the file did. It is reported
        # on stderr (`shaders.cr`'s "a display preference, and a typo in
        # it should not stop someone opening their notes" precedent) and
        # answered as "no shaders", which is the fail-closed direction.
        STDERR.puts "burl: could not read the #{TABLE} table (#{ex.message}); shader icons stay off"
        {} of String => String
      end

      # Whether this database has a `shaders` table at all.
      #
      # Asked of `sqlite_master` rather than by running the `SELECT` and
      # catching: a missing table is the *normal* case for every `.burl`
      # in existence right now, and normal cases should not be exceptions
      # — crystal-db would otherwise raise once per database open for the
      # entire life of this branch.
      private def self.table_present?(db : Burl::Database) : Bool
        !db.db.query_one?(
          "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ?",
          TABLE, as: Int32).nil?
      rescue ex : Exception
        STDERR.puts "burl: could not inspect the schema for a #{TABLE} table (#{ex.message}); shader icons stay off"
        false
      end
    end
  end
end
