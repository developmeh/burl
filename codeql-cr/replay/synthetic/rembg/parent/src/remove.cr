# Stands in for the image model, which Crystal does not have.
module Remove
  def self.remove(content : Bytes, model : String) : Bytes
    content
  end
end
