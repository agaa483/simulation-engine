using HTTP
using JSON3
using TiltedBBL: API

function config_error(settings)
    try
        API.request_config(JSON3.write(settings))
        return nothing
    catch err
        err isa API.ApiError || rethrow()
        return err.status
    end
end

@testset "API settings" begin
    defaults = API.request_config("")
    @test defaults.grid.Nx == 64

    changed = API.request_config("""{"grid": {"Nx": 16}, "physics": {"V_inf": 0.2}}""")
    @test changed.grid.Nx == 16
    @test changed.grid.Ny == defaults.grid.Ny
    @test changed.physics.V_inf == 0.2

    @test API.request_config(API.config_json(changed)) == changed

    @test config_error((; grid = (; Nx = 1000))) == 400
    @test config_error((; grid = (; Nx = 16.5))) == 400
    @test config_error((; grid = (; Nx = "16"))) == 400
    @test config_error((; grid = (; Nx = true))) == 400
    @test config_error((; grid = 5)) == 400
    @test config_error((; grid = (; unknown = 1))) == 400
    @test config_error((; output = (; filename = "/tmp/x.nc"))) == 400
    @test config_error((; physics = (; z0 = 5))) == 400
    @test config_error((; simulation = (; stop_time_days = 10, output_interval_minutes = 1))) == 400
    @test config_error([1, 2]) == 400
    @test_throws API.ApiError API.request_config("not json")
end

@testset "response cache" begin
    cache = API.ResponseCache(10)
    body(n) = fill(0x01, n)
    fetch(key, n; keep = true) = last(API.fetch!(() -> (body(n), keep), cache, key))

    @test fetch("a", 4) == false
    @test fetch("a", 4) == true
    @test fetch("b", 4) == false

    # "a" was used more recently than "b", so "b" makes room for "c"
    @test fetch("a", 4) == true
    @test fetch("c", 4) == false
    @test fetch("a", 4) == true
    @test fetch("b", 4; keep = false) == false
    @test fetch("b", 4; keep = false) == false

    # Too big to cache, and doesn't push anything else out
    @test fetch("huge", 11) == false
    @test fetch("huge", 11) == false
    @test fetch("a", 4) == true

    API.remove!(cache, "a")
    @test fetch("a", 4) == false
    @test cache.bytes == sum(length, values(cache.entries)) <= 10
end

function wait_until_finished(get_simulation; timeout = 900)
    deadline = time() + timeout
    while time() < deadline
        simulation = get_simulation()
        simulation.status in ("completed", "failed") && return simulation
        sleep(1)
    end
    error("The simulation did not finish within $timeout seconds.")
end

function test_api(database_url)
    port = 8181
    server = API.start(database_url; port)
    db = server.db
    call(method, path, body = "") = HTTP.request(
        method, "http://127.0.0.1:$port$path", [], body; status_exception = false, retry = false)
    json(response) = JSON3.read(response.body)

    try
        @testset "errors" begin
            @test call("POST", "/simulations", "not json").status == 400
            @test call("POST", "/simulations", " "^100_000).status == 413
            @test call("GET", "/simulations/999").status == 404
            @test call("GET", "/simulations/abc").status == 404
            @test call("GET", "/simulations/999/profiles").status == 404
            @test call("DELETE", "/simulations/999").status == 404
            @test call("GET", "/simulations?limit=0").status == 400
            @test call("GET", "/nothing").status == 404
            @test call("PUT", "/simulations/1").status == 405
        end

        @testset "run a simulation" begin
            settings = (
                grid = (; Nx = 8, Ny = 8, Nz = 16),
                simulation = (; stop_time_days = 0.005, output_interval_minutes = 2),
            )
            created = call("POST", "/simulations", JSON3.write(settings))
            @test created.status == 202
            path = HTTP.header(created, "Location")
            @test path == "/simulations/$(json(created).id)"

            simulation = wait_until_finished(() -> json(call("GET", path)))
            @test simulation.status == "completed"
            @test simulation.error === nothing
            @test simulation.config.grid.Nx == 8
            @test simulation.finished_at !== nothing

            first_read = call("GET", "$path/profiles")
            second_read = call("GET", "$path/profiles")
            @test HTTP.header(first_read, "X-Cache") == "MISS"
            @test HTTP.header(second_read, "X-Cache") == "HIT"
            @test first_read.body == second_read.body

            results = json(first_read)
            @test length(results.z) == 16
            @test issorted(results.z)
            @test [p.time_seconds for p in results.profiles] ≈ [0, 120, 240, 360]
            @test all(length(p.v) == 16 for p in results.profiles)
            # Far from the bottom, the flow still moves at the background speed
            @test last(results.profiles[end].v) ≈ 0.1 rtol = 0.05

            @test only(json(call("GET", "/simulations")).simulations).id == simulation.id

            @test call("DELETE", path).status == 204
            @test call("GET", path).status == 404
            @test call("GET", "$path/profiles").status == 404
        end

        @testset "simulations in other states" begin
            config = API.config_json(API.request_config(""))
            # Inserted straight into the database, so the runner doesn't pick them up
            id = API.insert_simulation(db, config)
            path = "/simulations/$id"
            @test call("GET", "$path/profiles").status == 409

            @test API.claim_simulation(db, id) !== nothing
            @test API.claim_simulation(db, id) === nothing
            @test call("DELETE", path).status == 409

            # A simulation interrupted by a restart goes back in the queue
            @test API.requeue_unfinished(db) == [id]
            @test json(call("GET", path)).status == "queued"
            @test HTTP.header(call("GET", path), "X-Cache") == "MISS"

            API.fail_simulation(db, id, "It broke.")
            @test json(call("GET", path)).error == "It broke."
            @test HTTP.header(call("GET", path), "X-Cache") == "HIT"
            @test call("DELETE", path).status == 204
        end

        @testset "results are saved all at once or not at all" begin
            id = API.insert_simulation(db, API.config_json(API.request_config("")))
            API.claim_simulation(db, id)
            duplicate_heights = (times = [0.0], z = [1.0, 1.0], u = zeros(2, 1),
                                 v = zeros(2, 1), b = zeros(2, 1))
            @test_throws Exception API.complete_simulation(db, id, duplicate_heights)
            @test API.find_simulation(db, id).status == "running"
            @test isempty(API.find_profiles(db, id).profiles)
        end

        @testset "crashed simulation process" begin
            crashed = server.runner.worker
            API.Distributed.rmprocs(crashed)
            @test API.ready_worker!(server.runner) != crashed
        end
    finally
        close(server)
    end
end

@testset "API" begin
    if postgres_bin() === nothing
        get(ENV, "CI", "") == "true" && error("The API tests need PostgreSQL.")
        @warn "PostgreSQL isn't installed, so the API tests were skipped."
    else
        with_postgres(test_api)
    end
end
