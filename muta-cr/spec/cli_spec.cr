require "./spec_helper"

private def cli(args : Array(String)) : {Int32, String, String}
  stdout = IO::Memory.new
  stderr = IO::Memory.new
  status = Muta::CLI.run(args, stdout, stderr)
  {status, stdout.to_s, stderr.to_s}
end

private def with_config(&)
  SpecSupport.with_fixture("calc") do |root|
    config = File.join(root, "muta-cr.yml")
    File.write(config, "version: 1\nroots:\n  - {name: calc, dir: ., spec_pattern: \"*_suite.cr\"}\n")
    yield root, config
  end
end

describe Muta::CLI do
  it "prints the usage and exits 1 on no command or a bad one" do
    cli([] of String)[0].should eq(1)
    status, _, err = cli(["mutate"])
    status.should eq(1)
    err.should contain("muta-cr coverage [--config FILE] [--map DIR] FILE:LINE")
    cli(["coverage", "--config"])[0].should eq(1)
    cli(["map", "--root", "calc"])[0].should eq(1)
  end

  it "exits 2 on a question it cannot ask: a file under no root, or not FILE:LINE" do
    with_config do |root, config|
      status, _, err = cli(["coverage", "--config", config, "--map", root, File.join(root, "spec/calc_suite.cr:3")])
      status.should eq(2)
      err.should contain("spec/calc_suite.cr is not under calc's source directory (src)")

      status, _, err = cli(["coverage", "--config", config, "--map", root, "src/calc.cr"])
      status.should eq(2)
      err.should contain("expected FILE:LINE")
    end
  end

  it "exits 3 when there is no map, and 2 when the config has no way to get one" do
    with_config do |root, config|
      status, _, err = cli(["coverage", "--config", config, "--map", root, File.join(root, "src/calc.cr:6")])
      status.should eq(3)
      err.should contain("calc.tsv: no such map")

      status, _, err = cli(["coverage", "--config", config, File.join(root, "src/calc.cr:6")])
      status.should eq(2)
      err.should contain("no coverage.map_command")
    end
  end

  it "exits 2 on a root the config does not name" do
    with_config do |root, config|
      status, _, err = cli(["map", "--config", config, "--root", "ui", "--out", root])
      status.should eq(2)
      err.should contain(%(no root named "ui" (roots: calc)))
    end
  end
end
