"Directory holding PostgreSQL's server programs, or `nothing` if it isn't installed."
function postgres_bin()
    initdb = Sys.which("initdb")
    initdb === nothing || return dirname(initdb)
    versions = "/usr/lib/postgresql"  # Debian and Ubuntu keep these off the PATH
    isdir(versions) || return nothing
    return joinpath(versions, last(sort(readdir(versions); by = v -> parse(Int, v))), "bin")
end

"Run `f(database_url)` against a temporary PostgreSQL server, then delete it."
function with_postgres(f)
    bin = postgres_bin()
    mktempdir() do dir
        data = joinpath(dir, "data")
        run(pipeline(`$bin/initdb -D $data -U tester --auth=trust`; stdout = devnull))
        options = "-k $dir -c listen_addresses=''"
        run(pipeline(`$bin/pg_ctl -D $data -l $dir/log -o $options -w start`; stdout = devnull))
        try
            return f("host=$dir user=tester dbname=postgres")
        finally
            run(pipeline(`$bin/pg_ctl -D $data -m immediate stop`; stdout = devnull))
        end
    end
end
