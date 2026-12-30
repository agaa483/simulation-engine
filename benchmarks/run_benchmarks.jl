# Time the drag law, the setup functions and a full time step.
#
#   julia --project=benchmarks -e 'using Pkg; Pkg.develop(path="."); Pkg.instantiate()'
#   julia --project=benchmarks benchmarks/run_benchmarks.jl

using BenchmarkTools
using Oceananigans.TimeSteppers: time_step!
using Printf
using TiltedBBL

# The same drag law with settings read from an untyped dictionary, for comparison.
drag_u_untyped(x, y, t, u, v, p) = -p["cD"] * sqrt(u^2 + (v + p["V_inf"])^2) * u

cfg = load_config(joinpath(@__DIR__, "..", "configs", "default.toml"))
grid = build_grid(cfg.grid)
model = build_model(grid, cfg)
set_initial_conditions!(model, grid)
dt = compute_initial_timestep(grid, cfg.physics)
time_step!(model, dt)

typed = (; cD = 0.01, V_inf = 0.1)
untyped = Dict{String, Any}("cD" => 0.01, "V_inf" => 0.1)
u, v = 0.5, 0.3

# Ref(...)[] stops the compiler from working out the answer ahead of time.
results = [
    "drag_u, typed settings" =>
        @benchmark(drag_u(0.0, 0.0, 0.0, $(Ref(u))[], $(Ref(v))[], $(Ref(typed))[])),
    "drag_u, untyped dictionary" =>
        @benchmark(drag_u_untyped(0.0, 0.0, 0.0, $(Ref(u))[], $(Ref(v))[], $(Ref(untyped))[])),
    "build_grid" => @benchmark(build_grid($(cfg.grid))),
    "build_model" => @benchmark(build_model($grid, $cfg)),
    "one full time step" => @benchmark(time_step!($model, $dt)),
]

println("Julia $VERSION, $(Sys.cpu_info()[1].model), $(Threads.nthreads()) thread(s)")
@printf("%-28s %14s %12s\n", "", "Median", "Allocations")
for (name, trial) in results
    middle = median(trial)
    @printf("%-28s %14s %12d\n", name, BenchmarkTools.prettytime(middle.time), middle.allocs)
end
