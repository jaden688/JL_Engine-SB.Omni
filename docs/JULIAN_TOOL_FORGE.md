# Julian Quarry and BYTE Forge

BYTE's `metamorph` tool supports `scout_julian_quarry` for a local FTS search and `grab_from_julian` for the existing hunt CLI. Both return normalized records with repository, path, language, license, and Julian's `allowed` decision. A missing source revision or file SHA is labeled `not-reported`. Results include a promotion status and always say `activation_performed: false`; quarry snippets are discovery evidence, not executable tool code.

Review a candidate and its source license before using BYTE's `forge_new_tool`. The forge retains its Julia implementation, schema checks, live smoke invocation, runtime persistence, and `Base.invokelatest` wrapper. `dynamic_tools_registry.json` now stores a version, declared host-code-execution requirement, provenance, source SHA-256, and test receipt. A clean Julia child process reload test exercises the persisted registry and invokes the recovered tool.

The forge still installs tools in BYTE's global dispatch map. Its permission requirement is metadata; it is not a sandbox or a per-agent authorization gate. Do not promote arbitrary Julian content or expose tool execution remotely without a host-side approval boundary. The current Julian adapter does not fetch file contents or automatically write candidates into the forge.
