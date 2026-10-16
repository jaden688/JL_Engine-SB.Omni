function load_mpf_registry(registry_path::AbstractString)
    raw_registry = load_json_safely(registry_path)
    profiles = Dict{String, MPFProfile}()

    for (display_name, entry) in raw_registry
        entry isa AbstractDict || continue
        agent_file = get(entry, "agent_file", nothing)
        agent_file isa AbstractString || continue
        tags = [String(tag) for tag in get(entry, "tags", Any[]) if tag isa AbstractString]
        profiles[String(display_name)] = MPFProfile(
            agent_file=String(agent_file),
            default_memory_mode=get(entry, "default_memory_mode", nothing),
            default_backend_id=get(entry, "default_backend_id", nothing),
            drive_type=get(entry, "drive_type", nothing),
            tags=tags,
        )
    end

    return profiles
end

load_agent_file(path::AbstractString) = load_json_safely(path)

const MPF_RUNTIME_PROFILE_VERSION = "jl-mpf-runtime/v1"
const MPF_LEGACY_PROFILE_VERSION = "repository-profile/unversioned"

function _validate_mpf_v5_source(profile::AbstractDict)
    get(profile, "schema_version", nothing) == "mpf-v5" ||
        throw(ArgumentError("MPF v5 document must declare schema_version=mpf-v5"))
    get(profile, "name", nothing) isa AbstractString && !isempty(strip(String(profile["name"]))) ||
        throw(ArgumentError("MPF v5 document requires a non-empty top-level name"))
    get(profile, "kind", nothing) in ("personality", "task_agent") ||
        throw(ArgumentError("MPF v5 document requires kind=personality or kind=task_agent"))
    identity = get(profile, "identity", nothing)
    core_identity = get(profile, "core_identity", nothing)
    identity isa AbstractDict || core_identity isa AbstractDict ||
        throw(ArgumentError("MPF v5 document requires identity or core_identity"))
    if identity isa AbstractDict
        get(identity, "name", nothing) isa AbstractString && get(identity, "role", nothing) isa AbstractString ||
            throw(ArgumentError("MPF v5 identity requires string name and role fields"))
    end
    return true
end

"""
    migrate_mpf_profile(profile; from_version=nothing)

Wrap a source MPF document in the host runtime envelope without modifying its
contents. `restore_mpf_source_profile` reverses this wrapper exactly. MPF v6 is
rejected because its checked-in schema is a byte-identical v5 schema whose
`schema_version` constant is still `mpf-v5`; its v6 example also omits the
schema's required top-level `name` and `kind` fields.
"""
function migrate_mpf_profile(profile; from_version=nothing)
    profile isa AbstractDict || throw(ArgumentError("MPF profile must be a JSON object"))

    if get(profile, "schema_version", nothing) == MPF_RUNTIME_PROFILE_VERSION && haskey(profile, "profile")
        _capsule_dict(profile["profile"]) || throw(ArgumentError("Versioned MPF envelope profile must be an object"))
        normalized = _materialize_json(profile)
        normalized["extensions"] = _capsule_dict(get(normalized, "extensions", nothing)) ? normalized["extensions"] : Dict{String, Any}()
        return normalized
    end

    declared = get(profile, "schema_version", nothing)
    source_version = from_version === nothing ? (declared === nothing ? MPF_LEGACY_PROFILE_VERSION : String(declared)) : String(from_version)
    source_version in (MPF_LEGACY_PROFILE_VERSION, "mpf-v5", "mpf-v6") ||
        throw(ArgumentError("Unsupported MPF source schema version: $source_version"))
    if source_version == "mpf-v5"
        _validate_mpf_v5_source(profile)
    elseif source_version == "mpf-v6"
        throw(ArgumentError("MPF v6 migration is blocked: the published v6 schema declares mpf-v5 and its example is not valid against that schema"))
    end

    return Dict{String, Any}(
        "schema_version" => MPF_RUNTIME_PROFILE_VERSION,
        "source_schema_version" => source_version,
        "profile" => _materialize_json(profile),
        "extensions" => Dict{String, Any}(),
    )
end

"""Return the exact source profile wrapped by a JL Engine MPF runtime envelope."""
function restore_mpf_source_profile(envelope::AbstractDict)
    get(envelope, "schema_version", nothing) == MPF_RUNTIME_PROFILE_VERSION ||
        throw(ArgumentError("Cannot restore MPF source profile from an unsupported runtime envelope"))
    profile = get(envelope, "profile", nothing)
    profile isa AbstractDict || throw(ArgumentError("MPF runtime envelope has no source profile object"))
    source_version = get(envelope, "source_schema_version", nothing)
    source_version in (MPF_LEGACY_PROFILE_VERSION, "mpf-v5") ||
        throw(ArgumentError("Cannot restore unsupported MPF source schema version: $(source_version)"))
    return _materialize_json(profile)
end

function load_mpf_agent_profile(path::AbstractString)
    isfile(path) || throw(ArgumentError("MPF profile file does not exist: $path"))
    raw = load_agent_file(path)
    isempty(raw) && throw(ArgumentError("MPF profile file is empty or invalid: $path"))
    return migrate_mpf_profile(raw)
end

"""Normalize declared MPF tool IDs into non-executable capsule contracts."""
function mpf_tool_contracts(profile::AbstractDict)
    core_tools = get(profile, "core_tools", Dict{String, Any}())
    core_tools isa AbstractDict || return Dict{String, Any}[]
    families = get(core_tools, "tool_families", Dict{String, Any}())
    families isa AbstractDict || return Dict{String, Any}[]

    contracts = Dict{String, Any}[]
    seen = Set{String}()
    for (family_name, family) in pairs(families)
        family isa AbstractDict || continue
        raw_tools = get(family, "tools", Any[])
        raw_tools isa AbstractVector || continue
        for raw_tool in raw_tools
            raw_tool isa AbstractDict || continue
            tool_id = get(raw_tool, "id", nothing)
            tool_id isa AbstractString || continue
            id = String(tool_id)
            id in seen && continue
            push!(seen, id)
            input_schema = get(raw_tool, "input_schema", nothing)
            output_schema = get(raw_tool, "output_schema", nothing)
            has_io_schema = input_schema isa AbstractDict && output_schema isa AbstractDict
            push!(contracts, Dict{String, Any}(
                "id" => id,
                "version" => String(get(raw_tool, "version", "unversioned-profile")),
                "input_schema" => input_schema isa AbstractDict ? _materialize_json(input_schema) : Dict{String, Any}("type" => "object", "x-jl-schema-status" => "not-declared"),
                "output_schema" => output_schema isa AbstractDict ? _materialize_json(output_schema) : Dict{String, Any}("type" => "object", "x-jl-schema-status" => "not-declared"),
                "permissions" => ["operator-approval-required"],
                "provenance" => Dict{String, Any}(
                    "source" => "MPF profile declaration",
                    "family" => String(family_name),
                    "declared_tool" => _materialize_json(raw_tool),
                ),
                "contract_status" => has_io_schema ? "declared-unverified" : "declaration-only-missing-io-schema",
                "test_receipt" => nothing,
            ))
        end
    end
    return contracts
end

function get_llm_boot_prompt(agent_config::AbstractDict, target::AbstractString="generic_llm")
    profiles = get(agent_config, "llm_profiles", nothing)
    profiles isa AbstractDict || return ""

    profile = get(profiles, target, nothing)
    if profile isa AbstractDict
        prompt = get(profile, "boot_prompt", nothing)
        prompt isa AbstractString && return String(prompt)
    end

    generic = get(profiles, "generic_llm", nothing)
    if generic isa AbstractDict
        prompt = get(generic, "boot_prompt", nothing)
        prompt isa AbstractString && return String(prompt)
    end

    return ""
end

function _mpf_dict(value)
    value isa AbstractDict || return Dict{String, Any}()
    return Dict{String, Any}(string(key) => item for (key, item) in pairs(value))
end

function _mpf_strings(value)
    value isa AbstractVector && return [String(item) for item in value if item isa AbstractString]
    value isa AbstractString && return [String(value)]
    return String[]
end

function _mpf_float_or(value, default::Float64)
    value isa Real && return Float64(value)
    try
        return parse(Float64, string(value))
    catch
        return default
    end
end

"""
    resolve_mpf_state_profile(agent_data, state)

Resolve the active MPF operator's semantic payload by stable behavior-cell
number. The behavior engine supplies a model-neutral control coordinate; MPF
owns what that coordinate means for the selected operator.
"""
function resolve_mpf_state_profile(agent_data::AbstractDict, state::BehaviorState)
    # Accept the pre-MPF key as a migration fallback for third-party profiles.
    raw_root = get(
        agent_data,
        "mpf_state_profile",
        get(agent_data, "behavior_grid_profile", Dict{String, Any}()),
    )
    root = _mpf_dict(raw_root)
    defaults = _mpf_dict(get(root, "default", Dict{String, Any}()))
    entries = get(root, "states", Dict{String, Any}())
    entries = entries isa AbstractDict ? entries : Dict{String, Any}()

    raw = Dict{String, Any}()
    for key in (string(state.number), lpad(string(state.number), 2, '0'), state.id)
        candidate = get(entries, key, nothing)
        if candidate isa AbstractDict
            raw = _mpf_dict(candidate)
            break
        end
    end

    identity = get(agent_data, "identity", Dict{String, Any}())
    identity_name = identity isa AbstractDict ? get(identity, "name", "Operator") : "Operator"
    resolved = merge(defaults, raw)
    resolved["source"] = isempty(raw) ? "mpf_fallback" : "mpf_operator"
    resolved["profile_name"] = String(get(root, "name", identity_name))
    resolved["state_number"] = state.number
    resolved["state_id"] = state.id
    resolved["diagnostic_name"] = state.name
    resolved["label"] = String(get(resolved, "label", state.name))
    resolved["stance"] = String(get(resolved, "stance", "Match the user's needs while preserving the active operator identity."))
    resolved["delivery"] = _mpf_strings(get(resolved, "delivery", ["Use $(state.pacing) pacing with $(state.tone_bias) tone."]))
    resolved["lexical_palette"] = _mpf_strings(get(resolved, "lexical_palette", String[]))
    resolved["avoid"] = _mpf_strings(get(resolved, "avoid", String[]))
    resolved["lexical_rule"] = String(get(resolved, "lexical_rule", get(root, "lexical_rule", "Treat palette items as optional color; never force or repeat them mechanically.")))
    resolved["coding_style"] = String(get(resolved, "coding_style", get(root, "coding_signature", "Keep generated code correct, readable, and consistent with the active operator.")))
    return resolved
end

function mpf_sampling_bias(profile::AbstractDict)
    raw = get(profile, "sampling_bias", Dict{String, Any}())
    raw isa AbstractDict || (raw = Dict{String, Any}())
    return Dict{String, Float64}(
        "temperature" => clamp(_mpf_float_or(get(raw, "temperature", 0.0), 0.0), -0.35, 0.35),
        "top_p" => clamp(_mpf_float_or(get(raw, "top_p", 0.0), 0.0), -0.25, 0.25),
    )
end

function mpf_state_instructions(
    state::BehaviorState,
    profile::AbstractDict;
    engine_context=nothing,
)
    lines = String[
        "--- ACTIVE MPF OPERATOR STATE ---",
        "Behavior control cell: #$(state.number) [$(state.id)]. The number is authoritative; its generic behavior-grid name is diagnostic only.",
        "MPF profile: $(get(profile, "profile_name", "Operator"))",
        "MPF state: $(get(profile, "label", state.name))",
        "Stance: $(get(profile, "stance", ""))",
        "Expressiveness: $(round(state.expressiveness * 100; digits=1))%; pacing: $(state.pacing); memory adherence: $(state.memory_strictness).",
    ]

    if engine_context isa AbstractDict
        push!(
            lines,
            "JL lattice: trigger=$(get(engine_context, "trigger", "neutral")); " *
            "gait=$(get(engine_context, "gait", "walk")); " *
            "rhythm=$(get(engine_context, "rhythm", "trot")); " *
            "aperture=$(get(engine_context, "aperture", "BALANCED")); " *
            "drift=$(round(_mpf_float_or(get(engine_context, "drift_pressure", 0.0), 0.0); digits=3)).",
        )
        advisory = strip(string(get(engine_context, "advisory", "")))
        isempty(advisory) || push!(lines, "Engine advisory: $advisory")
    end

    delivery = _mpf_strings(get(profile, "delivery", String[]))
    isempty(delivery) || push!(lines, "Delivery: " * join(delivery, " | "))

    palette = _mpf_strings(get(profile, "lexical_palette", String[]))
    if !isempty(palette)
        push!(lines, "Optional lexical palette: " * join(palette, " · "))
        push!(lines, "Palette rule: $(get(profile, "lexical_rule", "Use naturally and sparingly."))")
    end

    coding_style = strip(String(get(profile, "coding_style", "")))
    isempty(coding_style) || push!(lines, "Code-generation signature: $coding_style")

    avoid = _mpf_strings(get(profile, "avoid", String[]))
    isempty(avoid) || push!(lines, "Avoid in this cell: " * join(avoid, " | "))
    return join(lines, "\n")
end

# Compatibility aliases for existing third-party JL integrations.
resolve_behavior_profile(agent_data::AbstractDict, state::BehaviorState) =
    resolve_mpf_state_profile(agent_data, state)
behavior_sampling_bias(profile::AbstractDict) = mpf_sampling_bias(profile)
behavior_instructions(state::BehaviorState, profile::AbstractDict; kwargs...) =
    mpf_state_instructions(state, profile; kwargs...)
