# These run at every bottom grid point on every step, so they must stay fast.
@testset "drag and stratification stay type-stable and allocation-free" begin
    drag = (; cD = 0.01, V_inf = 0.1)
    background = (; zhat = (0.05, 0.0, 0.99), N2 = 1e-5)
    allocations(f, args...) = @allocated f(args...)

    for (f, p, args) in (
        (drag_u, drag, (0.0, 0.0, 0.0, 0.5, 0.3)),
        (drag_v, drag, (0.0, 0.0, 0.0, 0.5, 0.3)),
        (constant_stratification, background, (0.0, 0.0, 0.0, 0.0)),
    )
        @test @inferred(f(args..., p)) isa Float64
        allocations(f, args..., p)  # compile first
        @test allocations(f, args..., p) == 0
    end
end
