# C4-PlantUML, as PlantUML 1.2026.10 bundles it

The five files of the `!include <C4/C4_Sequence>` chain, and `c4_dynamic`
(`!include <C4/C4_Dynamic>`, plan 1277) and `c4_deployment` (plan 1277,
2026-11-08: read out with `Stdlib.getPumlResource`, which also gives the
bundled `c4_component` byte for byte), for the shard's
preprocessor (plan 318, PRE-A; formal-spec 09 S12). Bundled by burl-fb's
ruling of 2026-10-15: MIT permits it, so the jar's copies are kept here
with the licence beside them (`LICENSE`, verbatim from upstream's tag).

**Re-vendored from 1.2026.10, plan 1354 M10 (2026-11-17).** These files
were 1.2026.8's C4-PlantUML v2.13.0 until then (jar `149874a`, sha256
`5e1ecfa8ecd32c90b03bbf3b1eb6f020943f98ab0fcf4032be31a0002ee2c462`; the
hashes are in this file's git history at dce71039 and plan 1277's
commits). The read-out below was checked first against that jar: it gave
all seven 1.2026.8 files byte for byte.

- **Upstream:** https://github.com/plantuml-stdlib/C4-PlantUML, tag
  `v2.14.0` (`C4Version()` returns `2.14.0`, `c4.puml:45`). Licence:
  https://raw.githubusercontent.com/plantuml-stdlib/C4-PlantUML/v2.14.0/LICENSE
  (byte-identical to v2.13.0's).
- **Byte source:** the PlantUML 1.2026.10 jar (`a00eddaf`), sha256
  `e9bc9e6b2eb715e8c0c929f3dcb5fc1923be13f37599b09c293c66d354e88686`,
  read out of its `stdlib/c4` store through its own `Stdlib` class
  (`Dump.java`, plantuml.burl note 37, run as
  `java -cp <jar> Dump.java c4 <out>`; it reports
  `folder=c4 version=2.14.0`). These are the bytes the oracle runs, so
  the preprocessor is compared against what they expand to.
- **Transformations, upstream -> jar** (PlantUML's stdlib packaging,
  measured 2026-11-17 by fetching the tag; after all three, every file
  equals the jar's byte for byte):
  1. In `c4_context`, `c4_container`, `c4_component`, `c4_deployment`,
     `c4_sequence` and `c4_dynamic`,
     upstream's six-line header (`!if %variable_exists("RELATIVE_INCLUDE")`
     ... `!include https://raw.githubusercontent.com/plantuml-stdlib/C4-PlantUML/v2.14.0/<X>.puml`
     ... `!endif`) is one line, `!include <C4/<X>>`. `c4_sequence` keeps
     upstream's byte-order mark in front of that line.
  2. In `c4_context`, the `sprite $person [48x48/16] {...}` definitions
     (and `$person2`, `$robot`, `$robot2`) are moved to the jar's sprite
     store and referred to as `sprite $person #c4#c4_context:person`.
     The store's four sprites are bundled as grey levels in
     `src/plantuml/render/c4_sprites.cr`, read out of the jar by
     `tools/c4-sprites/Dump.java` (formal-spec 11 S15), under this
     directory's `LICENSE`. 1.2026.10's store gives the same file.
  3. New in 1.2026.10 (PlantUML 4c5d4f76): every `NEW_C4_STYLE`,
     `ROUNDED_STYLE`, `NO_LAY_ROTATE` and `ENABLE_ALL_PLANT_ELEMENTS`
     gets a leading `$`, in code and comments alike, in `c4`,
     `c4_component`, `c4_sequence` and `c4_deployment`. Upstream's tag
     still spells them bare. So a diagram that sets `!NO_LAY_ROTATE = 1`
     no longer reaches the library, and 1.2026.10 warns for that line.
- File names are the jar's, lower-cased; PlantUML matches `<C4/X>`
  case-insensitively (`Stdlib.getPumlResource` lower-cases the name).

`spec/stdlib_spec.cr` recomputes every hash below against these files.
Change a file only with a new measurement, and update its row.

| file | sha256 (as bundled) | upstream at v2.14.0 | upstream sha256 | relation |
|---|---|---|---|---|
| `c4.puml` | `1bf26aa82d178d530bf08878ac822add555b99296b7998919001ef9fde589041` | `C4.puml` | `7051481d92b53c0fa5cf9fedb629f9663741482130dea496fba0e2c8623d08ff` | derivative: transformation 3 |
| `c4_context.puml` | `fd9e373cc41b987bb6d9e9d9d55312e638408ae2c561e5ec19110f7b36730b13` | `C4_Context.puml` | `03cfc368d16b2a4d142591a25ca5b6ba8ecd58f59f39bcab8b202017a5455332` | derivative: transformations 1 and 2 |
| `c4_container.puml` | `9b4772fdbe065bb400152182c817ee3c92478e153390ab52e2815a8e290ca223` | `C4_Container.puml` | `96221ddde01d51a86b50e6e086c2c2c08e0639a43af19da970b6b9371d696a27` | derivative: transformation 1 |
| `c4_component.puml` | `ba41906536a52febbb8fc0012b1d302696f51d7ca44e2f4c27d68ff94d6e47a1` | `C4_Component.puml` | `1e09656149243dcbb3987862f362fffcd4214ba8cb081c4e5203e8127d3db9fe` | derivative: transformations 1 and 3 |
| `c4_sequence.puml` | `568c5732c1134eda27d535a614e0131b8e8c416e5731de8afce4e0b4ffd7ab73` | `C4_Sequence.puml` | `01cc912600982e5621059125dd0b8b5d55b959f89c857247f1e89a7c2f893b20` | derivative: transformations 1 and 3 |
| `c4_dynamic.puml` | `dc896c14b19509d6d5a32c7468924a490ec9da90253e6055a0703c9e4bb76da2` | `C4_Dynamic.puml` | `749fb47740da9e0748b6fb216a7d5d0cd56b41ef79e491ff19df8d21a6499c9f` | derivative: transformation 1 |
| `c4_deployment.puml` | `718d71ffc69a9aa3a147045710b2ec5cfe762000b6d19261b3c3650ba5940768` | `C4_Deployment.puml` | `cb6a834d95881310e5e776ae7f008e51688b92883b6fabb912a32637b94b4a06` | derivative: transformations 1 and 3 |
| `LICENSE` | `72b90d259fedc994910705546590d07ab5bc850581f89e5a4d96ee4052e6747f` | `LICENSE` | `72b90d259fedc994910705546590d07ab5bc850581f89e5a4d96ee4052e6747f` | identical |
