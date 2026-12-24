require "./spec_helper"
require "./support/recipe_wire"

# A note a recipe makes reads as made: under which note, its title, and the
# text it starts with. Nothing of it reads as removed (note 2955).

private def with_reports(&)
  with_wire do |_, notes, tools|
    reports = notes.create(nil, "Reports", "")
    template = notes.create(nil, "Report template", "## Result\n\nNone yet.")
    yield notes, tools, reports, template
  end
end

private MAKE = wire_recipe(%(Make markdown note "Check 12" under [[Reports]] as report),
  %(Add text "green" to report))

private def made(answer : WireAnswer) : JSON::Any
  answer["steps"][0]["changes"][0]
end

describe "burl_recipe_run, a note a recipe makes" do
  {true, false}.each do |preview|
    it "is told as made, with its title, when #{preview ? "previewed" : "run"}" do
      with_reports do |_, tools, reports, _|
        answer = wire_run(tools, MAKE, preview: preview)
        made(answer).should eq(JSON.parse(
          {"under" => {"id" => reports.id, "title" => "Reports"}, "field" => "created", "made" => "Check 12"}.to_json))
        answer["steps"][1]["changes"][0]["note"]["title"].should eq("Check 12")
      end
    end
  end

  it "shows the text a note from a template starts with as added, and nothing removed" do
    with_reports do |_, tools, _, _|
      answer = wire_run(tools,
        wire_recipe(%(Make note "Check 13" under [[Reports]] from template [[Report template]])), preview: true)
      change = made(answer)
      change["made"].should eq("Check 13")
      change["added"].as_a.map(&.as_s).should eq(["## Result", "", "None yet."])
      change["removed"]?.should be_nil
    end
  end

  it "names an attachment the template's copy gets, and nothing removed" do
    with_reports do |notes, tools, _, template|
      notes.attachments.add(template.id, "shot.png", Bytes[1, 2, 3])
      answer = wire_run(tools,
        wire_recipe(%(Make note "Check 14" under [[Reports]] from template [[Report template]])), preview: true)
      change = answer["steps"][0]["changes"].as_a.find! { |c| c["field"] == "created attachment" }
      change["made"].should eq("Check 14")
      change["attachment"].should eq("shot.png")
      change["removed"]?.should be_nil
    end
  end
end
