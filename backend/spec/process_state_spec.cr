require "./spec_helper"
require "../src/burl/phone_engine"

# Every backend spec file runs in one binary, so process-wide state an
# example sets is still set in whichever file runs next. The state captured
# here is what the process held before any example ran.
PROCESS_STATE_VARS = {"HOME", "XDG_CONFIG_HOME", "XDG_CACHE_HOME", "XDG_STATE_HOME", "XDG_DATA_HOME",
                      Burl::Attribution::HOST_ENV_VAR}
PROCESS_STATE_AT_LOAD  = PROCESS_STATE_VARS.map { |var| {var, ENV[var]?} }
PROCESS_WRITER_AT_LOAD = Burl::Attribution.process

# The two examples run in this order (the suite has no random order). The
# first does what the phone does once per process; the second asserts the
# harness put the process back afterwards. Without that, a later file's
# writes are attributed to "SM-S921U" and its HOME is a deleted scratch
# directory: 13 examples in identity_schema_spec and annotations_mcp_spec
# failed that way after serve_read_timeout_spec (RESULTS 2083).
describe "process-wide state an example sets" do
  it "is set by PhoneEngine.open, which the phone calls once per process" do
    with_scratch_path(".app") do |app|
      with_scratch_path do |path|
        Burl::Database.create(path).close
        engine = Burl::PhoneEngine.open(path, "SM-S921U", app)
        begin
          ENV["HOME"].should eq(app)
          ENV[Burl::Attribution::HOST_ENV_VAR].should eq("SM-S921U")
          Burl::Attribution.process.should eq(Burl::Attribution::Writer.new("SM-S921U", "ui", "SM-S921U"))
        ensure
          engine.close
        end
      end
    end
  end

  it "is back as it was when the next example starts" do
    PROCESS_STATE_VARS.map { |var| {var, ENV[var]?} }.should eq(PROCESS_STATE_AT_LOAD)
    Burl::Attribution.process.should eq(PROCESS_WRITER_AT_LOAD)
  end
end

# The device id is read from the config folder once and remembered
# (`DeviceId.current`), so an id first read under an example's own config
# folder outlives the folder. A child process then reads another one: the
# kill specs' parent left its dead child's publish temporary in place.
# One example, and no other has to have run: the check deals a file's
# examples out over several processes.
describe "the device id an example reads under a config folder of its own" do
  it "is forgotten when the harness puts the process back" do
    ENV[Burl::DeviceId::ENV_VAR]?.should be_nil
    Burl::DeviceId.reset!
    scratch = ""
    restoring_process_state do
      with_scratch_path(".config") do |config|
        ENV["XDG_CONFIG_HOME"] = config
        scratch = Burl::DeviceId.current
        File.read(Burl::DeviceId.path).strip.should eq(scratch)
      end
    end
    scratch.should_not eq("")
    Burl::DeviceId.current.should_not eq(scratch)
  end
end
