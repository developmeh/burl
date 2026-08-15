require "./spec_helper"

# Every example here moves the process's environment, so each one puts it
# back — otherwise the first spec to set `BURL_DEVICE_ID` would silently
# decide the device for every sort key generated afterwards in the suite.
private def with_env(**pairs, &)
  saved = pairs.keys.map { |k| {k.to_s, ENV[k.to_s]?} }
  pairs.each { |k, v| v ? (ENV[k.to_s] = v) : ENV.delete(k.to_s) }
  Burl::DeviceId.reset!
  begin
    yield
  ensure
    saved.each { |(name, value)| value ? (ENV[name] = value) : ENV.delete(name) }
    Burl::DeviceId.reset!
  end
end

private def with_temp_dir(&)
  path = File.tempname("burl-spec-config")
  Dir.mkdir_p(path)
  begin
    yield path
  ensure
    FileUtils.rm_rf(path)
  end
end

describe Burl::DeviceId do
  it "prefers the environment override, which is what makes two devices testable" do
    with_env(BURL_DEVICE_ID: "device-under-test") do
      Burl::DeviceId.current.should eq("device-under-test")
    end
  end

  it "ignores an empty or whitespace override rather than adopting it" do
    with_temp_dir do |config|
      with_env(BURL_DEVICE_ID: "   ", XDG_CONFIG_HOME: config) do
        Burl::DeviceId.current.should match(/\A[0-9a-f]{32}\z/)
      end
    end
  end

  it "creates the id under XDG_CONFIG_HOME on first use and reads it back after" do
    with_temp_dir do |config|
      with_env(BURL_DEVICE_ID: nil, XDG_CONFIG_HOME: config) do
        Burl::DeviceId.path.should eq(File.join(config, "burl", "device_id"))
        created = Burl::DeviceId.current
        created.should match(/\A[0-9a-f]{32}\z/)
        File.exists?(Burl::DeviceId.path).should be_true

        # A second process on the same machine must get the same answer,
        # or `Burl::SortKey`'s tiebreaker would be describing processes
        # rather than devices — burl and `burl-mcp` write to one `.burl`
        # at the same time, so this is the whole reason it lives in the
        # backend rather than in `ui/`.
        Burl::DeviceId.reset!
        Burl::DeviceId.current.should eq(created)
        File.read(Burl::DeviceId.path).strip.should eq(created)
      end
    end
  end

  it "does not refuse to start when the config directory cannot be written" do
    with_temp_dir do |config|
      # A file where the directory should be: `Dir.mkdir_p` cannot make
      # `<config>/burl` because `<config>/burl` is already a regular file.
      File.write(File.join(config, "burl"), "not a directory")
      with_env(BURL_DEVICE_ID: nil, XDG_CONFIG_HOME: config) do
        # An id that cannot be persisted still orders perfectly well; it
        # simply stops converging with this machine's other processes,
        # which is strictly better than failing to open a database.
        Burl::DeviceId.current.should match(/\A[0-9a-f]{32}\z/)
      end
    end
  end
end
