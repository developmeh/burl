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
INSERT INTO identity_keys (fingerprint, public_key, name, kind) VALUES ('SHA256:WBTdPfB8aiMYBXhQX1hUMipzEC8n+VzgTHBo5CE8VUU', x'934431b4d8ee7a6b76f2267d3b0018cec945135c3e2d0454c194f6835b36eefd', '0000-1', 'root');
INSERT INTO identity_keys (fingerprint, public_key, name, kind) VALUES ('SHA256:OsPfNYw1N8aluyz+908e780KOY4nyzQmfj9ZD1VTLRc', x'5decb91a9f8015ed083df6f9ced31695b9d856e1e77f19329b43e744560f2773', '0000-2', 'root');
INSERT INTO identity_keys (fingerprint, public_key, name, kind) VALUES ('SHA256:RfNNyoBKLQwE08YbVbQloTklkeJbSBsGHQUgknIFCBc', x'8c8d536dba1013b9db37d9ddcc5618f4925d2109c1280be7e875619a1b57b06d', '0000-3', 'root');
INSERT INTO identity_keys (fingerprint, public_key, name, kind) VALUES ('SHA256:906rNbdeaXtADJQprXChfgO3J1gbEO9oCXPnlX5HJ1c', x'547893d61f1496d062a2b8dc5d794200dfee76444aa4cdc28d807c4e46afe0d7', '0000-4', 'root');
INSERT INTO identity_keys (fingerprint, public_key, name, kind) VALUES ('SHA256:DDjbNHQpUeAlv6JH1TDfbC/1k0/+ZG42W5dIo7dxrbc', x'073551d9415584ce9a729bb9f390ed1f71c4f34d1e4b3b84d36251dde4553ea8', '0000-5', 'root');
INSERT INTO identity_keys (fingerprint, public_key, name, kind) VALUES ('SHA256:W15QSEjiX8ViefuPW1aO85s2roeKJLQOBN6i0i3zwOg', x'5c2ec9978f1c46182c99e34954d7faed9e88e189e5d224a8bae211bc59715a1d', '0000-6', 'root');
INSERT INTO identity_keys (fingerprint, public_key, name, kind) VALUES ('SHA256:wyU4RsuBXU4A+GbXKaEs8A7CN3pBDaux/9ljLm5L3CE', x'875dfd09456e50842a8323db8f8d588181e89e50c97df20cbc18af91ecca8b55', '0000-7', 'root');
INSERT INTO identity_keys (fingerprint, public_key, name, kind) VALUES ('SHA256:bDY/AYyMamjBn+isoAQtpSHZ93Blkub7wAcnDTXQdj8', x'f8ab0ad3ca43cbee390450eed62b54063db8fb0d21a80d2378de6b7e06a9113d', '0000-8', 'root');
INSERT INTO identity_keys (fingerprint, public_key, name, kind) VALUES ('SHA256:X6bBYqfJmt9HPBDsVko4ouqCqD9HFskomIqvg4Xl/Ds', x'c62e3eac7e8d1c8038eb61de9d83b2df25c54c2be32be1cec7128dc864c91114', '0000-9', 'root');
INSERT INTO identity_keys (fingerprint, public_key, name, kind) VALUES ('SHA256:bMQk6TApVqgpgUgHenzMAPJE/vZGkEDUfQZsnbOz2Io', x'301684de4c04b64e87f991dc4d7cbf7bcaff4a8a420d1efb38ddb1af06c4ea39', '0000-10', 'root');
