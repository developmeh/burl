require "../../src/burl/mcp"

# What the specs of `burl_recipe_run` share (note 2955, slice 1).

def wire_tools(notes : Burl::Notes, db : Burl::Database,
               limits : Burl::MCP::RecipeLimits = Burl::MCP::RecipeLimits.new) : Burl::MCP::Tools
  Burl::MCP::Tools.new(notes, db, recipes: true, recipe_limits: limits)
end

def with_wire(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    yield db, notes, wire_tools(notes, db)
  end
end

# The answer of one call, and whether it came back as `isError`.
record WireAnswer, json : JSON::Any, error : Bool do
  def [](key : String) : JSON::Any
    json[key]
  end

  def []?(key : String) : JSON::Any?
    json[key]?
  end

  def status : String
    json["status"].as_s
  end

  def reason : String
    json["failed"]["reason"].as_s
  end
end

def wire_run(tools : Burl::MCP::Tools, recipe : String, preview : Bool = false,
             base : JSON::Any? = nil) : WireAnswer
  args = {"recipe" => JSON::Any.new(recipe), "preview" => JSON::Any.new(preview)}
  args["base"] = base if base
  begin
    WireAnswer.new(JSON.parse(tools.call("burl_recipe_run", JSON::Any.new(args))), false)
  rescue ex : Burl::MCP::Tools::ToolFailure
    WireAnswer.new(JSON.parse(ex.message.not_nil!), true)
  end
end

# A recipe whose header is given and whose steps are `steps`.
def wire_recipe(*steps : String) : String
  "Recipe: r\n" + steps.map { |step| "  #{step}" }.join('\n')
end

# The hash an agent holds for a note, as `burl_note_read` gives it.
def wire_hash(tools : Burl::MCP::Tools, id : Int64) : String
  JSON.parse(tools.call("burl_note_read", JSON.parse(%({"id":#{id}}))))["hash"].as_s
end

def wire_base(tools : Burl::MCP::Tools, *ids : Int64) : JSON::Any
  JSON::Any.new(ids.to_h { |id| {id.to_s, JSON::Any.new(wire_hash(tools, id))} })
end

def wire_body(notes : Burl::Notes, id : Int64) : String
  notes.find(id).not_nil!.body
end

# Nothing left the call: a second connection sees no commit (so an open
# window shows no change and no sync wakes), the file was not saved, and
# nothing new stands beside it.
def leaves_no_trace(db : Burl::Database, &)
  other = Burl::Database.open(db.path)
  begin
    version = other.data_version
    file = File.read(db.path)
    beside = Dir.glob("#{db.path}*").sort
    log = db.db.scalar("SELECT COUNT(*) FROM note_log").as(Int64)
    yield
    other.data_version.should eq(version)
    (File.read(db.path) == file).should be_true
    Dir.glob("#{db.path}*").sort.should eq(beside)
    db.db.scalar("SELECT COUNT(*) FROM note_log").as(Int64).should eq(log)
  ensure
    other.close
  end
end
