"""
    z_face(gc::GridConfig, k)

Height of vertical cell face `k`, from 0 at the bottom (`k = 1`) to `Lz`
at the top (`k = Nz + 1`), with the thinnest cells at the bottom.
"""
function z_face(gc::GridConfig, k)
    h = (gc.Nz + 1 - k) / gc.Nz
    zeta = 1 + (h - 1) / gc.refinement
    sigma = (1 - exp(-gc.stretching * h)) / (1 - exp(-gc.stretching))
    return -gc.Lz * (zeta * sigma - 1)
end

"""
    build_grid(gc::GridConfig)

Construct a 3D rectilinear grid with stretched vertical coordinates.

The vertical stretching concentrates resolution near the bottom boundary,
which is critical for resolving the boundary layer. Uses a combination of
linear refinement and exponential stretching.

Returns a `RectilinearGrid` with periodic horizontal boundaries and a
bounded vertical dimension.
"""
function build_grid(gc::GridConfig)
    grid = RectilinearGrid(
        topology = (Periodic, Periodic, Bounded),
        size     = (gc.Nx, gc.Ny, gc.Nz),
        x        = (0, gc.Lx),
        y        = (0, gc.Ly),
        z        = k -> z_face(gc, k)
    )

    return grid
end
