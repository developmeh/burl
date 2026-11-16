require "./spec_helper"

# Plan 1307, SPANID: `Burl::Trace.resource` is the one resource burl-ui,
# burl-mcp and the CLI export with, so this is where the machine's name
# and device id are checked against what attribution and pins use.
#
# Every example here moves the process's environment, so each one puts it
# back. `BURL_HOSTNAME` and `BURL_DEVICE_ID` stand in for a real machine,
# and a value left set would rename the machine for every later example.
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

describe "Burl::Trace.resource" do
  it "names the machine as attribution does, and the device by its id" do
    with_env(BURL_HOSTNAME: "laptop-a", BURL_DEVICE_ID: "device-a", OTEL_RESOURCE_ATTRIBUTES: nil, OTEL_SERVICE_NAME: nil) do
      resource = Burl::Trace.resource("burl-mcp", "1.2.3")

      resource["host.name"].should eq("laptop-a")
      resource["host.name"].should eq(Burl::Attribution.host)
      resource["host.id"].should eq("device-a")
      resource["host.id"].should eq(Burl::DeviceId.current)
      resource.service_name.should eq("burl-mcp")
    end
  end

  it "tells two machines apart" do
    # The reason the fields exist: one collector, two laptops.
    first = with_env(BURL_HOSTNAME: "laptop-a", BURL_DEVICE_ID: "device-a") do
      Burl::Trace.resource("burl-ui", "1.2.3")
    end
    second = with_env(BURL_HOSTNAME: "laptop-b", BURL_DEVICE_ID: "device-b") do
      Burl::Trace.resource("burl-ui", "1.2.3")
    end

    first["host.name"].should_not eq(second["host.name"])
    first["host.id"].should_not eq(second["host.id"])
  end

  it "lets OTEL_RESOURCE_ATTRIBUTES override both" do
    with_env(
      BURL_HOSTNAME: "laptop-a",
      BURL_DEVICE_ID: "device-a",
      OTEL_RESOURCE_ATTRIBUTES: "host.name=x,host.id=y",
    ) do
      resource = Burl::Trace.resource("burl-backend", "1.2.3")

      resource["host.name"].should eq("x")
      resource["host.id"].should eq("y")
    end
  end
end
