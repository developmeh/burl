require "yaml"

module Muta
  # A config that cannot be used as written. Raised at load, before any
  # build runs, so a typo is a refusal rather than a silent default.
  class ConfigError < Exception; end

  # What the release gate reads (`muta-cr ratchet`). `release_files` are
  # the paths a release may change after its measurement, each a regex
  # matched against the whole path. `unmeasured_marker` is the line a
  # release's notes carry when it ships unmeasured, with `{box}` and
  # `{sha}` where the run's box and the measured commit go.
  record GateConfig, release_files : Array(Regex), unmeasured_marker : String

  # Which source files of a root a mutation run mutates. muta-cr reads
  # this from the config; the slice that finds sites (5-2) applies it.
  struct Population
    enum From
      # The files the root's spec binary links, as the compiler reports
      # them. A glob over `src/` also takes in files no spec loads, whose
      # mutants can only survive.
      Linked
      # The files `globs` matches, relative to the root.
      Globs
    end

    getter from : From
    getter globs : Array(String)
    getter exclude : Array(String)

    def initialize(@from : From = From::Linked,
                   @globs = [] of String,
                   @exclude = [] of String)
    end

    # Whether `rel` (relative to the root) survives `exclude`.
    def keeps?(rel : String) : Bool
      exclude.none? { |pattern| File.match?(pattern, rel) }
    end
  end

  # One source root: a directory with its own sources, its own specs and
  # the toolchain that builds them. muta-cr never imports a root's code;
  # it only runs `crystal` and `kcov` against these paths.
  struct Root
    getter name : String
    # Relative to the project, as the config names it ("." for a project
    # whose only root is itself).
    getter dir : String
    # Where the root's files are, absolute.
    getter root : String
    getter src_dir : String
    getter spec_dir : String
    # Which files under `spec_dir` are spec files, by basename.
    getter spec_pattern : String
    # Every command muta-cr runs for this root is this prefix plus the
    # command, so the caller decides how `crystal` and `kcov` are reached
    # (a dev shell, a container, or nothing at all).
    getter toolchain : Array(String)
    getter link_flags : Array(String)
    # A command `muta-cr run` runs once in the root, inside the toolchain,
    # before the first build. Empty means none.
    getter prepare : Array(String)
    # Whether a mutant first runs the spec file named after its source. A
    # root whose whole suite is quick turns this off: every mutant then
    # goes straight to the suite, and a source no spec file is named after
    # is judged like any other.
    getter? affine : Bool
    getter population : Population
    # A fixed spec list, for callers that name their specs rather than
    # have muta-cr find them. Empty means "every spec file under spec_dir".
    getter spec_files : Array(String)
    getter switch_env : String

    def initialize(@root : String, @src_dir : String = "src",
                   @spec_files : Array(String) = [] of String,
                   @switch_env : String = "MUTA_ACTIVE",
                   *,
                   name : String? = nil,
                   dir : String? = nil,
                   @spec_dir : String = "spec",
                   @spec_pattern : String = "*_spec.cr",
                   @toolchain : Array(String) = [] of String,
                   @link_flags : Array(String) = [] of String,
                   @prepare : Array(String) = [] of String,
                   @affine : Bool = true,
                   @population : Population = Population.new)
      @name = name || File.basename(@root)
      @dir = dir || "."
    end

    def src_path : String
      File.join(root, src_dir)
    end

    def spec_path : String
      File.join(root, spec_dir)
    end

    def path(rel : String) : String
      File.join(root, rel)
    end

    # The same root with its files found somewhere else. A nix build
    # unpacks a root at a path of its own, and the map it writes must
    # still name files the way the project does.
    def at(new_root : String) : Root
      copy = self
      copy.root_path = File.expand_path(new_root)
      copy
    end

    # The same root with no toolchain prefix: `crystal` and `kcov` are
    # taken from PATH. For a caller already inside the toolchain.
    def bare : Root
      copy = self
      copy.toolchain_words = [] of String
      copy
    end

    protected def root_path=(@root : String)
    end

    protected def toolchain_words=(@toolchain : Array(String))
    end

    def command(argv : Array(String)) : Array(String)
      toolchain + argv
    end

    # Spec files under spec_dir matching spec_pattern, relative to the
    # root, in byte order. Symlinks are followed, because `crystal spec`
    # follows them. Byte order, so two machines with different locales
    # write the same entry.
    def discover_specs : Array(String)
      return spec_files.dup unless spec_files.empty?
      Dir.glob(File.join(spec_path, "**", spec_pattern), follow_symlinks: true)
        .select { |f| File.file?(f) }
        .map { |f| Path[f].relative_to(root).to_s }
        .sort!
    end
  end

  # A Crystal project as muta-cr sees it: its roots and the settings that
  # are the project's rather than any one root's. Built from a YAML file
  # (`Project.load`); see README.md for the shape.
  class Project
    getter dir : String
    getter roots : Array(Root)
    # Compile-time flags that decide which macro branches a build
    # compiles: `set` are true, `unset` are false. A mutant in a branch
    # the build never compiles can only survive.
    getter macro_flags_set : Array(String)
    getter macro_flags_unset : Array(String)
    # Paths the runner writes into the tree itself, so a clean-tree
    # check ignores them. Globs, relative to the project.
    getter runner_paths : Array(String)
    # Compiler cache directories a run must not share. `~` is expanded.
    getter refuse_cache_dirs : Array(String)
    getter survivors_header : String?
    # The command run when a long run stops, with its reason appended.
    getter notify : Array(String)?
    # A command that prints the directory holding one `<root>.tsv`
    # coverage map per root. Without one, `muta-cr map` builds a map.
    getter map_command : Array(String)?
    getter gate : GateConfig?

    def initialize(@dir : String, @roots : Array(Root),
                   @macro_flags_set = [] of String,
                   @macro_flags_unset = [] of String,
                   @runner_paths = [] of String,
                   @refuse_cache_dirs = [] of String,
                   @survivors_header : String? = nil,
                   @notify : Array(String)? = nil,
                   @map_command : Array(String)? = nil,
                   @gate : GateConfig? = nil)
      @dir = File.expand_path(@dir)
    end

    def self.load(path : String) : Project
      parse(File.read(path), File.dirname(File.expand_path(path)), path)
    rescue ex : File::NotFoundError
      raise ConfigError.new("#{path}: no such file")
    end

    # The nearest `muta-cr.yml` in `from` or a directory above it.
    def self.find_config(from : String = Dir.current) : String?
      dir = File.expand_path(from)
      loop do
        candidate = File.join(dir, "muta-cr.yml")
        return candidate if File.file?(candidate)
        parent = File.dirname(dir)
        return nil if parent == dir
        dir = parent
      end
    end

    def root(name : String) : Root
      roots.find { |r| r.name == name } ||
        raise ConfigError.new("no root named #{name.inspect} (roots: #{root_names})")
    end

    # The root a source file belongs to, and the file relative to the
    # project. `path` is absolute or relative to `from`. A path under no
    # root's source directory is refused: it never falls to a default
    # root.
    def root_for(path : String, from : String = Dir.current) : {Root, String}
      rel = relative(path, from)
      owner = roots
        .select { |r| r.dir == "." || rel.starts_with?(r.dir + "/") }
        .max_by? { |r| r.dir == "." ? 0 : r.dir.size }
      raise ConfigError.new("#{rel} is under no root (roots: #{root_names})") unless owner
      src = owner.dir == "." ? owner.src_dir : File.join(owner.dir, owner.src_dir)
      unless rel.starts_with?(src + "/")
        raise ConfigError.new("#{rel} is not under #{owner.name}'s source directory (#{src})")
      end
      {owner, rel}
    end

    # `path` relative to the project, refused when it is outside it.
    def relative(path : String, from : String = Dir.current) : String
      abs = File.expand_path(path, from)
      rel = Path[abs].relative_to(dir).to_s
      raise ConfigError.new("#{path} is outside the project (#{dir})") if rel.starts_with?("..")
      rel
    end

    private def root_names : String
      roots.map(&.name).join(", ")
    end

    # ------------------------------------------------------------------
    # Parsing. Every mapping is checked against the keys it may hold, so
    # a misspelled key is an error, never a setting quietly left at its
    # default.
    # ------------------------------------------------------------------

    PROJECT_KEYS    = %w(version roots macro_flags runner_paths refuse_cache_dirs survivors_header notify coverage gate)
    GATE_KEYS       = %w(release_files unmeasured_marker)
    ROOT_KEYS       = %w(name dir src spec spec_pattern toolchain link_flags prepare affine population)
    POPULATION_KEYS = %w(from globs exclude)
    MACRO_KEYS      = %w(set unset)
    COVERAGE_KEYS   = %w(map_command)

    def self.parse(yaml : String, dir : String, source : String = "config") : Project
      doc = YAML.parse(yaml)
      top = mapping(doc, source, PROJECT_KEYS)

      version = top["version"]?.try(&.as_i?)
      raise ConfigError.new("#{source}: `version: 1` is required") unless version == 1

      roots_any = top["roots"]?.try(&.as_a?)
      raise ConfigError.new("#{source}: `roots` must be a list of at least one root") if roots_any.nil? || roots_any.empty?
      project_dir = File.expand_path(dir)
      roots = roots_any.map_with_index { |r, i| parse_root(r, "#{source}: roots[#{i}]", project_dir) }

      names = roots.map(&.name)
      if dup = names.find { |n| names.count(n) > 1 }
        raise ConfigError.new("#{source}: two roots are named #{dup.inspect}")
      end
      dirs = roots.map(&.dir)
      if dup = dirs.find { |d| dirs.count(d) > 1 }
        raise ConfigError.new("#{source}: two roots share the directory #{dup.inspect}")
      end

      macro_set = [] of String
      macro_unset = [] of String
      if m = top["macro_flags"]?
        mf = mapping(m, "#{source}: macro_flags", MACRO_KEYS)
        macro_set = strings(mf["set"]?, "#{source}: macro_flags.set")
        macro_unset = strings(mf["unset"]?, "#{source}: macro_flags.unset")
        if both = macro_set.find { |f| macro_unset.includes?(f) }
          raise ConfigError.new("#{source}: macro flag #{both.inspect} is both set and unset")
        end
      end

      map_command = nil
      if c = top["coverage"]?
        cov = mapping(c, "#{source}: coverage", COVERAGE_KEYS)
        map_command = command(cov["map_command"]?, "#{source}: coverage.map_command", project_dir)
      end

      Project.new(
        project_dir, roots,
        macro_flags_set: macro_set,
        macro_flags_unset: macro_unset,
        runner_paths: strings(top["runner_paths"]?, "#{source}: runner_paths"),
        refuse_cache_dirs: strings(top["refuse_cache_dirs"]?, "#{source}: refuse_cache_dirs")
          .map { |p| p.starts_with?("~/") ? File.join(Path.home.to_s, p[2..]) : p },
        survivors_header: optional_string(top["survivors_header"]?, "#{source}: survivors_header"),
        notify: command(top["notify"]?, "#{source}: notify", project_dir),
        map_command: map_command,
        gate: parse_gate(top["gate"]?, "#{source}: gate"),
      )
    end

    private def self.parse_root(any : YAML::Any, where : String, project_dir : String) : Root
      r = mapping(any, where, ROOT_KEYS)
      name = required_string(r["name"]?, "#{where}.name")
      unless name.matches?(/\A[A-Za-z0-9_.-]+\z/)
        raise ConfigError.new("#{where}.name: #{name.inspect} may hold only letters, digits, `.`, `_` and `-`")
      end
      dir = Path[required_string(r["dir"]?, "#{where}.dir")].normalize.to_s
      dir = dir.chomp("/")
      if dir.starts_with?("/") || dir.starts_with?("..")
        raise ConfigError.new("#{where}.dir: #{dir.inspect} must be inside the project")
      end

      population = Population.new
      if p = r["population"]?
        pm = mapping(p, "#{where}.population", POPULATION_KEYS)
        from = case pm["from"]?.try(&.as_s?)
               when nil, "linked" then Population::From::Linked
               when "globs"       then Population::From::Globs
               else
                 raise ConfigError.new("#{where}.population.from: must be `linked` or `globs`")
               end
        globs = strings(pm["globs"]?, "#{where}.population.globs")
        if from.globs? && globs.empty?
          raise ConfigError.new("#{where}.population: `from: globs` needs `globs`")
        end
        if from.linked? && !globs.empty?
          raise ConfigError.new("#{where}.population: `globs` is read only with `from: globs`")
        end
        population = Population.new(from, globs, strings(pm["exclude"]?, "#{where}.population.exclude"))
      end

      Root.new(
        File.expand_path(dir, project_dir),
        optional_string(r["src"]?, "#{where}.src") || "src",
        name: name,
        dir: dir,
        spec_dir: optional_string(r["spec"]?, "#{where}.spec") || "spec",
        spec_pattern: optional_string(r["spec_pattern"]?, "#{where}.spec_pattern") || "*_spec.cr",
        toolchain: command(r["toolchain"]?, "#{where}.toolchain", project_dir, allow_empty: true) || [] of String,
        link_flags: strings(r["link_flags"]?, "#{where}.link_flags"),
        prepare: command(r["prepare"]?, "#{where}.prepare", project_dir, allow_empty: true) || [] of String,
        affine: optional_bool(r["affine"]?, "#{where}.affine", true),
        population: population,
      )
    end

    private def self.mapping(any : YAML::Any, where : String, keys : Array(String)) : Hash(String, YAML::Any)
      h = any.as_h? || raise ConfigError.new("#{where}: must be a mapping")
      out = {} of String => YAML::Any
      h.each do |k, v|
        key = k.as_s? || raise ConfigError.new("#{where}: keys must be strings")
        unless keys.includes?(key)
          raise ConfigError.new("#{where}: unknown key #{key.inspect} (known: #{keys.join(", ")})")
        end
        out[key] = v
      end
      out
    end

    private def self.strings(any : YAML::Any?, where : String) : Array(String)
      return [] of String if any.nil? || any.raw.nil?
      list = any.as_a? || raise ConfigError.new("#{where}: must be a list of strings")
      list.map { |e| e.as_s? || raise ConfigError.new("#{where}: must be a list of strings") }
    end

    private def self.optional_string(any : YAML::Any?, where : String) : String?
      return nil if any.nil? || any.raw.nil?
      any.as_s? || raise ConfigError.new("#{where}: must be a string")
    end

    private def self.optional_bool(any : YAML::Any?, where : String, default : Bool) : Bool
      return default if any.nil?
      value = any.as_bool?
      raise ConfigError.new("#{where}: must be true or false") if value.nil?
      value
    end

    private def self.required_string(any : YAML::Any?, where : String) : String
      s = optional_string(any, where)
      raise ConfigError.new("#{where}: is required") if s.nil? || s.empty?
      s
    end

    # A command as a list of words. `{project}` in any word becomes the
    # project's absolute directory, so a command names the project
    # wherever it is run from.
    private def self.command(any : YAML::Any?, where : String, project_dir : String,
                             allow_empty : Bool = false) : Array(String)?
      return nil if any.nil? || any.raw.nil?
      words = strings(any, where)
      raise ConfigError.new("#{where}: must not be empty") if words.empty? && !allow_empty
      words.map(&.gsub("{project}", project_dir))
    end

    private def self.parse_gate(any : YAML::Any?, where : String) : GateConfig?
      return nil if any.nil? || any.raw.nil?
      g = mapping(any, where, GATE_KEYS)
      files = strings(g["release_files"]?, "#{where}.release_files").map do |re|
        Regex.new("\\A(?:#{re})\\z")
      rescue ex : ArgumentError
        raise ConfigError.new("#{where}.release_files: #{re.inspect} is not a regex: #{ex.message}")
      end
      raise ConfigError.new("#{where}.release_files: is required") if files.empty?
      marker = required_string(g["unmeasured_marker"]?, "#{where}.unmeasured_marker")
      unless marker.includes?("{box}") && marker.includes?("{sha}") && marker.index(':').try { |i| i < marker.index!("{") }
        raise ConfigError.new("#{where}.unmeasured_marker: must start with a `Label:` and hold {box} and {sha}")
      end
      GateConfig.new(files, marker)
    end
  end
end
