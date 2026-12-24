# `burl_database_create`, the one tool that names a file which is
# not the served database.
#
# It is a knowing departure from ADR-0015 and the amendment of
# 2026-08-22 states the three properties that keep it a distinction
# rather than a dodge. It MAKES a database and never binds to it:
# nothing here changes which file the other tools act on. The rule
# the tool surface defends is reach, not authorship.
#
# ## Where this came from
#
# Carved out of `mcp/tools.cr` by #518, so `git log` on this file
# starts shallow and says nothing about the code in it. These were
# lines 3928-4083 of that file, in the commit the split was
# made from:
#
#     split=$(git log --diff-filter=A --format=%H \
#              -- backend/src/burl/mcp/tools/databases.cr | tail -1)
#     git log -L 3928,4083:backend/src/burl/mcp/tools.cr "$split^"
#
# **The commit is derived rather than written down.** A sha in a
# comment is a fact about the world, and a rebase expires it
# silently with nothing red: this branch cited one, was rebased
# once before it landed, and the sha it quoted stopped being on
# any branch. Deriving it from the file's own creation commit
# cannot go stale that way.
#
# Per line, `git blame -C -C` on this file reaches those commits
# directly. Plain `blame` credits the split, and `git log --follow`
# is the wrong instrument here -- a split is not a rename, and it
# was already losing 7 of tools.cr's 60 commits before one was made.

module Burl
  module MCP
    class Tools
      # Creating a `.burl` that this server will never open.
      #
      # ## This departs from ADR-0015, on purpose
      #
      # 0015's consequences say it plainly: "`burl-mcp` takes one database
      # path in argv and offers no tool to open another, so the client's
      # config — not any tool call — is where a person decides which
      # `.burl` an assistant can reach." `mcp.cr`'s header says the same
      # thing, and this is the first tool in the table that touches a file
      # other than the one named in argv. Nobody should find that by
      # accident, so: it was asked for knowingly, and the property the
      # rule protects is kept rather than traded away.
      #
      # The property is *reach*, not *authorship*. What 0015 refuses is a
      # tool that changes which database the assistant's other tools act
      # on — because then a client config naming `~/work.burl` would stop
      # being the answer to "what can this assistant read", and a model
      # could walk to any `.burl` on the disk and read it. That is a tool
      # that **opens**. This one creates, and the two are separable:
      # `@notes` and `@db` are bound in `initialize` and nothing here
      # rebinds them, the `Database` this opens is closed before the tool
      # returns, and the result carries no handle, no id and nothing else
      # a later call could name. After this runs, every other tool in the
      # table still acts on exactly the file `burl-mcp` was launched with
      # — and the new file is, from this server's side, write-only: it can
      # be brought into being and never looked at again. An assistant that
      # wants to use it has to ask its owner to point a client at it,
      # which is precisely where 0015 wanted the decision to live.
      #
      # It is also why this tool is **not** in `MUTATING`. That list means
      # "the served database changed, rewrite its lean tail", and this
      # changes nothing about the served database; `.create` does its own
      # `#save` on the file it made.
      #
      # ## What an empty one contains, and why it is empty
      #
      # Empty, deliberately, rather than seeded. `seed_demo` lives in
      # `ui/` and the dependency only runs one way — `ui/` takes
      # `backend/` as a `path:` shard — so a seeded database is not
      # something this side can produce without inverting that. Given the
      # choice is forced, it is also the right one: a database an
      # assistant made on request should contain what the assistant was
      # asked to put in it, and demo notes would be content nobody wrote
      # arriving under the owner's name.
      #
      # "Empty" is not zero rows, and the result says so rather than
      # letting a caller assume a blank file. `.create` applies
      # `schema.sql` (so `PRAGMA user_version` is at `Migrate`'s current
      # version, and every trigger the note tools rely on exists), pins a
      # live Merkle root over the empty forest so `Merkle#consistent?` has
      # an answer from the first instant, and appends ADR-0011's lean tail
      # so the file is a valid polyglot before it returns. Zero *notes*,
      # then, in a file that is already a complete `.burl`.
      private def database_create(args : JSON::Any) : String
        path = arg_s(args, "path")

        # Absolute only. The client cannot see this process's working
        # directory — MCP's stdio transport means the client *launched*
        # it, usually from wherever the client itself happened to start,
        # and nothing in the protocol reports it. A relative path would
        # therefore resolve somewhere neither party can predict, and the
        # failure mode is silent: the tool reports success and a path
        # that, read back by a human, points at a file that is not there.
        # `~` is called out by name because it is the spelling a model
        # reaches for and the one shell habit makes look absolute; no
        # expansion happens here, since guessing whose home directory is
        # meant is the same guess in a different coat.
        unless Path[path].absolute?
          raise ToolFailure.new("path must be absolute, got #{path.inspect} — it is resolved on " \
                                "the machine running burl-mcp, whose working directory the client " \
                                "cannot see. ~ is not expanded; write the full path")
        end

        # The parent has to exist already: this creates a file, not a
        # directory tree. `mkdir -p` semantics would turn one typo into a
        # tree of empty directories on somebody's disk, in a place they
        # never named, with nothing to notice it by — and the recovery
        # from a refusal is one message, while the recovery from a
        # silently manufactured `~/Notse/2026/` is finding it first.
        # Creating directories is also a capability of its own, distinct
        # from the one that was asked for.
        directory = File.dirname(path)
        unless File.directory?(directory)
          raise ToolFailure.new("No directory at #{directory} on the machine running burl-mcp; " \
                                "create it first, or pass a path inside a directory that exists")
        end
        # Any folder (Paul, 2026-12-24). Its links are followed, so the file
        # named in the answer is the one made.
        path = File.join(PathRoots.resolve(directory) || directory, File.basename(path))
        # In any folder, so the name says it is a notebook: a name another
        # program reads, or another database's side file, is not made.
        unless File.basename(path).downcase.ends_with?(".burl")
          raise ToolFailure.new("#{File.basename(path)} does not name a notebook; end the name in .burl")
        end

        # An error, not a soft "it was already there". `.create` refuses
        # to overwrite and this surfaces that refusal as a refusal: the
        # softer form — reporting success on an existing file — is
        # indistinguishable in the result from having created one, so a
        # caller told "ok, 0 notes" about a database that is not empty
        # would be actively misled about somebody's existing notes. The
        # message names the path because the caller may have built it
        # from parts.
        #
        # Checked here as well as inside `.create` so the wording is this
        # tool's; `AlreadyExistsError` is caught below for the race
        # between the two, which is narrow but real with burl and an
        # assistant both running.
        # A link counts as there: one that leads nowhere would be written
        # through.
        raise ToolFailure.new("#{path} already exists; burl-mcp will not overwrite it") if File.info?(path, follow_symlinks: false)

        created =
          begin
            Database.create(path)
          rescue error : Database::AlreadyExistsError
            raise ToolFailure.new("#{path} already exists; burl-mcp will not overwrite it")
          rescue error : Exception
            # Everything else is the filesystem talking: a read-only
            # mount, a full disk, a permission the owner did not grant.
            # None of it is fixable by this process and all of it is
            # something the model should report rather than retry, so the
            # path goes in beside SQLite's own words.
            raise ToolFailure.new("Could not create #{path}: #{error.message}")
          end

        begin
          # Read back off the file just written rather than reported from
          # `Migrate::CURRENT_VERSION`, so the number is evidence the
          # schema really landed rather than a restatement of a constant.
          # It is the one field that tells a caller the file is usable at
          # all — a `.burl` at version 0 is a file with a name, not a
          # database.
          version = created.db.scalar("PRAGMA user_version").as(Int64)
          notes = Notes.count(created.db)

          JSON.build do |json|
            json.object do
              json.field "path", path
              json.field "schema_version", version
              json.field "notes", notes
              json.field "size", File.size(path)
              # The departure above, restated where a model reads it at
              # the moment it matters. Without this a caller that just
              # made a database has every reason to try writing notes
              # into it next, and every note tool would quietly land them
              # in the *other* file — the served one — with a successful
              # result each time.
              json.field "serving", @db.path
              json.field "note", "Created, not opened: burl-mcp keeps serving #{@db.path}. " \
                                 "Every other tool still acts on that database. To use the new " \
                                 "one, point an MCP client at it."
            end
          end
        ensure
          # Closed before returning, which is the mechanical half of
          # "created, not opened": nothing outlives this method holding
          # the new file. It also matters for the file itself — with WAL
          # auto-checkpointing off (ADR-0015), a connection left open is
          # a `-wal` sidecar left beside a `.burl` that is supposed to be
          # complete and portable the moment this returns.
          created.close
        end
      end
    end
  end
end
