-- Plan 412 F4a, frame f4-fork-new-link: a fork carries a link half that
-- home does not hold. Two machine roots (this one and studio-mac) and
-- studio-mac's half over this machine's root, which is all a half needs
-- for the preview: nothing here is verified on arrival.
--
-- Home must NOT keep the half once the fork exists, or the drain finds it
-- already held and the panel rightly says nothing. The fork copies home's
-- identity rows while it is written, and home then records the fork in
-- `published_copies`, in that order (`Fork.write!`, `.build` then
-- `.stamp_home!`). So the trigger below empties home's halves at that
-- insert: the fork keeps its copy, and home has "never heard" of it. It
-- stands in for a fork made on another machine, which a scenario's script
-- cannot reach. It is TEMP because a trigger stored in the file reads to
-- this build as a schema it does not know, and opens the file read-only.
INSERT INTO identity_keys (fingerprint, public_key, name, kind) VALUES ('SHA256:f4a-this-machine', x'0101010101010101010101010101010101010101010101010101010101010101', 'this-machine', 'root')
INSERT INTO identity_keys (fingerprint, public_key, name, kind) VALUES ('SHA256:f4a-studio-mac', x'0202020202020202020202020202020202020202020202020202020202020202', 'studio-mac', 'root')
INSERT INTO cross_signatures (signer_fingerprint, signed_fingerprint, signature) VALUES ('SHA256:f4a-studio-mac', 'SHA256:f4a-this-machine', zeroblob(64))
CREATE TEMP TRIGGER f4a_home_has_not_heard AFTER INSERT ON main.published_copies BEGIN DELETE FROM cross_signatures; END
