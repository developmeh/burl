# Prints the settings file of each stage a program holds: the block's
# parameter is named env and is no request.
record StageParams, query : String
record Stage, params : StageParams

ROOT   = "/srv/stages"
STAGES = [Stage.new(StageParams.new("test.yml")), Stage.new(StageParams.new("live.yml"))]

STAGES.each do |env|
  puts File.read(File.join(ROOT, env.params.query))
end
