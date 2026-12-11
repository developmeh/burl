require "spec"
require "file_utils"
require "../src/muta"

# NOTE: we deliberately do NOT require "../src/muta/aspect" here. That file
# reopens Crystal's Spec matcher structs; pulling it into muta-cr's OWN
# suite would instrument muta-cr's own assertions. The aspect hook is
# tested by running a FIXTURE spec as a subprocess instead.

module SpecSupport
  FIXTURES = File.expand_path("fixtures", __DIR__)

  # Copy a fixture project into a fresh temp dir so integration tests never
  # mutate the committed fixtures. Returns the temp root.
  def self.temp_fixture(name : String) : String
    src = File.join(FIXTURES, name)
    dst = File.join(Dir.tempdir, "muta-fixture-#{name}-#{Random.rand(1_000_000)}")
    FileUtils.rm_rf(dst)
    FileUtils.cp_r(src, dst)
    dst
  end

  # Copy a fixture, run the block with its temp root, always clean up.
  def self.with_fixture(name : String, &)
    root = temp_fixture(name)
    begin
      yield root
    ensure
      FileUtils.rm_rf(root)
    end
  end

  # Are `crystal` and `kcov` on PATH? An integration spec pends itself
  # without them, and the root flake's check fails on any pending
  # example, so in the check this is always true.
  def self.have_toolchain? : Bool
    !!(Process.find_executable("crystal") && Process.find_executable("kcov"))
  end

  # Run a command, capture status/stdout/stderr. `env` is merged onto the
  # current environment (a nil value unsets a var).
  def self.run(cmd : Array(String), chdir : String,
               env : Hash(String, String?)? = nil) : {Int32, String, String}
    o = IO::Memory.new
    e = IO::Memory.new
    st = Process.run(cmd[0], cmd[1..], chdir: chdir, output: o, error: e, env: env)
    {st.exit_code, o.to_s, e.to_s}
  end
end
