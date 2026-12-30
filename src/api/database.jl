const SCHEMA = """
CREATE TABLE IF NOT EXISTS simulations (
    id          BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    status      TEXT NOT NULL DEFAULT 'queued'
                CHECK (status IN ('queued', 'running', 'completed', 'failed')),
    config      JSONB NOT NULL,
    error       TEXT,
    created_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
    started_at  TIMESTAMPTZ,
    finished_at TIMESTAMPTZ
);

CREATE TABLE IF NOT EXISTS profiles (
    simulation_id BIGINT NOT NULL REFERENCES simulations ON DELETE CASCADE,
    time_seconds  DOUBLE PRECISION NOT NULL,
    z             DOUBLE PRECISION NOT NULL,
    u             DOUBLE PRECISION NOT NULL,
    v             DOUBLE PRECISION NOT NULL,
    b             DOUBLE PRECISION NOT NULL,
    PRIMARY KEY (simulation_id, time_seconds, z)
);
"""

"One PostgreSQL connection. The lock keeps requests out of each other's transactions."
struct Database
    conn::LibPQ.Connection
    lock::ReentrantLock
end

function Database(url::AbstractString)
    db = Database(LibPQ.Connection(url), ReentrantLock())
    LibPQ.execute(db.conn, SCHEMA)
    return db
end

Base.close(db::Database) = close(db.conn)

function query(db::Database, sql, params = Any[])
    lock(db.lock) do
        LibPQ.status(db.conn) == LibPQ.libpq_c.CONNECTION_OK || LibPQ.reset!(db.conn)
        return collect(LibPQ.execute(db.conn, sql, params))
    end
end

function transaction(f, db::Database)
    lock(db.lock) do
        query(db, "BEGIN")
        try
            result = f()
            query(db, "COMMIT")
            return result
        catch
            query(db, "ROLLBACK")
            rethrow()
        end
    end
end

utc(column) =
    "to_char($column AT TIME ZONE 'UTC', 'YYYY-MM-DD\"T\"HH24:MI:SS\"Z\"') AS $column"
const TIMES = join(utc.(("created_at", "started_at", "finished_at")), ", ")

times(row) = (
    created_at = row.created_at,
    started_at = row.started_at,
    finished_at = row.finished_at,
)

function insert_simulation(db::Database, config)
    rows = query(db, "INSERT INTO simulations (config) VALUES (\$1::jsonb) RETURNING id",
                 Any[config])
    return only(rows).id
end

function list_simulations(db::Database, limit)
    rows = query(db, "SELECT id, status, $TIMES FROM simulations ORDER BY id DESC LIMIT \$1",
                 Any[limit])
    return [(; id = row.id, status = row.status, times(row)...) for row in rows]
end

"Return a simulation, or `nothing` if it doesn't exist."
function find_simulation(db::Database, id)
    rows = query(db, """
        SELECT id, status, config::text AS config, error, $TIMES
        FROM simulations WHERE id = \$1
        """, Any[id])
    isempty(rows) && return nothing
    row = only(rows)
    config = JSON3.read(row.config, Dict{String, Any})
    return (; id = row.id, status = row.status, config, error = row.error, times(row)...)
end

"Return the horizontally averaged profiles, one entry per saved time."
function find_profiles(db::Database, id)
    rows = query(db, """
        SELECT time_seconds,
               array_agg(z ORDER BY z) AS z,
               array_agg(u ORDER BY z) AS u,
               array_agg(v ORDER BY z) AS v,
               array_agg(b ORDER BY z) AS b
        FROM profiles WHERE simulation_id = \$1
        GROUP BY time_seconds ORDER BY time_seconds
        """, Any[id])
    numbers(column) = collect(Float64, column)
    return (
        simulation_id = id,
        z = isempty(rows) ? Float64[] : numbers(first(rows).z),
        profiles = [(time_seconds = row.time_seconds, u = numbers(row.u),
                     v = numbers(row.v), b = numbers(row.b)) for row in rows],
    )
end

"Delete a simulation unless it is running. Returns whether it was deleted."
function delete_simulation(db::Database, id)
    rows = query(db, """
        DELETE FROM simulations WHERE id = \$1 AND status <> 'running' RETURNING id
        """, Any[id])
    return !isempty(rows)
end

"Mark a queued simulation as running and return its config, or `nothing` if it was deleted."
function claim_simulation(db::Database, id)
    rows = query(db, """
        UPDATE simulations SET status = 'running', started_at = now()
        WHERE id = \$1 AND status = 'queued' RETURNING config::text AS config
        """, Any[id])
    return isempty(rows) ? nothing : only(rows).config
end

"Queue simulations that a restart interrupted, and return the ids of all queued ones."
function requeue_unfinished(db::Database)
    query(db, """
        UPDATE simulations SET status = 'queued', started_at = NULL WHERE status = 'running'
        """)
    rows = query(db, "SELECT id FROM simulations WHERE status = 'queued' ORDER BY id")
    return [row.id for row in rows]
end

"Save the profiles and mark the simulation as completed, both or neither."
function complete_simulation(db::Database, id, profiles)
    (; times, z, u, v, b) = profiles
    transaction(db) do
        query(db, """
            INSERT INTO profiles (simulation_id, time_seconds, z, u, v, b)
            SELECT \$1::bigint, * FROM unnest(
                \$2::float8[], \$3::float8[], \$4::float8[], \$5::float8[], \$6::float8[])
            """,
            Any[id, repeat(times; inner = length(z)), repeat(z; outer = length(times)),
                vec(u), vec(v), vec(b)])
        query(db, """
            UPDATE simulations SET status = 'completed', finished_at = now() WHERE id = \$1
            """, Any[id])
    end
    return
end

function fail_simulation(db::Database, id, message)
    query(db, """
        UPDATE simulations SET status = 'failed', error = \$2, finished_at = now()
        WHERE id = \$1
        """, Any[id, message])
    return
end
