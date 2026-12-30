# Start the API:
#   DATABASE_URL="postgresql://user@localhost/tilted_bbl" julia --project=. api/server.jl

using TiltedBBL

haskey(ENV, "DATABASE_URL") || error("Set DATABASE_URL to a PostgreSQL connection string.")

host = get(ENV, "HOST", "127.0.0.1")
port = parse(Int, get(ENV, "PORT", "8080"))
server = TiltedBBL.API.start(ENV["DATABASE_URL"]; host, port)
println("Listening on http://$host:$port")
wait(server)
