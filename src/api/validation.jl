const DEFAULT_CONFIG = joinpath(@__DIR__, "..", "..", "configs", "default.toml")

# Settings a request may change, with the smallest and largest value allowed.
const LIMITS = Dict(
    "grid" => Dict(
        "Lx" => (1, 10_000),
        "Ly" => (1, 10_000),
        "Lz" => (1, 10_000),
        "Nx" => (8, 128),
        "Ny" => (8, 128),
        "Nz" => (8, 128),
        "refinement" => (1, 10),
        "stretching" => (0.1, 50),
    ),
    "physics" => Dict(
        "theta_deg" => (0, 45),
        "N2" => (0, 1e-2),
        "V_inf" => (1e-3, 10),
        "z0" => (1e-6, 10),
        "kappa_vk" => (0.1, 1),
        "nu" => (1e-7, 1),
        "kappa" => (1e-7, 1),
        "f" => (-1e-2, 1e-2),
    ),
    "simulation" => Dict(
        "stop_time_days" => (1e-3, 10),
        "max_dt_change" => (1, 2),
        "cfl" => (0.01, 1),
        "progress_interval" => (1, 1_000_000),
        "output_interval_minutes" => (1, 1440),
    ),
)
const WHOLE_NUMBERS = ("Nx", "Ny", "Nz", "progress_interval")
const MAX_SNAPSHOTS = 1000

invalid(message) = throw(ApiError(400, message))

"""
    request_config(body) -> TiltedBBLConfig

Read a JSON request body and apply its settings on top of the defaults.
Throws a 400 `ApiError` if any setting is unknown or out of range.
"""
function request_config(body)
    settings = try
        JSON3.read(isempty(body) ? "{}" : body, Dict{String, Any})
    catch
        invalid("The request body must be a JSON object.")
    end

    config = TOML.parsefile(DEFAULT_CONFIG)
    for (section, values) in settings
        haskey(LIMITS, section) || invalid("Unknown section: $section.")
        values isa AbstractDict || invalid("$section must be a JSON object.")
        for (name, value) in values
            check_setting(section, name, value)
            config[section][name] = value
        end
    end

    cfg = parse_config(config)
    check_combination(cfg)
    return cfg
end

function check_setting(section, name, value)
    haskey(LIMITS[section], name) || invalid("Unknown setting: $section.$name.")
    low, high = LIMITS[section][name]
    value isa Real && !(value isa Bool) && low <= value <= high ||
        invalid("$section.$name must be a number from $low to $high.")
    name in WHOLE_NUMBERS && !isinteger(value) &&
        invalid("$section.$name must be a whole number.")
end

function check_combination(cfg::TiltedBBLConfig)
    # The drag law takes log(height / z0), so the lowest point must be above z0.
    lowest_point = z_face(cfg.grid, 2) / 2
    lowest_point >= 2 * cfg.physics.z0 ||
        invalid("physics.z0 must be at most half the height of the lowest grid point " *
                "($(round(lowest_point; sigdigits = 3)) m).")

    minutes = cfg.simulation.stop_time_days * 1440
    minutes / cfg.simulation.output_interval_minutes <= MAX_SNAPSHOTS ||
        invalid("These settings would save more than $MAX_SNAPSHOTS snapshots.")
end

"JSON for the settings a request can change. `request_config` reads it back."
function config_json(cfg::TiltedBBLConfig)
    fields(section) = Dict(name => getfield(section, name)
                           for name in fieldnames(typeof(section)))
    return JSON3.write((
        grid = fields(cfg.grid),
        physics = fields(cfg.physics),
        simulation = fields(cfg.simulation),
    ))
end
