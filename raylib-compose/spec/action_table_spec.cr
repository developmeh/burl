require "./spec_helper"

describe RaylibCompose::ActionTable do
  it "dispatches a registered verb by name" do
    table = RaylibCompose::ActionTable.new
    ran = [] of String
    table.register("open", -> { ran << "open"; nil })
    table["open"].call
    table["open"]?.try &.call
    ran.should eq ["open", "open"]
  end

  it "refuses a second registration under a name already taken" do
    table = RaylibCompose::ActionTable.new
    table.register("open", -> { nil })
    expect_raises(RaylibCompose::ActionTable::DuplicateAction, /"open" is registered twice/) do
      table.register("open", -> { nil })
    end
  end

  it "refuses a duplicate arriving through merge! or []= too" do
    table = RaylibCompose::ActionTable.new
    table.merge!({"a" => -> { nil }})
    expect_raises(RaylibCompose::ActionTable::DuplicateAction) { table.merge!({"a" => -> { nil }}) }
    expect_raises(RaylibCompose::ActionTable::DuplicateAction) { table["a"] = -> { nil } }
  end

  it "names an unknown verb, as a KeyError a Hash caller already rescues" do
    table = RaylibCompose::ActionTable.new
    expect_raises(RaylibCompose::ActionTable::UnknownAction, /"nope"/) { table["nope"] }
    expect_raises(KeyError) { table["nope"] }
    table["nope"]?.should be_nil
  end

  # The point of the observer: whichever way a verb is reached, the same
  # entry runs and is seen, once per dispatch, before the verb.
  it "passes every dispatch through the observer, by [] and []? alike, before the verb runs" do
    table = RaylibCompose::ActionTable.new
    log = [] of String
    table.register("find", -> { log << "ran find"; nil })
    table.observe { |name| log << "dispatch #{name}" }
    table["find"].call
    table["find"]?.try &.call
    log.should eq ["dispatch find", "ran find", "dispatch find", "ran find"]
  end

  # The observer is read at dispatch, so either order works: this one is
  # set BEFORE the verb is registered, the example above sets it after.
  it "passes dispatches to an observer set before the verbs were registered" do
    table = RaylibCompose::ActionTable.new
    log = [] of String
    table.observe { |name| log << "dispatch #{name}" }
    table.register("find", -> { log << "ran find"; nil })
    table["find"].call
    log.should eq ["dispatch find", "ran find"]
  end

  it "counts and lists what it holds" do
    table = RaylibCompose::ActionTable.new
    table.merge!({"a" => -> { nil }, "b" => -> { nil }})
    table.size.should eq 2
    names = [] of String
    table.each_key { |n| names << n }
    names.sort.should eq ["a", "b"]
    table.has_key?("a").should be_true
  end
end
