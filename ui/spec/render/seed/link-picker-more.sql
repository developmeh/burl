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
-- burl-support2's L4: ten roots named to sort ahead of every real machine (fixed keys made for this fixture, private halves not kept), so the picker overflows and says how many more there are.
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
