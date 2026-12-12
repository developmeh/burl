require "option_parser"
require "./project"
require "./coverage"
require "./sites/cli"
require "./gate"
require "./runner"

module Muta
  # The `muta-cr` command. Exit status: 0 answered, 1 usage, 2 a config
  # or a question that cannot be answered, 3 a map that does not describe
  # the tree, 4 a map build that refused.
  module CLI
    USAGE = <<-TEXT
      Usage:
        muta-cr coverage [--config FILE] [--map DIR] FILE:LINE
            Which spec files reach a source line, from the coverage map.
        muta-cr map --root NAME --out DIR [--config FILE] [--binary PATH]
                    [--root-dir DIR] [--bare] [--jobs N] [--work DIR]
            Build one root's coverage map with kcov, into DIR/NAME.tsv.
      #{Sites::CLI::USAGE}

      #{Gate::CLI::USAGE}

      #{Runner::CLI::USAGE}

      The config is FILE, or else the nearest muta-cr.yml at or above the
      current directory.
      TEXT

    def self.run(argv : Array(String), stdout : IO = STDOUT, stderr : IO = STDERR) : Int32
      command = argv.first?
      rest = argv[1..]? || [] of String
      case command
      when "coverage"  then coverage(rest, stdout, stderr)
      when "map"       then map(rest, stdout, stderr)
      when "sites"     then Sites::CLI.sites(rest, stdout, stderr)
      when "apply"     then Sites::CLI.apply(rest, stdout, stderr)
      when "survivors" then Gate::CLI.survivors(rest, stdout, stderr)
      when "chain"     then Gate::CLI.chain(rest, stdout, stderr)
      when "ratchet"   then Gate::CLI.ratchet(rest, stdout, stderr)
      when "parity"    then Gate::CLI.parity(rest, stdout, stderr)
      when "run"       then Runner::CLI.run(rest, stdout, stderr)
      when "-h", "--help", "help"
        stdout.puts USAGE
        0
      else
        stderr.puts USAGE
        1
      end
    rescue ex : ConfigError
      stderr.puts "muta-cr: #{ex.message}"
      2
    rescue ex : Coverage::StaleMapError
      stderr.puts "muta-cr: #{ex.message}"
      3
    rescue ex : Coverage::BuildError
      stderr.puts "muta-cr: REFUSING -- #{ex.message}"
      4
    end

    def self.coverage(argv : Array(String), stdout : IO, stderr : IO) : Int32
      config = nil
      map_dir = nil
      target = nil
      bad = false
      OptionParser.parse(argv) do |p|
        p.on("--config FILE", "") { |v| config = v }
        p.on("--map DIR", "") { |v| map_dir = v }
        p.unknown_args { |args| target = args.first? if args.size == 1 }
        p.invalid_option { bad = true }
        p.missing_option { bad = true }
      end
      spec = target
      if bad || spec.nil?
        stderr.puts USAGE
        return 1
      end
      m = spec.match(/\A(.+):(\d+)\z/)
      raise ConfigError.new("#{spec}: expected FILE:LINE") unless m
      cfg = config
      project = load_project(cfg)
      root, rel = project.root_for(m[1])
      given = map_dir
      dir = given || map_from_command(project, stderr)
      map_file = File.join(dir, "#{root.name}.tsv")
      raise Coverage::StaleMapError.new("#{map_file}: no such map") unless File.file?(map_file)
      map = Coverage::Map.read(map_file)
      stdout << Coverage.answer(root, map, rel, m[2].to_i, File.join(project.dir, rel))
      0
    end

    def self.map(argv : Array(String), stdout : IO, stderr : IO) : Int32
      config = nil
      name = nil
      out_dir = nil
      binary = nil
      root_dir = nil
      work = nil
      bare = false
      jobs = 1
      bad = false
      OptionParser.parse(argv) do |p|
        p.on("--config FILE", "") { |v| config = v }
        p.on("--root NAME", "") { |v| name = v }
        p.on("--out DIR", "") { |v| out_dir = v }
        p.on("--binary PATH", "") { |v| binary = File.expand_path(v) }
        p.on("--root-dir DIR", "") { |v| root_dir = v }
        p.on("--work DIR", "") { |v| work = v }
        p.on("--bare", "") { bare = true }
        p.on("--jobs N", "") { |v| jobs = v.to_i? || 0 }
        p.unknown_args { |args| bad = true unless args.empty? }
        p.invalid_option { bad = true }
        p.missing_option { bad = true }
      end
      root_name = name
      dest = out_dir
      if bad || root_name.nil? || dest.nil? || jobs < 1
        stderr.puts USAGE
        return 1
      end
      cfg = config
      project = load_project(cfg)
      root = project.root(root_name)
      if rd = root_dir
        root = root.at(rd)
      end
      root = root.bare if bare
      unless Dir.exists?(root.root)
        raise ConfigError.new("#{root.name}'s directory #{root.root} does not exist")
      end

      requested = work
      owned = requested.nil?
      work_dir = requested || File.tempname("muta-cr-map-#{root.name}")
      Dir.mkdir_p(work_dir)
      begin
        map = Coverage::Builder.new(root, File.expand_path(work_dir), jobs, binary.as(String?), stderr).build
        Dir.mkdir_p(dest)
        path = File.join(dest, "#{root.name}.tsv")
        File.open(path, "w") { |f| map.write(f) }
        stdout.puts "#{path}: #{map.examples} examples in #{map.spec_files} files, " \
                    "#{map.failed} failed, #{map.lines.hit_count} source lines reached"
      ensure
        FileUtils.rm_rf(work_dir) if owned
      end
      0
    end

    private def self.load_project(config : String?) : Project
      path = config || Project.find_config ||
             raise ConfigError.new("no --config given and no muta-cr.yml at or above #{Dir.current}")
      Project.load(path)
    end

    # The project's map command prints the map directory as its last line.
    private def self.map_from_command(project : Project, stderr : IO) : String
      cmd = project.map_command ||
            raise ConfigError.new("the config has no coverage.map_command; pass --map DIR, or build one with `muta-cr map`")
      printed = IO::Memory.new
      status = Process.run(cmd[0], cmd[1..], chdir: project.dir, output: printed, error: stderr)
      unless status.success?
        raise Coverage::StaleMapError.new("the map command failed (exit #{status.exit_code}): #{cmd.join(" ")}")
      end
      dir = printed.to_s.lines.map(&.strip).reject(&.empty?).last?
      raise Coverage::StaleMapError.new("the map command printed no directory: #{cmd.join(" ")}") unless dir
      dir
    end
  end
end
