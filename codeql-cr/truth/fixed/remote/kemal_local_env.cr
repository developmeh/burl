# Prints the settings file of a stage a program makes: the local is named
# env and is no request.
record StageParams, query : String
record Stage, params : StageParams

ROOT = "/srv/stages"

def deploy : Nil
  env = Stage.new(StageParams.new("live.yml"))
  puts File.read(File.join(ROOT, env.params.query))
end

deploy
