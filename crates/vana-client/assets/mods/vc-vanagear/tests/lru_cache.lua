-- Capped cache stays bounded without scanning on every get.

local lru = require("src.build.lru")

local store = {}
local c = lru.new(3)
lru.set(c, store, "a", 1)
lru.set(c, store, "b", 2)
lru.set(c, store, "c", 3)
lru.set(c, store, "d", 4)
assert(store.d == 4 and c.n == 3)
local left = (store.a and 1 or 0) + (store.b and 1 or 0) + (store.c and 1 or 0)
assert(left == 2, "one of a/b/c evicted")
lru.set(c, store, "miss", false)
assert(store["miss"] == false)
assert(lru.get(c, store, "a") == store.a, "get does not disturb entries")