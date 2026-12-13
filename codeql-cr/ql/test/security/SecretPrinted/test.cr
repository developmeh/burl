# Controls for security/SecretPrinted.ql. Every line marked "row" must be
# a row of SecretPrinted.expected, and no other line may be.
# `false_positive` is a row that is not a fault, and `missed` holds what
# the query is known not to see.

def flagged(code, passphrase, span)
  STDERR.puts "code #{code}"                  # row
  Log.info { "unlocked with #{passphrase}" }  # row
  span.attributes["pair.token"] = @token      # row
  raise ArgumentError.new("bad seed #{seed}") # row
  message = "the secret is #{read_secret}"
  puts message # row
  token = fetch_token
  STDERR.puts token # row (once, for the read nearest the write)
end

def not_secret(notebook, span)
  STDERR.puts "serving #{notebook}"
  # "code" inside a longer word is not the word.
  STDERR.puts "printed as #{barcode}"
  Log.info { "pairing #{notebook}" }
  span.attributes["notebook"] = notebook
  raise ArgumentError.new("no notebook #{notebook}")
end

def counted(code, span)
  STDERR.puts "code of #{code.size} digits"
  span.attributes["code.present"] = !code.empty?
end

def kept_quiet(code)
  # A secret handed to something that is not output.
  check(code)
end

def false_positive(response)
  # A status code is named like a secret.
  puts "answered #{response.status_code}" # row
end

def missed(key, io)
  # A secret under another name, and a write on another IO.
  puts "key #{key}"
  io.puts "code #{@code}"
end
