require "../runner/runner_helper"

# Integration: runs the real `crystal`. A stub took `--location file:line`
# where the compiler does not (`crystal spec` reads any argument that ends
# in `.cr:<line>` as a file), and each run of single examples died before
# its first one (2026-12-28).
describe "Muta::Runner::Toolchain#spec (integration)" do
  it "runs only the examples at the lines it is given, of the whole suite or of one file" do
    pending! "crystal is not on PATH" unless Process.find_executable("crystal")

    dir = RunnerSupport.tmp("lines")
    begin
      Dir.mkdir_p(File.join(dir, "spec/deep"))
      # `helper` is defined in one file and used in the other, so the
      # suite compiles only as a whole.
      a = File.join(dir, "spec/a_spec.cr")
      b = File.join(dir, "spec/deep/b_spec.cr")
      File.write(a, %(require "spec"\ndef helper; 1; end\nit "a three" { helper.should eq(1) }\nit "a four" { helper.should eq(2) }\nit "a five" { }\n))
      File.write(b, %(require "spec"\nit "b two" { helper.should eq(1) }\nit "b three" { helper.should eq(2) }\n))
      env = {} of String => String
      ENV.each { |name, value| env[name] = value }
      env["CRYSTAL_CACHE_DIR"] = File.join(dir, "cache")
      tc = Muta::Runner::Toolchain.new(Muta::Root.new(dir), env)
      s = Muta::Runner::Supervised.new(Muta::Runner::Limits.new(mem_max_mb: 0_i64))
      ran = ->(target : String?, only : Array(String)) do
        into = File.join(dir, "run")
        rc = tc.spec(target, into, s, only)
        {rc, Muta::Runner::Outcome.ids(into).map(&.split('.').last).sort!}
      end

      ran.call(nil, [] of String).should eq({1, ["a five", "a four", "a three", "b three", "b two"]})
      ran.call(nil, ["#{b}:2"]).should eq({0, ["b two"]})
      ran.call(nil, ["#{a}:3", "#{a}:5", "#{b}:2"]).should eq({0, ["a five", "a three", "b two"]})
      ran.call(nil, ["#{b}:3"]).should eq({1, ["b three"]})
      ran.call("spec/a_spec.cr", ["#{a}:3"]).should eq({0, ["a three"]})
      ran.call("spec/a_spec.cr", ["#{a}:3", "#{a}:5"]).should eq({0, ["a five", "a three"]})
    ensure
      FileUtils.rm_rf(dir)
    end
  end
end
