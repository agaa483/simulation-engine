# Simulation Engine

A Julia engine and REST API for simulating the turbulent layer of water that forms along a
sloping sea floor. You send it settings, it runs the simulation in the background, and it
stores the results in PostgreSQL.

The physics runs on [Oceananigans.jl](https://github.com/CliMA/Oceananigans.jl) and follows its
[tilted bottom boundary layer example](https://github.com/CliMA/Oceananigans.jl/blob/v0.105.4/examples/tilted_bottom_boundary_layer.jl),
extended to 3D. This project adds typed configuration, tests, benchmarks and the API.

## How it works

1. `POST /simulations` checks the settings and adds the simulation to a queue in PostgreSQL.
2. A separate Julia process runs queued simulations one at a time, so a long or crashing run
   can't take the API down. If the server restarts, unfinished simulations are queued again.
3. The velocity and buoyancy are averaged at each height and saved to PostgreSQL.
4. Finished results never change, so the API keeps them in a 64 MB in-memory cache that drops
   the least recently used responses first.

## API

| Method | Path | What it does |
| --- | --- | --- |
| `POST` | `/simulations` | Queue a simulation |
| `GET` | `/simulations` | List recent simulations (`?limit=` up to 100) |
| `GET` | `/simulations/{id}` | Status and settings of one simulation |
| `GET` | `/simulations/{id}/profiles` | Results: average u, v and buoyancy by height and time |
| `DELETE` | `/simulations/{id}` | Delete a simulation that isn't running |

Settings you leave out use the values in [configs/default.toml](configs/default.toml). The
`X-Cache` header on a response says whether it came from the cache.

### Run it

You need Julia 1.10 and a PostgreSQL database.

```bash
julia --project=. -e 'using Pkg; Pkg.instantiate()'
DATABASE_URL="postgresql://user:password@localhost/tilted_bbl" julia --project=. api/server.jl
```

Then queue a small simulation and read its results:

```bash
curl -X POST localhost:8080/simulations \
  -d '{"grid": {"Nx": 16, "Ny": 8, "Nz": 16}, "simulation": {"stop_time_days": 0.01, "output_interval_minutes": 2}}'
curl localhost:8080/simulations/1
curl localhost:8080/simulations/1/profiles
```

The API has no login, so it only accepts connections from your own computer by default. Run
one server per database.

## Run a simulation without the API

```julia
using TiltedBBL
run_simulation("configs/small.toml")
```

This writes the full 3D fields to a NetCDF file. With `using GLMakie`, `visualize_midplane` and
`visualize_isosurface` turn that file into animations.

## Tests

```bash
julia --project=. -e 'using Pkg; Pkg.test()'
```

GitHub Actions runs the tests on every pull request and every push to `main`. They cover the
grid, physics and API, including a real simulation from request to stored results. The API
tests start a temporary PostgreSQL server and are skipped if PostgreSQL isn't installed.

## Performance

[benchmarks/run_benchmarks.jl](benchmarks/run_benchmarks.jl) times the drag law, model setup and
a full time step. [benchmarks/api_latency.jl](benchmarks/api_latency.jl) compares reading results
from PostgreSQL and from the cache. Each file says how to run it.

## Project structure

```
├── api/server.jl      # Starts the API
├── src/
│   ├── config.jl      # Typed settings
│   ├── grid.jl        # 3D grid, finest near the bottom
│   ├── physics.jl     # Buoyancy, rotation, drag
│   ├── simulation.jl  # Model setup, time stepping, NetCDF output
│   └── api/           # Routes, validation, database, cache, background runner
├── ext/               # Plotting, loaded with GLMakie
├── configs/           # Simulation settings
├── test/
└── benchmarks/
```
