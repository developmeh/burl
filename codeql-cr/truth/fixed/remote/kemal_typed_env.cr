# Prints the settings file of a stage a program holds: the parameter is
# named env, and its type says it is no request.
record StageParams, url : String
record Stage, params : StageParams

ROOT = "/srv/stages"

def deploy(env : Stage) : Nil
  puts File.read(File.join(ROOT, env.params.url))
end

deploy(Stage.new(StageParams.new("live.yml")))
