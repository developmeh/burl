require "./spec_helper"
require "./gherkin/reader"
require "./gherkin/steps"

# The instrument `features_spec.cr` runs the feature files with, checked
# on inputs whose answer is known -- including the ones it must refuse
# and the claims it must fail.

private def read(source : String) : Gherkin::Feature
  Gherkin.parse(source, "test.feature")
end

private def run_steps(source : String) : Nil
  world = FeatureSteps::World.new
  read(source).scenarios.first.steps.each { |s| FeatureSteps.run(world, s) }
end

private DIAGRAM = <<-GHERKIN
  Feature: f
    @parser
    Scenario: s
      Given the diagram:
        """
        @startuml
        A -> B : hi
        @enduml
        """
      When it is parsed
  GHERKIN

describe Gherkin do
  it "reads tags, steps, and And/But under the previous keyword" do
    f = read(<<-GHERKIN)
      @area
      Feature: The title
        Free description text.

        # a comment
        @parser @differs
        Scenario: One claim
          Given the diagram:
            """
            x
            """
          When it is parsed
          Then it is renderable
          And there are 2 participants
          But there are 1 messages
      GHERKIN
    f.title.should eq "The title"
    sc = f.scenarios.first
    sc.title.should eq "One claim"
    sc.line.should eq 7
    sc.tags.should eq ["area", "parser", "differs"]
    sc.steps.map(&.keyword).should eq ["Given", "When", "Then", "Then", "Then"]
    sc.steps.map(&.written).should eq ["Given", "When", "Then", "And", "But"]
    sc.steps.first.docstring.should eq "x"
  end

  it "strips a docstring's indentation to its delimiter's column and keeps what is deeper" do
    f = read(<<-GHERKIN)
      Feature: f
        Scenario: s
          Given the diagram:
            """
            @startuml
              deeper
            \\"\\"\\"
            @enduml
            """
      GHERKIN
    f.scenarios.first.steps.first.docstring.should eq "@startuml\n  deeper\n\"\"\"\n@enduml"
  end

  it "keeps an empty docstring as the empty string" do
    f = read("Feature: f\n  Scenario: s\n    Given the diagram:\n      \"\"\"\n      \"\"\"\n")
    f.scenarios.first.steps.first.docstring.should eq ""
  end

  {"Background:", "Scenario Outline: x", "Examples:", "Rule: r", "| a | b |"}.each do |line|
    it "refuses #{line.inspect} rather than half-reading it" do
      expect_raises(Gherkin::Error, /not supported/) do
        read("Feature: f\n  Scenario: s\n    Given the diagram:\n  #{line}\n")
      end
    end
  end

  it "refuses a docstring that never closes" do
    expect_raises(Gherkin::Error, /never closed/) do
      read("Feature: f\n  Scenario: s\n    Given the diagram:\n      \"\"\"\n      x\n")
    end
  end

  it "refuses And with no step before it" do
    expect_raises(Gherkin::Error, /no step before it/) do
      read("Feature: f\n  Scenario: s\n    And it is parsed\n")
    end
  end
end

describe FeatureSteps do
  it "passes a true claim" do
    run_steps(DIAGRAM + "\n    Then message 1 goes from \"A\" to \"B\"\n    And message 1 is labelled \"hi\"")
  end

  it "fails a false claim, with expected and actual" do
    expect_raises(FeatureSteps::Failure, %(expected "bye", got "hi")) do
      run_steps(DIAGRAM + "\n    Then message 1 is labelled \"bye\"")
    end
  end

  it "fails a step that has no definition, naming it" do
    expect_raises(FeatureSteps::Failure, /no step definition matches `Then the oracle exits 0`/) do
      run_steps(DIAGRAM + "\n    Then the oracle exits 0")
    end
  end

  it "fails an element index past the end, listing the elements" do
    expect_raises(FeatureSteps::Failure, /element 2: the diagram has 1 elements \(1=Message/) do
      run_steps(DIAGRAM + "\n    Then element 2 is a Message")
    end
  end

  it "fails a Then that runs before the parse" do
    expect_raises(FeatureSteps::Failure, /no `When it is parsed`/) do
      run_steps("Feature: f\n  Scenario: s\n    Then it is renderable\n")
    end
  end

  it "reads a head on a message that points both ways at its written right end" do
    run_steps(DIAGRAM.sub("A -> B", "A <->> B") + "\n    Then message 1 has a thin head")
    expect_raises(FeatureSteps::Failure, /expected PlantUML::Head::Open, got PlantUML::Head::Thin/) do
      run_steps(DIAGRAM.sub("A -> B", "A <->> B") + "\n    Then message 1 has a normal head")
    end
  end

  it "reads the autonumber format off the last autonumber" do
    two = DIAGRAM.sub("A -> B : hi", "autonumber \"(0)\"\n    A -> B : hi\n    autonumber 5 \"[0]\"")
    run_steps(two + "\n    Then the autonumber format is \"[0]\"")
    expect_raises(FeatureSteps::Failure, /expected "\(0\)", got "\[0\]"/) do
      run_steps(two + "\n    Then the autonumber format is \"(0)\"")
    end
  end
end
