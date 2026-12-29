@testset "Simulation Setup" begin
    cfg = load_config(joinpath(@__DIR__, "..", "configs", "default.toml"))
    grid = build_grid(cfg.grid)

    @testset "model construction" begin
        model = build_model(grid, cfg)

        @test model.grid === grid
        @test :b in keys(model.tracers)
        @test haskey(model.velocities, :u)
        @test haskey(model.velocities, :v)
        @test haskey(model.velocities, :w)
    end

    @testset "initial conditions" begin
        model = build_model(grid, cfg)
        set_initial_conditions!(model, grid)

        # After setting initial conditions, u and w should be non-zero
        @test maximum(abs, model.velocities.u) > 0
        @test maximum(abs, model.velocities.w) > 0
    end

    @testset "initial timestep" begin
        dt = compute_initial_timestep(grid, cfg.physics)

        # Timestep should be positive and finite
        @test dt > 0
        @test isfinite(dt)
    end

    @testset "simulation configuration" begin
        model = build_model(grid, cfg)
        set_initial_conditions!(model, grid)

        output_dir = mktempdir()
        simulation = setup_simulation(model, grid, cfg; output_dir)

        expected_stop = cfg.simulation.stop_time_days * 86400.0

        @test simulation.stop_time == expected_stop
        @test haskey(simulation.callbacks, :wizard)
        @test haskey(simulation.callbacks, :progress)
        @test haskey(simulation.output_writers, :fields)
    end

    @testset "short run from start to finish" begin
        small = load_config(joinpath(@__DIR__, "..", "configs", "small.toml"))
        output_dir = mktempdir()
        simulation = run_simulation(small; output_dir)

        @test time(simulation) ≈ small.simulation.stop_time_days * 86400
        @test isfinite(maximum(abs, simulation.model.velocities.w))

        NCDataset(joinpath(output_dir, small.output.filename)) do ds
            @test issubset(["u", "V", "w", "B", "ωy"], keys(ds))
            @test size(ds["V"])[1:3] == (small.grid.Nx, small.grid.Ny, small.grid.Nz)
            @test length(ds["time"]) > 1
            @test all(isfinite, ds["V"][:, :, :, end])
        end
    end
end
