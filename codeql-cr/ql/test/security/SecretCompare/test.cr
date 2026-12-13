# Controls for security/SecretCompare.ql. Every compare marked "row" must
# be a row of SecretCompare.expected, and no other may be.
# `false_positive` is a row that is not a fault, and `missed` holds what
# the query is known not to see.

def flagged(token, expected, offered, request)
  token == expected                 # row
  offered != @session_cookie        # row
  request.headers["X-Proof"] == mac # row
  expected_signature == offered     # row
  token == stored_token             # row (one, though both sides match)
end

def constant_time(token, expected)
  Crypto::Subtle.constant_time_compare(token, expected)
end

def written_values(token, code)
  token == ""
  code == 200
  token != nil
  code == Status::Missing
end

def not_a_secret(name, other)
  name == other
  # "code" inside a longer word is not the word.
  encoded == other
end

def false_positive(response, wanted)
  # A status code read from an answer is named like a secret.
  response.status_code == wanted # row
end

def missed(password, typed)
  # Named like nothing in the list.
  password == typed
end
