module Burl
  # A burl version as `--version` prints it, ordered so a running server
  # can tell whether another installed build is newer than itself
  # (MCPSELFUPGRADE, plan 284).
  #
  # Semver order: `1.82.2 < 1.83.0-rc1 < 1.83.0`. A pre-release sorts
  # before its release, and build metadata after `+` is ignored, so two
  # builds that differ only in sha are equal, and equal is never a swap.
  #
  # **A dev build is never a swap target and never swaps** (burl-coordinator,
  # 2026-12-10). `dev` is what an unpackaged `crystal build` prints, and
  # `1.83.0-dev` is master between releases. A dev build can carry a format
  # no release writes yet, and handing a real notebook to one migrates it
  # one way: on 2026-11-18 a master build moved burl.burl from v33 to v34 and
  # left every installed burl unable to write it (CLAUDE.md). So
  # `.newer?` is false whenever either side is a dev build or does not
  # parse.
  struct BuildVersion
    include Comparable(BuildVersion)

    getter major : Int32
    getter minor : Int32
    getter patch : Int32
    # The dot-separated identifiers after `-`, empty for a release.
    getter pre : Array(String)

    def initialize(@major, @minor, @patch, @pre = [] of String)
    end

    PATTERN = /\A(\d+)\.(\d+)\.(\d+)(?:-([0-9A-Za-z.-]+))?(?:\+[0-9A-Za-z.-]+)?\z/

    # Nil for anything that is not `MAJOR.MINOR.PATCH[-PRE][+BUILD]`,
    # `dev` among them.
    def self.parse(text : String) : BuildVersion?
      return nil unless m = PATTERN.match(text.strip)
      pre = m[4]?.try(&.split('.')) || [] of String
      new(m[1].to_i, m[2].to_i, m[3].to_i, pre)
    rescue ArgumentError
      nil
    end

    # A build of master between releases (`1.83.0-dev`, `1.83.0-dev.4`).
    def dev? : Bool
      @pre.any?(&.starts_with?("dev"))
    end

    # Is `candidate` a build this `running` one may hand its session to?
    # Only strictly newer, only releases and non-dev pre-releases.
    def self.newer?(candidate : String, running : String) : Bool
      c = parse(candidate) || return false
      r = parse(running) || return false
      return false if c.dev? || r.dev?
      c > r
    end

    # Why `.newer?` said no, for the swap span; nil when it said yes.
    def self.refusal(candidate : String, running : String) : String?
      c = parse(candidate)
      r = parse(running)
      return "unparsed_version" unless c && r
      return "dev_build" if c.dev? || r.dev?
      c > r ? nil : "not_newer"
    end

    def <=>(other : BuildVersion) : Int32
      core = {major, minor, patch} <=> {other.major, other.minor, other.patch}
      return core unless core == 0
      # A release sorts after every pre-release of itself.
      return 0 if pre.empty? && other.pre.empty?
      return 1 if pre.empty?
      return -1 if other.pre.empty?
      {pre.size, other.pre.size}.min.times do |i|
        cmp = BuildVersion.compare_identifier(pre[i], other.pre[i])
        return cmp unless cmp == 0
      end
      pre.size <=> other.pre.size
    end

    # Semver's identifier rule: numbers compare numerically and sort before
    # words.
    protected def self.compare_identifier(a : String, b : String) : Int32
      an = a.to_i64?
      bn = b.to_i64?
      if an && bn
        an <=> bn
      elsif an
        -1
      elsif bn
        1
      else
        a <=> b
      end
    end

    # The version a burl binary reports for `--version` (`burl-mcp X`), or
    # nil when it does not answer in `timeout`, exits non-zero, or prints
    # something else. Runs the binary, so a caller caches the answer by
    # path rather than asking on every request.
    def self.of_binary(path : String, timeout : Time::Span = 3.seconds) : String?
      output = IO::Memory.new
      process = Process.new(path, ["--version"], output: output, error: Process::Redirect::Close,
        input: Process::Redirect::Close)
      done = Channel(Process::Status).new(1)
      spawn { done.send(process.wait) }
      status = select
      when s = done.receive
        s
      when timeout(timeout)
        process.terminate rescue nil
        return nil
      end
      return nil unless status.success?
      words = output.to_s.split
      words.size == 2 ? words[1] : nil
    rescue File::Error | IO::Error | RuntimeError
      nil
    end
  end
end
