"""
    ResponseCache(max_bytes)

In-memory cache of response bodies. When it is full, it drops the ones that
were used least recently.
"""
mutable struct ResponseCache
    const entries::Dict{String, Vector{UInt8}}
    const order::Vector{String}  # least recently used first
    const max_bytes::Int
    const lock::ReentrantLock
    bytes::Int
end

ResponseCache(max_bytes) =
    ResponseCache(Dict{String, Vector{UInt8}}(), String[], max_bytes, ReentrantLock(), 0)

"""
    fetch!(load, cache, key) -> (body, hit)

Return the cached body for `key`, or call `load() -> (body, keep)` and cache
the body if `keep` is true.

The lock is held while loading, so a simulation deleted in the meantime can't
be put back into the cache afterwards.
"""
function fetch!(load, cache::ResponseCache, key)
    lock(cache.lock) do
        if haskey(cache.entries, key)
            move_to_end!(cache.order, key)
            return cache.entries[key], true
        end
        body, keep = load()
        keep && store!(cache, key, body)
        return body, false
    end
end

function store!(cache::ResponseCache, key, body)
    length(body) > cache.max_bytes && return
    while cache.bytes + length(body) > cache.max_bytes
        remove!(cache, first(cache.order))
    end
    cache.entries[key] = body
    push!(cache.order, key)
    cache.bytes += length(body)
    return
end

function remove!(cache::ResponseCache, key)
    lock(cache.lock) do
        haskey(cache.entries, key) || return
        cache.bytes -= length(pop!(cache.entries, key))
        filter!(!=(key), cache.order)
        return
    end
end

function move_to_end!(order, key)
    filter!(!=(key), order)
    push!(order, key)
end
