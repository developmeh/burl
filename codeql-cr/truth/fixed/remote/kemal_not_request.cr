require "http/server"

# Five lines that read like Kemal's request and are not: each reads fixed
# text the program made itself.
#
# The first lines are a stand-in for Kemal, so that this file compiles with
# the standard library alone. They are not Kemal's code.
class ParamsStandIn
  def query : Hash(String, String)
    {} of String => String
  end

  # What the program stored itself.
  def stored : Hash(String, String)
    {"name" => "index.html"}
  end
end

class HTTP::Server::Context
  def params : ParamsStandIn
    ParamsStandIn.new
  end

  def defaults : ParamsStandIn
    ParamsStandIn.new
  end
end

record StageParams, query : String
record Stage, params : StageParams

def get(path : String, &block : HTTP::Server::Context -> _) : Nil
end

def ws(path : String, &block : Stage, HTTP::Server::Context -> _) : Nil
end

def deploy(stage)
  File.read(File.join(ROOT, stage.params.query))
end

ROOT   = "/srv/site/pages"
STAGES = [Stage.new(StageParams.new("test.yml")), Stage.new(StageParams.new("live.yml"))]

get "/stored" do |env|
  File.read(File.join(ROOT, env.params.stored["name"]))
end

get "/defaults" do |env|
  File.read(File.join(ROOT, env.defaults.query["name"]))
end

get "/stages" do |env|
  STAGES.map do |env|
    File.read(File.join(ROOT, env.params.query))
  end.join
end

ws "/stage" do |first, env|
  File.read(File.join(ROOT, first.params.query))
end

deploy(STAGES[0])
