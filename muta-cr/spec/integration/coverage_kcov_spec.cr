require "../spec_helper"

# Integration: the whole coverage path with the real `crystal` and
# `kcov`, through the CLI a contributor runs. A two-root project is built
# from the calc and macro fixtures: `muta-cr map` builds each root's map,
# and `muta-cr coverage FILE:LINE` answers from it.

# A code line holding `needle`. A mutation site is a code line, and the
# macro fixture's header comment holds `a + b` too.
private def line_of(src : String, needle : String) : Int32
  src.lines.index! { |l| !l.lstrip.starts_with?("#") && l.includes?(needle) } + 1
end

private def cli(args : Array(String)) : {Int32, String, String}
  stdout = IO::Memory.new
  stderr = IO::Memory.new
  status = Muta::CLI.run(args, stdout, stderr)
  {status, stdout.to_s, stderr.to_s}
end

# The project: calc/ and macro/ as two roots, and the config naming them.
# The calc root reaches its toolchain through a prefix that logs every
# command and the compiler cache it was given, then runs it.
private def with_two_root_project(&)
  SpecSupport.with_fixture("calc") do |calc|
    SpecSupport.with_fixture("macro") do |macro_root|
      project = File.join(Dir.tempdir, "muta-project-#{Random.rand(1_000_000)}")
      begin
        Dir.mkdir_p(project)
        FileUtils.mv(calc, File.join(project, "calc"))
        FileUtils.mv(macro_root, File.join(project, "macro"))
        log = File.join(project, "toolchain.log")
        File.write(File.join(project, "muta-cr.yml"), <<-YAML)
          version: 1
          roots:
            - name: calc
              dir: calc
              spec_pattern: "*_suite.cr"
              toolchain: [sh, -c, 'echo "cache=$CRYSTAL_CACHE_DIR $*" >> {project}/toolchain.log; exec "$@"', toolchain]
            - name: macro
              dir: macro
              spec_pattern: "*_suite.cr"
          YAML
        yield project, log
      ensure
        FileUtils.rm_rf(project)
      end
    end
  end
end

describe "muta-cr coverage (integration, real crystal and kcov)" do
  it "builds each root's map and answers covered, uncovered and UNKNOWN by line" do
    pending! "crystal or kcov is not on PATH" unless SpecSupport.have_toolchain?

    with_two_root_project do |project, log|
      config = File.join(project, "muta-cr.yml")
      maps = File.join(project, "maps")
      %w(calc macro).each do |root|
        status, out, err = cli(["map", "--config", config, "--root", root, "--out", maps])
        fail "map #{root} exited #{status}:\n#{err}" unless status == 0
        out.should contain("#{root}.tsv: ")
      end

      calc_src = File.read(File.join(project, "calc/src/calc.cr"))
      macro_src = File.read(File.join(project, "macro/src/macro_sample.cr"))

      # `combine`'s body runs under calc_suite.cr.
      status, out, _ = cli(["coverage", "--config", config, "--map", maps,
                            File.join(project, "calc/src/calc.cr:#{line_of(calc_src, "a + b")}")])
      status.should eq(0)
      out.should contain("is covered by 1 spec file:\n  calc/spec/calc_suite.cr\n")

      # Nothing calls `scale`, so the compiler drops it and kcov has no
      # entry for its body. It is not in a macro, so it is uncovered.
      status, out, _ = cli(["coverage", "--config", config, "--map", maps,
                            File.join(project, "calc/src/calc.cr:#{line_of(calc_src, "x * 2")}")])
      status.should eq(0)
      out.should contain("is uncovered: no calc spec runs it.")

      # The generated `add` ran, and kcov credits it to the call site.
      status, out, _ = cli(["coverage", "--config", config, "--map", maps,
                            File.join(project, "macro/src/macro_sample.cr:#{line_of(macro_src, "make_adder(add)")}")])
      status.should eq(0)
      out.should contain("is covered by 1 spec file:\n  macro/spec/macro_suite.cr\n")

      # The macro body itself has no entry: UNKNOWN, and the full suite.
      status, out, _ = cli(["coverage", "--config", config, "--map", maps,
                            File.join(project, "macro/src/macro_sample.cr:#{line_of(macro_src, "a + b")}")])
      status.should eq(0)
      out.should contain("is UNKNOWN: it is inside a macro definition")
      out.should contain("The full macro suite applies (macro/spec).")

      # The calc root's commands went through its prefix, with a compiler
      # cache of the builder's own; the macro root has no prefix.
      logged = File.read(log)
      logged.should contain(" crystal build --link-flags -no-pie ")
      logged.should contain(" kcov --cobertura-only ")
      logged.should_not contain("macro")
      caches = logged.lines.map { |l| l.split(' ', 2).first }.uniq
      caches.size.should eq(1)
      caches.first.should end_with("/crystal-cache")
      caches.first.should_not eq("cache=#{ENV["CRYSTAL_CACHE_DIR"]?}")

      # An edit after the map was built is refused, not answered from
      # old line numbers.
      File.write(File.join(project, "calc/src/calc.cr"), "\n" + calc_src)
      status, _, err = cli(["coverage", "--config", config, "--map", maps,
                            File.join(project, "calc/src/calc.cr:1")])
      status.should eq(3)
      err.should contain("has changed since the calc map was built")
    end
  end
end
