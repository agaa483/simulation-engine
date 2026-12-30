"""
REST API for queueing simulations and reading their results.

Simulations and results are stored in PostgreSQL. Finished ones never change,
so their responses are also kept in an in-memory cache.
"""
module API

using Distributed
using HTTP
using JSON3
using LibPQ
using NCDatasets: NCDataset
using Oceananigans: Center, znodes
using TOML

using ..TiltedBBL: TiltedBBLConfig, parse_config, run_simulation, z_face

"An error to report to the client with an HTTP status code."
struct ApiError <: Exception
    status::Int
    message::String
end

include("validation.jl")
include("cache.jl")
include("database.jl")
include("runner.jl")
include("routes.jl")

end
