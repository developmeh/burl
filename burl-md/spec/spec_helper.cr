require "spec"
require "../src/burl-md"

# A body from lines, so a spec can say which line is which by index.
def body(*lines : String) : String
  lines.join('\n')
end

def only_question(body : String) : BurlMd::Question
  qs = BurlMd.questions(body)
  qs.size.should eq 1
  qs.first
end
