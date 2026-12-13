# Controls for security/RescueAdmits.ql. Every rescue marked "row" must be
# a row of RescueAdmits.expected, and no other may be. `false_positive`
# is a row that is not a fault, and `missed` holds what the query is
# known not to see.

def linked?(record)
  record.check!
  record.complete?
rescue # row
  true
end

def admit(code) : Gate::Verdict
  @gate.check(code)
rescue ex : IO::Error # row
  log(ex)
  Gate::Verdict::Admitted
end

def signed?(bytes, signature)
  begin
    Identity.verify?(@key, bytes, signature)
  rescue Identity::Error # row
    return true
  end
end

def linked_closed?(record)
  record.check!
  record.complete?
rescue
  false
end

def admit_closed(code) : Gate::Verdict
  @gate.check(code)
rescue IO::Error
  Gate::Verdict::Refused
end

def load(path)
  # Not a check: its name has no `?` and its type no Verdict.
  read(path)
rescue
  true
end

def exists_here?(path)
  # Answers a question nobody is admitted by: still a row.
  File.info(path).file?
rescue File::NotFoundError # row
  true
end

def missed?(record)
  # The rescue is in another method, whose answer this one returns.
  checked(record)
end

def checked(record)
  record.check!
rescue
  true
end
