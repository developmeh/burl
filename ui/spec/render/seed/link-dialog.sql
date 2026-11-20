-- Plan 411 ID1-LINK: the link-* fixture. Five machine roots (fixed keys
-- made for this fixture, private halves not kept) and four halves, each
-- signed by its own key with ssh-keygen -Y sign -n burl-attribution over
-- Identity::Link.statement. lenovo (this machine, external/<name>.identity)
-- is linked with pauls-mbp (both halves), has signed for studio-pi
-- (pending), and holds mac-mini's half alone (asks to link). nas has no half.
INSERT INTO identity_keys (fingerprint, public_key, name, kind) VALUES ('SHA256:eiaoKhv5f5rgOttszHlGERvDdWD7JGuPcoSMPXbezyM', x'94dcfe57372e2543d69d222bd458f9a6b90887bb87762e50cc5fbf3c97cf9406', 'lenovo', 'root');
INSERT INTO identity_keys (fingerprint, public_key, name, kind) VALUES ('SHA256:L1Hk2H2T4cP11rwVohNYx1kMC9/Z5Lo+rbF5vg1i/GQ', x'b20b248c5690ff87dde2ccd71d7fee832efdea8c8c8a48dfc06e86440ec6fd0c', 'pauls-mbp', 'root');
INSERT INTO identity_keys (fingerprint, public_key, name, kind) VALUES ('SHA256:HSVgOk5q3Pz9XlhkSooGdAMI+KeXICXKieDYVysVxPw', x'f59da3c7ec022ed5f1f1d554134e910cdc21173b36579df9564e5ff117d5c97e', 'studio-pi', 'root');
INSERT INTO identity_keys (fingerprint, public_key, name, kind) VALUES ('SHA256:9AHwxnfhpC8dG0ZV8Uj4aYsZ4X70lfbqYeYPh5CFEgQ', x'68b83a6650a3d9cd9925defa751fef3d1282585be097b6c449207007ce3b17f0', 'mac-mini', 'root');
INSERT INTO identity_keys (fingerprint, public_key, name, kind) VALUES ('SHA256:1YRW+DEeFmPEssUs7rQDDQJ+FmWh0MrbWjEzJwXI8LM', x'de22c1ac7d93d6586814c7f92ee956507675dbac062a70e9cdf9c4a594780bde', 'nas', 'root');
INSERT INTO cross_signatures (signer_fingerprint, signed_fingerprint, signature) VALUES ('SHA256:eiaoKhv5f5rgOttszHlGERvDdWD7JGuPcoSMPXbezyM', 'SHA256:L1Hk2H2T4cP11rwVohNYx1kMC9/Z5Lo+rbF5vg1i/GQ', x'4ea54680afa9c323d6fbd47cb0b23ca3af2b37ca8e86322fbd209b472e9ff65ff654c97dad8224476317849851667cc3f5061bc4955bbdc9caafd767096daf0b');
INSERT INTO cross_signatures (signer_fingerprint, signed_fingerprint, signature) VALUES ('SHA256:L1Hk2H2T4cP11rwVohNYx1kMC9/Z5Lo+rbF5vg1i/GQ', 'SHA256:eiaoKhv5f5rgOttszHlGERvDdWD7JGuPcoSMPXbezyM', x'5290938adc47b20196ec4799cad61dce6e234d800c46c56482f4d5a1824cba83a1ef243b4156704facd7fd262a3193a3c1b215e7d5be9ee32600f23a60de0305');
INSERT INTO cross_signatures (signer_fingerprint, signed_fingerprint, signature) VALUES ('SHA256:eiaoKhv5f5rgOttszHlGERvDdWD7JGuPcoSMPXbezyM', 'SHA256:HSVgOk5q3Pz9XlhkSooGdAMI+KeXICXKieDYVysVxPw', x'c51ddf5ac033e34aac1bc615498751eb191b0810b76cf9ae68d58847588b054facbc35672c3fba46c695f923d58abe2b55532bd8b7c1cffd96319294e4ef380c');
INSERT INTO cross_signatures (signer_fingerprint, signed_fingerprint, signature) VALUES ('SHA256:9AHwxnfhpC8dG0ZV8Uj4aYsZ4X70lfbqYeYPh5CFEgQ', 'SHA256:eiaoKhv5f5rgOttszHlGERvDdWD7JGuPcoSMPXbezyM', x'75ea6eab7eb73b2070f457bebf33ecbc46fe1282174396a4844532c40e1f026582af080e3d17aa3195b7cbd824a0b9c9c0f451bfd79d37deb235184cee5b9707');
