module Burl
  # One decoration stored in the `.burl` (ADR-0024, slice 7 of #250's
  # plan) — the row struct `shader.cr` is to `shaders.cr`, split for the
  # same reason: the shape callers read is a different concern from the
  # queries that produce it.
  #
  # A binding is a pair of names and nothing else. Neither of them means
  # anything to `backend/`, which draws no frame and compiles no GLSL:
  # `region` is a name `ui/src/burl_ui/regions.cr` promises and this half
  # of burl has deliberately no copy of (ADR-0024 §1), and `shader` is a
  # `shaders.name` that may or may not resolve (schema.sql, beside the
  # table). Both facts are the same division `Note#format` and
  # `Shader#source` already keep, where the backend stores a value whose
  # meaning belongs to the renderer.
  struct Binding
    # The region this decoration paints. The primary key of the row.
    #
    # Unvalidated, on purpose: an unknown name is stored and ignored at
    # draw time, so a `.burl` decorated by a newer burl opens on an older
    # one (ADR-0024 §1). See schema.sql for the full argument, and
    # `MCP::Tools#binding_set` for the one half of it a tool can check.
    getter region : String
    # The `shaders.name` that paints it. No foreign key: a binding naming
    # a shader this file does not have is a legal state and draws
    # undecorated, which is what a shader deleted and not yet put back
    # looks like.
    getter shader : String
    getter created_at : String
    getter updated_at : String

    def initialize(@region, @shader, @created_at, @updated_at)
    end

    # Reads one row in `bindings`' own column order (`region, shader,
    # created_at, updated_at`), which is what every `SELECT` and
    # `RETURNING` in `Burl::Bindings` spells out — the same discipline
    # `Shader.from_result_set` keeps against `shaders`.
    def self.from_result_set(rs : DB::ResultSet) : Binding
      region = rs.read(String)
      shader = rs.read(String)
      created_at = rs.read(String)
      updated_at = rs.read(String)
      Binding.new(
        region: region,
        shader: shader,
        created_at: created_at,
        updated_at: updated_at,
      )
    end
  end
end
