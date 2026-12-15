-- ============================================================
--  Smalland Randomizer  (UE4SS Lua mod)
--  Every creature that spawns becomes a random creature, and every
--  item dropped in the world becomes a random item.
--
--  Hotkeys (chosen not to clash with SmallandNameDumper's F6/F7):
--    Ctrl+Shift+R  toggle randomizer on/off
--    F8            toggle random creature colors on/off
--    Ctrl+Shift+D  log details of the creature nearest to you (for testing)
--    Ctrl+Shift+T  print pool sizes to the UE4SS console / log
-- ============================================================

local Config = require("config")
local Pools  = require("pools")

local TAG = "[SmallandRandomizer] "
local function log(msg) print(TAG .. tostring(msg) .. "\n") end

math.randomseed(os.time())
for _ = 1, 5 do math.random() end

-- "Is this loaded?" memory. Looking up something that ISN'T loaded is slow,
-- and choosing a creature could ask thousands of times per swap (5 tries x 6
-- picks x a 70-card deck). A "not loaded" answer for a /Game/ path is
-- remembered for 60 s; it's forgotten as soon as the mod loads that package
-- or the game spawns that creature type.
do
    local rawFind, rawLoad = StaticFindObject, LoadAsset
    local Miss = {}
    _G.__FindMiss = Miss
    if rawFind then
        StaticFindObject = function(path)
            if type(path) == "string" and path:find("^/Game/") then
                local t = Miss[path]
                if t and os.clock() - t < 60 then return nil end
                local r = rawFind(path)
                local ok, isValid = pcall(function() return r and r:IsValid() end)
                if ok and isValid then Miss[path] = nil; return r end
                Miss[path] = os.clock()
                return r
            end
            return rawFind(path)
        end
    end
    if rawLoad then
        LoadAsset = function(assetPath, ...)
            local pkg = type(assetPath) == "string" and (assetPath:match("^(.-)%.") or assetPath) or nil
            if pkg then
                for k in pairs(Miss) do
                    if k:sub(1, #pkg) == pkg then Miss[k] = nil end
                end
            end
            return rawLoad(assetPath, ...)
        end
    end
end

-- Lua memory cleanup in small steps (generational mode suits the many
-- short-lived objects the game hands the mod), instead of a periodic big
-- cleanup that froze the game for ~0.4 s every minute or so.
pcall(function() collectgarbage("generational") end)
local Seen = {}   -- small lookup tables (kept in one place: Lua allows 200 top-level names)
local Enabled  = true
local LoadTime = os.time()

-- ------------------------------------------------------------
-- Performance log (Config.PerfLog): every hook and loop of this mod is timed,
-- and every 15 s the log shows how much game time the mod used, its slowest
-- single step (e.g. loading one creature type), and how many freezes the
-- game had. Turns "it lags" into numbers.
-- ------------------------------------------------------------
local Perf = { cost = {}, calls = {}, worst = 0, worstWhat = "", note = "",
               hitches = 0, worstHitch = 0, hitchNote = "" }
local function perfAdd(name, dt)
    Perf.cost[name] = (Perf.cost[name] or 0) + dt
    Perf.calls[name] = (Perf.calls[name] or 0) + 1
    if dt > Perf.worst then
        Perf.worst = dt
        Perf.worstWhat = name .. (Perf.note ~= "" and (" (" .. Perf.note .. ")") or "")
    end
end
local function perfWrap(name, fn)
    return function(...)
        local t = os.clock()
        Perf.note = ""
        local r = fn(...)
        perfAdd(name, os.clock() - t)
        return r
    end
end
do
    local rawLoop, rawBegin, rawEnd = LoopInGameThreadWithDelay, RegisterBeginPlayPostHook, RegisterEndPlayPostHook
    local function label(fn, kind)
        local ok, info = pcall(debug.getinfo, fn, "S")
        return kind .. "@" .. ((ok and info and info.linedefined) or "?")
    end
    if rawLoop then
        LoopInGameThreadWithDelay = function(ms, fn) return rawLoop(ms, perfWrap(label(fn, "loop"), fn)) end
    end
    if rawBegin then
        RegisterBeginPlayPostHook = function(fn) return rawBegin(perfWrap("creature-appears", fn)) end
    end
    if rawEnd then
        RegisterEndPlayPostHook = function(fn) return rawEnd(perfWrap("creature-gone", fn)) end
    end
end

-- ------------------------------------------------------------
-- Helpers
-- ------------------------------------------------------------
local function valid(o)
    local t = type(o)
    if t ~= "userdata" and t ~= "table" then return false end
    local ok, r = pcall(function() return o.IsValid ~= nil and o:IsValid() end)
    return ok and r == true
end

local function has(str, list)
    if not str then return false end
    for _, p in ipairs(list or {}) do
        if str:find(p, 1, true) then return true end
    end
    return false
end

-- "BlueprintGeneratedClass /Game/A/B.B_C" -> "/Game/A/B.B_C"
local function classPath(obj)
    local ok, full = pcall(function() return obj:GetClass():GetFullName() end)
    if not ok or not full then return nil end
    return full:match("^%S+%s+(.+)$") or full
end

local function className(obj)
    if obj == nil then return nil end
    local ok, n = pcall(function() return obj:GetClass():GetFName():ToString() end)
    if ok and type(n) == "string" and n ~= "" and n ~= "None" then return n end
    return nil
end

local function inGrace()
    return os.time() - LoadTime < (Config.LoadGraceSeconds or 0)
end

local function isBoss(path) return has(path, Config.Bosses) end

-- ------------------------------------------------------------
-- Persistence for classes found in play that aren't in pools.lua
-- ------------------------------------------------------------
local ScriptDir = (debug.getinfo(1, "S").source:match("^@?(.*[\\/])")) or ""
local ModDir = ScriptDir:gsub("[Ss]cripts[\\/]$", "")
local CreatureFile = ModDir .. "discovered_creatures.txt"
local ItemFile     = ModDir .. "discovered_items.txt"

local function readLines(path)
    local out, f = {}, io.open(path, "r")
    if not f then return out end
    for line in f:lines() do
        line = line:gsub("^%s+", ""):gsub("%s+$", "")
        if line ~= "" then out[#out + 1] = line end
    end
    f:close()
    return out
end

local function appendLine(path, line)
    local f = io.open(path, "a")
    if f then f:write(line .. "\n"); f:close() end
end

-- ------------------------------------------------------------
-- Pools
-- ------------------------------------------------------------
local function newPool() return { set = {}, list = {} } end
local CreaturePool, ItemPool = newPool(), newPool()
local KnownCreatures, KnownItems = {}, {}   -- everything ever seen, incl. excluded

local function poolAdd(pool, v)
    if not v or pool.set[v] then return end
    pool.set[v] = true
    pool.list[#pool.list + 1] = v
end

local function poolRemove(pool, v)
    if not pool.set[v] then return end
    pool.set[v] = nil
    for i, x in ipairs(pool.list) do
        if x == v then table.remove(pool.list, i) break end
    end
end

local function poolPick(pool, avoid)
    local n = #pool.list
    if n == 0 or (n == 1 and pool.list[1] == avoid) then return nil end
    for _ = 1, 10 do
        local v = pool.list[math.random(n)]
        if v ~= avoid then return v end
    end
end

-- Helper classes that live in the creature folders but are not creatures
-- (same filter the Clover save editor uses).
local CreatureJunk = { "Trail", "FX", "Footstep", "Zoom", "Matinee", "Spawner", "Manager",
    "Cosmetic", "BP_CS_", "BP_CM_", "BP_PM_", "Shake", "Cine", "Rider", "BaseAnt",
    "Abilities", "Animation" }

local function creatureAllowedInPool(path)
    if has(path:match("[^/]+$"), CreatureJunk) then return false end
    if has(path, Config.CreatureExclude) then return false end
    if has(path, Config.ColorOnlyCreatures) then return false end
    -- bosses only come out of swaps when Config.BossesInMix is true; those in
    -- RareCreatures (goshawk, adult rufous) then only at their rare chance
    if isBoss(path) and not (Config.BossesInMix or Config.AllowBossesInPool) then return false end
    return true
end

local function addCreature(path)
    KnownCreatures[path] = true
    if creatureAllowedInPool(path) then poolAdd(CreaturePool, path) end
end

local function addItem(path)
    KnownItems[path] = true
    if not has(path, Config.ItemPoolExclude) then poolAdd(ItemPool, path) end
end

for _, p in ipairs(Pools.Creatures) do addCreature(p) end
for _, p in ipairs(readLines(CreatureFile)) do addCreature(p) end
for _, p in ipairs(Pools.Items) do addItem(p) end
for _, p in ipairs(readLines(ItemFile)) do addItem(p) end

local function learn(path, known, add, file, kind)
    if known[path] or Config.LearnNewTypes == false then return end
    add(path)
    appendLine(file, path)
    log("New " .. kind .. " class added to pool: " .. path)
end

-- ------------------------------------------------------------
-- Spawning
-- ------------------------------------------------------------
local ClassCache = {}
local PreloadFinished = false   -- set when the start-up preload is done
local LoadErrorShown = false
-- Loading types the game hasn't loaded yet gives far more variety, but one
-- load crashed the game ("Could not find SuperStruct BP_Damselfly_C to
-- create BP_Dragonfly1_C"). So:
--  * types in Config.NeverLoad (and never_load.txt) are never loaded;
--  * before each load the mod writes the type to loading_now.txt and deletes
--    it afterwards. If the game crashes mid-load, the file is still there on
--    the next start, and that type is added to never_load.txt for good.
local LoadingNowFile = ModDir .. "loading_now.txt"
local NeverLoadFile  = ModDir .. "never_load.txt"
local NeverLoad = {}
for _, n in ipairs(Config.NeverLoad or {}) do NeverLoad[#NeverLoad + 1] = n end
for _, n in ipairs(readLines(NeverLoadFile)) do NeverLoad[#NeverLoad + 1] = n end
do
    local crashed = readLines(LoadingNowFile)
    if #crashed > 0 then
        for _, n in ipairs(crashed) do
            NeverLoad[#NeverLoad + 1] = n
            appendLine(NeverLoadFile, n)
            log("The game crashed while loading " .. n .. " last time; it will never be loaded again")
        end
        os.remove(LoadingNowFile)
    end
end

local function mayLoad(path, isCreature)
    if isCreature and Config.LoadUnloadedCreatures == false then return false end
    if not isCreature and Config.LoadUnloadedItems == false then return false end
    return not has(path, NeverLoad)
end

-- ---- creature families ----
-- Children are learned from creatures in memory (what each one is built on)
-- and saved, so they're known in later sessions too.
local ChildFile = ModDir .. "child_creatures.txt"
local ChildTypes = {}
for _, n in ipairs(readLines(ChildFile)) do ChildTypes[n] = true end

local function isChildType(path)
    if has(path, Config.SafeToLoad) then return false end
    if ChildTypes[path] then return true end
    if path:find("/Game/Pawns/", 1, true) and has(path, Config.ChildTypePatterns) then return true end
    if has(path, Config.KnownChildCreatures) then return true end
    return false
end

-- Look at every creature type currently in memory and record which ones are
-- built on another creature.
-- Learned parents: "child|parent" lines, read from creatures the game has
-- had in memory (e.g. the rufous chick). The child loader uses these like
-- Config.ChildParents, so any child the game has ever loaded can afterwards
-- be loaded by the mod the safe way.
local ParentFile = ModDir .. "child_parents.txt"
local LearnedParents = {}
for _, line in ipairs(readLines(ParentFile)) do
    local c, p = line:match("^(.-)|(.+)$")
    if c and p then LearnedParents[c] = p end
end
local ChildQueueDirty = false

local function learnParent(path, cls)
    if LearnedParents[path] or (Config.ChildParents or {})[path] then return end
    local supPath = ""
    pcall(function() supPath = cls:GetSuperStruct():GetFullName() or "" end)
    local p = supPath:match("^%S+%s+(/Game/Pawns/Animals/[^/]+/%S+)$")
    if p then
        LearnedParents[path] = p
        appendLine(ParentFile, path .. "|" .. p)
        ChildQueueDirty = true
        log(("Learned: %s is built on %s; the mod can load it safely from now on"):format(
            path:match("([^/.]+)%.") or path, p:match("([^/.]+)%.") or p))
    end
end

-- Only types known to be in memory are looked at (the mod loaded them, or the
-- game spawned one), and each type only once: a class's parent never changes.
-- (Looking up every type each minute was a 2.5 s freeze.)
Seen.FamilyChecked = {}
local function loadedClassFor(path)
    local c = ClassCache[path]
    if valid(c) then return c end
    if _G.__SeenSpawned and __SeenSpawned[path] then
        c = StaticFindObject(path)
        if valid(c) then ClassCache[path] = c; return c end
    end
    return nil
end
local function learnFamilies()
    local learned = 0
    for _, path in ipairs(CreaturePool.list) do
        if Seen.FamilyChecked[path] then
            -- done before
        elseif ChildTypes[path] then
            local cls = loadedClassFor(path)
            if cls then learnParent(path, cls); Seen.FamilyChecked[path] = true end
        else
            local cls = loadedClassFor(path)
            if cls then Seen.FamilyChecked[path] = true end
            if cls then
                local sup, supPath = nil, ""
                pcall(function() sup = cls:GetSuperStruct() end)
                pcall(function() supPath = sup:GetFullName() or "" end)
                -- a child is built on another real creature, which lives in its
                -- own folder (/Pawns/Animals/<Creature>/BP_...). The shared
                -- templates (BP_BaseAnimal_*, BP_SpiderBase) sit directly in
                -- /Pawns/Animals/ and don't count.
                if supPath:find("/Game/Pawns/Animals/[^/]+/") then
                    ChildTypes[path] = true
                    appendLine(ChildFile, path)
                    learnParent(path, cls)
                    learned = learned + 1
                    if Config.DiscoveryMode then
                        log(("%s is built on %s; the mod won't force-load it"):format(
                            path:match("[^/]+$"), (supPath:match("[^/]+$") or supPath)))
                    end
                end
            end
        end
    end
    return learned
end

-- ---- is a creature type loaded? ----
-- Kept deliberately simple: reading engine flags or looking up package
-- objects from Lua turned out to be unsafe, so "loaded" just means the class
-- and its default object can be found.
local function classReady(path)
    if not valid(StaticFindObject(path)) then return false end
    local pkg, name = path:match("^(.-)%.(.+)$")
    if pkg and name then
        local okC, cdo = pcall(StaticFindObject, pkg .. ".Default__" .. name)
        if okC and not valid(cdo) then return false end
    end
    return true
end

-- ---- load gate ----
-- Loading a type from disk freezes the game (0.1-3 s on some PCs). Every
-- load the mod does goes through this gate: at most one every
-- Config.LoadGapSeconds, and never within Config.LoadQuietSeconds of an area
-- streaming in. Swaps never wait for a load: when the gate is shut they use
-- something already in memory.
local Gate = { last = -1e9, busyAt = -1e9 }
function Gate.can()
    local t = os.clock()
    return t - Gate.last >= (Config.LoadGapSeconds or 8)
       and t - Gate.busyAt >= (Config.LoadQuietSeconds or 8)
end
function Gate.note(what, started)
    local ms = (os.clock() - started) * 1000
    Gate.last = os.clock()
    if ms >= 100 then
        log(("Loaded %s in %d ms"):format(what:match("([^/.]+)%.") or what, math.floor(ms + 0.5)))
    end
end

local keepClassAlive          -- defined further down (keep-alive section)
local findClass
function findClass(path, allowLoad)
    local c = ClassCache[path]
    if valid(c) then return c end
    c = StaticFindObject(path)
    if valid(c) then ClassCache[path] = c; return c end
    if not allowLoad or not LoadAsset then return nil end
    -- Never force-load a creature that is built on another creature (a
    -- "child": nocturnal/crystallized variants, dragonflies on the
    -- damselfly). That crashed the game even with the parent loaded first.
    if isChildType(path) then return nil end
    if not Gate.can() then return nil, "later" end
    local f = io.open(LoadingNowFile, "w")
    if f then f:write(path .. "\n"); f:close() end
    -- LoadAsset wants the blueprint asset path ("/Game/X/BP_Y.BP_Y")
    local started = os.clock()
    pcall(LoadAsset, (path:gsub("_C$", "")))
    Gate.note(path, started)
    c = StaticFindObject(path)
    os.remove(LoadingNowFile)
    if valid(c) then
        ClassCache[path] = c
        -- creatures the mod loads itself are kept in memory, with their
        -- parents and animation, so the game's cleanup can't delete part of
        -- them and crash a later spawn or load (toads, ants...)
        if keepClassAlive and Config.KeepLoadedCreatures ~= false
            and path:find("/Game/Pawns/", 1, true) then pcall(keepClassAlive, path) end
        return c
    end
    return nil
end

-- Classes the game has loaded this session (seen in BeginPlay): always spawnable.
local LoadedCreatures, LoadedItems = newPool(), newPool()
local FailedLoads = {}

-- Crash guard for spawning: the first time the mod spawns a creature type the
-- game hasn't spawned itself, its name sits in loading_now.txt during the
-- spawn. If the game crashes right then, the next start puts that type in
-- never_load.txt (same as a crash while loading), so it can't crash twice.
local SpawnProven = {}
local function guardedSpawn(path, spawnFn)
    local guard = path and not LoadedCreatures.set[path] and not SpawnProven[path]
    if guard then
        local f = io.open(LoadingNowFile, "w")
        if f then f:write(path .. "\n"); f:close() end
    end
    local ok, result = pcall(spawnFn)
    if guard then os.remove(LoadingNowFile) end
    if ok and result then
        if path then SpawnProven[path] = true end
        return result
    end
    return nil
end

-- Rare creatures (Config.RareCreatures) get their own small chance;
-- everything else shares the rest evenly.
-- With BossesInMix on, every boss is a rare spawn at Config.BossChance
-- (the goshawk's chance) unless RareCreatures already lists it.
if Config.BossesInMix or Config.AllowBossesInPool then
    Config.RareCreatures = Config.RareCreatures or {}
    for _, b in ipairs(Config.Bosses or {}) do
        local listed = false
        for key in pairs(Config.RareCreatures) do
            if key:find(b, 1, true) or b:find(key, 1, true) then listed = true break end
        end
        if not listed then Config.RareCreatures[b] = Config.BossChance or 0.002 end
    end
end

local function rareChance(path)
    for key, chance in pairs(Config.RareCreatures or {}) do
        if path:find(key, 1, true) then return chance end
    end
    return nil
end

-- A creature the mod must not load itself (children, never-load types) can
-- only be dealt once the game has loaded it. Until then the deck skips it
-- without using it up, and it joins the moment it's in memory.
local function readyToUse(v)
    -- never-load types (toads): only once the game has spawned one itself
    if has(v, NeverLoad) then return LoadedCreatures.set[v] == true end
    if not isChildType(v) then
        -- in memory: always fine. Not in memory: only when a load is allowed
        -- right now (the load gate), so swaps never cause a loading freeze.
        if valid(ClassCache[v]) then return true end
        local c = StaticFindObject(v)
        if valid(c) then ClassCache[v] = c; return true end
        if Config.LoadUnloadedCreatures == false then return false end
        return Gate.can()
    end
    if valid(ClassCache[v]) then return true end
    local c = StaticFindObject(v)
    if valid(c) then ClassCache[v] = c; return true end
    return false
end

-- Shuffled deck: every creature type comes up once before any type comes
-- up again, and nothing repeats within Config.NoRepeatWithin swaps (also
-- across a reshuffle). No streaks of the same creature.
local Bags = setmetatable({}, { __mode = "k" })
local Recent = {}
local function inRecent(v)
    for _, r in ipairs(Recent) do if r == v then return true end end
    return false
end
local function pushRecent(v)
    Recent[#Recent + 1] = v
    local k = Config.NoRepeatWithin or 8
    while #Recent > k do table.remove(Recent, 1) end
end
local function newBag(pool)
    local items = {}
    for i, v in ipairs(pool.list) do items[i] = v end
    for i = #items, 2, -1 do
        local j = math.random(i)
        items[i], items[j] = items[j], items[i]
    end
    return { items = items, pos = 0, n = #pool.list }
end

local function pickCreature(pool, avoid)
    local n = #pool.list
    if n == 0 then return nil end
    for key, chance in pairs(Config.RareCreatures or {}) do
        if math.random() < chance then
            for _, p in ipairs(pool.list) do
                if p ~= avoid and p:find(key, 1, true) and not FailedLoads[p] and not inRecent(p) and readyToUse(p) then
                    pushRecent(p)
                    return p
                end
            end
        end
    end
    local bag = Bags[pool]
    if not bag or bag.n ~= n then bag = newBag(pool); Bags[pool] = bag end
    -- Take the next card that's allowed here. A card that can't be used for
    -- this swap only (same type as the creature being replaced, or used in
    -- the last few swaps) is not thrown away: the usable card is swapped
    -- forward and the skipped one stays in the deck for the next swap.
    for _ = 1, 3 do
        local items = bag.items
        for j = bag.pos + 1, #items do
            local v = items[j]
            if rareChance(v) or FailedLoads[v] then
                -- never dealt from the deck; leave it where it is
            elseif v ~= avoid and not inRecent(v) and readyToUse(v) then
                items[bag.pos + 1], items[j] = items[j], items[bag.pos + 1]
                bag.pos = bag.pos + 1
                pushRecent(v)
                return v
            end
        end
        -- nothing usable left in this round: reshuffle a new deck
        bag = newBag(pool); Bags[pool] = bag
    end
    for _ = 1, 20 do
        local v = pool.list[math.random(n)]
        if v ~= avoid and not rareChance(v) then return v end
    end
    return nil
end

-- Item weights (Config.ItemWeights): 1 = normal, 0.25 = 75% less likely.
local function itemWeight(path)
    local w = 1
    for key, weight in pairs(Config.ItemWeights or {}) do
        if path:find(key, 1, true) then w = math.min(w, weight) end
    end
    return w
end

local function pickItem(pool, avoid)
    local n = #pool.list
    if n == 0 then return nil end
    -- pick at random, then keep it with probability = its weight
    for _ = 1, 200 do
        local v = pool.list[math.random(n)]
        if v ~= avoid and math.random() < itemWeight(v) then return v end
    end
    return poolPick(pool, avoid)
end

local function pick(pool, avoid, isCreature)
    if isCreature then return pickCreature(pool, avoid) end
    return pickItem(pool, avoid)
end

local GameplayStatics
local function GS()
    if not valid(GameplayStatics) then
        GameplayStatics = StaticFindObject("/Script/Engine.Default__GameplayStatics")
    end
    return GameplayStatics
end

local OurActors   = {}   -- addresses of actors this mod spawned
local Ended       = {}   -- addr -> time the actor left the world (EndPlay)
local SpawningNow = false

local function makeTransform(loc, yawDeg, zOff)
    local r = math.rad(yawDeg or 0) / 2
    return {
        Rotation    = { X = 0, Y = 0, Z = math.sin(r), W = math.cos(r) },
        Translation = { X = loc.X, Y = loc.Y, Z = loc.Z + (zOff or 0) },
        Scale3D     = { X = 1, Y = 1, Z = 1 },
    }
end

-- method: 2 = always spawn (nudged if possible), 3 = only spawn if it fits
local function spawnActor(context, cls, transform, method)
    local gs = GS()
    if not valid(gs) then return nil end
    method = method or 3
    SpawningNow = true
    local actor
    -- UE5 added a TransformScaleMethod argument; try both signatures.
    if Perf.swap then Perf.swap.tryStart = os.clock() end
    pcall(function() actor = gs:BeginDeferredActorSpawnFromClass(context, cls, transform, method, nil) end)
    if not valid(actor) then
        pcall(function() actor = gs:BeginDeferredActorSpawnFromClass(context, cls, transform, method, nil, 1) end)
    end
    if valid(actor) then
        OurActors[actor:GetAddress()] = true
        if not pcall(function() gs:FinishSpawningActor(actor, transform) end) then
            pcall(function() gs:FinishSpawningActor(actor, transform, 1) end)
        end
    end
    SpawningNow = false
    local s = Perf.swap
    if s then
        s.tries = s.tries + 1
        local dt = os.clock() - (s.tryStart or os.clock())
        if valid(actor) then s.okTime = s.okTime + dt else s.failTime = s.failTime + dt end
    end
    return valid(actor) and actor or nil
end

-- Spawn where the creature's body fits: the spot itself, a bit higher, then
-- rings around it. Never inside cliffs, trees or walls; nil if nothing fits.
local function spawnFitting(context, cls, loc, yaw, zOff)
    local tries = { { 0, 0, 0 }, { 0, 0, 150 } }
    for _, r in ipairs({ 150, 300, 500 }) do
        for k = 0, 5 do
            local ang = (k / 6) * 2 * math.pi + r
            tries[#tries + 1] = { math.cos(ang) * r, math.sin(ang) * r, 100 }
        end
    end
    for _, t in ipairs(tries) do
        -- time budget per swap: stop searching when it's taking too long
        if Perf.swap and os.clock() - Perf.swap.start > (Config.SwapTimeBudget or 0.3) then
            Perf.swap.outOfTime = true
            return nil
        end
        local spot = { X = loc.X + t[1], Y = loc.Y + t[2], Z = loc.Z + t[3] }
        local a = spawnActor(context, cls, makeTransform(spot, yaw, zOff), 3)
        if a then return a end
    end
    return nil
end

-- Replace `actor` with a random class from `pool`. Returns true on success.
local function pickLoadable(pool, loaded, path, isCreature, tried)
    -- a random pick that can be loaded; falls back to types already in memory
    for _ = 1, 6 do
        local target = pick(pool, path, isCreature)
        -- crash fix: a never-load type is only used once the game has spawned it
        if target and isCreature and has(target, NeverLoad)
            and not LoadedCreatures.set[target] then target = nil end
        if target and not FailedLoads[target] and not tried[target] then
            local cls, why = findClass(target, mayLoad(target, isCreature))
            if cls then return target, cls end
            -- only a type the mod was allowed to load counts as failed
            if why ~= "later" and (not isCreature or readyToUse(target)) then FailedLoads[target] = true end
        end
    end
    for _ = 1, 6 do
        local target = pick(loaded, path, isCreature)
        if target and not tried[target] then
            local cls = findClass(target)
            if cls then return target, cls end
        end
    end
    return nil
end

local function replaceActor(actor, path, pool, zOff, isCreature)
    local loaded = isCreature and LoadedCreatures or LoadedItems
    local loc = actor:K2_GetActorLocation()
    local yaw = 0
    pcall(function() yaw = actor:K2_GetActorRotation().Yaw end)

    if not isCreature then
        local target, cls = pickLoadable(pool, loaded, path, false, {})
        if not cls then return false end
        local item = spawnActor(actor, cls, makeTransform(loc, yaw, zOff), 2)   -- items always drop
        if not item then return false end
        actor:K2_DestroyActor()
        if Config.DiscoveryMode then
            log(("Swapped %s -> %s"):format(path:match("[^/]+$"), target:match("[^/]+$")))
        end
        return item
    end

    -- creatures: try up to 5 different random creatures; a smaller one often
    -- fits where a big one doesn't
    local tried, newActor, target = {}, nil, nil
    for _ = 1, 5 do
        if Perf.swap and Perf.swap.outOfTime then break end
        local t, cls = pickLoadable(pool, loaded, path, true, tried)
        if not cls then break end
        tried[t] = true
        newActor = guardedSpawn(t, function() return spawnFitting(actor, cls, loc, yaw, zOff) end)
        if newActor then target = t; break end
    end
    if not newActor then
        -- no random creature fits here: remove the original rather than keep it
        if Config.RemoveIfNoRoom ~= false then
            actor:K2_DestroyActor()
            if Config.DiscoveryMode then
                log("No random creature fits where " .. path:match("[^/]+$") .. " was; removed it")
            end
        elseif Config.DiscoveryMode then
            log("No random creature fits where " .. path:match("[^/]+$") .. " was; kept it")
        end
        return false
    end
    pcall(function() newActor:SpawnDefaultController() end)
    actor:K2_DestroyActor()
    if Config.DiscoveryMode then
        log(("Swapped %s -> %s"):format(path:match("[^/]+$"), target:match("[^/]+$")))
    end
    return newActor
end

-- ------------------------------------------------------------
-- Random colors (optional)
-- Smalland colors a creature with three color areas, MC_R / MC_G / MC_B
-- (the same names the save file uses). The mod gives each creature's
-- materials three random colors under those names.
-- ------------------------------------------------------------
local ColorsOn = Config.RandomizeColors == true
local ColorSlots = Config.ColorSlots or {
    { save = "MC_R", material = { "MaskedColor_Red", "FurColor" } },
    { save = "MC_G", material = { "MaskedColor_Green" } },
    { save = "MC_B", material = { "MaskedColor_Blue" } },
}

local function hsv(h, sat, v)
    local i = math.floor(h * 6) % 6
    local f = h * 6 - math.floor(h * 6)
    local p, q, t = v * (1 - sat), v * (1 - f * sat), v * (1 - (1 - f) * sat)
    local r, g, b
    if i == 0 then r, g, b = v, t, p elseif i == 1 then r, g, b = q, v, p
    elseif i == 2 then r, g, b = p, v, t elseif i == 3 then r, g, b = p, q, v
    elseif i == 4 then r, g, b = t, p, v else r, g, b = v, p, q end
    return { R = r, G = g, B = b, A = 1.0 }
end

local function randomColor()
    -- bright, saturated colors (Config.ColorVividness: 0 = any, 1 = always
    -- fully saturated and bright) so the change is easy to see
    local v = math.max(0, math.min(1, Config.ColorVividness or 0.75))
    local lo = 0.3 + 0.7 * v
    return hsv(math.random(), lo + math.random() * (1 - lo), lo + math.random() * (1 - lo))
end

-- Per-creature palette: every new color on a creature has a clearly
-- different hue from the creature's other colors (so its colors never match),
-- and a creature's first color also differs from the last few creatures'
-- (so creatures next to each other don't look alike).
local RecentMainHues = {}
local function hueOf(c)
    local r, g, b = c.R, c.G, c.B
    local mx, mn = math.max(r, g, b), math.min(r, g, b)
    local d = mx - mn
    if d <= 1e-6 then return 0 end
    local h
    if mx == r then h = ((g - b) / d) % 6 elseif mx == g then h = (b - r) / d + 2 else h = (r - g) / d + 4 end
    return h / 6
end
local function hueGap(a, b)
    local d = math.abs(a - b) % 1
    return math.min(d, 1 - d)
end
-- Color families with equal odds. The color wheel isn't even to our eyes:
-- greens and blues cover most of it while red, orange, yellow and pink are
-- narrow, so picking evenly around the wheel showed mostly greens/blues/
-- purples. Each family: hue range (degrees), saturation range, brightness.
local ColorFamilies = {
    { name = "red",     h = { -8, 6 },    s = { 0.85, 1.0 },  v = { 0.85, 1.0 } },
    { name = "orange",  h = { 18, 32 },   s = { 0.85, 1.0 },  v = { 0.9, 1.0 } },
    { name = "yellow",  h = { 48, 58 },   s = { 0.8, 1.0 },   v = { 0.95, 1.0 } },
    { name = "lime",    h = { 78, 95 },   s = { 0.8, 1.0 },   v = { 0.85, 1.0 } },
    { name = "green",   h = { 115, 140 }, s = { 0.8, 1.0 },   v = { 0.75, 0.95 } },
    { name = "teal",    h = { 160, 172 }, s = { 0.8, 1.0 },   v = { 0.7, 0.9 } },
    { name = "cyan",    h = { 182, 194 }, s = { 0.75, 1.0 },  v = { 0.9, 1.0 } },
    { name = "blue",    h = { 212, 232 }, s = { 0.85, 1.0 },  v = { 0.85, 1.0 } },
    { name = "indigo",  h = { 245, 258 }, s = { 0.8, 1.0 },   v = { 0.8, 1.0 } },
    { name = "purple",  h = { 272, 286 }, s = { 0.75, 1.0 },  v = { 0.75, 0.95 } },
    { name = "magenta", h = { 300, 315 }, s = { 0.8, 1.0 },   v = { 0.9, 1.0 } },
    { name = "pink",    h = { 325, 345 }, s = { 0.35, 0.6 },  v = { 1.0, 1.0 } },
}
local function familyColor(i)
    local f = ColorFamilies[i]
    local function rnd(r) return r[1] + math.random() * (r[2] - r[1]) end
    local h = (rnd(f.h) % 360) / 360
    return hsv(h, rnd(f.s), rnd(f.v))
end
-- families next to each other on the wheel (red/orange...) count as "close"
local function famGap(a, b)
    local n = #ColorFamilies
    local d = math.abs(a - b) % n
    return math.min(d, n - d)
end
local RecentMainFamilies = {}
local function newPalette()
    local p = { fams = {} }
    function p.next()
        local used = p.fams
        local n = #ColorFamilies
        -- each color on a creature: a different family, and for the first
        -- few colors not even a neighbouring one (no matching colors)
        local need = (#used < (Config.ColorSpreadColors or 4)) and 2 or 1
        if #used >= n then need = 0 end
        local avoid = {}
        for _, f in ipairs(used) do avoid[#avoid + 1] = f end
        if #used == 0 then
            for _, f in ipairs(RecentMainFamilies) do avoid[#avoid + 1] = f end
        end
        local candidates = {}
        for i = 1, n do
            local ok = true
            for _, a in ipairs(avoid) do if famGap(i, a) < need then ok = false break end end
            if ok then candidates[#candidates + 1] = i end
        end
        if #candidates == 0 then
            -- loosen: just a different family than this creature's others
            for i = 1, n do
                local ok = true
                for _, a in ipairs(used) do if a == i then ok = false break end end
                if ok then candidates[#candidates + 1] = i end
            end
        end
        if #candidates == 0 then for i = 1, n do candidates[i] = i end end
        local fam = candidates[math.random(#candidates)]
        used[#used + 1] = fam
        if #used == 1 then
            RecentMainFamilies[#RecentMainFamilies + 1] = fam
            while #RecentMainFamilies > (Config.ColorRecentCreatures or 3) do table.remove(RecentMainFamilies, 1) end
        end
        return familyColor(fam)
    end
    return p
end

Seen.ParamNames = {}      -- class path -> set of color names its material has
local function materialParams(mid, path)
    if Seen.ParamNames[path] then return Seen.ParamNames[path] end
    local names, list = {}, {}
    pcall(function()
        local parent = mid.Parent
        local guard = 0
        while valid(parent) and guard < 6 do
            guard = guard + 1
            pcall(function()
                parent.VectorParameterValues:ForEach(function(_, elem)
                    local n = elem:get().ParameterInfo.Name:ToString()
                    if not names[n] then names[n] = true; list[#list + 1] = n end
                end)
            end)
            local okp, nxt = pcall(function() return parent.Parent end)
            if not okp then break end
            parent = nxt
        end
    end)
    Seen.ParamNames[path] = names
    if Config.DiscoveryMode then
        log("Color settings on " .. path:match("[^/]+$") .. ": "
            .. (#list > 0 and table.concat(list, ", ") or "(none found)"))
    end
    return names
end

-- ---- saving colors on tamed creatures ----
-- The game saves a companion's colors as MC_R / MC_G / MC_B in its
-- CharProgression record (that's where the Clover save editor finds them),
-- and paints the companion from those on load. Writing the random colors
-- there means a creature you tame keeps them.
Seen.PropTypeCache = {}
local function propType(obj, name)
    local okc, cls = pcall(function() return obj:GetClass() end)
    if not okc or not valid(cls) then return nil end
    local key = (cls:GetFullName() or "?") .. "|" .. name
    if Seen.PropTypeCache[key] ~= nil then return Seen.PropTypeCache[key] or nil end
    local found = false
    pcall(function()
        local c, guard = cls, 0
        while valid(c) and guard < 8 and not found do
            guard = guard + 1
            c:ForEachProperty(function(prop)
                if not found and prop:GetFName():ToString() == name then
                    found = prop:GetClass():GetFName():ToString()
                end
            end)
            c = c:GetSuperStruct()
        end
    end)
    Seen.PropTypeCache[key] = found
    return found or nil
end

-- At runtime the progression record is the CharacterProgressionComp
-- component (the save file calls it CharProgression).
local function progressionOf(actor)
    for _, name in ipairs({ "CharacterProgressionComp", "CharProgression" }) do
        local prog
        pcall(function() prog = actor[name] end)
        if valid(prog) then return prog end
    end
    return nil
end

local function to255(x) return math.max(0, math.min(255, math.floor(x * 255 + 0.5))) end

-- color {R,G,B} in 0..1 -> the value for a property of the given type
local function colorValue(c, ptype)
    local r, g, b = to255(c.R), to255(c.G), to255(c.B)
    if ptype == "StructProperty" then
        return { R = r, G = g, B = b, A = 255 }
    end
    local argb = 0xFF000000 + r * 65536 + g * 256 + b   -- like the save: fully opaque ARGB
    if ptype == "IntProperty" and argb >= 0x80000000 then argb = argb - 0x100000000 end
    return argb
end

Seen.SaveLogged = {}
-- The game keeps a creature's colors in its progression component:
-- MaskedColors = { RedMaskChannelColor, GreenMaskChannelColor,
-- BlueMaskChannelColor }, each a 0-255 color (alpha 0 = "use default").
-- OnRep_CosmeticUpdate makes the game apply them. This is also what the save
-- file stores (MC_R / MC_G / MC_B), so a tamed creature keeps its colors.
local MaskFields = { "RedMaskChannelColor", "GreenMaskChannelColor", "BlueMaskChannelColor" }

local function byteColor(c)
    return { R = to255(c.R), G = to255(c.G), B = to255(c.B), A = 255 }
end

-- true if the progression's MaskedColors already hold these colors
local function maskedMatches(prog, cols)
    local same = true
    for i, f in ipairs(MaskFields) do
        local want = byteColor(cols[i])
        local okv = pcall(function()
            local cur = prog.MaskedColors[f]
            for _, k in ipairs({ "R", "G", "B", "A" }) do
                if math.floor(tonumber(cur[k]) or -1) ~= want[k] then same = false end
            end
        end)
        if not okv then same = false end
    end
    return same
end

local function writeProgressionColors(actor, path, cols, apply)
    local prog = progressionOf(actor)
    if not prog then return false end
    if maskedMatches(prog, cols) and not apply then return true end
    local value = {}
    for i, f in ipairs(MaskFields) do value[f] = byteColor(cols[i]) end
    local ok = pcall(function() prog.MaskedColors = value end)
    if not ok or not maskedMatches(prog, cols) then
        -- fall back to setting each slot on its own
        for i, f in ipairs(MaskFields) do
            pcall(function() prog.MaskedColors[f] = value[f] end)
        end
    end
    local wrote = maskedMatches(prog, cols)
    local applied = false
    if wrote then
        applied = pcall(function() prog:OnRep_CosmeticUpdate() end)
    end
    if Config.DiscoveryMode and not Seen.SaveLogged[path] then
        Seen.SaveLogged[path] = true
        local mat = ""
        pcall(function()
            local v = actor.Mesh:GetMaterial(0):K2_GetVectorParameterValue(FName("MaskedColor_Red"))
            mat = (" | material now MaskedColor_Red R%.2f G%.2f B%.2f"):format(v.R, v.G, v.B)
        end)
        log(("Game colors on %s: MaskedColors %s, OnRep_CosmeticUpdate %s%s"):format(
            path:match("[^/]+$"), wrote and "written" or "NOT written",
            applied and "called" or "failed", mat))
    end
    return wrote
end

-- Recolored creatures still alive: addr -> { actor, path, cols }
local Recolored = {}
local TameLogs = 0

local paintRef            -- set once paint() exists (defined further down)
Seen.ResetReported = {}
local function syncRecolored()
    for addr, e in pairs(Recolored) do
        if Ended[addr] or not valid(e.actor) then
            Recolored[addr] = nil
        else
            -- for the first 10 seconds, check the game didn't repaint it
            -- (only for creatures painted directly)
            if not e.viaGame and e.checks < 5 and paintRef then
                e.checks = e.checks + 1
                local okP, _, repainted = pcall(paintRef, e, false)
                if okP and repainted > 0 and Config.DiscoveryMode and not Seen.ResetReported[e.path] then
                    Seen.ResetReported[e.path] = true
                    log("The game reset the colors on " .. e.path:match("[^/]+$") .. "; reapplied them")
                end
            end
            -- keep the game's color record holding our colors (taming may
            -- reset it); re-apply only when it had changed
            if e.allPainted and e.checks < 5 then
                e.checks = e.checks + 1
                pcall(paintAll, e)
            end
            if e.viaGame then
                local prog = progressionOf(e.actor)
                if prog and not maskedMatches(prog, e.cols) then
                    pcall(writeProgressionColors, e.actor, e.path, e.cols, true)
                end
            end
        end
    end
end

-- A creature that belongs to a player: owned by a player, or with a
-- bond/bred value in its progression record. Those are never swapped or
-- recolored. (Wild creatures are owned by their spawner, so an owner
-- alone doesn't count.) Returns true plus the reason.
local function isTamed(actor)
    -- Smalland marks a tamed creature with TamingPlayer; a ridden one has a
    -- CurrentRider; a stabled one has an OwningStable.
    local tp, rider, stable, hasStable
    pcall(function() tp = actor.TamingPlayer end)
    if valid(tp) then return true, "tamed by a player" end
    pcall(function() rider = actor.CurrentRider end)
    if valid(rider) then return true, "being ridden" end
    pcall(function() hasStable = actor.bHasOwningStable end)
    pcall(function() stable = actor.OwningStable end)
    if hasStable == true or valid(stable) then return true, "belongs to a stable" end
    -- a companion carries its owner's player record (seen in the save file)
    local pid
    pcall(function() pid = actor.OwningPlayer.PlayerId:ToString() end)
    if pid and pid ~= "" then return true, "owned by player " .. pid end
    local owner
    pcall(function() owner = actor:GetOwner() end)
    if valid(owner) then
        local on = className(owner) or ""
        if on:find("Player", 1, true) then return true, "owned by " .. on end
    end
    local prog = progressionOf(actor)
    if not prog then return false end
    -- wild creatures have OwnerRelationship = -1; a pet's is 0 or more. A
    -- pet may also have a name.
    local rel, name
    pcall(function() rel = tonumber(prog.OwnerRelationship) end)
    if rel and rel >= 0 then return true, "has an owner relationship" end
    pcall(function() name = prog.NameOverride:ToString() end)
    if name and name ~= "" then return true, "named " .. name end
    local bond, bred = 0, false
    pcall(function() bond = tonumber(prog.OR) or 0 end)
    pcall(function() bred = prog.Bred == true end)
    if bred then return true, "bred" end
    if bond > 0 then return true, "bond " .. bond end
    return false
end

local function near(a, b) return math.abs(a - b) < 0.02 end

-- Paint a recolored creature's materials with its colors, then read every
-- color back to confirm it took. If the game swapped a material out since
-- the last paint, a new paintable copy is made. Returns the list of color
-- names confirmed, and how many materials had to be repainted.
local function paint(e, fresh)
    local mesh = e.mesh
    if not valid(mesh) then return {}, 0 end
    local count = 0
    pcall(function() count = mesh:GetNumMaterials() end)
    local confirmed, seen, repainted = {}, {}, 0
    for i = 0, count - 1 do
        local cur, mid = nil, e.mids[i]
        pcall(function() cur = mesh:GetMaterial(i) end)
        local stillOurs = false
        pcall(function()
            stillOurs = valid(cur) and valid(mid) and cur:GetAddress() == mid:GetAddress()
        end)
        if not stillOurs then
            mid = nil
            pcall(function() mid = mesh:CreateDynamicMaterialInstance(i, nil, FName("None")) end)
            if not valid(mid) then pcall(function() mid = mesh:CreateDynamicMaterialInstance(i) end) end
            if valid(mid) then
                e.mids[i] = mid
                if not fresh then repainted = repainted + 1 end
            end
        end
        if valid(mid) then
            local has = materialParams(mid, e.path)
            -- If no names could be read (the creature uses a base material,
            -- like the blue tit), try the usual names anyway.
            local blind = next(has) == nil
            if blind then e.blind = true end
            for si, slot in ipairs(ColorSlots) do
                local c = e.cols[si]
                for _, name in ipairs(slot.material or {}) do
                    if has[name] or blind then
                        local fn = FName(name)
                        local v
                        pcall(function() v = mid:K2_GetVectorParameterValue(fn) end)
                        if not (v and near(v.R, c.R) and near(v.G, c.G) and near(v.B, c.B)) then
                            pcall(function() mid:SetVectorParameterValue(fn, c) end)
                            v = nil
                            pcall(function() v = mid:K2_GetVectorParameterValue(fn) end)
                        end
                        if v and near(v.R, c.R) and near(v.G, c.G) and near(v.B, c.B) and not seen[name] then
                            seen[name] = true
                            confirmed[#confirmed + 1] = name
                        end
                    end
                end
            end
        end
    end
    return confirmed, repainted
end

paintRef = paint
Seen.ColorReported = {}
-- Creatures whose material has no color areas (butterflies, spiderlings,
-- black hornets...) only have a glow color ("Emissive Color"). For those the
-- mod randomizes the glow instead, if Config.RandomizeGlowColor is on.
local GlowReported = {}
local function paintGlow(e)
    local mesh = e.mesh
    if not valid(mesh) then return false end
    local count, any = 0, false
    pcall(function() count = mesh:GetNumMaterials() end)
    local fn = FName("Emissive Color")
    for i = 0, count - 1 do
        local mid
        pcall(function() mid = mesh:CreateDynamicMaterialInstance(i, nil, FName("None")) end)
        if not valid(mid) then pcall(function() mid = mesh:CreateDynamicMaterialInstance(i) end) end
        if valid(mid) then
            local v
            pcall(function() v = mid:K2_GetVectorParameterValue(fn) end)
            local c = e.glow
            if not (v and near(v.R, c.R) and near(v.G, c.G) and near(v.B, c.B)) then
                pcall(function() mid:SetVectorParameterValue(fn, c) end)
            end
            any = true
        end
    end
    return any
end

-- Color settings of one material, cached per material type.
local MatParamCache = {}
local function matParams(m)
    local key = "?"
    pcall(function()
        local base = m
        local okp, par = pcall(function() return m.Parent end)
        if okp and valid(par) and (m:GetFullName() or ""):find("MaterialInstanceDynamic", 1, true) then base = par end
        key = base:GetFullName()
    end)
    if MatParamCache[key] then return MatParamCache[key] end
    local names, cur, guard = {}, m, 0
    while valid(cur) and guard < 6 do
        guard = guard + 1
        pcall(function()
            cur.VectorParameterValues:ForEach(function(_, el) names[el:get().ParameterInfo.Name:ToString()] = "vector" end)
        end)
        pcall(function()
            cur.ScalarParameterValues:ForEach(function(_, el)
                local n = el:get().ParameterInfo.Name:ToString()
                if not names[n] then names[n] = "scalar" end
            end)
        end)
        local okp, nxt = pcall(function() return cur.Parent end)
        if not okp then break end
        cur = nxt
    end
    MatParamCache[key] = names
    return names
end

-- What a creature's materials offer: color areas, fur, glow.
local function colorFeatures(mesh)
    local f = { mask = false, fur = false, glow = false }
    local count = 0
    pcall(function() count = mesh:GetNumMaterials() end)
    for i = 0, count - 1 do
        local m
        pcall(function() m = mesh:GetMaterial(i) end)
        if valid(m) then
            local p = matParams(m)
            if p["MaskedColor_Red"] then f.mask = true end
            if p["FurColor"] then f.fur = true end
            if p["Emissive Color"] then f.glow = true end
        end
    end
    return f
end

-- Fur (blue tits, jumping spiders...): a random FurColor, and optionally a
-- less see-through fur layer so the color shows more.
local function paintFur(e)
    local mesh = e.mesh
    if not valid(mesh) then return false end
    local count, any = 0, false
    pcall(function() count = mesh:GetNumMaterials() end)
    for i = 0, count - 1 do
        local m
        pcall(function() m = mesh:GetMaterial(i) end)
        local mp = valid(m) and matParams(m) or {}
        -- bare skin (mouse ears, nose, tail): a pale shade of the fur color
        if valid(m) and mp["05-SSS Colour"] then
            local smid
            pcall(function() smid = mesh:CreateDynamicMaterialInstance(i, nil, FName("None")) end)
            if not valid(smid) then pcall(function() smid = mesh:CreateDynamicMaterialInstance(i) end) end
            if valid(smid) then
                local c = e.fur
                local skin = { R = c.R + (1 - c.R) * 0.6, G = c.G + (1 - c.G) * 0.6, B = c.B + (1 - c.B) * 0.6, A = 1.0 }
                pcall(function() smid:SetVectorParameterValue(FName("05-SSS Colour"), skin) end)
                any = true
            end
        end
        if valid(m) and mp["FurColor"] then
            local mid
            pcall(function() mid = mesh:CreateDynamicMaterialInstance(i, nil, FName("None")) end)
            if not valid(mid) then pcall(function() mid = mesh:CreateDynamicMaterialInstance(i) end) end
            if valid(mid) then
                pcall(function() mid:SetVectorParameterValue(FName("FurColor"), e.fur) end)
                -- mice (and other mammals) color their fur with three hair
                -- colors: main, darker tips, lighter underside
                local params = matParams(m)
                if params["HairColor_Primary"] then
                    local c = e.fur
                    local dark  = { R = c.R * 0.25, G = c.G * 0.25, B = c.B * 0.25, A = 1.0 }
                    local light = { R = c.R + (1 - c.R) * 0.5, G = c.G + (1 - c.G) * 0.5, B = c.B + (1 - c.B) * 0.5, A = 1.0 }
                    pcall(function() mid:SetVectorParameterValue(FName("HairColor_Primary"), c) end)
                    pcall(function() mid:SetVectorParameterValue(FName("HairColor_Secondary"), dark) end)
                    pcall(function() mid:SetVectorParameterValue(FName("HairColor_Tertiary"), light) end)
                end
                if Config.FurOpacity then
                    pcall(function() mid:SetScalarParameterValue(FName("Opacity"), Config.FurOpacity) end)
                    pcall(function() mid:SetScalarParameterValue(FName("ColorDesat"), 0.0) end)
                end
                any = true
            end
        end
    end
    return any
end

-- Every color setting on every part of the creature gets its own random
-- color: body, fur, hair, skin, eyes, glow, wings... (the three color areas
-- are already done through the game's own color record). Each creature keeps
-- its colors in e.all so the 10-second checks reapply the same ones.
local function colorSettingAllowed(name)
    if name:find("MaskedColor_", 1, true) then return false end   -- game record does these
    if Config.RandomizeGlowColor == false and name == "Emissive Color" then return false end
    if Config.RandomizeFurColor == false and (name:find("Fur", 1, true) or name:find("Hair", 1, true)) then
        return false
    end
    if has(name, Config.KeepColorSettings) then return false end
    return true
end

local function paintAll(e)
    local mesh = e.mesh
    if not valid(mesh) then return 0 end
    e.all = e.all or {}
    local count, n = 0, 0
    pcall(function() count = mesh:GetNumMaterials() end)
    for i = 0, count - 1 do
        local m
        pcall(function() m = mesh:GetMaterial(i) end)
        if valid(m) then
            local params = matParams(m)
            local mid
            for name, kind in pairs(params) do
                if kind == "vector" and colorSettingAllowed(name) then
                    if not mid then
                        pcall(function() mid = mesh:CreateDynamicMaterialInstance(i, nil, FName("None")) end)
                        if not valid(mid) then pcall(function() mid = mesh:CreateDynamicMaterialInstance(i) end) end
                        if not valid(mid) then break end
                    end
                    local key = i .. ":" .. name
                    if not e.all[key] then
                        -- match the original brightness: some colors are
                        -- "extra bright" (above 1.0), e.g. damselfly wings
                        e.palette = e.palette or newPalette()
                        local c, scale = e.palette.next(), 1
                        pcall(function()
                            local o = mid:K2_GetVectorParameterValue(FName(name))
                            local mx = math.max(o.R, o.G, o.B)
                            if mx > 1 then scale = mx end
                        end)
                        e.all[key] = { R = c.R * scale, G = c.G * scale, B = c.B * scale, A = 1.0 }
                    end
                    pcall(function() mid:SetVectorParameterValue(FName(name), e.all[key]) end)
                    n = n + 1
                end
            end
            -- rainbow shimmer drowns out colors (damselfly wings)
            if valid(mid) and params["Rainbow Blend"] and Config.RainbowBlend then
                pcall(function() mid:SetScalarParameterValue(FName("Rainbow Blend"), Config.RainbowBlend) end)
            end
            -- fur: make it less see-through so its color shows
            if valid(mid) and params["FurColor"] and Config.FurOpacity then
                pcall(function() mid:SetScalarParameterValue(FName("Opacity"), Config.FurOpacity) end)
                pcall(function() mid:SetScalarParameterValue(FName("ColorDesat"), 0.0) end)
            end
        end
    end
    return n
end

-- ---- experimental: recolor creatures whose colors are painted into their
-- texture (blue tits). Their body/feather materials have no color settings,
-- so the material is swapped for the bugs' coloring material
-- (MI_Creatures_Emissive_Coloring), fed the creature's own textures, with
-- its own picture used as the color mask. Its blue parts then follow one
-- random color, yellow a mix of two, white all three.
local ColoringPath = "/Game/Collections/InsectPack/MasterMT/MI_Creatures_Emissive_Coloring.MI_Creatures_Emissive_Coloring"

local function textureParams(m)
    -- name -> texture, child values win over parent values
    local out, order, cur, guard = {}, {}, m, 0
    while valid(cur) and guard < 6 do
        guard = guard + 1
        pcall(function()
            cur.TextureParameterValues:ForEach(function(_, el)
                local x = el:get()
                local n = x.ParameterInfo.Name:ToString()
                if out[n] == nil then
                    out[n] = x.ParameterValue
                    order[#order + 1] = n
                end
            end)
        end)
        local okp, nxt = pcall(function() return cur.Parent end)
        if not okp then break end
        cur = nxt
    end
    return out, order
end

local function texKind(name)
    local l = name:lower()
    -- the color mask is CharColoring_Mask; "Mask Texture" is a packed
    -- roughness/metal map, not a color mask
    if l:find("coloring", 1, true) or l:find("colormask", 1, true) then return "mask" end
    if l:find("mask", 1, true) then return "rough" end
    if l:find("normal", 1, true) or l:find("_n", 1, true) == #l - 1 then return "normal" end
    if l:find("rough", 1, true) or l:find("orm", 1, true) or l:find("mra", 1, true)
       or l:find("spec", 1, true) or l:find("metal", 1, true) or l:find("ao", 1, true) then return "rough" end
    if l:find("emiss", 1, true) then return "emissive" end
    if l:find("opac", 1, true) or l:find("alpha", 1, true) then return "opacity" end
    if l:find("diff", 1, true) or l:find("albedo", 1, true) or l:find("base", 1, true)
       or l:find("color", 1, true) or l:find("colour", 1, true) or l:find("tex", 1, true) then return "diffuse" end
    return "other"
end

Seen.SwapReported = {}
local function swapToColoring(e, i, m)
    local coloring = StaticFindObject(ColoringPath)
    if not valid(coloring) then return false, "coloring material not loaded" end
    local birdTex, birdOrder = textureParams(m)
    local masterTex, masterOrder = textureParams(coloring)
    -- the creature's textures by kind
    local byKind = {}
    for _, n in ipairs(birdOrder) do
        local k = texKind(n)
        if byKind[k] == nil and valid(birdTex[n]) then byKind[k] = birdTex[n] end
    end
    if not byKind.diffuse then
        -- no obvious picture: use the first texture it has
        for _, n in ipairs(birdOrder) do if valid(birdTex[n]) then byKind.diffuse = birdTex[n]; break end end
    end
    if not byKind.diffuse then return false, "no texture found" end

    -- real color masks found in the game files (FModel), by material name
    local maskOverride
    local mfull = ""
    pcall(function() mfull = m:GetFullName() end)
    for key, texPath in pairs(Config.ColorMaskTextures or {}) do
        if mfull:find(key, 1, true) then
            local t = StaticFindObject(texPath)
            if not valid(t) and LoadAsset then
                pcall(LoadAsset, texPath)           -- textures load safely
                t = StaticFindObject(texPath)
            end
            if valid(t) then maskOverride = t end
            break
        end
    end

    local mid
    pcall(function() mid = e.mesh:CreateDynamicMaterialInstance(i, coloring, FName("None")) end)
    if not valid(mid) then return false, "could not create the material" end

    local mapped = {}
    for _, n in ipairs(masterOrder) do
        local k = texKind(n)
        local tex
        if k == "mask" then
            -- a real mask from the game files if there is one for this
            -- material (blue tit body/feathers), else its own picture
            tex = maskOverride or byKind.diffuse
        elseif valid(birdTex[n]) then tex = birdTex[n]    -- same slot name: same texture
        elseif k == "diffuse" then tex = byKind.diffuse
        else tex = byKind[k] end
        if valid(tex) then
            pcall(function() mid:SetTextureParameterValue(FName(n), tex) end)
            mapped[#mapped + 1] = n .. "<-" .. ((tex:GetFName():ToString()) or "?")
        end
    end
    for si, name in ipairs({ "MaskedColor_Red", "MaskedColor_Green", "MaskedColor_Blue" }) do
        local key = "swap" .. i .. ":" .. si
        e.all = e.all or {}
        e.palette = e.palette or newPalette()
        e.all[key] = e.all[key] or e.palette.next()
        pcall(function() mid:SetVectorParameterValue(FName(name), e.all[key]) end)
    end
    -- keep the creature's own settings (shine, glow strength...)
    local cur, guard, done = m, 0, {}
    while valid(cur) and guard < 6 do
        guard = guard + 1
        pcall(function()
            cur.ScalarParameterValues:ForEach(function(_, el)
                local x = el:get()
                local n = x.ParameterInfo.Name:ToString()
                if not done[n] then
                    done[n] = true
                    pcall(function() mid:SetScalarParameterValue(FName(n), x.ParameterValue) end)
                end
            end)
        end)
        pcall(function()
            cur.VectorParameterValues:ForEach(function(_, el)
                local x = el:get()
                local n = x.ParameterInfo.Name:ToString()
                if not done[n] and not n:find("MaskedColor_", 1, true) then
                    done[n] = true
                    pcall(function() mid:SetVectorParameterValue(FName(n), x.ParameterValue) end)
                end
            end)
        end)
        local okp, nxt = pcall(function() return cur.Parent end)
        if not okp then break end
        cur = nxt
    end
    -- no glow texture of its own (birds)? then don't show the bugs' glow
    if not valid(birdTex["Emissive"]) and not byKind.emissive then
        pcall(function() mid:SetScalarParameterValue(FName("Emissive Int"), 0.0) end)
        pcall(function() mid:SetScalarParameterValue(FName("Emissive Con"), 0.0) end)
    end
    e.swapped = e.swapped or {}
    e.swapped[i] = mid

    local mname = "?"
    pcall(function() mname = m:GetFName():ToString() end)
    if Config.DiscoveryMode and not Seen.SwapReported[mname] then
        Seen.SwapReported[mname] = true
        log(("Material swap on %s slot %d (%s): its textures [%s]; coloring textures [%s]; set [%s]"):format(
            e.path:match("[^/]+$"), i, mname, table.concat(birdOrder, ", "),
            table.concat(masterOrder, ", "), table.concat(mapped, ", ")))
    end
    return true
end

local function swapUncolorable(e)
    if Config.SwapBirdBodyMaterial == false and Config.SwapBirdFeatherMaterial == false
       and Config.SwapGlowOnlyMaterial == false then return 0 end
    local mesh = e.mesh
    if not valid(mesh) then return 0 end
    local count, n = 0, 0
    pcall(function() count = mesh:GetNumMaterials() end)
    for i = 0, count - 1 do
        if not (e.swapped and e.swapped[i]) then
            local m
            pcall(function() m = mesh:GetMaterial(i) end)
            if valid(m) then
                local p = matParams(m)
                -- materials without color areas:
                --  * bug materials built without the coloring layer (moth,
                --    butterfly): they have the bug base's "Emissive Con"
                --  * painted-texture bird materials: a Desaturation knob
                local glowOnly = p["Emissive Con"] and not p["MaskedColor_Red"]
                local painted = p["Desaturation"] and not p["MaskedColor_Red"] and not p["FurColor"]
                if glowOnly and Config.SwapGlowOnlyMaterial ~= false then
                    local ok, res, why = pcall(swapToColoring, e, i, m)
                    if ok and res then n = n + 1
                    elseif Config.DiscoveryMode then
                        log(("Material swap failed on %s slot %d: %s"):format(e.path:match("[^/]+$"), i,
                            tostring(ok and why or res)))
                    end
                elseif painted then
                    local mname = ""
                    pcall(function() mname = m:GetFullName() end)
                    local feather = mname:lower():find("feather", 1, true) ~= nil
                    if (feather and Config.SwapBirdFeatherMaterial ~= false)
                       or (not feather and Config.SwapBirdBodyMaterial ~= false) then
                        local ok, res, why = pcall(swapToColoring, e, i, m)
                        if ok and res then n = n + 1
                        elseif Config.DiscoveryMode then
                            log(("Material swap failed on %s slot %d: %s"):format(e.path:match("[^/]+$"), i,
                                tostring(ok and why or res)))
                        end
                    end
                end
            end
        end
    end
    return n
end

-- Some creatures (damselflies) use the coloring material but never got a
-- color mask of their own: CharColoring_Mask is just the shared default from
-- MI_Creatures_Emissive_Coloring, so almost nothing changes color. For those,
-- their own picture becomes the mask, like the moth swap.
Seen.MaskFixReported = {}
local function fixPlaceholderMasks(e)
    if Config.FixPlaceholderMasks == false then return 0 end
    local mesh = e.mesh
    if not valid(mesh) then return 0 end
    local count, n = 0, 0
    pcall(function() count = mesh:GetNumMaterials() end)
    for i = 0, count - 1 do
        local m
        pcall(function() m = mesh:GetMaterial(i) end)
        if valid(m) and matParams(m)["MaskedColor_Red"] then
            -- who defines CharColoring_Mask? walk from the creature's own material up
            local owner, cur, guard = nil, m, 0
            while valid(cur) and guard < 6 and not owner do
                guard = guard + 1
                pcall(function()
                    cur.TextureParameterValues:ForEach(function(_, el)
                        if not owner and el:get().ParameterInfo.Name:ToString() == "CharColoring_Mask" then
                            owner = cur
                        end
                    end)
                end)
                if not owner then
                    local okp, nxt = pcall(function() return cur.Parent end)
                    if not okp then break end
                    cur = nxt
                end
            end
            local ownerName = ""
            pcall(function() ownerName = owner:GetFName():ToString() end)
            if ownerName == "MI_Creatures_Emissive_Coloring" or ownerName == "MI_Creatures_Emissive_Master" then
                local tex = textureParams(m)
                local base = tex["Base Texture"]
                if valid(base) then
                    local mid
                    pcall(function() mid = mesh:CreateDynamicMaterialInstance(i, nil, FName("None")) end)
                    if valid(mid) then
                        pcall(function() mid:SetTextureParameterValue(FName("CharColoring_Mask"), base) end)
                        n = n + 1
                        local mname = "?"
                        pcall(function() mname = m:GetFName():ToString() end)
                        if Config.DiscoveryMode and not Seen.MaskFixReported[mname] then
                            Seen.MaskFixReported[mname] = true
                            log(("%s slot %d: color mask was only the shared default; using its own picture"):format(
                                e.path:match("[^/]+$"), i))
                        end
                    end
                end
            end
        end
    end
    return n
end

Seen.AllReported = {}
local function recolorCreature(actor, path)
    local mesh
    pcall(function() mesh = actor.Mesh end)
    if not valid(mesh) then return end
    local palette = newPalette()
    local cols = {}
    for i = 1, #ColorSlots do cols[i] = palette.next() end
    local e = { actor = actor, path = path, cols = cols, mesh = mesh, mids = {}, checks = 0, palette = palette }
    local okA, addr = pcall(function() return actor:GetAddress() end)

    -- 1) the game's own way: fill MaskedColors and let the game apply them
    local okW, viaGame = pcall(writeProgressionColors, actor, path, cols, true)
    viaGame = okW and viaGame
    if viaGame then
        e.viaGame = true
        pcall(swapUncolorable, e)
        pcall(fixPlaceholderMasks, e)
        local okP, n = pcall(paintAll, e)
        e.allPainted = okP and (n or 0) > 0
        if Config.DiscoveryMode and not Seen.AllReported[path] then
            Seen.AllReported[path] = true
            log(("%s: %d more color settings randomized (body, fur, skin, eyes, glow...)"):format(
                path:match("[^/]+$"), okP and n or 0))
        end
        if okA then Recolored[addr] = e end
        return
    end

    -- 2) fallback for creatures without that record: paint the materials
    local confirmed = paint(e, true)
    if Config.DiscoveryMode and not Seen.ColorReported[path] then
        Seen.ColorReported[path] = true
        if #confirmed > 0 then
            log(("Colors painted directly on %s (no game color record): %s"):format(
                path:match("[^/]+$"), table.concat(confirmed, ", ")))
        else
            log(("Colors can't change on %s: no game color record and no color areas"):format(
                path:match("[^/]+$")))
        end
    end
    local okP, n = pcall(paintAll, e)
    e.allPainted = okP and (n or 0) > 0
    if #confirmed == 0 and not e.allPainted then return end
    if okA then Recolored[addr] = e end
end

-- One more random creature a short distance from a natural spawn.
-- It counts as the mod's own spawn, so it never triggers another extra.
local function spawnExtraCreature(actor, path)
    local target = pickCreature(CreaturePool, nil)
    -- crash fix: a never-load type is only used once the game has spawned it
    if target and has(target, NeverLoad) and not LoadedCreatures.set[target] then target = nil end
    local cls, why
    if target and not FailedLoads[target] then cls, why = findClass(target, mayLoad(target, true)) end
    if not cls then
        if target and why ~= "later" and readyToUse(target) then FailedLoads[target] = true end
        target = pickCreature(LoadedCreatures, nil)
        cls = target and findClass(target)
    end
    if not cls then return end
    local loc = actor:K2_GetActorLocation()
    local ang = math.random() * 2 * math.pi
    local dist = 200 + math.random() * 300
    local spot = { X = loc.X + math.cos(ang) * dist, Y = loc.Y + math.sin(ang) * dist, Z = loc.Z }
    local newActor = guardedSpawn(target, function()
        return spawnFitting(actor, cls, spot, math.random(0, 359), Config.SpawnZOffset)
    end)
    if not newActor then return end
    pcall(function() newActor:SpawnDefaultController() end)
    if Config.DiscoveryMode then
        log("Extra creature spawned next to " .. path:match("[^/]+$") .. ": " .. target:match("[^/]+$"))
    end
    return newActor
end

-- ------------------------------------------------------------
-- Creatures
-- ------------------------------------------------------------
local function isCreaturePath(path)
    return path:find("/Game/Pawns/Animals/", 1, true)
        or path:find("/Game/Pawns/Humanoids/WyrdWeaver/", 1, true)
end

-- ------------------------------------------------------------
-- Resource nodes (BP_PA_* props: sprouts, twigs, stone, flint...)
-- The game removes a node when it's harvested (its EndPlay runs), so
-- "an item appeared where a node just ended" means it's a harvest drop.
-- Nodes are stored as plain positions keyed by address; the mod never
-- touches a node object again after its BeginPlay.
-- ------------------------------------------------------------
local Nodes = {}          -- addr -> { actor, name, x, y, z, goneAt, key }
-- Grid of 10 m cells, so "nodes near this spot" only looks at a few cells
-- instead of every node in the loaded world (that full scan, done for every
-- object appearing, is what lagged entering a new area).
local NodeGrid, CELL = {}, 1000
local function cellKey(cx, cy, cz) return cx .. "," .. cy .. "," .. cz end
local function nodesNear(loc, radius, fn)
    local x0, x1 = math.floor((loc.X - radius) / CELL), math.floor((loc.X + radius) / CELL)
    local y0, y1 = math.floor((loc.Y - radius) / CELL), math.floor((loc.Y + radius) / CELL)
    local z0, z1 = math.floor((loc.Z - radius) / CELL), math.floor((loc.Z + radius) / CELL)
    for cx = x0, x1 do for cy = y0, y1 do for cz = z0, z1 do
        local cell = NodeGrid[cellKey(cx, cy, cz)]
        if cell then
            for addr in pairs(cell) do
                local n = Nodes[addr]
                if n then fn(n) end
            end
        end
    end end end
end
Seen.SeenNodeNames = {}
local Clock = 0           -- seconds, advanced by the game-thread loop

local function trackNode(actor, addr, name)
    if #(Config.HarvestNodeFilter or {}) > 0 and not has(name, Config.HarvestNodeFilter) then return end
    local ok, loc = pcall(function() return actor:K2_GetActorLocation() end)
    if not ok or not loc then return end
    local key = cellKey(math.floor(loc.X / CELL), math.floor(loc.Y / CELL), math.floor(loc.Z / CELL))
    local old = Nodes[addr]
    if old and old.key and NodeGrid[old.key] then NodeGrid[old.key][addr] = nil end
    Nodes[addr] = { actor = actor, name = name, x = loc.X, y = loc.Y, z = loc.Z, key = key }
    NodeGrid[key] = NodeGrid[key] or {}
    NodeGrid[key][addr] = true
    if Config.DiscoveryMode and not Seen.SeenNodeNames[name] then
        Seen.SeenNodeNames[name] = true
        log("Resource node type: " .. name)
    end
end

Seen.EndLogged = {}
local function nodeEnded(addr)
    local n = Nodes[addr]
    if n and not n.goneAt then
        n.goneAt = Clock
        n.actor = nil         -- never touch it again
        if Config.DiscoveryMode and not Seen.EndLogged[n.name] then
            Seen.EndLogged[n.name] = true
            log("Resource node removed by the game: " .. n.name)
        end
    end
end

-- ---- diagnostics: how does the game mark a harvested node? ----
-- Compares a node next to a drop with an untouched node of the same type
-- far away, and logs the simple properties that differ.
local function simpleProps(obj)
    local out = {}
    pcall(function()
        local cls = obj:GetClass()
        local guard = 0
        while valid(cls) and guard < 8 do
            guard = guard + 1
            cls:ForEachProperty(function(prop)
                local t = prop:GetClass():GetFName():ToString()
                if t == "BoolProperty" or t == "IntProperty" or t == "FloatProperty"
                   or t == "ByteProperty" or t == "EnumProperty" then
                    local name = prop:GetFName():ToString()
                    local ok, v = pcall(function() return obj[name] end)
                    if ok and v ~= nil then out[name] = tostring(v) end
                end
            end)
            local sup = cls:GetSuperStruct()
            if not valid(sup) or (sup:GetFullName() or ""):find("/Script/", 1, true) then break end
            cls = sup
        end
    end)
    pcall(function() out["(bHidden)"] = tostring(obj.bHidden) end)
    return out
end

Seen.DiffLogged = {}
local function diagnoseNode(near)
    if Seen.DiffLogged[near.name] or not near.actor then return end
    local far
    for _, n in pairs(Nodes) do
        if n.name == near.name and n ~= near and n.actor and not n.goneAt then
            local dx, dy = n.x - near.x, n.y - near.y
            if dx * dx + dy * dy > 2000 * 2000 then far = n; break end
        end
    end
    if not far then return end
    Seen.DiffLogged[near.name] = true
    local a, b = simpleProps(near.actor), simpleProps(far.actor)
    local diffs = {}
    for k, v in pairs(a) do
        if b[k] ~= v then diffs[#diffs + 1] = k .. ": here=" .. v .. " untouched=" .. tostring(b[k]) end
    end
    table.sort(diffs)
    log("Diff for " .. near.name .. " next to the drop vs an untouched one (" .. #diffs .. " differences):")
    for _, d in ipairs(diffs) do log("     " .. d) end
end

-- Forget nodes that ended a while ago (a respawned node is a new actor).
local function pruneNodes()
    for addr, n in pairs(Nodes) do
        if n.goneAt and Clock - n.goneAt > 15 then
            Nodes[addr] = nil
            local cell = n.key and NodeGrid[n.key]
            if cell then
                cell[addr] = nil
                if next(cell) == nil then NodeGrid[n.key] = nil end
            end
        end
    end
end

-- The game doesn't delete a harvested node; it hides it or turns off its
-- collision until it regrows. A node counts as harvested if it was removed,
-- is hidden, or has no collision.
local function looksHarvested(n)
    if n.goneAt then return true end
    if not n.actor then return false end
    local hidden, coll = false, true
    pcall(function() hidden = n.actor.bHidden == true end)
    pcall(function() coll = n.actor:GetActorEnableCollision() ~= false end)
    return hidden or not coll
end

-- Returns the harvested node this drop came from, or nil.
local function harvestSource(loc)
    local radius = Config.HarvestRadius or 400
    local r2 = radius ^ 2
    local best, bestD
    nodesNear(loc, radius, function(n)
        local dx, dy, dz = n.x - loc.X, n.y - loc.Y, n.z - loc.Z
        local d = dx * dx + dy * dy + dz * dz
        if d <= r2 and (not bestD or d < bestD)
           and (not Config.HarvestNeedsNodeGone or looksHarvested(n)) then
            best, bestD = n, d
        end
    end)
    return best, bestD and math.sqrt(bestD)
end

-- ------------------------------------------------------------
-- Items (dropped items are the BPI_ item actors themselves)
-- ------------------------------------------------------------
local function handleItem(actor, path)
    if has(path, Config.ItemNeverReplace) then return end
    -- Held, equipped or carried items have an owner or are attached.
    local owned = false
    pcall(function() owned = valid(actor:GetOwner()) end)
    if not owned then pcall(function() owned = valid(actor:GetAttachParentActor()) end) end
    if owned then return end

    -- Only harvest drops: a node right here must have just been harvested.
    local loc = actor:K2_GetActorLocation()
    local node, dist = harvestSource(loc)
    if Config.DiscoveryMode then
        local info = ""
        if not node then
            -- nearest node of any state, to show why it didn't count
            local nb, nd
            nodesNear(loc, 1500, function(n)
                local dx, dy, dz = n.x - loc.X, n.y - loc.Y, n.z - loc.Z
                local d = dx * dx + dy * dy + dz * dz
                if not nd or d < nd then nb, nd = n, d end
            end)
            if nb then
                local st = "still there"
                if nb.goneAt then st = "removed"
                elseif nb.actor then
                    local h, c = "?", "?"
                    pcall(function() h = tostring(nb.actor.bHidden) end)
                    pcall(function() c = tostring(nb.actor:GetActorEnableCollision()) end)
                    st = "still there, hidden=" .. h .. ", collision=" .. c
                end
                info = (" | nearest node %s at %d units, %s"):format(nb.name, math.floor(math.sqrt(nd)), st)
                if not nb.goneAt and math.sqrt(nd) < 1500 then diagnoseNode(nb) end
            else
                info = " | no resource nodes known"
            end
        end
        local who = ""
        pcall(function()
            local o, i = actor:GetOwner(), actor:GetInstigator()
            who = " | owner=" .. (valid(o) and className(o) or "none")
                .. " instigator=" .. (valid(i) and className(i) or "none")
        end)
        info = info .. who
        log(("Item drop %s -> %s%s"):format(path:match("[^/]+$") or path,
            node and ("harvest from " .. node.name .. (" (%d units)"):format(math.floor(dist or 0)))
                 or "not a harvest drop, left alone", info))
    end
    if not node then return end
    if math.random() > Config.ItemChance then return end
    replaceActor(actor, path, ItemPool, 10, false)
end

-- ------------------------------------------------------------
-- Game-thread work queue
-- Everything runs on the game thread: BeginPlay/EndPlay hooks queue the
-- work, and one game-thread loop does it a moment later. Actors whose
-- EndPlay has run are dropped from the queue before they are touched.
-- ------------------------------------------------------------
-- ---- creatures stuck in hive holes ----
-- A creature the mod puts in a hive hole is checked after a few seconds; if
-- it hasn't moved out, it's teleported StuckTeleportDistance units out of
-- the hole (away from the hole's center), dropped from a little above.
local Stuck = {}          -- addr -> { actor, hole, start, at, tries }
local function watchStuck(actor, hiveLoc, spawnLoc)
    if not valid(actor) then return end
    local okA, addr = pcall(function() return actor:GetAddress() end)
    if not okA then return end
    local loc = spawnLoc
    pcall(function() loc = actor:K2_GetActorLocation() end)
    Stuck[addr] = { actor = actor, hole = hiveLoc, start = { X = loc.X, Y = loc.Y, Z = loc.Z },
                    at = Clock + (Config.StuckCheckSeconds or 5), tries = 0 }
end

local function checkStuck()
    for addr, w in pairs(Stuck) do
        if Ended[addr] or not valid(w.actor) then
            Stuck[addr] = nil
        elseif Clock >= w.at then
            -- stuck = still within 1.5 m of where it appeared in the hole AND
            -- not moving at all (a creature just standing around is moving a
            -- little or idling, which doesn't count)
            local loc = w.actor:K2_GetActorLocation()
            local dx, dy, dz = loc.X - w.start.X, loc.Y - w.start.Y, loc.Z - w.start.Z
            local speed = 0
            pcall(function()
                local v = w.actor:GetVelocity()
                speed = math.sqrt(v.X * v.X + v.Y * v.Y + v.Z * v.Z)
            end)
            if math.sqrt(dx * dx + dy * dy + dz * dz) >= 150 or w.tries >= 3 or speed > 5 then
                Stuck[addr] = nil       -- it's out, moving, or we gave up
            else
                -- direction from the hole's center out through the spawn spot
                local ox, oy = w.start.X - w.hole.X, w.start.Y - w.hole.Y
                local len = math.sqrt(ox * ox + oy * oy)
                if len < 1 or w.tries > 0 then
                    local ang = math.random() * 2 * math.pi
                    ox, oy, len = math.cos(ang), math.sin(ang), 1
                end
                local d = Config.StuckTeleportDistance or 400
                -- the game's own safe teleport refuses spots inside walls/trees;
                -- try a few directions
                local okT = false
                for k = 0, 5 do
                    local ang = math.atan(oy, ox) + k * (math.pi / 3)
                    local t2 = { X = w.start.X + math.cos(ang) * d, Y = w.start.Y + math.sin(ang) * d, Z = w.start.Z + 100 }
                    local okc, res = pcall(function() return w.actor:K2_TeleportTo(t2, w.actor:K2_GetActorRotation()) end)
                    if okc and res then okT = true; break end
                end
                if Config.DiscoveryMode then
                    log(("Moved stuck %s out of its hole (%s)"):format(className(w.actor) or "?",
                        okT and "ok" or "no clear spot, left it"))
                end
                -- w.start stays the hole spot: next check only teleports
                -- again if the creature ended up back in the hole
                w.tries = w.tries + 1
                w.at = Clock + (Config.StuckCheckSeconds or 5)
            end
        end
    end
end

local Queue = {}          -- { actor, addr, path, kind, due, bucket }
local SwapBudget = 0
local SweptFor = nil
-- Wild creatures that appeared during the load grace (they were left as they
-- are then); swapped once the grace ends.
local GraceCreatures = {}   -- addr -> { actor, path }
local function sweepOriginals()
    local n = 0
    for addr, g in pairs(GraceCreatures) do
        GraceCreatures[addr] = nil
        if not Ended[addr] and valid(g.actor) then
            local tamed = isTamed(g.actor)
            if not tamed then
                local colorOnly = isBoss(g.path) or has(g.path, Config.ColorOnlyCreatures)
                local swap = not colorOnly and Config.RandomizeCreatures
                local color = ColorsOn and not swap
                if swap or color then
                    Queue[#Queue + 1] = { actor = g.actor, addr = addr, path = g.path, kind = "creature",
                                          swap = swap, extra = false, color = color,
                                          due = Clock + 0.1 + n * 0.05 }
                    n = n + 1
                end
            end
        end
    end
    if Config.DiscoveryMode then log(("Load grace over: %d creatures from the save queued to randomize"):format(n)) end
end
local ItemBursts = {}
Seen.ProbeSeen = {}      -- actor types already logged by the probe     -- second -> how many items appeared in it
local Ticks = 0

local TICK = 0.1
LoopInGameThreadWithDelay(math.floor(TICK * 1000), function()
    Clock = Clock + TICK
    -- creature-job budget: at most Config.MaxSwapsPerSecond, so turning the
    -- game's own spawn rate up can't flood the game with spawns
    SwapBudget = math.min((SwapBudget or 0) + (Config.MaxSwapsPerSecond or 8) * TICK,
                          Config.MaxSwapsPerSecond or 8)
    if #Queue > 0 then
        local jobs, rest = Queue, {}
        Queue = {}                -- new jobs queued while we work land here
        local backlog = 0
        for _, job in ipairs(jobs) do if job.kind == "creature" then backlog = backlog + 1 end end
        local tickStart = os.clock()
        for _, job in ipairs(jobs) do
            if Ended[job.addr] then
                -- gone already: never touch it
            elseif Clock < job.due then
                rest[#rest + 1] = job
            elseif os.clock() - tickStart > (Config.TickBudgetSeconds or 0.04) then
                rest[#rest + 1] = job       -- this frame's time is used up: next tick
            elseif job.kind == "creature" and Clock - job.due > 20 then
                -- waited too long (very busy area): leave it as it is
            elseif job.kind == "creature" and SwapBudget < 1 then
                rest[#rest + 1] = job       -- over the rate cap: next tick
            else
                if job.kind == "creature" then
                    SwapBudget = SwapBudget - 1
                    -- busy: no extra spawns on top
                    if backlog > (Config.BusyBacklog or 20) then job.extra = false end
                end
                local jobStart = os.clock()
                Perf.swap = { start = jobStart, tries = 0, okTime = 0, failTime = 0 }
                local ok, err = pcall(function()
                    if job.kind == "probe" then
                        if Seen.ProbeSeen[job.name] then return end
                        Seen.ProbeSeen[job.name] = true     -- check each type once
                        local loc = job.actor:K2_GetActorLocation()
                        local nb, nd
                        nodesNear(loc, 600, function(nn)
                            local dx, dy, dz = nn.x - loc.X, nn.y - loc.Y, nn.z - loc.Z
                            local d = dx * dx + dy * dy + dz * dz
                            if not nd or d < nd then nb, nd = nn, d end
                        end)
                        if nb and nd < 600 * 600 then
                            log(("Probe: %s appeared %d units from %s (%s)"):format(job.name,
                                math.floor(math.sqrt(nd)), nb.name, classPath(job.actor) or "?"))
                        end
                        return
                    end
                    if job.kind == "item" then
                        -- Many items appearing within the same second = a world or
                        -- area loading in (items already lying around), not a harvest.
                        local burst = math.max(ItemBursts[job.bucket] or 0, ItemBursts[job.bucket - 1] or 0)
                        if burst >= (Config.LoadBurstSize or 6) then return end
                        handleItem(job.actor, job.path)
                    else
                        -- last pet check before touching it
                        local tamedNow, whyNow = isTamed(job.actor)
                        if tamedNow then
                            if Config.DiscoveryMode then
                                log("Left alone as a companion (checked again): " .. job.path:match("[^/]+$") .. " (" .. whyNow .. ")")
                            end
                            return
                        end
                        -- Hive creatures spawn inside their hole. Remember where
                        -- the hole is, so anything the mod puts here can be
                        -- moved out if it gets stuck.
                        local hiveLoc, spawnLoc
                        pcall(function()
                            local hive = job.actor.OwningHive
                            if valid(hive) then
                                hiveLoc = hive:K2_GetActorLocation()
                                spawnLoc = job.actor:K2_GetActorLocation()
                            end
                        end)
                        -- the extra one first, while the original still marks the spot
                        local extraActor, newActor
                        if job.extra then extraActor = spawnExtraCreature(job.actor, job.path) end
                        if job.swap then newActor = replaceActor(job.actor, job.path, CreaturePool, Config.SpawnZOffset, true) end
                        if hiveLoc then
                            watchStuck(newActor, hiveLoc, spawnLoc)
                            watchStuck(extraActor, hiveLoc, spawnLoc)
                        end
                        if job.color then recolorCreature(job.actor, job.path) end
                    end
                end)
                if not ok then log("Error: " .. tostring(err)) end
                local s, total = Perf.swap, os.clock() - jobStart
                Perf.swap = nil
                if s and total >= (Config.SlowSwapLogSeconds or 0.25) then
                    log(("Slow %s job %d ms: %s | spawn tries %d, successful spawn %d ms, failed tries %d ms, other (colors, checks) %d ms%s")
                        :format(job.kind or "?", math.floor(total * 1000 + 0.5), (job.path or "?"):match("([^/.]+)%.") or "?",
                            s.tries, math.floor(s.okTime * 1000 + 0.5), math.floor(s.failTime * 1000 + 0.5),
                            math.floor((total - s.okTime - s.failTime) * 1000 + 0.5),
                            s.outOfTime and ", ran out of time looking for a spot" or ""))
                end
            end
        end
        for _, job in ipairs(Queue) do rest[#rest + 1] = job end
        Queue = rest
    end
    Ticks = Ticks + 1
    if Ticks % 20 == 0 then syncRecolored() end   -- every 2 seconds
    if Ticks % 10 == 0 and SweptFor ~= LoadTime and not inGrace() then
        SweptFor = LoadTime
        pcall(sweepOriginals)
    end
    if Ticks % 10 == 0 then checkStuck() end      -- every second
    if Ticks % 600 == 0 then                       -- every minute
        FailedLoads = {}                           -- retry types not loaded before
        pcall(learnFamilies)
    end
    if Ticks % 50 == 0 then   -- every 5 seconds
        pruneNodes()
        -- forget ended actors after 2 s (no queued job is older than 0.5 s,
        -- and a new actor at a reused address clears its mark in BeginPlay)
        -- (kept for 30 s: when lots spawn at once, jobs can wait longer
        -- than the old 2 s, and touching a deleted creature crashes)
        for addr, t in pairs(Ended) do
            if Clock - t > 30 then Ended[addr] = nil end
        end
        for b in pairs(ItemBursts) do
            if Clock - b > 10 then ItemBursts[b] = nil end
        end
    end
    return false          -- keep looping
end)

-- ------------------------------------------------------------
-- Hooks
-- ------------------------------------------------------------
local function hookedActor(ctx)
    local ok, a = pcall(function() return ctx:get() end)
    if ok and className(a) then return a end
    if className(ctx) then return ctx end
    return nil
end

-- ---- item wipe: loose drops are deleted every Config.ItemWipeMinutes ----
-- Only items that dropped during play are tracked (harvest drops, items you
-- drop, loot). Items already lying in the world (they appear many per second
-- when an area loads), items held/worn/attached, deployables and anything in
-- Config.ItemWipeNever are never deleted.
DroppedItems = {}               -- addr -> { actor, path, bucket }
local DropBursts = {}           -- second -> items that appeared in it
function trackDrop(actor, addr, path)
    if Config.ItemWipe == false or inGrace() then return end
    if has(path, Config.ItemNeverReplace) or has(path, Config.ItemWipeNever) then return end
    local b = math.floor(Clock)
    DropBursts[b] = (DropBursts[b] or 0) + 1
    DroppedItems[addr] = { actor = actor, path = path, bucket = b }
end

-- ---- on-screen messages in the game's own style ----
-- Config.ScreenMessage names the game function that shows banners like
-- "You have been moved!" (found with the UI finder). Until it's set, the
-- message only goes to the log.
local function screenMessage(text)
    local sm = Config.ScreenMessage or {}
    local func = sm.func or "Notify_GenericString"
    local shown = false
    pcall(function()
        local pc = FindFirstOf("PlayerController")
        local comp = valid(pc) and pc.NotificationComponent or nil
        if not valid(comp) then comp = FindFirstOf("SLPlayerNotificationComponent") end
        if valid(comp) then
            if func:find("Text", 1, true) then comp[func](comp, FText(text))
            else comp[func](comp, text) end
            shown = true
        end
    end)
    log("On screen: " .. text .. (shown and "" or " (couldn't show it on screen)"))
    return shown
end

local WipeAt, WarnedFor = nil, nil
local function wipeDrops()
    local n, kept = 0, 0
    for addr, d in pairs(DroppedItems) do
        local burst = math.max(DropBursts[d.bucket] or 0, DropBursts[d.bucket - 1] or 0, DropBursts[d.bucket + 1] or 0)
        if Ended[addr] or not valid(d.actor) then
            DroppedItems[addr] = nil
        elseif burst >= (Config.LoadBurstSize or 6) then
            DroppedItems[addr] = nil        -- part of an area loading: a world item
        else
            local held = false
            pcall(function() held = valid(d.actor:GetOwner()) end)
            if not held then pcall(function() held = valid(d.actor:GetAttachParentActor()) end) end
            if held then
                kept = kept + 1
            else
                pcall(function() d.actor:K2_DestroyActor() end)
                DroppedItems[addr] = nil
                n = n + 1
            end
        end
    end
    for b in pairs(DropBursts) do if Clock - b > 3600 then DropBursts[b] = nil end end
    log(("Item wipe: deleted %d loose drops (%d held items left alone)"):format(n, kept))
    if Config.ItemWipeDoneMessage then screenMessage(Config.ItemWipeDoneMessage) end
end

LoopInGameThreadWithDelay(1000, function()
    if Config.ItemWipe == false or not Enabled or inGrace() then return false end
    local every = (Config.ItemWipeMinutes or 10) * 60
    local now = os.time()
    if not WipeAt then WipeAt = now + every end
    local warn = Config.ItemWipeWarnSeconds or 60
    if WarnedFor ~= WipeAt and now >= WipeAt - warn then
        WarnedFor = WipeAt
        screenMessage(Config.ItemWipeWarning or "Item drops will be deleted in 1 minute")
    end
    if now >= WipeAt then
        wipeDrops()
        WipeAt = now + every
    end
    return false
end)

-- ---- UI finder: which game function shows on-screen banners? ----
-- Run by writing "ui" into dump_request.txt. Lists classes whose name
-- sounds like a message/notification widget, and their functions with
-- parameter types, plus matching functions on the player controller and HUD.
-- (Searches every loaded object once: the game freezes for a moment.)
local UIWORDS = { "notif", "message", "toast", "announce", "popup", "alert", "banner",
                  "warning", "prompt", "screentext", "feed", "subtitle", "broadcast" }
local function uiWord(s)
    s = (s or ""):lower()
    for _, w in ipairs(UIWORDS) do if s:find(w, 1, true) then return true end end
    return false
end
local function funcSig(f)
    local params = {}
    pcall(function()
        f:ForEachProperty(function(p)
            params[#params + 1] = p:GetFName():ToString() .. ":" .. p:GetClass():GetFName():ToString()
        end)
    end)
    return f:GetFName():ToString() .. "(" .. table.concat(params, ", ") .. ")"
end
local function logClassFuncs(cls, onlyMatching, budget)
    local guard = 0
    while valid(cls) and guard < 10 and budget[1] > 0 do
        guard = guard + 1
        local cname = ""
        pcall(function() cname = cls:GetFullName() end)
        pcall(function()
            cls:ForEachFunction(function(f)
                if budget[1] <= 0 then return end
                local fname = f:GetFName():ToString()
                if not onlyMatching or uiWord(fname) or fname:lower():find("show", 1, true) then
                    budget[1] = budget[1] - 1
                    log("    " .. (cname:match("[^%.]+$") or cname) .. " :: " .. funcSig(f))
                end
            end)
        end)
        if cname:find("/Script/Engine", 1, true) or cname:find("/Script/UMG", 1, true)
           or cname:find("/Script/CoreUObject", 1, true) then break end
        local okS, sup = pcall(function() return cls:GetSuperStruct() end)
        cls = okS and sup or nil
    end
end
-- focused finder: only the game's own functions (not engine ones) on the
-- notification classes, with parameter types and enum choices
local function enumNames(p)
    local out = {}
    pcall(function()
        local e = p:GetEnum()
        e:ForEachName(function(name, value)
            out[#out + 1] = tostring(value) .. "=" .. name:ToString()
        end)
    end)
    return #out > 0 and ("{" .. table.concat(out, " ") .. "}") or ""
end
local function funcSig2(f)
    local params = {}
    pcall(function()
        f:ForEachProperty(function(p)
            local t = p:GetClass():GetFName():ToString()
            local extra = (t == "EnumProperty" or t == "ByteProperty") and enumNames(p) or ""
            params[#params + 1] = p:GetFName():ToString() .. ":" .. t .. extra
        end)
    end)
    return f:GetFName():ToString() .. "(" .. table.concat(params, ", ") .. ")"
end
local function gameFuncs(cls)
    local guard = 0
    while valid(cls) and guard < 10 do
        guard = guard + 1
        local cname = ""
        pcall(function() cname = cls:GetFullName() end)
        if cname:find("/Script/Engine", 1, true) or cname:find("/Script/UMG", 1, true)
           or cname:find("/Script/CoreUObject", 1, true) then break end
        pcall(function()
            cls:ForEachFunction(function(f)
                local fname = f:GetFName():ToString()
                if not fname:find("ExecuteUbergraph", 1, true) then
                    log("    " .. (cname:match("[^%.]+$") or cname) .. " :: " .. funcSig2(f))
                end
            end)
        end)
        local okS, sup = pcall(function() return cls:GetSuperStruct() end)
        cls = okS and sup or nil
    end
end
local function uiFinder2()
    log("===== UI finder 2")
    for _, name in ipairs({ "SLPlayerNotificationComponent", "WBP_ViewportNotificationSlot_C",
                            "WBP_PopUpWindow_C", "WBP_ContextualHint_Default_C", "SLBaseController" }) do
        local o
        pcall(function() o = FindFirstOf(name) end)
        if valid(o) then
            local full = ""
            pcall(function() full = o:GetFullName() end)
            log("  " .. name .. " instance: " .. full)
            pcall(gameFuncs, o:GetClass())
        else
            log("  " .. name .. ": none in memory")
        end
    end
    log("===== end of UI finder 2")
end

local function uiFinder()
    log("===== UI finder")
    local budget = { 400 }
    for _, name in ipairs({ "PlayerController", "HUD", "GameStateBase", "GameModeBase" }) do
        local o
        pcall(function() o = FindFirstOf(name) end)
        if valid(o) then
            log("  " .. name .. " = " .. (className(o) or "?"))
            pcall(logClassFuncs, o:GetClass(), true, budget)
        end
    end
    local classes = {}
    if ForEachUObject then
        pcall(function()
            ForEachUObject(function(obj)
                local okC, kind = pcall(function() return obj:GetClass():GetFName():ToString() end)
                if okC and (kind == "Class" or kind == "BlueprintGeneratedClass" or kind == "WidgetBlueprintGeneratedClass") then
                    local okN, nm = pcall(function() return obj:GetFName():ToString() end)
                    if okN and uiWord(nm) then classes[#classes + 1] = obj end
                end
            end)
        end)
    end
    log(("  %d message-like classes:"):format(#classes))
    for _, c in ipairs(classes) do
        if budget[1] <= 0 then break end
        local full = ""
        pcall(function() full = c:GetFullName() end)
        log("  CLASS " .. full)
        pcall(logClassFuncs, c, false, budget)
    end
    local live = {}
    pcall(function()
        for _, w in ipairs(FindAllOf("UserWidget") or {}) do
            local cn = className(w)
            if cn then live[cn] = true end
        end
    end)
    local names = {}
    for cn in pairs(live) do names[#names + 1] = cn end
    table.sort(names)
    log("  widgets on screen now: " .. table.concat(names, ", "))
    log("===== end of UI finder")
end

-- Lots of things appearing at once = the game is streaming in an area.
-- (a plain per-second counter: it costs nothing even when tens of
-- thousands of objects appear while a world loads)
local BusySecond, BusyCount, LastBusy = -1, 0, -1e9
local function noteBeginPlay()
    local t = os.clock()
    local s = math.floor(t)
    if s ~= BusySecond then BusySecond, BusyCount = s, 0 end
    BusyCount = BusyCount + 1
    if BusyCount >= (Config.BusyBurstSize or 8) then LastBusy = t; Gate.busyAt = t end
end

RegisterBeginPlayPostHook(function(ctx)
    noteBeginPlay()
    local actor = hookedActor(ctx)
    if not actor then return end
    local n = className(actor)

    if n:find("PlayerController", 1, true) then
        LoadTime = os.time()        -- a world is loading: start the grace period
        return
    end

    local isNode, isItem = n:sub(1, 6) == "BP_PA_", n:sub(1, 4) == "BPI_"

    -- Probe: anything else that appears next to a resource node after load
    -- gets logged once per type, to find drops that aren't BPI_ items.
    if Config.ProbeDrops and not isNode and not isItem and not Seen.ProbeSeen[n]
       and not inGrace() then
        local okA, a2 = pcall(function() return actor:GetAddress() end)
        if okA then
            Queue[#Queue + 1] = { actor = actor, addr = a2, kind = "probe", name = n, due = Clock + 0.3 }
        end
    end

    if not (isNode or isItem or n:sub(1, 3) == "BP_") then return end

    local addr = actor:GetAddress()
    Ended[addr] = nil
    local ours = OurActors[addr] == true
    OurActors[addr] = nil

    if isNode then trackNode(actor, addr, n); return end

    local path = classPath(actor)
    if not path then return end

    if isItem then
        if not path:find("/Game/Items/", 1, true) then return end
        trackDrop(actor, addr, path)
        learn(path, KnownItems, addItem, ItemFile, "item")
        if ItemPool.set[path] then poolAdd(LoadedItems, path) end
        if ours or inGrace() or not (Enabled and Config.RandomizeItems) then return end
        -- wait half a second so the harvested node has time to end
        local b = math.floor(Clock)
        ItemBursts[b] = (ItemBursts[b] or 0) + 1
        Queue[#Queue + 1] = { actor = actor, addr = addr, path = path, kind = "item", due = Clock + 0.5, bucket = b }
        return
    end

    if not isCreaturePath(path) then return end
    if has(path:match("[^/]+$"), CreatureJunk) then return end   -- managers, FX...
    learn(path, KnownCreatures, addCreature, CreatureFile, "creature")
    if CreaturePool.set[path] then poolAdd(LoadedCreatures, path) end
    if __FindMiss then __FindMiss[path] = nil end   -- the game has it now
    _G.__SeenSpawned = _G.__SeenSpawned or {}
    __SeenSpawned[path] = true
    if not Enabled then return end
    if has(path, Config.CreatureExclude) then return end
    -- bosses are never swapped or recolored
    local boss = isBoss(path)
    if boss then return end
    if inGrace() then
        -- loaded with the world: handled when the grace ends (pets skipped then)
        if not ours then GraceCreatures[addr] = { actor = actor, path = path } end
        return
    end
    if ours then
        -- a creature this mod just spawned: only its colors are left to do
        if ColorsOn then
            Queue[#Queue + 1] = { actor = actor, addr = addr, path = path, kind = "creature",
                                  color = true, due = Clock + 0.2 }
        end
        return
    end
    local okP, pc = pcall(function() return actor:IsPlayerControlled() end)
    if okP and pc then return end
    local tamed, why = isTamed(actor)   -- companions (e.g. taken out of a stable)
    if tamed then
        if Config.DiscoveryMode and TameLogs < 15 then
            TameLogs = TameLogs + 1
            log("Left alone as a companion: " .. path:match("[^/]+$") .. " (" .. why .. ")")
        end
        return
    end
    -- color-only creatures (tutorial ants): never swapped, no extras
    local colorOnly = boss or has(path, Config.ColorOnlyCreatures)
    local swap = not colorOnly and Config.RandomizeCreatures and math.random() <= Config.CreatureChance
    local extra = not colorOnly and math.random() < (Config.ExtraCreatureChance or 0)
    local color = ColorsOn and not swap   -- a swapped-in creature gets colored itself
    if not (swap or extra or color) then return end
    -- wait a moment: the game marks a companion as yours just after it
    -- spawns, so the pet check runs again right before anything happens
    Queue[#Queue + 1] = { actor = actor, addr = addr, path = path, kind = "creature",
                          swap = swap, extra = extra, color = color, due = Clock + (Config.SwapDelay or 1.5) }
end)

RegisterEndPlayPostHook(function(ctx)
    local actor = hookedActor(ctx)
    if not actor then return end
    local okA, addr = pcall(function() return actor:GetAddress() end)
    if not okA then return end
    Ended[addr] = Clock
    DroppedItems[addr] = nil
    Recolored[addr] = nil
    GraceCreatures[addr] = nil
    nodeEnded(addr)
end)

-- ------------------------------------------------------------
-- Hotkeys
-- ------------------------------------------------------------
local mods = { ModifierKey.CONTROL, ModifierKey.SHIFT }

RegisterKeyBind(Key.R, mods, function()
    Enabled = not Enabled
    log("Randomizer " .. (Enabled and "ON" or "OFF"))
end)

RegisterKeyBind(Key.F8, function()
    ColorsOn = not ColorsOn
    log("Random creature colors " .. (ColorsOn and "ON" or "OFF") .. " (affects new spawns)")
end)

-- Diagnostic: log everything about the creature nearest to you.
local function dumpObject(obj, label)
    local lines = 0
    pcall(function()
        local c, guard = obj:GetClass(), 0
        while valid(c) and guard < 8 do
            guard = guard + 1
            local cname = c:GetFName():ToString()
            if (c:GetFullName() or ""):find("/Script/Engine.", 1, true) then break end
            c:ForEachProperty(function(prop)
                if lines > 200 then return end
                local name = prop:GetFName():ToString()
                local t = prop:GetClass():GetFName():ToString()
                local v = ""
                if t == "BoolProperty" or t == "IntProperty" or t == "FloatProperty" or t == "ByteProperty"
                   or t == "UInt32Property" or t == "Int64Property" or t == "NameProperty"
                   or t == "StrProperty" or t == "EnumProperty" then
                    local ok, x = pcall(function() return obj[name] end)
                    if ok and x ~= nil then
                        v = " = " .. (type(x) == "userdata" and x.ToString and x:ToString() or tostring(x))
                    end
                elseif t == "ObjectProperty" then
                    local ok, x = pcall(function() return obj[name] end)
                    v = " = " .. ((ok and valid(x)) and (className(x) or "?") or "none")
                end
                log(("  %s [%s] %s %s%s"):format(label, cname, t, name, v))
                lines = lines + 1
                -- look inside structs that sound like colors (e.g. MaskedColors)
                if t == "StructProperty" and (name:find("Color") or name:find("Colour") or name:find("Mask")) then
                    pcall(function()
                        local st = prop:GetStruct()
                        local val = obj[name]
                        log(("     (struct type %s)"):format(st:GetFName():ToString()))
                        st:ForEachProperty(function(fp)
                            local fn = fp:GetFName():ToString()
                            local ft = fp:GetClass():GetFName():ToString()
                            local fv = ""
                            pcall(function()
                                local x = val[fn]
                                if type(x) == "userdata" then
                                    local parts = {}
                                    for _, k in ipairs({ "R", "G", "B", "A" }) do
                                        local okk, cv = pcall(function() return x[k] end)
                                        if okk and cv ~= nil then parts[#parts + 1] = k .. "=" .. tostring(cv) end
                                    end
                                    fv = #parts > 0 and (" = " .. table.concat(parts, " ")) or ""
                                else
                                    fv = " = " .. tostring(x)
                                end
                            end)
                            log(("       .%s (%s)%s"):format(fn, ft, fv))
                        end)
                    end)
                end
            end)
            c = c:GetSuperStruct()
        end
    end)
end

local function dumpNearest(only)
        local pawn
        pcall(function() pawn = FindFirstOf("PlayerController").Pawn end)
        if not valid(pawn) then log("Dump: no player found") return end
        local me = pawn:K2_GetActorLocation()
        local best, bestD
        for _, c in ipairs(FindAllOf("Character") or {}) do
            -- skip the player and the player's own pets/mount: the dump is
            -- for finding out about wild creatures
            local typeOk = true
            if only then typeOk = (className(c) or ""):find(only, 1, true) ~= nil end
            if valid(c) and typeOk and c:GetAddress() ~= pawn:GetAddress() and not isTamed(c) then
                local l = c:K2_GetActorLocation()
                local d = (l.X - me.X) ^ 2 + (l.Y - me.Y) ^ 2 + (l.Z - me.Z) ^ 2
                if not bestD or d < bestD then best, bestD = c, d end
            end
        end
        if not best then log("Dump: no wild " .. (only or "creature") .. " found") return end
        log(("===== Dump of nearest creature: %s (%d units away), tamed check says %s"):format(
            className(best) or "?", math.floor(math.sqrt(bestD)), tostring(isTamed(best))))
        local o
        pcall(function() o = best:GetOwner() end)
        log("  owner = " .. (valid(o) and className(o) or "none"))
        -- where the class comes from: its full name, package and parent chain
        pcall(function()
            local cls = best:GetClass()
            log("  CLASS full name = " .. tostring(cls:GetFullName()))
            local pk = cls:GetOuter()
            log("  CLASS package   = " .. (valid(pk) and tostring(pk:GetFullName()) or "none"))
            local sup, guard = cls:GetSuperStruct(), 0
            while valid(sup) and guard < 12 do
                guard = guard + 1
                log("  PARENT class    = " .. tostring(sup:GetFullName()))
                sup = sup:GetSuperStruct()
            end
        end)
        dumpObject(best, "creature")
        local prog = progressionOf(best)
        if prog then dumpObject(prog, "progression") else log("  (no progression component)") end
        -- game functions that sound like they apply colors or materials
        local function listFunctions(obj, label)
            pcall(function()
                local c, guard = obj:GetClass(), 0
                while valid(c) and guard < 10 do
                    guard = guard + 1
                    local full = c:GetFullName() or ""
                    if full:find("/Script/Engine.", 1, true) or full:find("/Script/CoreUObject.", 1, true) then break end
                    local cname = c:GetFName():ToString()
                    c:ForEachFunction(function(f)
                        local fname = f:GetFName():ToString()
                        local lower = fname:lower()
                        for _, kw in ipairs({ "color", "colour", "material", "mask", "tint", "skin", "variant", "visual", "apply", "refresh", "update" }) do
                            if lower:find(kw, 1, true) then
                                log(("  %s function [%s] %s"):format(label, cname, fname))
                                break
                            end
                        end
                    end)
                    c = c:GetSuperStruct()
                end
            end)
        end
        listFunctions(best, "creature")
        if prog then listFunctions(prog, "progression") end
        local vmc
        pcall(function() vmc = best.BPC_VMC_Animal end)
        if valid(vmc) then dumpObject(vmc, "vmc") else log("  (no BPC_VMC_Animal)") end
        -- the creature's materials and what they are built from
        local mesh
        pcall(function() mesh = best.Mesh end)
        if valid(mesh) then
            local n = 0
            pcall(function() n = mesh:GetNumMaterials() end)
            for i = 0, n - 1 do
                local m
                pcall(function() m = mesh:GetMaterial(i) end)
                local chain, guard = {}, 0
                while valid(m) and guard < 6 do
                    guard = guard + 1
                    local full = "?"
                    pcall(function() full = m:GetFullName() end)
                    chain[#chain + 1] = full
                    local okp, nxt = pcall(function() return m.Parent end)
                    if not okp then break end
                    m = nxt
                end
                log(("  material %d: %s"):format(i, table.concat(chain, "  <-  ")))
                pcall(function()
                    local tex, order = textureParams(mesh:GetMaterial(i))
                    local parts = {}
                    for _, n in ipairs(order) do
                        local tn = "none"
                        pcall(function() tn = tex[n]:GetFName():ToString() end)
                        parts[#parts + 1] = n .. "=" .. tn
                    end
                    if #parts > 0 then log("     textures: " .. table.concat(parts, ", ")) end
                end)
                -- every parameter set along the chain, with values
                local m2, g2 = nil, 0
                pcall(function() m2 = mesh:GetMaterial(i) end)
                while valid(m2) and g2 < 6 do
                    g2 = g2 + 1
                    local mname = "?"
                    pcall(function() mname = m2:GetFName():ToString() end)
                    pcall(function()
                        m2.ScalarParameterValues:ForEach(function(_, e)
                            local x = e:get()
                            log(("     %s scalar %s = %s"):format(mname, x.ParameterInfo.Name:ToString(), tostring(x.ParameterValue)))
                        end)
                    end)
                    pcall(function()
                        m2.VectorParameterValues:ForEach(function(_, e)
                            local x = e:get()
                            local c = x.ParameterValue
                            log(("     %s vector %s = R%.2f G%.2f B%.2f"):format(mname, x.ParameterInfo.Name:ToString(), c.R, c.G, c.B))
                        end)
                    end)
                    local okp, nxt = pcall(function() return m2.Parent end)
                    if not okp then break end
                    m2 = nxt
                end
            end
        end
        -- Everything else within 30 m, whatever kind of object it is (finds
        -- things that aren't regular creatures, e.g. ambient birds)
        pcall(function()
            local seen, rows = {}, {}
            for _, a in ipairs(FindAllOf("Actor") or {}) do
                if valid(a) then
                    local okL, l = pcall(function() return a:K2_GetActorLocation() end)
                    if okL and l then
                        local d = math.sqrt((l.X - me.X) ^ 2 + (l.Y - me.Y) ^ 2 + (l.Z - me.Z) ^ 2)
                        if d < 3000 then
                            local p = classPath(a) or className(a) or "?"
                            if not seen[p] or d < seen[p] then seen[p] = d end
                        end
                    end
                end
            end
            for p, d in pairs(seen) do rows[#rows + 1] = { p = p, d = d } end
            table.sort(rows, function(x, y) return x.d < y.d end)
            log(("  nearby objects within 30 m (%d kinds):"):format(#rows))
            for i, r in ipairs(rows) do
                if i > 80 then break end
                log(("    %4d  %s"):format(math.floor(r.d), r.p))
            end
        end)
        log("===== end of dump")
end

RegisterKeyBind(Key.D, mods, function()
    ExecuteInGameThread(function()
        local ok, err = pcall(dumpNearest)
        if not ok then log("Dump error: " .. tostring(err)) end
    end)
end)

-- Preload: after the load grace, load the creature list so every creature
-- can show up everywhere. Types already in memory are skipped instantly; a
-- real load (a short freeze) happens at most once every
-- Config.PreloadSpacingSeconds, and only while nothing is streaming in.
local PreloadIndex = 0
local PreloadOrder, seen
local PreloadDone = false
local LastPreloadLoad = -1e9
LoopInGameThreadWithDelay(1000, function()
    if not Enabled or PreloadDone or inGrace() or Config.LoadUnloadedCreatures == false then return false end
    -- wait while the game is streaming an area in
    if os.clock() - LastBusy < (Config.ChildQuietSeconds or 5) then return false end
    if os.clock() - LastPreloadLoad < (Config.PreloadSpacingSeconds or 3) then return false end
    if not Gate.can() then return false end
    if not PreloadOrder then
        pcall(learnFamilies)
        -- parents (e.g. the damselfly) before the creatures built on them
        PreloadOrder, seen = {}, {}
        for _, parent in pairs(Config.LoadParents or {}) do
            if not seen[parent] then seen[parent] = true; PreloadOrder[#PreloadOrder + 1] = parent end
        end
        for _, p in ipairs(CreaturePool.list) do
            if not seen[p] then seen[p] = true; PreloadOrder[#PreloadOrder + 1] = p end
        end
    end
    -- skip past types that need no loading (already in memory, not loadable)
    local path
    while true do
        PreloadIndex = PreloadIndex + 1
        path = PreloadOrder[PreloadIndex]
        if not path then break end
        local inMem = valid(ClassCache[path]) or valid(StaticFindObject(path))
        if inMem then
            -- the game has it: still keep it in memory like the ones we load
            if keepClassAlive and Config.KeepLoadedCreatures ~= false then pcall(keepClassAlive, path) end
        elseif mayLoad(path, true) and not isChildType(path) then
            break
        end
    end
    if not path then
        PreloadDone = true
        PreloadFinished = true
        local n = 0
        for _, p in ipairs(CreaturePool.list) do if valid(ClassCache[p]) then n = n + 1 end end
        log(("Preload finished: %d of %d creature types ready"):format(n, #CreaturePool.list))
        return false
    end
    LastPreloadLoad = os.clock()
    Perf.note = "preload " .. (path:match("([^/.]+)%.") or path)
    pcall(findClass, path, true)
    return false
end)

-- ---- keep-alive: stop the game's memory cleanup deleting what we load ----
-- Why children crashed: the mod loaded a child (e.g. BP_AntWarrior_Black),
-- nothing in the game held on to it or its parent (BP_BaseAnt), and the
-- game's garbage collector deleted the parent. Minutes later the game loaded
-- that child itself, couldn't find the parent ("Could not find SuperStruct
-- BP_BaseAnt_C to create BP_AntWarrior_Black_C") and crashed.
-- Fix: put the child, its parents and their default objects on the engine's
-- own keep-loaded list (AssetManager.ObjectReferenceList), which the garbage
-- collector never clears.
local KeepAlive = { list = nil, kept = {}, count = 0 }
local function keepAliveList()
    if KeepAlive.list ~= nil then return KeepAlive.list end
    local list = false
    -- the engine's Asset Manager (the game may use its own subclass names)
    for _, name in ipairs({ "GameEngine", "Engine" }) do
        if list then break end
        pcall(function()
            local eng = FindFirstOf(name)
            local am = valid(eng) and eng.AssetManager or nil
            if valid(am) then list = am.ObjectReferenceList end
        end)
    end
    if not list then
        pcall(function()
            local am = FindFirstOf("AssetManager")
            if valid(am) then list = am.ObjectReferenceList end
        end)
    end
    KeepAlive.list = list or false
    if not list then log("Keep-alive list not found: child creatures won't be loaded by the mod") end
    return KeepAlive.list
end
local function keepAlive(obj)
    if not valid(obj) then return false end
    local okA, key = pcall(function() return obj:GetAddress() end)
    if okA and KeepAlive.kept[key] then return true end
    local list = keepAliveList()
    if not list then return false end
    local ok = pcall(function()
        local before = list:GetArrayNum()
        list[before + 1] = obj
        if list:GetArrayNum() ~= before + 1 then error("array did not grow") end
    end)
    if ok then
        if okA then KeepAlive.kept[key] = true end
        KeepAlive.count = KeepAlive.count + 1
    end
    return ok
end
-- a class, every /Game/ parent above it, each one's default object, and the
-- animation blueprint its body uses
function keepClassAlive(path)
    local cls = StaticFindObject(path)
    if not valid(cls) then return false end
    local okAll, guard = true, 0
    while valid(cls) and guard < 12 do
        guard = guard + 1
        local full = ""
        pcall(function() full = cls:GetFullName() end)
        local p = full:match("^%S+%s+(/Game/%S+)$")
        if not p then break end                    -- reached engine/C++ classes
        okAll = keepAlive(cls) and okAll
        local pkg, name = p:match("^(.-)%.(.+)$")
        if pkg then
            local okC, cdo = pcall(StaticFindObject, pkg .. ".Default__" .. name)
            if okC and valid(cdo) then
                okAll = keepAlive(cdo) and okAll
                pcall(function()
                    local anim = cdo.Mesh.AnimClass
                    if valid(anim) then keepAlive(anim) end
                end)
            end
        end
        local okS, sup = pcall(function() return cls:GetSuperStruct() end)
        cls = okS and sup or nil
    end
    return okAll
end

-- ---- loading "child" creatures (kept alive) ----
-- For each child (Config.ChildParents):
--   1. load the parent if needed and put it on the keep-alive list;
--   2. wait Config.ChildParentSettleSeconds (a full memory-cleanup cycle), so
--      a parent that was already marked for deletion can't be used;
--   3. if the parent is still there, load the child while nothing is
--      streaming in, and put the child on the keep-alive list too.
-- If the keep-alive list can't be reached, no child is loaded at all.
-- The crash guard still applies (loading_now.txt -> never_load.txt).
local ChildTried, ChildQueue, LastChildLoad = {}, nil, -1e9
local ParentKeptAt = {}
local ChildLoaded = {}
local function shortName(p) return (p:match("([^/.]+)%.") or p) end
LoopInGameThreadWithDelay(1000, function()
    if not Enabled or not Config.LoadChildCreatures or not PreloadDone or inGrace() then return false end
    if not keepAliveList() then return false end
    if not ChildQueue or ChildQueueDirty then
        ChildQueueDirty = false
        ChildQueue = {}
        local all = {}
        for child, parent in pairs(LearnedParents) do all[child] = parent end
        for child, parent in pairs(Config.ChildParents or {}) do all[child] = parent end
        for child, parent in pairs(all) do
            if CreaturePool.set[child] then
                ChildQueue[#ChildQueue + 1] = { child = child, parent = parent }
            end
        end
        table.sort(ChildQueue, function(a, b) return a.child < b.child end)
    end
    local t = os.clock()
    if t - LastChildLoad < (Config.ChildLoadGapSeconds or 5) then return false end
    if t - LastBusy < (Config.ChildQuietSeconds or 5) then return false end
    local settle = Config.ChildParentSettleSeconds or 75
    for _, e in ipairs(ChildQueue) do
        local child, parent = e.child, e.parent
        if not ChildTried[child] and not has(child, NeverLoad) then
            if valid(StaticFindObject(child)) then
                -- the game has it already: keep it (and its parents) alive
                ChildTried[child] = true
                if keepClassAlive(child) then ChildLoaded[child] = parent end
            elseif not ParentKeptAt[parent] then
                -- step 1: parent loaded and kept alive
                if not classReady(parent) then
                    if not Gate.can() then return false end
                    pcall(findClass, parent, true)
                end
                if classReady(parent) and keepClassAlive(parent) then
                    ParentKeptAt[parent] = t
                    log("Keeping " .. shortName(parent) .. " loaded; its children load after " .. settle .. " s")
                else
                    ChildTried[child] = true
                    log("Couldn't keep " .. shortName(parent) .. " loaded; not loading " .. shortName(child))
                end
                LastChildLoad = t
                return false
            elseif t - ParentKeptAt[parent] < settle then
                -- step 2: waiting out a memory-cleanup cycle
            elseif not classReady(parent) then
                ChildTried[child] = true
                log("Parent " .. shortName(parent) .. " disappeared; not loading " .. shortName(child))
            else
                -- step 3: load the child and keep it alive
                ChildTried[child] = true
                LastChildLoad = t
                if not Gate.can() then ChildTried[child] = nil; return false end
                local f = io.open(LoadingNowFile, "w")
                if f then f:write(child .. "\n"); f:close() end
                Perf.note = "child " .. shortName(child)
                local started = os.clock()
                pcall(LoadAsset, (child:gsub("_C$", "")))
                Gate.note(child, started)
                os.remove(LoadingNowFile)
                if classReady(child) and keepClassAlive(child) then
                    ClassCache[child] = StaticFindObject(child)
                    ChildLoaded[child] = parent
                    log("Loaded child creature " .. shortName(child) .. " and kept it loaded")
                else
                    log("Child creature " .. shortName(child) .. " didn't load; skipping it this session")
                end
                return false              -- one per round
            end
        end
    end
    return false
end)

-- Once a minute: are the kept children and parents all still in memory?
-- (If one ever goes missing, the log says so; that would mean the fix
-- isn't holding and children should be switched off.)
LoopInGameThreadWithDelay(60000, function()
    local n, missing = 0, {}
    for child, parent in pairs(ChildLoaded) do
        n = n + 1
        if not valid(StaticFindObject(child)) then missing[#missing + 1] = shortName(child) end
        if not valid(StaticFindObject(parent)) then missing[#missing + 1] = shortName(parent) end
    end
    if n > 0 then
        log(("Keep-alive check: %d children kept, %d objects on the list, missing: %s")
            :format(n, KeepAlive.count, #missing == 0 and "none" or table.concat(missing, ", ")))
    end
    return false
end)

-- Remote trigger: when a file named dump_request.txt appears in the mod's
-- folder, the mod deletes it and runs the same dump (checked every 2 s).
local DumpRequestFile = ModDir .. "dump_request.txt"
LoopInGameThreadWithDelay(2000, function()
    local f = io.open(DumpRequestFile, "r")
    if f then
        local raw = (f:read("*a") or ""):gsub("^%s+", ""):gsub("%s+$", "")
        local content = raw:gsub("%s+", "")
        f:close()
        os.remove(DumpRequestFile)
        -- the file may name a creature type to dump (e.g. BP_Hawk), anywhere
        if content == "ui2" then
            local okU, errU = pcall(uiFinder2)
            if not okU then log("UI finder error: " .. tostring(errU)) end
            return false
        end
        -- test: "notify:<function>:<text>" -> the player's notification component
        local nfFunc, nfText = raw:match("^notify:([%w_]+):(.+)$")
        if nfFunc then
            local okN, errN = pcall(function()
                local pc = FindFirstOf("PlayerController")
                local comp = pc.NotificationComponent
                if nfFunc:find("Text", 1, true) then comp[nfFunc](comp, FText(nfText))
                else comp[nfFunc](comp, nfText) end
            end)
            log(("Notify test %s: %s"):format(nfFunc, okN and "sent" or ("error " .. tostring(errN))))
            return false
        end
        if content == "ui" then
            local okU, errU = pcall(uiFinder)
            if not okU then log("UI finder error: " .. tostring(errU)) end
            return false
        end
        if raw:sub(1, 4) == "say:" then
            screenMessage(raw:sub(5))
            return false
        end
        local only = (content ~= "" and content ~= "dump") and content or nil
        log("Dump requested by file" .. (only and (" for " .. only) or ""))
        local ok, err = pcall(dumpNearest, only)
        if not ok then log("Dump error: " .. tostring(err)) end
    end
    return false
end)

RegisterKeyBind(Key.T, mods, function()
    log(("%s | colors %s | %d creatures, %d items in pool | grace %s"):format(
        Enabled and "ON" or "OFF", ColorsOn and "ON" or "OFF", #CreaturePool.list, #ItemPool.list,
        inGrace() and "active" or "over"))
end)

-- Ctrl+Shift+N: test the on-screen message. Each press alternates between
-- the game's two banner functions (text / string), labelled on screen.
local NotifyTestN = 0
RegisterKeyBind(Key.N, mods, function()
    local run = function()
        NotifyTestN = NotifyTestN + 1
        local func = (NotifyTestN % 2 == 1) and "Notify_GenericString" or "Notify_GenericText"
        local text = (Config.ItemWipeWarning or "Item drops will be deleted in 1 minute")
        local ok, err = pcall(function()
            local pc = FindFirstOf("PlayerController")
            local comp = pc.NotificationComponent
            if func:find("Text", 1, true) then comp[func](comp, FText(text)) else comp[func](comp, text) end
        end)
        log(("Notification test %d (%s): %s"):format(NotifyTestN, func, ok and "sent" or ("error " .. tostring(err))))
    end
    if ExecuteInGameThread then ExecuteInGameThread(run) else run() end
end)

log(("Loaded: %d creatures, %d items in pool. Ctrl+Shift+R toggle, F8 colors, Ctrl+Shift+T stats, Ctrl+Shift+N test message.")
    :format(#CreaturePool.list, #ItemPool.list))

-- ---- performance report (see Perf at the top) ----
do
    local lastTick, lastReport = os.clock(), os.clock()
    local rawLoop = LoopInGameThreadWithDelay
    rawLoop(100, function()
        if Config.PerfLog == false then return false end
        local t = os.clock()
        local gap = t - lastTick
        lastTick = t
        if gap > (Config.PerfHitchSeconds or 0.25) then
            Perf.hitches = Perf.hitches + 1
            if gap > Perf.worstHitch then Perf.worstHitch = gap end
        end
        if t - lastReport >= 15 then
            local total, parts = 0, {}
            for name, c in pairs(Perf.cost) do
                total = total + c
                if c >= 0.002 then parts[#parts + 1] = { name = name, c = c } end
            end
            table.sort(parts, function(a, b) return a.c > b.c end)
            local txt = {}
            for i, p in ipairs(parts) do
                if i > 5 then break end
                txt[#txt + 1] = ("%s %d ms/%dx"):format(p.name, math.floor(p.c * 1000 + 0.5), Perf.calls[p.name] or 0)
            end
            log(("Perf %ds: mod used %d ms [%s]; slowest step %d ms: %s; game freezes >%d ms: %d (worst %d ms); Lua memory %d KB")
                :format(math.floor(t - lastReport + 0.5), math.floor(total * 1000 + 0.5), table.concat(txt, ", "),
                    math.floor(Perf.worst * 1000 + 0.5), Perf.worstWhat ~= "" and Perf.worstWhat or "-",
                    math.floor((Config.PerfHitchSeconds or 0.25) * 1000), Perf.hitches, math.floor(Perf.worstHitch * 1000 + 0.5),
                    math.floor(collectgarbage("count"))))
            Perf.cost, Perf.calls, Perf.worst, Perf.worstWhat = {}, {}, 0, ""
            Perf.hitches, Perf.worstHitch = 0, 0
            lastReport = t
        end
        return false
    end)
end
