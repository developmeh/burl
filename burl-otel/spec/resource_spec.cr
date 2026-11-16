require "./spec_helper"

# The environment is passed in rather than exported, so that these
# examples do not change the world their neighbours run in -- `crystal
# spec` is one process, and a spec that sets `OTEL_SERVICE_NAME` for
# real sets it for everything after it.
private def resource(
  environment : Hash(String, String) = {} of String => String,
  service_name : String = "burl-ui",
  service_version : String = "1.45.2",
  instance_id : String = "fixed-instance",
  host_name : String = "laptop-a",
  host_id : String = "device-a",
) : Burl::OTel::Resource
  Burl::OTel::Resource.new(service_name, service_version, instance_id, env: environment, host_name: host_name, host_id: host_id)
end

describe Burl::OTel::Resource do
  it "carries the eight attributes ADR-0044 §6 requires" do
    subject = resource

    subject["service.name"].should eq("burl-ui")
    subject["service.version"].should eq("1.45.2")
    subject["service.instance.id"].should eq("fixed-instance")
    subject["host.name"].should eq("laptop-a")
    subject["host.id"].should eq("device-a")
    subject["telemetry.sdk.name"].should eq("burl-otel")
    subject["telemetry.sdk.language"].should eq("crystal")
    subject["telemetry.sdk.version"].should eq(Burl::OTel::VERSION)
    subject.attributes.size.should eq(8)
  end

  it "names the machine it was given, not one it looked up" do
    # Plan 1307: the values come from the caller, so this shard never
    # reaches for the hostname or the device id itself.
    subject = resource(host_name: "laptop-b", host_id: "device-b")

    subject["host.name"].should eq("laptop-b")
    subject["host.id"].should eq("device-b")
  end

  it "mints a distinct instance id per resource" do
    # "which run" is the question #563 could not answer, so two
    # resources built in the same second must not share an answer.
    first = Burl::OTel::Resource.new("burl-ui", "1.0.0", host_name: "laptop-a", host_id: "device-a")
    second = Burl::OTel::Resource.new("burl-ui", "1.0.0", host_name: "laptop-a", host_id: "device-a")

    first["service.instance.id"].should_not eq(second["service.instance.id"])
  end

  describe "precedence" do
    it "lets OTEL_RESOURCE_ATTRIBUTES beat the compiled-in argument" do
      subject = resource({"OTEL_RESOURCE_ATTRIBUTES" => "service.name=from-attrs"})

      subject.service_name.should eq("from-attrs")
    end

    it "lets OTEL_RESOURCE_ATTRIBUTES beat the machine's name and device id" do
      subject = resource({"OTEL_RESOURCE_ATTRIBUTES" => "host.name=x,host.id=y"})

      subject["host.name"].should eq("x")
      subject["host.id"].should eq("y")
    end

    it "lets OTEL_SERVICE_NAME beat service.name in OTEL_RESOURCE_ATTRIBUTES" do
      # The spec's ordering, and the one a reader would guess backwards:
      # the general-looking variable wins over the specific-looking one.
      # ADR-0044 §6.
      subject = resource({
        "OTEL_SERVICE_NAME"        => "from-service-name",
        "OTEL_RESOURCE_ATTRIBUTES" => "service.name=from-attrs,deployment.environment=lan",
      })

      subject.service_name.should eq("from-service-name")
      subject["deployment.environment"].should eq("lan")
    end

    it "ignores an empty OTEL_SERVICE_NAME rather than blanking the name" do
      # An exported-but-empty variable is a shell accident, and a
      # service with no name is unfindable in a trace backend.
      subject = resource({
        "OTEL_SERVICE_NAME"        => "",
        "OTEL_RESOURCE_ATTRIBUTES" => "service.name=from-attrs",
      })

      subject.service_name.should eq("from-attrs")
    end
  end

  describe "OTEL_RESOURCE_ATTRIBUTES parsing" do
    it "reads comma-separated pairs and trims the whitespace around them" do
      subject = resource({"OTEL_RESOURCE_ATTRIBUTES" => " host.arch = x86_64 , burl.role=desktop "})

      subject["host.arch"].should eq("x86_64")
      subject["burl.role"].should eq("desktop")
    end

    it "percent-decodes values, which is the W3C Baggage shape the spec names" do
      subject = resource({"OTEL_RESOURCE_ATTRIBUTES" => "burl.note=a%20b%2Cc"})

      subject["burl.note"].should eq("a b,c")
    end

    it "keeps every value a String, because the variable has no type syntax" do
      # `page_count=512` is five characters. Guessing otherwise would
      # mean an attribute changing type whenever a value looked numeric.
      subject = resource({"OTEL_RESOURCE_ATTRIBUTES" => "burl.count=512"})

      subject["burl.count"].should be_a(String)
    end

    it "skips a malformed entry rather than raising" do
      # This is a variable a person exports in a shell profile, and a
      # typo in it must not be the reason burl fails to start.
      subject = resource({"OTEL_RESOURCE_ATTRIBUTES" => "no-equals-here,,=novalue,good=yes"})

      subject["good"].should eq("yes")
      subject["no-equals-here"]?.should be_nil
      subject[""]?.should be_nil
    end

    it "accepts an empty value" do
      subject = resource({"OTEL_RESOURCE_ATTRIBUTES" => "burl.tag="})

      subject["burl.tag"].should eq("")
    end
  end
end
