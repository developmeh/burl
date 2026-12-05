require "json"
require "digest/sha256"
require "db"

module Burl
  # What a fork's decoration does when the fork comes home (plan 1857
  # FORKDECOR). Pure: it reads three states and answers with the writes
  # to make at home and the words for the import preview; `Import` reads
  # the rows and applies the writes.
  #
  # ## The rulings
  #
  # Paul, on the fork decoration review (plan 1857, 2026-12-05):
  #
  # - item 1 A: a shader changed at home and in the fork keeps both.
  #   Home's stays under its name, and the fork's comes in as
  #   `<name>-fork`. A binding the fork made to its copy follows it there.
  # - item 2 A: a region bound differently on both sides keeps the newer
  #   binding, as a file setting does (`FileSettings.merge`).
  # - item 5 A: the base is kept in home's file settings, not a table.
  #
  # And, as for a note (ADR-0016 section 6): an edit beats a removal, on
  # either side.
  #
  # ## The base
  #
  # A fork keeps home's times when it copies decoration (`Fork`), so the
  # times alone cannot say which side changed a shader. Home records, when
  # it writes the fork, a fingerprint of each shader's source and the
  # shader on each region: `.base_json`, stored as the copy-local setting
  # `decor_base.<copy_id>` (`FileSettings::DECOR_BASE_PREFIX`). After an
  # Apply it is advanced to the fork's state, as `consumed_root` is.
  #
  # A drain with no base -- a copy home did not stamp, or a fork written
  # before FORKDECOR -- treats every difference as changed on both sides:
  # a shader that differs is kept twice, which loses nothing.
  module DecorDrain
    record Shader, name : String, source : String, created_at : String, updated_at : String
    record Binding, region : String, shader : String, created_at : String, updated_at : String

    # One write at home. `kind` is `:set_source`, `:create`, `:delete_shader`,
    # `:bind` or `:unbind`; `key` is the shader's name or the region;
    # `value` is the source or the bound shader's name.
    record Write, kind : Symbol, key : String, value : String?, created_at : String?, updated_at : String?

    # The writes, and one row of words per change for the preview.
    record Plan, writes : Array(Write), rows : Array(String)

    # The base: each shader's fingerprint by name, each region's shader.
    record Base, shaders : Hash(String, String), bindings : Hash(String, String) do
      def self.parse(json : String?) : Base?
        return nil unless json
        any = JSON.parse(json)
        shaders = any["shaders"]?.try(&.as_h.transform_values(&.as_s)) || {} of String => String
        bindings = any["bindings"]?.try(&.as_h.transform_values(&.as_s)) || {} of String => String
        new(shaders, bindings)
      rescue JSON::ParseException | TypeCastError
        nil
      end
    end

    # Every shader and binding in `session`'s `schema`, with their times:
    # what a fork copies, what home fingerprints, and what a drain reads
    # off each side.
    def self.shaders_on(session : DB::Database | DB::Connection, schema : String = "main") : Array(Shader)
      session.query_all("SELECT name, source, created_at, updated_at FROM #{schema}.shaders ORDER BY name",
        as: {String, String, String, String}).map { |r| Shader.new(*r) }
    end

    def self.bindings_on(session : DB::Database | DB::Connection, schema : String = "main") : Array(Binding)
      session.query_all("SELECT region, shader, created_at, updated_at FROM #{schema}.bindings ORDER BY region",
        as: {String, String, String, String}).map { |r| Binding.new(*r) }
    end

    def self.fingerprint(source : String) : String
      Digest::SHA256.hexdigest(source)
    end

    def self.base_json(shaders : Array(Shader), bindings : Array(Binding)) : String
      JSON.build do |json|
        json.object do
          json.field "shaders" do
            json.object { shaders.sort_by(&.name).each { |s| json.field s.name, fingerprint(s.source) } }
          end
          json.field "bindings" do
            json.object { bindings.sort_by(&.region).each { |b| json.field b.region, b.shader } }
          end
        end
      end
    end

    def self.plan(base : Base?, mine_shaders : Array(Shader), theirs_shaders : Array(Shader),
                  mine_bindings : Array(Binding), theirs_bindings : Array(Binding)) : Plan
      writes = [] of Write
      rows = [] of String
      renamed = plan_shaders(base, mine_shaders, theirs_shaders, writes, rows)
      plan_bindings(base, mine_bindings, theirs_bindings, renamed, writes, rows)
      Plan.new(writes, rows)
    end

    # The shaders' half of `.plan`: appends to `writes` and `rows`, and
    # answers each shader kept twice with the name the fork's copy took.
    private def self.plan_shaders(base : Base?, mine_shaders : Array(Shader), theirs_shaders : Array(Shader),
                                  writes : Array(Write), rows : Array(String)) : Hash(String, String)
      mine_s = mine_shaders.index_by(&.name)
      theirs_s = theirs_shaders.index_by(&.name)
      base_s = base.try(&.shaders) || {} of String => String
      taken = mine_s.keys.to_set
      renamed = {} of String => String
      (base_s.keys + mine_s.keys + theirs_s.keys).uniq.sort!.each do |name|
        was = base_s[name]?
        mine = mine_s[name]?
        theirs = theirs_s[name]?
        mine_fp = mine.try { |s| fingerprint(s.source) }
        theirs_fp = theirs.try { |s| fingerprint(s.source) }
        next if theirs_fp == was || theirs_fp == mine_fp
        if mine_fp == was && base
          if theirs.nil?
            writes << Write.new(:delete_shader, name, nil, nil, nil)
            rows << "#{name} removed"
          elsif mine.nil?
            writes << Write.new(:create, name, theirs.source, theirs.created_at, theirs.updated_at)
            rows << "#{name} added"
          else
            writes << Write.new(:set_source, name, theirs.source, mine.created_at, theirs.updated_at)
            rows << "#{name} changed"
          end
        elsif theirs.nil?
          next # home edited what the fork removed: the edit stays
        elsif mine.nil?
          writes << Write.new(:create, name, theirs.source, theirs.created_at, theirs.updated_at)
          rows << "#{name} added"
        else
          copy = fork_name(name, taken)
          taken << copy
          renamed[name] = copy
          writes << Write.new(:create, copy, theirs.source, theirs.created_at, theirs.updated_at)
          rows << "#{name} changed here and in the fork: the fork's comes in as #{copy}"
        end
      end
      renamed
    end

    # The bindings' half of `.plan`. A binding the fork changed to one of
    # its shaders that came in under a new name follows it there.
    private def self.plan_bindings(base : Base?, mine_bindings : Array(Binding), theirs_bindings : Array(Binding),
                                   renamed : Hash(String, String), writes : Array(Write), rows : Array(String)) : Nil
      mine_b = mine_bindings.index_by(&.region)
      theirs_b = theirs_bindings.index_by(&.region)
      base_b = base.try(&.bindings) || {} of String => String
      (base_b.keys + mine_b.keys + theirs_b.keys).uniq.sort!.each do |region|
        was = base_b[region]?
        mine = mine_b[region]?
        theirs = theirs_b[region]?
        next if theirs.try(&.shader) == was || theirs.try(&.shader) == mine.try(&.shader)
        to = theirs.try { |b| renamed[b.shader]? || b.shader }
        if mine.try(&.shader) == was && base
          if theirs
            writes << Write.new(:bind, region, to, theirs.created_at, theirs.updated_at)
            rows << "#{region} bound to #{to}"
          else
            writes << Write.new(:unbind, region, nil, nil, nil)
            rows << "#{region} unbound"
          end
        elsif theirs.nil?
          next # home rebound what the fork unbound: the change stays
        elsif mine.nil?
          writes << Write.new(:bind, region, to, theirs.created_at, theirs.updated_at)
          rows << "#{region} bound to #{to}"
        else
          rows << "#{region} bound here and in the fork: the newer stays"
          if newer?(theirs, mine)
            writes << Write.new(:bind, region, to, theirs.created_at, theirs.updated_at)
          end
        end
      end
    end

    # `<name>-fork`, or `-fork-2` and on when home already has that name.
    private def self.fork_name(name : String, taken : Set(String)) : String
      copy = "#{name}-fork"
      n = 1
      while taken.includes?(copy)
        n += 1
        copy = "#{name}-fork-#{n}"
      end
      copy
    end

    # The later `updated_at`, and on equal times the greater shader name,
    # so every copy picks the same binding.
    private def self.newer?(a : Binding, b : Binding) : Bool
      {a.updated_at, a.shader} > {b.updated_at, b.shader}
    end
  end
end
