# A top-level def, a private one, and a method inside a class that is not top-level.
def greet(name : String) : String
  "hello #{name}"
end

private def shout(s)
  s.upcase
end

class Greeter
  def hello
    greet("world")
  end
end
