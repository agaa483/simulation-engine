"""
Runs queued simulations one at a time in a separate Julia process, so a long
or crashing simulation can't take the API down with it.
"""
mutable struct Runner
    const db::Database
    const queue::Channel{Int64}
    worker::Int  # process id, or 0 before the first simulation
end

function start_runner(db::Database)
    runner = Runner(db, Channel{Int64}(Inf), 0)
    foreach(id -> put!(runner.queue, id), requeue_unfinished(db))
    errormonitor(@async process_queue(runner))
    return runner
end

function process_queue(runner::Runner)
    for id in runner.queue
        try
            run_queued(runner, id)
        catch err
            @error "Could not process simulation $id" exception = (err, catch_backtrace())
        end
    end
end

function Base.close(runner::Runner)
    close(runner.queue)
    runner.worker in workers() && rmprocs(runner.worker; waitfor = 10)
    return
end

function run_queued(runner::Runner, id)
    config = claim_simulation(runner.db, id)
    config === nothing && return

    try
        cfg = request_config(config)
        profiles = remotecall_fetch(simulate_profiles, ready_worker!(runner), cfg)
        complete_simulation(runner.db, id, profiles)
    catch err
        # On shutdown the simulation stays marked as running and is requeued next time.
        isopen(runner.queue) || return
        @error "Simulation $id failed" exception = (err, catch_backtrace())
        fail_simulation(runner.db, id, error_message(err))
    end
    return
end

"Start the worker process if it isn't running, for example after a crash."
function ready_worker!(runner::Runner)
    if runner.worker == 0 || !(runner.worker in workers())
        project = Base.active_project()
        runner.worker = only(addprocs(1; exename = Base.julia_cmd(),
                                      exeflags = `--project=$project`))
        remotecall_fetch(Core.eval, runner.worker, Main, :(using TiltedBBL))
    end
    return runner.worker
end

error_message(err::RemoteException) = error_message(err.captured.ex)
error_message(::ProcessExitedException) = "The simulation process stopped unexpectedly."
error_message(err) = first(first(split(sprint(showerror, err), '\n')), 500)

"""
    simulate_profiles(cfg) -> (; times, z, u, v, b)

Run a simulation and average u, v and buoyancy over x and y. Each result has
one row per height and one column per saved time.
"""
function simulate_profiles(cfg::TiltedBBLConfig)
    mktempdir() do dir
        simulation = run_simulation(cfg; output_dir = dir)
        z = collect(Float64, znodes(simulation.model.grid, Center()))

        NCDataset(joinpath(dir, cfg.output.filename)) do ds
            times = collect(Float64, ds["time"][:])
            # One snapshot at a time, so large runs don't have to fit in memory.
            profiles(name) = reduce(hcat, [horizontal_mean(ds[name][:, :, :, n])
                                           for n in eachindex(times)])
            u, v, b = profiles("u"), profiles("V"), profiles("B")
            all(isfinite, u) && all(isfinite, v) && all(isfinite, b) ||
                error("The simulation became unstable.")
            return (; times, z, u, v, b)
        end
    end
end

horizontal_mean(field) =
    Float64.(vec(sum(field; dims = (1, 2))) ./ (size(field, 1) * size(field, 2)))
