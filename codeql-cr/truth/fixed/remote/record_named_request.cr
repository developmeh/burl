# Writes each page of a fixed site, from a list the program holds.
record PageRequest, path : String, title : String

PAGES = [PageRequest.new("index.html", "Home"), PageRequest.new("about.html", "About")]

def write_site(root : String) : Nil
  PAGES.each do |request|
    File.write(File.join(root, request.path), "<h1>#{request.title}</h1>")
  end
end
