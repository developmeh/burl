# A value from an HTTP request picks the host of an outgoing request

A value from an HTTP request that reaches the URL or the host given to `HTTP::Client.new`, `HTTP::Client.get` and the other verbs of the class, `HTTP::Client.exec`, or `HTTP::WebSocket.new`. Whoever sends the request then chooses which machine the program talks to, and that can be one only the program can reach. The value is followed as the library's local flow follows it: through locals, strings and calls inside one class or module of one file.

## Recommendation

Let the program choose the host. Any of these stops the alert:

- **Fixed text that ends the host:** `"https://api.example.com/items/#{id}"`. The text must reach the `/`, `?` or `#` after the host. A constant that the same file sets once to a string counts as its text.
- **A comparison with a fixed name:** `host == "api.example.com"`, `uri.host == "api.example.com"`, or a `when` whose every condition is a string literal.
- **A list of names:** `HOSTS.includes?(host)` or `host.in?(HOSTS)`, with a constant or a list of string literals. What the constant holds is not read.
- **A prefix that ends the host:** `url.starts_with?("https://api.example.com/")`, with the last `/`.
- **An anchored regex that spells out the end of the name:** `host.matches?(/\A[a-z0-9-]+\.example\.com\z/)`. It must run from `\A` to `\z`, and end in two or more literal labels.
- **A helper method of the same class that does one of these:** `url = item_url(id)`, where every URL that `item_url` can give back has a host fixed by its text or by a test. A class under this one that has its own `item_url` must fix the host too.

A test counts only where it is known to have passed, as after `raise "..." unless HOSTS.includes?(host)`, and only until the local gets another value.

## Limits

This is a review heuristic. It reads how the code is written and knows no types.

Some safe code is reported:

- a check inside a method that gives back something else, such as `check!(host)`;
- a URL from a helper method that is in another file, takes a block, keeps the URL in an instance variable, or builds it in a way not listed above;
- a check of the text after the URL was parsed from it: in `uri = URI.parse(text)`, then a test of `text`, then `HTTP::Client.new(uri)`, the test clears `text` and not `uri`. Test `uri.host`, or test the text before it is parsed;
- `ends_with?(".example.com")`;
- a regex from `^` to `$`;
- a regex with another regex or a value pasted into it;
- a constant that another file sets.

Some flaws are not:

- a regex that ends in a name anyone can register under, such as `\.co\.uk\z` or `\.github\.io\z`, is taken for a fixed host;
- a test of `uri.host` does not look at the port;
- a host set later, with `uri.host = value`, is not followed;
- a value that goes through an instance variable or into another file is not followed;
- clients other than the standard library's are not known.

An instance verb, such as `client.get(path)`, is never reported: its host was fixed when the client was made.

## Measured, and why it is not in the default suite

As of 2026-12-23.

On the ground-truth bench, 24 of 25 planted flaws are reported. The one missed is `url/public_suffix`, a regex that ends in `\.co\.uk\z`. Of 26 safe lines, 3 are reported: `url/helper_block`, `url/helper_other_file` and `url/helper_ivar`, each a helper method that fixes the host.

Six published fixes were replayed, the code before each one and after it. Five are rewritten in Crystal; Invidious is a Crystal program's own code.

| Result | Pairs |
|---|---|
| Reported before the fix and not after it | 2: Recurly, Outstatic |
| Missed | 3: Recurly in its Kemal form, Invidious, papra |
| Reported before the fix and still after it | 1: rembg |

So on real flaws it reports 3 of 6. All six pairs had been run before the last change to the query. No pair that was unseen when the query was written has been run, so this is no claim that it is effective against request forgery.
