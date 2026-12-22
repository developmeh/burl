require "./sets"

module BurlRecipe
  # The two steps that make a value out of what a recipe already holds,
  # and read no note (SPEC 4, *The reading steps*):
  #
  #     Count {x: tasks}, and once for each other list kind
  #     Declare {v: text} and {v: text} ...
  #
  # They are reading steps to the run, the step list and the preview:
  # `TaskSets` lists them with the others.
  module Made
    # One name per list kind, tasks first, whose pattern the step list shows.
    COUNT = {Kind::Tasks => "count.tasks", Kind::Rows => "count.rows", Kind::Notes => "count.notes",
             Kind::Attachments => "count.attachments", Kind::Headings => "count.headings",
             Kind::Lines => "count.lines", Kind::Codes => "count.codes"}
    DECLARE = "row.declare"
    NAMES   = COUNT.values + [DECLARE]

    def self.step?(name : String) : Bool
      NAMES.includes?(name)
    end

    def self.signatures : Array(Signature)
      COUNT.map { |kind, name| Signature.new("Count {x: #{kind.to_s.downcase}}", name, Kind::Text, Origin::BuiltIn) } +
        [Signature.new("Declare {v: text}", DECLARE, Kind::Row, Origin::BuiltIn, shapes: {"v" => Shape::Each})]
    end

    # The Doc line of step `name`, or nil when it is neither. Its words are
    # searched, so none holds "re" or "ren": typing Rename offers neither.
    def self.doc(name : String) : String?
      return "Makes one row of the values, in the order written. Join them with and." if name == DECLARE
      "Gives how many items a list has, as text; 0 for an empty list." if step?(name)
    end

    # What step `name` makes of `values`, its slots' values in order.
    def self.value(name : String, values : Array(Run::Value)) : Run::Value
      return row(values.map { |value| value.as?(String) || raise Refused.new("Declare takes text") }) if name == DECLARE
      list = values.first?.as?(SetValue) || raise Refused.new("Count takes a list")
      list.count.to_s
    end

    # A row whose cells have a place and no name.
    def self.row(cells : Array(String)) : Row
      Row.new(cells.each_with_index(1).to_h { |cell, place| {place.to_s, cell} }, named: false)
    end
  end
end
