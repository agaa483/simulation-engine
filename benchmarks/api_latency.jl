# Time reading one simulation's results with and without the cache.
# It adds a simulation with made-up results to the database, then deletes it.
#
#   DATABASE_URL="..." julia --project=. benchmarks/api_latency.jl

using HTTP
using Printf
using TiltedBBL: API

const REQUESTS = 500

function measure(database_url; port = 8182)
    server = API.start(database_url; port)
    db, cache = server.db, server.cache
    id = API.insert_simulation(db, API.config_json(API.request_config("")))
    try
        API.claim_simulation(db, id)
        # The size of a default run: 64 heights, saved every 20 minutes for a day
        times = collect(0.0:1200.0:86400.0)
        z = collect(range(0.5, 99.5; length = 64))
        values() = randn(length(z), length(times))
        API.complete_simulation(db, id, (; times, z, u = values(), v = values(), b = values()))

        url = "http://127.0.0.1:$port/simulations/$id/profiles"
        size_kb = length(HTTP.get(url).body) / 1000

        function sample(expected; before = () -> nothing)
            map(1:REQUESTS) do _
                before()
                start = time_ns()
                response = HTTP.get(url)
                elapsed = (time_ns() - start) / 1e6
                @assert HTTP.header(response, "X-Cache") == expected
                return elapsed
            end
        end
        forget() = API.remove!(cache, API.profiles_key(id))
        sample("MISS"; before = forget)  # compile and warm up
        sample("HIT")

        @printf("%d requests each, %.0f KB response\n", REQUESTS, size_kb)
        @printf("%-12s %10s %10s\n", "", "Median", "95th pct")
        for (name, samples) in ("PostgreSQL" => sample("MISS"; before = forget),
                                "Cache" => sample("HIT"))
            sorted = sort(samples)
            @printf("%-12s %7.2f ms %7.2f ms\n", name,
                    sorted[end ÷ 2], sorted[ceil(Int, 0.95 * end)])
        end
    finally
        API.fail_simulation(db, id, "benchmark")
        API.delete_simulation(db, id)
        close(server)
    end
end

abspath(PROGRAM_FILE) == @__FILE__ && measure(ENV["DATABASE_URL"])
