# Tool Authorization

BYTE checks access at `dispatch(name, args; agent=...)` before calling a registered implementation. The default application startup loads each MPF agent's `extensions.jl_engine.permissions.tools` object and sets its allowed tools. `allow` is the per-agent allow-list; `deny` removes entries. An absent policy denies additional MPF agents. To preserve existing behavior, the configured default agent receives the installed non-privileged tools when its profile has no explicit allow-list.

```json
{
  "extensions": {
    "jl_engine": {
      "permissions": {
        "tools": {
          "allow": ["read_file", "forge_new_tool"],
          "deny": ["send_sms"]
        }
      }
    }
  }
}
```

Host configuration limits the MPF policy. `SPARKBYTE_TOOL_ALLOWLIST` optionally sets the host tool allow-list. Privileged built-ins such as code execution, SMS, webhooks, deployment, and forging also require names in `SPARKBYTE_APPROVED_PRIVILEGED_TOOLS`; agent profiles cannot grant that host approval.

Forged tools persist `owner_agent` and `allowed_agents`. They are usable only by granted agents and require the host's `dynamic_tool_execution` approval. `grant_dynamic_tool_access!` requires a non-empty operator approval identity and persists the grant. Tool denial emits a redacted `tool_authorization_denied` event.

This enforcement covers calls entering BYTE's `dispatch`, including BYTE's loop and A2A direct tool requests. HTTP currently exposes turns but no tool route; MCP includes direct database tools; the CLI performs one model turn without a tool loop. These paths have not yet been unified under one authorization service. Do not treat this layer as proof of complete cross-transport enforcement.
