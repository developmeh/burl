require "option_parser"
require "../project"
require "./apply"

module Muta
  module Sites
    # `muta-cr sites` and `muta-cr apply`. Exit status, after Muta::CLI's
    # 0 to 4: 5 a file the compiler's parser refuses, 6 a site that does
    # not apply or does not land on its line, 7 a sites file whose ids
    # repeat.
    module CLI
      USAGE = <<-TEXT
          muta-cr sites [--config FILE] [--rev SHA] [--files LIST] [--check-landed] [FILE...]
              Every mutation site in FILEs (and in the files LIST names, one per
              line), as `path:line:OPERATOR:token` under a `#rev <sha>` line.
              --check-landed applies each site and refuses one whose edit is not
              on its own line.
          muta-cr sites --macro-bodies [--config FILE] [--files LIST] [FILE...]
              The `macro` definitions in the files, as `path:first:last` lines.
              No site inside one is listed.
          muta-cr apply [--config FILE] SITE
              The file SITE names, with SITE applied, on stdout.
        TEXT

      def self.sites(argv : Array(String), stdout : IO, stderr : IO) : Int32
        config = nil
        rev = nil
        lists = [] of String
        landed = false
        bodies = false
        files = [] of String
        bad = false
        OptionParser.parse(argv) do |p|
          p.on("--config FILE", "") { |v| config = v }
          p.on("--rev SHA", "") { |v| rev = v }
          p.on("--files LIST", "") { |v| lists << v }
          p.on("--check-landed", "") { landed = true }
          p.on("--macro-bodies", "") { bodies = true }
          p.unknown_args { |args| files.concat(args) }
          p.invalid_option { bad = true }
          p.missing_option { bad = true }
        end
        lists.each { |list| read_list(list, files) }
        if bad || files.empty?
          stderr.puts USAGE
          return 1
        end
        project = load_project(config)
        if bodies
          files.each do |file|
            rel = project.relative(file)
            CodeMask.macro_bodies(File.read(File.join(project.dir, rel)), rel).each do |first, last|
              stdout.puts "#{rel}:#{first}:#{last}"
            end
          end
          return 0
        end
        stamp = rev || head_of(project.dir)
        all, failed = list_all(project, files, landed)

        if dup = all.map(&.to_s).tally.find { |_, n| n > 1 }
          stderr.puts "muta-cr: REFUSING -- the site #{dup[0]} is listed #{dup[1]} times, so one mutant would run for each"
          return 7
        end
        unless failed.empty?
          stderr.puts "muta-cr: REFUSING -- #{failed.size} of #{all.size} sites do not land on their own line:"
          failed.first(20).each { |f| stderr.puts "  #{f}" }
          return 6
        end
        stdout.puts "#rev #{stamp}"
        all.each { |s| stdout.puts s }
        stderr.puts "muta-cr: #{all.size} sites in #{files.size} files, each applied on its own line" if landed
        0
      rescue ex : Unparsable
        stderr.puts "muta-cr: REFUSING -- #{ex.message}"
        5
      end

      def self.apply(argv : Array(String), stdout : IO, stderr : IO) : Int32
        config = nil
        target = nil
        bad = false
        OptionParser.parse(argv) do |p|
          p.on("--config FILE", "") { |v| config = v }
          p.unknown_args { |args| args.size == 1 ? (target = args[0]) : (bad = true) }
          p.invalid_option { bad = true }
          p.missing_option { bad = true }
        end
        text = target
        if bad || text.nil?
          stderr.puts USAGE
          return 1
        end
        site = begin
          Site.parse(text)
        rescue ex : ArgumentError
          raise ConfigError.new(ex.message || text)
        end
        project = load_project(config)
        rel = project.relative(site.path)
        source = File.read(File.join(project.dir, rel))
        stdout << Apply.apply(source, site, flags_of(project))
        0
      rescue ex : NotApplied
        stderr.puts "muta-cr: MUTATE-FAILED #{ex.message}"
        6
      rescue ex : Unparsable
        stderr.puts "muta-cr: REFUSING -- #{ex.message}"
        5
      end

      private def self.read_list(list : String, into : Array(String)) : Nil
        File.each_line(list) { |l| into << l.strip unless l.strip.empty? }
      rescue File::NotFoundError
        raise ConfigError.new("#{list}: no such file")
      end

      # Every site of every file, and, with `landed`, each site whose edit
      # does not apply or does not land on its own line.
      private def self.list_all(project : Project, files : Array(String), landed : Bool) : {Array(Site), Array(String)}
        flags = flags_of(project)
        all = [] of Site
        failed = [] of String
        files.each do |file|
          rel = project.relative(file)
          source = File.read(File.join(project.dir, rel))
          mask = CodeMask.build(source, flags, rel)
          found = Finder.sites(rel, mask)
          all.concat(found)
          found.each { |site| landing(source, mask, site).try { |why| failed << why } } if landed
        end
        {all, failed}
      end

      private def self.landing(source : String, mask : CodeMask, site : Site) : String?
        if why = Apply.not_landed(source, Apply.apply(source, mask, site), site)
          "#{site} #{why}"
        end
      rescue ex : NotApplied
        "#{site} NO-notfound #{ex.message}"
      end

      def self.flags_of(project : Project) : Flags
        Flags.new(project.macro_flags_set, project.macro_flags_unset)
      end

      private def self.load_project(config : String?) : Project
        path = config || Project.find_config ||
               raise ConfigError.new("no --config given and no muta-cr.yml at or above #{Dir.current}")
        Project.load(path)
      end

      # The commit the line numbers describe. A sites file without one
      # cannot be checked against the tree it is run on, so its absence
      # refuses rather than writing an unstamped file.
      private def self.head_of(dir : String) : String
        printed = IO::Memory.new
        status = Process.run("git", ["-C", dir, "rev-parse", "HEAD"], output: printed, error: Process::Redirect::Close)
        sha = printed.to_s.strip
        unless status.success? && sha.matches?(/\A[0-9a-f]{40}\z/)
          raise ConfigError.new("#{dir} is not a git tree with a HEAD; pass --rev SHA")
        end
        sha
      rescue ex : File::NotFoundError | IO::Error
        raise ConfigError.new("git is not on PATH (#{ex.message}); pass --rev SHA")
      end
    end
  end
end
