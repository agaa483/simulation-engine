module TiltedBBL

using Oceananigans
using NCDatasets: NCDatasets  # enables NetCDFWriter
using Printf
using TOML

include("config.jl")
include("grid.jl")
include("physics.jl")
include("simulation.jl")
include("api/API.jl")

# Plotting needs a display, so it lives in ext/ and loads with `using GLMakie`.
function visualize_midplane end
function visualize_isosurface end

export GridConfig, PhysicsConfig, SimulationConfig, OutputConfig,
       TiltedBBLConfig, load_config, parse_config,
       build_grid,
       setup_buoyancy, setup_coriolis, setup_background_fields,
       constant_stratification, drag_u, drag_v,
       setup_boundary_conditions, setup_closure,
       build_model, set_initial_conditions!, compute_initial_timestep,
       setup_simulation, run_simulation,
       visualize_midplane, visualize_isosurface

end
