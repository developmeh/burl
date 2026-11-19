-- Plan 411 ID1-LINK: the disc-lan-claimed-root fixture. Three machine roots
-- (fixed keys made for this fixture, private halves not kept), and both
-- halves of lenovo's link with pauls-mbp, each signed by its own key with
-- ssh-keygen -Y sign -n burl-attribution over Identity::Link.statement.
-- nixos's root is here and linked with nothing.
INSERT INTO identity_keys (fingerprint, public_key, name, kind) VALUES ('SHA256:foyd+7/D18Pj+I4W+QhoX810T+iYW/1C9z+PtIxvVoQ', x'80af69d91d74a329d47fcf99e470e542ee0812e219bc3998eb6d7b4aded52961', 'lenovo', 'root');
INSERT INTO identity_keys (fingerprint, public_key, name, kind) VALUES ('SHA256:2JMeiHwRFFCt/CxeIsML1mxGtkzyqPSWWad3YQ08qwo', x'cff79e00c960f2901d2518c479e11cb811f761ded833c36d695d76d54904ac0d', 'pauls-mbp', 'root');
INSERT INTO identity_keys (fingerprint, public_key, name, kind) VALUES ('SHA256:qf2MuDQZ9ZAUenySpd7qtqFCLtSNnfn7XVgsh5e6Wb4', x'5bae4ee5a1f6cd747fc64e56343157a3cbc9d9085b7a39a224b2d845e218e3e0', 'nixos', 'root');
INSERT INTO cross_signatures (signer_fingerprint, signed_fingerprint, signature) VALUES ('SHA256:foyd+7/D18Pj+I4W+QhoX810T+iYW/1C9z+PtIxvVoQ', 'SHA256:2JMeiHwRFFCt/CxeIsML1mxGtkzyqPSWWad3YQ08qwo', x'fcea60e007563e3f3882ec1fdb7e9d06d6a60bce66dbd2102a2418124870f03ec3175fa1a86483460df6e4b44357bdff111ae74e2f4d96a560e4f18f744ec501');
INSERT INTO cross_signatures (signer_fingerprint, signed_fingerprint, signature) VALUES ('SHA256:2JMeiHwRFFCt/CxeIsML1mxGtkzyqPSWWad3YQ08qwo', 'SHA256:foyd+7/D18Pj+I4W+QhoX810T+iYW/1C9z+PtIxvVoQ', x'1da1a9029c85c252144dc2449762b623907274e90d60846e5b2f16d0aaaaa89f4038bb8c8950b48bfd263d3215a20e85a7bbcecc7c3d8058c5625e27a876980f');
