require "./spec_helper"

# ADR-0044 §4: `burl-mcp` follows the same `settings.json` burl-ui's
# panel would write, found by the same resolution -- and `backend/`
# cannot see `Burl::UI::Settings` (`ui/shard.yml` depends on
# `burl-backend`, not the other way round), so this reads the file for
# itself. `ui/spec/settings_spec.cr` holds this path rule against
# `Burl::UI::Settings.default_path`; this suite holds the reading and
# the tolerance.
private def with_env(**pairs, &)
  saved = pairs.keys.map { |k| {k.to_s, ENV[k.to_s]?} }
  pairs.each { |k, v| v ? (ENV[k.to_s] = v) : ENV.delete(k.to_s) }
  begin
    yield
  ensure
    saved.each { |(name, value)| value ? (ENV[name] = value) : ENV.delete(name) }
  end
end

private def with_temp_path(&)
  path = File.tempname("burl-trace-settings-spec", ".json")
  begin
    yield path
  ensure
    File.delete(path) if File.exists?(path)
  end
end

describe Burl::Trace::Settings do
  it "answers the all-off default when the file does not exist" do
    with_temp_path do |path|
      File.exists?(path).should be_false
      file = Burl::Trace::Settings.read(path)
      file.enabled.should be_false
      file.endpoint.should eq("")
      file.ca_file.should eq("")
    end
  end

  it "reads exactly the three tracing keys, ignoring every other key in the file" do
    with_temp_path do |path|
      File.write(path, %({
        "font_size": 22,
        "theme": "solarized-light",
        "tracing_enabled": true,
        "tracing_endpoint": "http://lenovo-server:4318",
        "tracing_ca_file": "/etc/ssl/observability-ca.crt"
      }))
      file = Burl::Trace::Settings.read(path)
      file.enabled.should be_true
      file.endpoint.should eq("http://lenovo-server:4318")
      file.ca_file.should eq("/etc/ssl/observability-ca.crt")
    end
  end

  it "loads an old settings.json holding none of the three keys, and yields the defaults" do
    with_temp_path do |path|
      File.write(path, %({"font_size":18}))
      file = Burl::Trace::Settings.read(path)
      file.enabled.should be_false
      file.endpoint.should eq("")
      file.ca_file.should eq("")
    end
  end

  it "costs the setting, not the process, on a syntactically corrupt file" do
    with_temp_path do |path|
      File.write(path, "not json")
      file = Burl::Trace::Settings.read(path)
      file.enabled.should be_false
      file.endpoint.should eq("")
      file.ca_file.should eq("")
    end
  end

  it "costs the setting, not the process, when the file is valid JSON but not an object" do
    with_temp_path do |path|
      File.write(path, %([1, 2, 3]))
      file = Burl::Trace::Settings.read(path)
      file.enabled.should be_false
    end

    with_temp_path do |path|
      File.write(path, %("just a string"))
      Burl::Trace::Settings.read(path).enabled.should be_false
    end
  end

  it "costs the setting, not the process, when a key holds the wrong JSON type" do
    with_temp_path do |path|
      File.write(path, %({"tracing_enabled": "yes", "tracing_endpoint": 4318}))
      file = Burl::Trace::Settings.read(path)
      file.enabled.should be_false
      file.endpoint.should eq("")
    end
  end

  it "expands a leading ~ in tracing_ca_file, the same as Burl::UI::Settings" do
    with_temp_path do |path|
      File.write(path, %({"tracing_ca_file": "~/certs/ca.pem"}))
      Burl::Trace::Settings.read(path).ca_file.should eq(File.join(Path.home.to_s, "certs", "ca.pem"))
    end
  end

  it "BURL_UI_SETTINGS overrides the default path" do
    with_temp_path do |path|
      with_env(BURL_UI_SETTINGS: path) do
        Burl::Trace::Settings.default_path.should eq(path)
      end
    end
  end

  it "falls back to Burl::Paths.config_dir/settings.json when BURL_UI_SETTINGS is unset" do
    with_env(BURL_UI_SETTINGS: nil, XDG_CONFIG_HOME: "/tmp/burl-trace-settings-spec-xdg") do
      Burl::Trace::Settings.default_path.should eq("/tmp/burl-trace-settings-spec-xdg/burl/settings.json")
    end
  end

  it "is structurally a reader: nothing on the module can write settings.json" do
    # Not "unused" -- absent. `burl-mcp` cannot rewrite the person's
    # preferences by a future author's mistake if the capability to do
    # so does not exist on this module at all (ADR-0044 §4's "reach, not
    # authorship" argument, restated for a file).
    methods = {{ Burl::Trace::Settings.class.methods.map(&.name.stringify) }}
    methods.each do |name|
      name.should_not match(/write|save|set|persist/)
    end
  end
end
