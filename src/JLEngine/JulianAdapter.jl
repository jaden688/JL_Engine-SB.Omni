"""Normalize JulianMetaMorph CLI hunt/scout JSON without activating returned code."""
function normalize_julian_results(value; source_commit=nothing)
    parsed = value isa AbstractString ? _materialize_json(JSON3.read(value)) : _materialize_json(value)
    hits = parsed isa AbstractVector ? parsed : parsed isa AbstractDict ? get(parsed, "hits", Any[]) : Any[]
    hits isa AbstractVector || throw(ArgumentError("Julian result must contain a hits array"))
    normalized = Dict{String, Any}[]
    for hit in hits
        hit isa AbstractDict || continue
        repo = get(hit, "repo_full_name", nothing)
        path = get(hit, "path", nothing)
        repo isa AbstractString && path isa AbstractString || continue
        allowed = get(hit, "allowed", false) === true
        license = String(get(hit, "license_spdx", "UNKNOWN"))
        known_license = !(uppercase(strip(license)) in ("", "UNKNOWN", "NOASSERTION"))
        push!(normalized, Dict{String, Any}(
            "provenance" => Dict{String, Any}(
                "system" => "JulianMetaMorph",
                "repository" => String(repo),
                "path" => String(path),
                "language" => String(get(hit, "language", "")),
                "license_spdx" => license,
                "source_commit" => source_commit === nothing ? "not-reported" : String(source_commit),
                "source_sha" => String(get(hit, "sha", "not-reported")),
            ),
            "allowed_by_quarry" => allowed,
            "score" => get(hit, "score", 0.0),
            "symbols" => get(hit, "symbols", Any[]),
            "preview" => get(hit, "preview", ""),
            "promotion_status" => !allowed ? "blocked" : !known_license ? "manual_license_review_required" : "operator_review_required",
            "activation_status" => "not_activated",
        ))
    end
    return Dict{String, Any}(
        "source" => "JulianMetaMorph quarry",
        "hunt_id" => parsed isa AbstractDict ? get(parsed, "hunt_id", "") : "",
        "task" => parsed isa AbstractDict ? get(parsed, "task", "") : "",
        "candidates" => normalized,
        "activation_performed" => false,
    )
end

"""Run Julian's local, allow-listed quarry scout and return normalized provenance records."""
function scout_julian_quarry(julian_root::AbstractString, task::AbstractString; limit::Integer=8, db_path=nothing, python::AbstractString=get(ENV, "PYTHON", "python"))
    isempty(strip(task)) && throw(ArgumentError("scout task cannot be empty"))
    1 <= limit <= 100 || throw(ArgumentError("scout limit must be between 1 and 100"))
    root = abspath(String(julian_root))
    isdir(root) || throw(ArgumentError("JulianMetaMorph root does not exist: $root"))
    database = abspath(db_path === nothing ? joinpath(root, "data", "quarry.db") : String(db_path))
    isfile(database) || throw(ArgumentError("Julian quarry database does not exist: $database"))
    output = cd(root) do
        withenv("PYTHONPATH" => "src") do
            read(Cmd([String(python), "-m", "julian_metamorph.cli", "--db", database, "scout-task", String(task), "--limit", string(limit)]), String)
        end
    end
    return normalize_julian_results(output)
end
