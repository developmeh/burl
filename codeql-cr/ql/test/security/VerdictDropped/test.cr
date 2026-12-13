# Controls for security/VerdictDropped.ql. Every call marked "row" must be
# a row of VerdictDropped.expected, and no other call may be. `missed`
# holds what the query is known not to see.

def flagged(key, bytes, signature, offered, expected)
  Identity.verify?(key, bytes, signature)                 # row
  Crypto::Subtle.constant_time_compare(offered, expected) # row
  record.linked?                                          # row
  apply(bytes)
end

def used(key, bytes, signature, offered, expected)
  return false unless Identity.verify?(key, bytes, signature)
  ok = Crypto::Subtle.constant_time_compare(offered, expected)
  raise "stopped" if record.stopped?
  apply(bytes) if ok
  true
end

def given_back(key, bytes, signature)
  # The last statement is the method's answer.
  log("checking")
  Identity.verify?(key, bytes, signature)
end

def branch_given_back(record)
  if record.present?
    log("checking")
    record.valid?
  else
    false
  end
end

def missed(records)
  # The last statement of a block whose value is thrown away.
  records.each do |record|
    record.valid_revocation?
  end
end
