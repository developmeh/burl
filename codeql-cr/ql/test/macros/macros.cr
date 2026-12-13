# Required by program.cr, so that a macro's own file is not the file that
# calls it.

# Writes a method that returns its own name.
macro named(name)
  def {{ name.id }} : String
    {{ name.id.stringify }}
  end
end

# Calls another macro: the expansion of `named` is inside this one's.
macro named_twice(first, second)
  named {{ first }}
  named {{ second }}
end

# Pastes the block it is given. The compiler keeps the block's own
# position for the pasted code.
macro twice
  {{ yield }}
  {{ yield }}
end
