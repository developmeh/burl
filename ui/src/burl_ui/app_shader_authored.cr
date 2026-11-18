require "./app"
require "./shader_inventory"
require "./shader_trust"

module Burl
  module UI
    # ADR-0024 §3: a shader saved in burl's own editor is *authored*, and
    # keeps the file's trust instead of revoking it. This file is that
    # path's one caller of `ShaderTrust::Store#reauthor!`. It is the
    # edit-commit step of the shader editor (plan 186 slice 10); the
    # editor's Save is the only thing meant to call it.
    #
    # Every other shader write is *received*: `burl_shader_set` over the
    # MCP, a sync, a theme import, an outside `sqlite3`. Those never come
    # here. They reach the app as a changed `shaders` table, and
    # `#refresh_shader_trust_if_changed!` (app_shader_offer.cr) sees a
    # digest the store does not hold and revokes, as it always has.
    class App
      # Writes `source` as shader `name` (creating it when the file has
      # none by that name), then carries the file's trust to the new
      # digest if, and only if, it was trusted just before the write.
      # False when the write was refused; the refusal is said in the
      # footer, the way a refused Bind says it.
      #
      # ## One window, and `after` built rather than read
      #
      # Both digests are taken inside the write's own `BEGIN IMMEDIATE`
      # window, on its connection: the shaders as they stand when the
      # lock is taken (`before`), and those same rows with only this
      # shader swapped in (`after`). Nothing can commit between the two,
      # and `after` cannot hold anything but this edit, because it is
      # built from `before`'s rows and never read back from the file.
      #
      # This was three separate reads and a write, and burl-support's
      # break pass (TR1) found the hole. A peer's `burl_shader_set` that
      # committed just before this write, or just after it and before
      # the second read, landed in `after`, and so was carried into
      # trust with the edit. A peer write after the commit is now the
      # ordinary case `#refresh_shader_trust_if_changed!` revokes: the
      # file's digest is not the `after` the store holds.
      #
      # The digests are over the `shaders` table, the rows
      # `ShaderInventory.inventory` reads, and not over `.by_name`. That
      # is empty while `ShaderFeature::ENABLED` is false, which would
      # make this a no-op before the flip and so untestable until after
      # it. Under `BURL_UI_SHADER_SOURCES`, the developer override whose
      # shaders are a directory and not the file, `before` is not the
      # digest the store was given, so nothing is carried: closed, the
      # safe direction.
      #
      # A source that does not compile is still saved (Paul, REVIEW
      # 1506, question 5). Compiling is not this method's business.
      def commit_authored_shader!(name : String, source : String) : Bool
        before = nil.as(String?)
        after = nil.as(String?)
        @authored_save_seam.try &.call(:before_window)
        begin
          Burl::WriteTransaction.with_busy_timeout(0) do
            Burl::WriteTransaction.open(@db.db) do |conn|
              shaders = Burl::Shaders.new(conn)
              rows = shaders.all.to_h { |shader| {shader.name, shader.source} }
              before = ShaderTrust.digest(ShaderInventory.sources_of(rows))
              shaders.create(name, source) unless shaders.set_source(name, source)
              rows[name] = source
              after = ShaderTrust.digest(ShaderInventory.sources_of(rows))
            end
          end
        rescue ex : Burl::NewerFileRefused | Burl::UnknownSchemaRefused | Burl::HeldElsewhereRefused
          say_refusal!("shader not saved: #{ex.message}")
          return false
        rescue SQLite3::Exception
          say_refusal!("shader not saved: the file is busy")
          return false
        end
        @authored_save_seam.try &.call(:after_commit)
        if @shader_trust.reauthor!(shader_trust_key, before, after)
          begin
            @shader_trust.save(@shader_trust_path)
          rescue ex : File::Error | IO::Error
            # As `#trust_shaders!` does: the trust holds for this
            # session, and the next launch asks again.
            STDERR.puts "burl: could not record shader trust for #{@db.path} (#{ex.message}); " \
                        "it holds for this session only"
          end
        end
        # After the store, so the re-check finds the new digest trusted
        # rather than revoking it.
        refresh_shader_trust_if_changed!
        @tail_autosaver.edited
        true
      end

      # A spec's hook into the two moments a peer's write could land:
      # just before the window opens, and just after it commits. Nil in
      # the app. `shader_authored_spec.cr` commits a peer shader from it
      # and asserts the peer's code ends up untrusted either way.
      @authored_save_seam : Proc(Symbol, Nil)? = nil
    end
  end
end
