# A secret hashed with MD5 or SHA-1

A value named like a secret that is hashed with MD4, MD5 or SHA-1. These hashes are fast, and MD5 and SHA-1 have known collisions, so whoever gets the stored hash can try guesses at a high rate.

A name counts when one of its words, split at `_`, is `password`, `passwd`, `pwd`, `passphrase`, `secret`, `token`, `api_key`, `apikey`, `credential` or `private_key`. It can be the name of a local, a parameter, an instance variable, a getter, or a literal key, as in `form["password"]`.

The hash can be `Digest::MD5` or `Digest::SHA1` in one call, with a block or with `update` and `<<`, `OpenSSL::Digest.new("MD5")`, `"MD4"` or `"SHA1"`, or `OpenSSL::MD5.hash` and `OpenSSL::SHA1.hash`.

## Recommendation

Keep a password with `Crypto::Bcrypt::Password.create(password)`, which is slow on purpose and salts each one. For a long random token, `Digest::SHA256` is enough.

## Limits

This is a review heuristic. It reads how the code is written and knows no types.

- The name is all it has. A secret under another name is not seen, and a lexer's `token` is reported.
- A password hashed with plain SHA-256 is still easy to guess, and is not reported. This query looks only for the broken hashes.
- HMAC over MD5 or SHA-1 is not reported: collisions do not break it.
- A user name or an id is not counted as a secret.
- The value is followed through locals, strings, `+` and a few string methods such as `strip` and `to_slice`, inside one class or module. Any other call is taken to give back something else.
