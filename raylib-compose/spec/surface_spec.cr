require "./spec_helper"

private class Strip
  include RaylibCompose::Surface

  def name : String
    "strip"
  end

  def draw(canvas : RaylibCompose::Canvas, rect : RaylibCompose::Rect) : Nil
  end
end

describe RaylibCompose::Surface do
  # A surface is handed its rectangle by the host, and declares exactly
  # that rectangle -- not grown, unlike a panel -- under its name.
  it "declares the rectangle it is handed, under its name, once" do
    got = [] of {String, {Int32, Int32, Int32, Int32}}
    Strip.new.each_region(RaylibCompose::Rect.new(0, 430, 800, 20)) { |n, r| got << {n, r.to_tuple} }
    got.should eq [{"strip", {0, 430, 800, 20}}]
  end
end
