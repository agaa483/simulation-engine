const CACHE_BYTES = 64 * 1024^2
const MAX_BODY_BYTES = 64 * 1024

"A running API server. Stop it with `close`, or block until it stops with `wait`."
struct Server
    http::HTTP.Server
    db::Database
    runner::Runner
    cache::ResponseCache
end

"""
    start(database_url; host = "127.0.0.1", port = 8080) -> Server

Connect to PostgreSQL, create the tables if needed, and start serving requests.
"""
function start(database_url; host = "127.0.0.1", port = 8080)
    db = Database(database_url)
    runner = start_runner(db)
    cache = ResponseCache(CACHE_BYTES)
    http = HTTP.serve!(router(db, runner, cache), host, port)
    return Server(http, db, runner, cache)
end

Base.wait(server::Server) = wait(server.http)

function Base.close(server::Server)
    close(server.http)
    close(server.runner)
    close(server.db)
end

function router(db, runner, cache)
    routes = HTTP.Router(
        _ -> json_response(404, (; error = "Not found.")),
        _ -> json_response(405, (; error = "Method not allowed.")),
    )
    add(method, path, handler) =
        HTTP.register!(routes, method, path, request -> respond(handler, request))

    add("POST", "/simulations", request -> create(db, runner, request))
    add("GET", "/simulations", request -> list(db, request))
    add("GET", "/simulations/{id}", request -> show_simulation(db, cache, request))
    add("GET", "/simulations/{id}/profiles", request -> show_profiles(db, cache, request))
    add("DELETE", "/simulations/{id}", request -> delete(db, cache, request))
    return routes
end

function respond(handler, request)
    try
        return handler(request)
    catch err
        err isa ApiError && return json_response(err.status, (; error = err.message))
        @error "Request failed" exception = (err, catch_backtrace())
        return json_response(500, (; error = "Something went wrong."))
    end
end

function create(db, runner, request)
    length(request.body) > MAX_BODY_BYTES && throw(ApiError(413, "The request is too large."))
    cfg = request_config(request.body)
    id = insert_simulation(db, config_json(cfg))
    put!(runner.queue, id)
    return json_response(202, (; id, status = "queued"), "Location" => "/simulations/$id")
end

function list(db, request)
    params = HTTP.URIs.queryparams(HTTP.URIs.URI(request.target))
    limit = tryparse(Int, get(params, "limit", "20"))
    limit !== nothing && 1 <= limit <= 100 ||
        throw(ApiError(400, "limit must be a whole number from 1 to 100."))
    return json_response(200, (; simulations = list_simulations(db, limit)))
end

function show_simulation(db, cache, request)
    id = simulation_id(request)
    body, hit = fetch!(cache, simulation_key(id)) do
        simulation = existing_simulation(db, id)
        # Queued and running simulations still change, so they aren't cached.
        return to_json(simulation), simulation.status in ("completed", "failed")
    end
    return cached_response(body, hit)
end

function show_profiles(db, cache, request)
    id = simulation_id(request)
    body, hit = fetch!(cache, profiles_key(id)) do
        status = existing_simulation(db, id).status
        status == "completed" ||
            throw(ApiError(409, "The simulation is $status, so it has no results."))
        return to_json(find_profiles(db, id)), true
    end
    return cached_response(body, hit)
end

function delete(db, cache, request)
    id = simulation_id(request)
    if !delete_simulation(db, id)
        existing_simulation(db, id)
        throw(ApiError(409, "A running simulation can't be deleted."))
    end
    remove!(cache, simulation_key(id))
    remove!(cache, profiles_key(id))
    return HTTP.Response(204)
end

simulation_key(id) = "simulation/$id"
profiles_key(id) = "profiles/$id"

not_found() = throw(ApiError(404, "Simulation not found."))

function simulation_id(request)
    id = tryparse(Int64, HTTP.getparams(request)["id"])
    return id === nothing ? not_found() : id
end

function existing_simulation(db, id)
    simulation = find_simulation(db, id)
    return simulation === nothing ? not_found() : simulation
end

to_json(value) = Vector{UInt8}(JSON3.write(value))

json_response(status, value, headers...) =
    HTTP.Response(status, ["Content-Type" => "application/json", headers...], to_json(value))

cached_response(body, hit) = HTTP.Response(
    200,
    ["Content-Type" => "application/json", "X-Cache" => hit ? "HIT" : "MISS"],
    body,
)
