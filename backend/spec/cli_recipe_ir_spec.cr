require "./spec_helper"
require "../src/burl/cli"

# `burl-backend recipes ir PATH NOTE [--plan] [--text]` (REVIEW 3150):
# the IR of a recipe, read only.

private record IrRun, status : Int32, stdout : String, stderr : String

private def ir_cli(argv : Array(String)) : IrRun
  stdout, stderr = IO::Memory.new, IO::Memory.new
  status = Burl::CLI.run(["recipes", "ir"] + argv, stdout, stderr)
  IrRun.new(status, stdout.to_s, stderr.to_s)
end

private OFFICE_RECIPE = <<-RECIPE
  Recipe: File the office tasks
    Tasks of [[Inbox]] with project "office" as t
    File t
    Count t as n
    Add text "Filed {n}" to [[Log]]
    Tasks of [[Office]] as now
  RECIPE

private FILE_VERB = <<-VERB
  Verb: File {x: task}
    Doc: Moves one task to Office.
    x: the task
    Move x to [[Office]]

  Verb: File {xs: tasks}
    Doc: The first task, then the rest.
    xs: the tasks
    Decompose xs as x and others
    File x
    File others

  Verb: File {xs: no tasks}
    Doc: Nothing left.
    xs: the empty list
  VERB

private record Office, path : String, recipe : String, verb : String, fence : String, plain : String, broken : String

private def office_notebook(&)
  with_scratch_path do |path|
    db = Burl::Database.create(path)
    notes = Burl::Notes.new(db.db)
    notes.create(nil, "Inbox", body: "Call the plumber +office\nBuy stamps +office\nRead a book +fun", format: "todotxt")
    notes.create(nil, "Office", format: "todotxt")
    notes.create(nil, "Log", body: "# Log", format: "markdown")
    verb = notes.create(nil, "file", body: FILE_VERB, format: "recipe")
    recipe = notes.create(nil, "File the office tasks", body: OFFICE_RECIPE, format: "recipe")
    fence = notes.create(nil, "Fence", body: "text\n\n```recipe\nArchive [[Inbox]]\n```", format: "markdown")
    plain = notes.create(nil, "Plain", body: "words", format: "markdown")
    broken = notes.create(nil, "Broken", body: "Recipe: r\n  Frobnicate [[Inbox]]", format: "recipe")
    db.save
    db.close
    yield Office.new(path, recipe.id.to_s, verb.id.to_s, fence.id.to_s, plain.id.to_s, broken.id.to_s)
  end
end

private def nodes(steps : JSON::Any) : Array({Int32, String})
  steps.as_a.map { |step| {step["line"].as_i, step["node"].as_s} }
end

describe "burl-backend recipes ir" do
  it "writes what the parser read, and leaves the file as it was" do
    office_notebook do |book|
      before = File.read(book.path)
      run = ir_cli([book.path, book.recipe])
      {run.status, run.stderr}.should eq({0, ""})
      ir = JSON.parse(run.stdout)
      {ir["ir"].as_i, ir["form"].as_s, ir["note"]["title"].as_s}.should eq({1, "parsed", "File the office tasks"})
      first = ir["blocks"][0]["lines"][0]["step"]
      first["tokens"].as_a.map(&.["text"].as_s).should eq(["Tasks", "of", "[[Inbox]]", "with", "project", "office"])
      first["names"].as_a.map(&.["text"].as_s).should eq(["t"])
      File.read(book.path).should eq(before)
    end
  end

  it "writes the plan, with each note's title beside its id" do
    office_notebook do |book|
      before = File.read(book.path)
      run = ir_cli([book.path, book.recipe, "--plan"])
      {run.status, run.stderr}.should eq({0, ""})
      ir = JSON.parse(run.stdout)
      ir["form"].as_s.should eq("resolved")
      steps = ir["steps"]
      nodes(steps).should eq([{2, "read"}, {3, "list"}, {4, "read"}, {5, "write"}, {6, "deferred"}])
      steps[0]["slots"].as_h.values.compact_map { |slot| slot["note"]?.try(&.["title"].as_s) }.should eq(["Inbox"])
      steps[0]["pattern"].as_s.should eq("Tasks of {x} with project {p}")
      steps[3]["pattern"].as_s.should eq("Add text {t} to {n}")
      steps[0]["binds"]["t"]["items"].as_a.map(&.["text"].as_s).should eq(["Call the plumber +office", "Buy stamps +office"])
      list = steps[1]
      list["verb"]["title"].as_s.should eq("file")
      list["items"].as_i.should eq(2)
      list["passes"].as_a.map(&.["item"].as_s).should eq(["Call the plumber +office", "Buy stamps +office"])
      call = list["passes"][0]["steps"][1]
      call["node"].as_s.should eq("call")
      move = call["steps"][0]
      move["node"].as_s.should eq("write")
      move["changes"].as_a.map { |c| {c["note"]["title"].as_s, c["added"].as_a.map(&.as_s), c["removed"].as_a.map(&.as_s)} }
        .should eq([{"Inbox", [] of String, ["Call the plumber +office"]}, {"Office", ["Call the plumber +office"], [] of String}])
      steps[4]["waits_on"].as_i.should eq(3)
      File.read(book.path).should eq(before)
    end
  end

  it "writes both forms as text" do
    office_notebook do |book|
      parsed = ir_cli([book.path, book.recipe, "--text"])
      parsed.stdout.should contain(%(  2  Tasks of <[[Inbox]]> with project <"office">  -> t\n))
      planned = ir_cli([book.path, book.recipe, "--plan", "--text"])
      {planned.status, planned.stderr}.should eq({0, ""})
      planned.stdout.should eq(<<-TEXT + "\n")
        2  tasks.of [[Inbox]] with project "office"    reads 2 tasks -> t
        3  File t    2 tasks, note "file"
             Call the plumber +office
               Inbox: - Call the plumber +office
               Office: + Call the plumber +office
             Buy stamps +office
               Inbox: - Buy stamps +office
               Office: + Buy stamps +office
        4  count.tasks t    reads "2" -> n
        5  text.add_note "Filed {n}" to [[Log]]    Log: + Filed 2
        6  tasks.of [[Office]]    known once line 3 has run -> now
        TEXT
    end
  end

  it "reads a fence's steps, and has no plan for them" do
    office_notebook do |book|
      parsed = ir_cli([book.path, book.fence])
      parsed.status.should eq(0)
      JSON.parse(parsed.stdout)["blocks"][0]["kind"].as_s.should eq("fence")
      planned = ir_cli([book.path, book.fence, "--plan"])
      planned.status.should_not eq(0)
      planned.stdout.should eq("")
      planned.stderr.should contain("--plan needs a recipe note")
    end
  end

  it "says why there is no IR or no plan, and writes nothing to stdout" do
    office_notebook do |book|
      { {book.plain, [] of String, "note #{book.plain} is not a recipe, and has no ```recipe fence\n"},
       {book.verb, ["--plan"], "A verb note runs when a recipe calls it."},
       {book.broken, ["--plan"], "has 1 problem, so it has no plan"},
      }.each do |note, flags, said|
        run = ir_cli([book.path, note] + flags)
        run.status.should_not eq(0)
        run.stdout.should eq("")
        run.stderr.should contain(said)
      end
      ir_cli([book.path, book.broken]).status.should eq(0)
      ir_cli([book.path]).status.should_not eq(0)
      ir_cli([book.path, book.recipe, "--plan=no"]).status.should_not eq(0)
    end
  end

  it "stops planning at its time limit and writes nothing" do
    office_notebook do |book|
      limit = Burl::CLI.recipe_ir_limit
      Burl::CLI.recipe_ir_limit = 0.seconds
      begin
        run = ir_cli([book.path, book.recipe, "--plan"])
        run.status.should_not eq(0)
        run.stdout.should eq("")
        run.stderr.should contain("took more than")
      ensure
        Burl::CLI.recipe_ir_limit = limit
      end
    end
  end

  it "rejects a notebook of another format and leaves it as it was" do
    {-1, 1}.each do |step|
      office_notebook do |book|
        DB.open("sqlite3:#{book.path}") { |db| db.exec "PRAGMA user_version = #{Burl::Migrate::CURRENT_VERSION + step}" }
        before = File.read(book.path)
        run = ir_cli([book.path, book.recipe])
        run.status.should_not eq(0)
        run.stdout.should eq("")
        File.read(book.path).should eq(before)
      end
    end
  end
end

# Every recipe the guide shows, each as a note in a notebook that holds the
# notes it names. A plan may refuse a step; the command must still write it.
private def guide_blocks : Array(Array(String))
  guide = File.join(__DIR__, "..", "..", "docs", "guide", "recipes.md")
  blocks = [] of Array(String)
  current = [] of String
  File.read_lines(guide).each do |line|
    if line.starts_with?("    ") || (!current.empty? && line.strip.empty?)
      current << (line.strip.empty? ? "" : line[4..])
    elsif !current.empty?
      blocks << current
      current = [] of String
    end
  end
  blocks << current unless current.empty?
  blocks
end

describe "burl-backend recipes ir on the guide's recipes" do
  it "writes both forms of each" do
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      notes = Burl::Notes.new(db.db)
      recipes = guide_blocks.select { |lines| lines.first.strip.starts_with?("Recipe:") || lines.first.strip.starts_with?("Verb:") }
      recipes.size.should be > 20
      recipes.flat_map { |lines| lines.join('\n').scan(/\[\[([^\]:|#]+)/).map(&.[1]) }.uniq!.each do |title|
        notes.create(nil, title) unless title.includes?('{')
      end
      made = recipes.map_with_index do |lines, i|
        {notes.create(nil, "guide #{i}", body: lines.join('\n'), format: "recipe").id, lines.first.strip}
      end
      db.save
      db.close
      planned = 0
      made.each do |id, head|
        {[] of String, ["--text"]}.each do |flags|
          run = ir_cli([path, id.to_s] + flags)
          {head, run.status, run.stderr}.should eq({head, 0, ""})
          run.stdout.should_not be_empty
        end
        {["--plan"], ["--plan", "--text"]}.each do |flags|
          run = ir_cli([path, id.to_s] + flags)
          if run.status == 0
            run.stdout.should_not be_empty
            JSON.parse(run.stdout)["form"].as_s.should eq("resolved") unless flags.includes?("--text")
            planned += 1
          else
            # No plan, for a stated reason: never a crash.
            run.stderr.should match(/so it has no plan|A verb note runs|took more than/)
          end
        end
      end
      planned.should be > 20
    end
  end
end
