module M
  # Macro that GENERATES a method. Line 7 (`a + b`) is the mutable line;
  # it lives in the macro DEFINITION but runs as generated code per call.
  macro make_adder(name)
    def self.{{name}}(a, b)
      a + b
    end
  end

  make_adder(add)
  make_adder(addtwo)

  # Hand-written control: only reached if called.
  def self.plain(a, b)
    a * b
  end
end
