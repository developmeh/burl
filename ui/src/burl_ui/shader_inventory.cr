require "burl-backend/burl"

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
    # ## What #121 wires up
    #
    # `.sources` and nothing else. The shape of the answer — an array of
    # the GLSL source strings, in any order, one per distinct shader the
    # file carries — is fixed by what the digest needs (see
    # `ShaderTrust.digest`) and is not expected to change. `TABLE` and
    # `SOURCE_COLUMN` below are this file's *guess* at schema v7's
    # spelling, made from ADR-0023 §1 rather than from the migration,
    # which does not exist on this branch. #121 owns correcting them, and
    # the guard in `#table_present?` is what makes a wrong guess a
    # no-shaders answer rather than an exception on every file open.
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
      # Schema v7's shader table, as ADR-0023 §1 describes it. A guess
      # until #121 lands; see the module comment.
      TABLE         = "shaders"
      SOURCE_COLUMN = "source"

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
      # Each regular file in the directory is one shader source. The file
      # *names* mean nothing and are not part of the digest — the sources
      # come back sorted by their own contents, exactly as the database
      # path sorts them, so that a set reached one way and the same set
      # reached the other hash identically. A directory rather than a delimited
      # string in the variable itself because GLSL contains newlines,
      # semicolons and colons, so every obvious delimiter is a character
      # a real shader has in it.
      #
      # It fabricates *executable content*, which sounds alarming and is
      # not: nothing on this branch executes a shader at all, and once
      # #122 does, sources reached this way go through the identical
      # digest-and-trust path as sources from the file. The variable can
      # outlive #121 as a test hook or be deleted with it; either is
      # fine, and this comment is the whole of what a reader needs to
      # decide.
      ENV_VAR = "BURL_UI_SHADER_SOURCES"

      # Every distinct GLSL source `db` would run, or an empty array for
      # a file that carries none.
      #
      # Sorted, so that two readers of the same file agree byte for byte
      # on what they hand the digest. The sort is here rather than in
      # `ShaderTrust.digest` because this is the method that knows the
      # order is arbitrary — a `SELECT` with no `ORDER BY` is entitled to
      # any order it likes, and SQLite has changed its mind about that
      # across versions for exactly this kind of query.
      def self.sources(db : Burl::Database) : Array(String)
        if dir = ENV[ENV_VAR]?.presence
          return from_directory(dir)
        end
        from_database(db)
      end

      private def self.from_directory(dir : String) : Array(String)
        return [] of String unless Dir.exists?(dir)
        Dir.children(dir).compact_map do |name|
          path = File.join(dir, name)
          File.file?(path) ? File.read(path) : nil
        end.sort!
      rescue ex : File::Error | IO::Error
        STDERR.puts "burl: could not read #{ENV_VAR}=#{dir} (#{ex.message}); shader icons stay off"
        [] of String
      end

      private def self.from_database(db : Burl::Database) : Array(String)
        return [] of String unless table_present?(db)
        db.db.query_all("SELECT #{SOURCE_COLUMN} FROM #{TABLE}", as: String).sort!
      rescue ex : Exception
        # A `shaders` table whose shape this build does not understand is
        # a *build* mismatch — a `.burl` written by a newer burl, or this
        # file's guess at the column name being wrong — and not anything
        # the person who opened the file did. It is reported on stderr
        # (`shaders.cr`'s "a display preference, and a typo in it should
        # not stop someone opening their notes" precedent) and answered
        # as "no shaders", which is the fail-closed direction.
        STDERR.puts "burl: could not read the #{TABLE} table (#{ex.message}); shader icons stay off"
        [] of String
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
