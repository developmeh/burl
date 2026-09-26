require "raylib-compose"

# A composition-kit `Canvas` that writes its calls down instead of
# painting them (#571), shared by the specs of burl's kit surfaces. The
# calls are kept in the order they were made, because that order is what
# a golden was recorded from. `measure` answers 7 pixels a character, so
# a spec can compute any layout by hand; `button` fires when told to.
class RecordingCanvas < RaylibCompose::Canvas
  getter calls = [] of String
  property button_fires = false

  def fill(rect : RaylibCompose::Rect, role : RaylibCompose::Role) : Nil
    @calls << "fill #{rect.to_tuple} #{role}"
  end

  def outline(name : String, rect : RaylibCompose::Rect, role : RaylibCompose::Role) : Nil
    @calls << "outline #{name} #{rect.to_tuple} #{role}"
  end

  def hrule(name : String, x : Int32, y : Int32, w : Int32, role : RaylibCompose::Role) : Nil
    @calls << "hrule #{name} #{x} #{y} #{w} #{role}"
  end

  def text(text : String, x : Int32, y : Int32, size : Int32, role : RaylibCompose::Role) : Nil
    @calls << "text #{text.inspect} #{x} #{y} #{size} #{role}"
  end

  def measure(text : String, size : Int32) : Int32
    7 * text.size
  end

  def record(name : String, rect : RaylibCompose::Rect) : Nil
    @calls << "record #{name} #{rect.to_tuple}"
  end

  def button(name : String, rect : RaylibCompose::Rect, label : String, size : Int32) : Bool
    @calls << "button #{name} #{rect.to_tuple} #{label.inspect} #{size}"
    @button_fires
  end
end
