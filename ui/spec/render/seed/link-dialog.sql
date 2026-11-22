-- Plan 411 ID1-LINK: the link-* fixture. Five machine roots (fixed keys
-- made for this fixture, private halves not kept) and four halves, each
-- signed by its own key with ssh-keygen -Y sign -n burl-attribution over
-- Identity::Link.statement, which since ADR-0059 names the notebook: the
-- UPDATE below gives this notebook a fixed id so the halves can be signed
-- once. lenovo (this machine, external/<name>.identity) is linked with
-- pauls-mbp (both halves), has signed for studio-pi (pending), and holds
-- mac-mini's half alone (asks to link). nas has no half.
UPDATE notebook_identity SET id = '1f2e3d4c5b6a79881f2e3d4c5b6a7988';
INSERT INTO identity_keys (fingerprint, public_key, name, kind) VALUES ('SHA256:EQgCWU07isR5m/39fREpBvhOjnw3S4GCqadt1MIPIb8', x'f1c78ec7a15aced0bc78de254e44516ed346e3133447210c8692ff9f2840ec53', 'lenovo', 'root');
INSERT INTO identity_keys (fingerprint, public_key, name, kind) VALUES ('SHA256:SeKIS6KEFs84iQ+oJ8sHMpMskZButMoCpgvD9+5ZrAM', x'9e75ec88e657d15ea04b61c0d835ca1f76717ee1e7126ae7cdbfcdb08cb981cd', 'pauls-mbp', 'root');
INSERT INTO identity_keys (fingerprint, public_key, name, kind) VALUES ('SHA256:ULCz3UE/fEp7TGpz4a12G4d2wAGE67wpbU4B1TYBzZI', x'aa2576b91bdcae039f8e07765485e43e4e66ff963ada4ec39d497f07c7696492', 'studio-pi', 'root');
INSERT INTO identity_keys (fingerprint, public_key, name, kind) VALUES ('SHA256:ZtU1uIPtHiB+YtANbbWV2NawtGP1V8Jiq7r9ScWqjDc', x'e3f17e41ea95393860ff386492a4496a9db7f453b0a0e0b44483a99d05f1f250', 'mac-mini', 'root');
INSERT INTO identity_keys (fingerprint, public_key, name, kind) VALUES ('SHA256:1YRW+DEeFmPEssUs7rQDDQJ+FmWh0MrbWjEzJwXI8LM', x'de22c1ac7d93d6586814c7f92ee956507675dbac062a70e9cdf9c4a594780bde', 'nas', 'root');
INSERT INTO cross_signatures (signer_fingerprint, signed_fingerprint, signature) VALUES ('SHA256:EQgCWU07isR5m/39fREpBvhOjnw3S4GCqadt1MIPIb8', 'SHA256:SeKIS6KEFs84iQ+oJ8sHMpMskZButMoCpgvD9+5ZrAM', x'67a650fcbc727ec4dd671df8ae929f8f6c9fe2023cbc82c6eda2aabcc10a9ed0a0e0cf6211a63c96054c27ee3d46d1524d0241f4bac2f6e05629438c21b9de05');
INSERT INTO cross_signatures (signer_fingerprint, signed_fingerprint, signature) VALUES ('SHA256:SeKIS6KEFs84iQ+oJ8sHMpMskZButMoCpgvD9+5ZrAM', 'SHA256:EQgCWU07isR5m/39fREpBvhOjnw3S4GCqadt1MIPIb8', x'3c10bf45cbdf63248c2e5ae1693cf8e36742ae1475a3c21e5ac88555c8ac0945b5d619d861c30e0fb6a3b8032a6b8b74cc12509a2998008172e345a06c97090e');
INSERT INTO cross_signatures (signer_fingerprint, signed_fingerprint, signature) VALUES ('SHA256:EQgCWU07isR5m/39fREpBvhOjnw3S4GCqadt1MIPIb8', 'SHA256:ULCz3UE/fEp7TGpz4a12G4d2wAGE67wpbU4B1TYBzZI', x'ddbf342634a7e9d7847f75d9640cd7d8114ad4b630a61dd0e5079d6c7bd2a1cdf5229b90172f4b2d6bff5c5609ac92f64cbc83e42f832fa96067058fa7fbd905');
INSERT INTO cross_signatures (signer_fingerprint, signed_fingerprint, signature) VALUES ('SHA256:ZtU1uIPtHiB+YtANbbWV2NawtGP1V8Jiq7r9ScWqjDc', 'SHA256:EQgCWU07isR5m/39fREpBvhOjnw3S4GCqadt1MIPIb8', x'5a7cb25b0030a733f1ba8108508cbcbe1d95cb122be250b39197d9a1f4315a9776d4c33bf721881d84e777bcff2b3f2d520112fcec7d931e32029e62c9e71402');
