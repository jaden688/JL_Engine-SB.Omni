# MPF Source Compatibility

## Inspected source definitions

The inspected `mpf-open-standard` tree at commit `19830efa5fde115c64c56ca5d5a9c29eeaee9929` contains `schema/mpf-v5.json` and `schema/mpf-v6.json`. Those files are byte-identical. Both advertise the v5 `$id`, title, and `schema_version.const` (`mpf-v5`). The bundled `examples/sparkbyte.mpf.json` and `examples/sparkbyte-v6.mpf.json` have identical top-level keys and differ only in `schema_version`. The v6 example omits top-level `name` and `kind`, which the checked-in schema requires; its Python validator also loads only `mpf-v5.json` and declares v5 as its supported version. Therefore the v6 filename and example do not establish a validated v6 schema contract.

The source commit's repository license is PolyForm Noncommercial 1.0.0. This document records findings and provenance; the schema files were not copied into JL Engine.

## Runtime behavior

- Unversioned repository profiles are wrapped unchanged in `jl-mpf-runtime/v1` with source version `repository-profile/unversioned`.
- A conforming v5 profile is wrapped unchanged with source version `mpf-v5`. `restore_mpf_source_profile` returns the original JSON object, including unknown extension fields; no downgrade or field rewrite occurs.
- A document declaring `mpf-v6` is rejected with a specific collision error. It is not silently relabeled as v5 or loaded as a supported v6 contract.
- Unknown source versions fail explicitly.

The Julia v5 gate checks the schema's version, required top-level name and kind, identity alternative, and identity name/role requirements. Full JSON Schema Draft 7 validation is not yet installed in the Julia runtime. Existing unversioned JL Engine profiles continue through the legacy wrapper and are not asserted to validate against the upstream v5 schema.
