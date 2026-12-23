require "./spec_helper"

# What `.extract` answers for each shape of the module's comment, and how
# much of a long line it looks at to answer. The bound counts positions
# looked at, so it does not depend on how fast the machine is.
private def scanline_links(body : String) : Array({String, Int32, Int32})
  BurlMd::WikiLinks.extract(body).map { |ref| {ref.target, ref.start, ref.size} }
end

private def scanline_steps(body : String) : Int64
  work = BurlMd::WikiLinks::Work.new
  BurlMd::WikiLinks.extract(body, work)
  work.steps
end

private SCANLINE_SHAPES = [
  {"[[a [[b]]", [{"b", 4, 5}]},
  {"[[a [[b]] c]]", [{"b", 4, 5}]},
  {"[[a", [] of {String, Int32, Int32}},
  {"[[a [[b", [] of {String, Int32, Int32}},
  {"x [[", [] of {String, Int32, Int32}},
  {"[[a]", [] of {String, Int32, Int32}},
  {"[[a\n[[b]]", [{"b", 4, 5}]},
  {"[[a\n]] [[b]]", [{"b", 7, 5}]},
  {"[[a\r\n[[b]]\r\n[[c", [{"b", 5, 5}]},
  {"[[a\r\n]]", [] of {String, Int32, Int32}},
  {"[[[a]]", [{"[a", 0, 6}]},
  {"[[ [[ [[a]] [[ [[b]]", [{"a", 6, 5}, {"b", 15, 5}]},
]

describe "BurlMd::WikiLinks on a long line" do
  SCANLINE_SHAPES.each do |body, found|
    it "answers #{body.inspect} as before" do
      scanline_links(body).should eq(found)
    end
  end

  {"nothing but openers" => "[[",
   "openers with words"  => "[[a ",
   "lines of openers"    => "#{"[[" * 500}\n",
   "openers not ASCII"   => "[[é ",
  }.each do |shape, unit|
    it "looks at each position of #{shape} twice at most, at either size" do
      {1_000, 10_000}.each do |count|
        body = unit * (unit.ends_with?('\n') ? count // 500 : count)
        scanline_links(body).should be_empty
        scanline_steps(body).should be <= 2_i64 * body.size
      end
    end
  end
end
