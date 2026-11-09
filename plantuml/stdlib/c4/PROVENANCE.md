# C4-PlantUML, as PlantUML 1.2026.8 bundles it

The five files of the `!include <C4/C4_Sequence>` chain, and `c4_dynamic`
(`!include <C4/C4_Dynamic>`, plan 1277) and `c4_deployment` (plan 1277,
2026-11-08: read out with `Stdlib.getPumlResource`, which also gives the
bundled `c4_component` byte for byte), for the shard's
preprocessor (plan 318, PRE-A; formal-spec 09 S12). Bundled by burl-fb's
ruling of 2026-10-15: MIT permits it, so the jar's copies are kept here
with the licence beside them (`LICENSE`, verbatim from upstream's tag).

- **Upstream:** https://github.com/plantuml-stdlib/C4-PlantUML, tag
  `v2.13.0` (`C4Version()` returns `2.13.0`, `c4.puml:45`). Licence:
  https://raw.githubusercontent.com/plantuml-stdlib/C4-PlantUML/v2.13.0/LICENSE
- **Byte source:** the PlantUML 1.2026.8 jar (`149874a`), sha256
  `5e1ecfa8ecd32c90b03bbf3b1eb6f020943f98ab0fcf4032be31a0002ee2c462`,
  read out of its `stdlib/c4` store through its own `Stdlib` class
  (`Dump.java`, plantuml.burl note 37). These are the bytes the oracle
  runs, so the preprocessor is compared against what they expand to.
  `c4_dynamic` was read out the same way on 2026-11-08 (lane-c4dynamic,
  `Stdlib.getPumlResource("c4/c4_dynamic")` from the same jar; the
  `c4/c4_component` read beside it gave this table's hash for that file).
- **Transformations, upstream -> jar** (PlantUML's stdlib packaging,
  measured 2026-10-15 by fetching the tag):
  1. In `c4_context`, `c4_container`, `c4_component`, `c4_deployment`,
     `c4_sequence` and `c4_dynamic`,
     upstream's six-line header (`!if %variable_exists("RELATIVE_INCLUDE")`
     ... `!include https://raw.githubusercontent.com/plantuml-stdlib/C4-PlantUML/v2.13.0/<X>.puml`
     ... `!endif`) is one line, `!include <C4/<X>>`.
  2. In `c4_context`, the `sprite $person [48x48/16] {...}` definitions
     (and `$person2`, `$robot`, `$robot2`) are moved to the jar's sprite
     store and referred to as `sprite $person #c4#c4_context:person`.
     The store's four sprites are bundled as grey levels in
     `src/plantuml/render/c4_sprites.cr`, read out of the jar by
     `tools/c4-sprites/Dump.java` (formal-spec 11 S15), under this
     directory's `LICENSE`.
- File names are the jar's, lower-cased; PlantUML matches `<C4/X>`
  case-insensitively (`Stdlib.getPumlResource` lower-cases the name).

`spec/stdlib_spec.cr` recomputes every hash below against these files.
Change a file only with a new measurement, and update its row.

| file | sha256 (as bundled) | upstream at v2.13.0 | upstream sha256 | relation |
|---|---|---|---|---|
| `c4.puml` | `a7d59fdcb8eec4a32ede33150b7a1f74e59f668de324ef791b2bfbc3f15ffbe1` | `C4.puml` | `a7d59fdcb8eec4a32ede33150b7a1f74e59f668de324ef791b2bfbc3f15ffbe1` | identical |
| `c4_context.puml` | `8d6daebf7cee595452211148c70406bdc07c2cc613b4ef1afb91c1f35ed806af` | `C4_Context.puml` | `21fd613d0064b46aae3fb57030cc4b8df13a6522fd5a9945fe0330cd95f69b9b` | derivative: transformations 1 and 2 |
| `c4_container.puml` | `9b4772fdbe065bb400152182c817ee3c92478e153390ab52e2815a8e290ca223` | `C4_Container.puml` | `175c6735bb34cbb06d4e589dbd33af83f9c595f1bf69189c20588cc45c831bb7` | derivative: transformation 1 |
| `c4_component.puml` | `acb56e72e9d1bc4d0e33baeb0e93f167391c33ed7fbeb1fcda89a48c3f9c277e` | `C4_Component.puml` | `bc2a2b313c675bf522e3615216ea086349a139b35835ecf46155897f01a73b91` | derivative: transformation 1 |
| `c4_sequence.puml` | `fd251e1a16b6ce856c4c9fa35f06f20e36bb7fceae2c36d717ca1b206490b201` | `C4_Sequence.puml` | `cdfadec2a0d8c1f0c7a6927983e21787d81aee414f851d9a9298da20a3d0cf1b` | derivative: transformation 1 |
| `c4_dynamic.puml` | `dc896c14b19509d6d5a32c7468924a490ec9da90253e6055a0703c9e4bb76da2` | `C4_Dynamic.puml` | `fa9d32dc858635ce89f4b1d5163a0933e8e63753a0cdfbc4e58496da0fa3e4a6` | derivative: transformation 1 |
| `c4_deployment.puml` | `36be9c6bba99c2f6b6152474d22bee5cc1aff43e13e120253fe698472bdc000a` | `C4_Deployment.puml` | `eaea76a7da567cfb4b4bf94a85ae16dd66c4bfe4551c06798353a8a8d63966ab` | derivative: transformation 1 |
| `LICENSE` | `72b90d259fedc994910705546590d07ab5bc850581f89e5a4d96ee4052e6747f` | `LICENSE` | `72b90d259fedc994910705546590d07ab5bc850581f89e5a4d96ee4052e6747f` | identical |
