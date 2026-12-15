-- ============================================================
--  Smalland Randomizer - settings
--  Edit, save, then restart the game.
-- ============================================================
return {
    RandomizeCreatures = true,
    RandomizeItems     = true,

    -- 0.0 - 1.0 : chance that a given spawn / drop gets randomized
    CreatureChance = 1.0,
    ItemChance     = 1.0,

    -- For this many seconds after a world loads the mod waits; then every
    -- wild creature already standing around is randomized too. Your tamed
    -- companions are never touched, and items already in the world stay.
    LoadGraceSeconds = 25,

    ----------------------------------------------------------------
    -- CREATURES  (pool: Scripts/pools.lua, 51 creatures)
    ----------------------------------------------------------------
    -- BOSSES are never swapped into something else. Two switches, both OFF
    -- by default; set them to true to turn them on:
    --   BossesInMix = true          bosses can come out of swaps. The goshawk
    --                               and adult rufous then appear at their rare
    --                               chance (RareCreatures), other bosses at
    --                               normal odds.
    --   RandomizeBossColors = true  bosses get random colors too.
    BossesInMix = false,
    RandomizeBossColors = false,
    Bosses = {
        "BP_SpiderMom", "BP_WaspQueen", "BP_WyrdWeaver",
        "BP_Albino_Scorpion_Comp_Wyrdweaver", "BP_FrogAncient",
        "BP_RhinoBeetle", "BP_SpiderAlbino",
        "BP_KingStagBeetle",                  -- boss
        "BP_Hawk",                            -- goshawk (boss)
        "/BP_RufousBelliedTit.BP_RufousBelliedTit_C", -- adult rufous-bellied tit (boss; the chick is NOT a boss)
        "BP_WhipSpiderBoss", "BP_SpiderBoss", -- named as bosses in the game files
    },

    -- Creatures whose class path contains any of these are never replaced
    -- and never rolled. Bosses are always protected from being replaced,
    -- so story fights still happen.
    CreatureExclude = {
        "ForgottenCompanion",   -- story companions
        "/Ghost/",              -- ghost characters
        "BP_Roadsman_Companion", "BP_Rider_",
    },

    -- Rare creatures: the chance (0.0025 = 0.25%) that a random pick is this
    -- creature. Every other creature shares the rest evenly. The two below are
    -- bosses, so they only appear when BossesInMix = true.
    -- Keys are part of the class path.
    -- No streaks: the same creature can't come up again within this many
    -- swaps, and every type comes up once before any type comes up twice.
    NoRepeatWithin = 8,
    RareCreatures = {
        ["/BP_Hawk.BP_Hawk_C"] = 0.002,                          -- goshawk: 0.20% of swaps
        ["/BP_RufousBelliedTit.BP_RufousBelliedTit_C"] = 0.002,  -- adult rufous-bellied tit: 0.20% (very powerful)
    },

    -- Optional: give every new creature three random colors.
    -- F8 turns it on/off while playing.
    -- Creatures have three color areas. On the creature's materials they are
    -- called MaskedColor_Red / _Green / _Blue (jumping spiders use FurColor);
    -- in the save file they are MC_R / MC_G / MC_B. Creatures whose materials
    -- only have a glow color (spiderlings, butterflies, black hornets,
    -- dragonflies...) keep their normal colors.
    RandomizeColors = true,
    -- Every color setting on every part of a creature (body, fur, hair,
    -- skin, eyes, wings, glow) gets its own independent random color.
    -- false = keep the glow color normal.
    RandomizeGlowColor = true,
    -- How strong the random colors are: 0.0 = any color (can come out dull
    -- or close to normal), 1.0 = always fully saturated and bright.
    -- Colors come from 12 families with equal odds (red, orange, yellow,
    -- lime, green, teal, cyan, blue, indigo, purple, magenta, pink), so every
    -- color shows up equally often. No matching colors: each color on a
    -- creature is a different family, and its first ColorSpreadColors colors
    -- aren't even neighbouring families. A creature's main family also
    -- differs from the last ColorRecentCreatures creatures'.
    ColorSpreadColors = 4,
    ColorRecentCreatures = 3,
    ColorVividness = 0.75,
    -- EXPERIMENTAL: blue tits have their colors painted into their textures,
    -- with no color settings. These swap their body / feather material for
    -- the bugs' coloring material, using the bird's own picture as the color
    -- mask, so its blue/yellow/white parts get random colors. Turn one off if
    -- it looks wrong (feathers may show as solid squares).
    -- Moths and butterflies use the bug material but without its color
    -- areas; this gives them the coloring version, with their own textures.
    SwapGlowOnlyMaterial    = true,
    -- Creatures whose color mask is only the shared default (damselflies)
    -- use their own picture as the mask instead.
    FixPlaceholderMasks     = true,
    -- Rainbow shimmer (damselfly wings) hides colors. 0.0 = none,
    -- 1.0 = full (the game's value). nil = leave it.
    RainbowBlend            = 0.2,
    SwapBirdBodyMaterial    = true,
    -- Real color masks in the game files (found with FModel) used for the
    -- swapped materials instead of the creature's own picture.
    -- Key = part of the material's name, value = texture object path.
    ColorMaskTextures = {
        ["M_Bird_Body_Inst1"] = "/Game/Pawns/Animals/Bird/Textures/T_M_Bird_Body_Inst1_RGB_Mask.T_M_Bird_Body_Inst1_RGB_Mask",
        ["Bird_Feather_5"]    = "/Game/Pawns/Animals/Bird/Textures/RufousBelliedTit/T_MI_Bird_Feather_5_RGB_Mask.T_MI_Bird_Feather_5_RGB_Mask",
    },
    SwapBirdFeatherMaterial = true,
    -- false = keep fur and hair colors normal.
    RandomizeFurColor = true,
    -- Color settings to always leave alone (parts of their names), e.g.
    -- { "Colour" } for eye colors. Empty = randomize everything.
    KeepColorSettings = {},
    -- How solid the fur layer is, 0.0-1.0 (the game's blue tit uses 0.1,
    -- almost see-through). Higher = the fur color covers more of the body.
    -- Set to nil to keep each creature's own value.
    FurOpacity = 0.7,
    ColorSlots = {
        { save = "MC_R", material = { "MaskedColor_Red", "FurColor" } },
        { save = "MC_G", material = { "MaskedColor_Green" } },
        { save = "MC_B", material = { "MaskedColor_Blue" } },
    },

    -- Chance that each natural creature spawn brings one extra random
    -- creature with it (spawned 2-5 m away). 0.005 = 0.5% (about 1 extra
    -- per 200 spawns). 0.5 = 50% more creatures, 1.0 = double.
    ExtraCreatureChance = 0.5,

    -- Creatures that are never swapped (so story/tutorial scripting keeps
    -- working) but still get random colors.
    ColorOnlyCreatures = {
        "_Tutorial",          -- tutorial ants from the starter hive
    },

    -- Let the mod load creature/item types the game hasn't loaded nearby,
    -- so every creature can show up anywhere (more variety). false = only
    -- use types already around you.
    LoadUnloadedCreatures = true,
    LoadUnloadedItems     = true,
    -- Types that are never loaded by the mod (crashed the game once).
    -- Any type that crashes the game while loading is added automatically
    -- to never_load.txt in the mod folder.
    -- CRASH FIX: the toad family (BP_Toad, BP_Toad_Green, BP_SmallToad1) all
    -- use the toad animation, which is compiled into the game. When the mod
    -- loads one of them itself and spawns it, that animation crashes the game
    -- (EXCEPTION_ACCESS_VIOLATION reading 0x38 in ABP_Toad during
    -- BeginDeferredActorSpawnFromClass). Toads are still used whenever the
    -- game has spawned toads itself.
    -- (Toads were blocked here; they're enabled again now that every
    -- creature the mod loads is kept in memory, animation included. If a
    -- toad still crashes, the crash guard blocks it on the next start.)
    NeverLoad = {},

    -- Creatures built on top of another creature ("children") are never
    -- force-loaded by the mod: that crashed the game twice ("Could not find
    -- SuperStruct BP_Damselfly_C / BP_Grasshopper_C"). They still appear when
    -- the game loads them itself. Children are recognized by these parts of
    -- their names, and also learned automatically (child_creatures.txt).
    ChildTypePatterns = { "Crystallized", "Dragonfly1" },
    -- Confirmed from the game files (FModel): each of these is built on
    -- another creature (dragonflies on the damselfly, mouse variants on the
    -- mouse, green toad on the toad...). They're used only when the game has
    -- loaded them itself.
    -- Careful loading of child creatures (see main.lua). Only children whose
    -- parent is confirmed from the game files are listed here.
    -- Children (ants, dragonflies, mouse variants...) are loaded by the mod
    -- only with the keep-alive fix: the child and its parents go on the
    -- engine's keep-loaded list so the game's memory cleanup can't delete the
    -- parent (that deletion caused "Could not find SuperStruct ..." crashes).
    -- Keep every creature type the mod loads in memory (blueprint, default
    -- copy, animation). Prevents crashes when the game later reuses them;
    -- costs some RAM (no effect on frame rate). Set false on low-RAM PCs;
    -- toads may crash again then. Children are always kept (they need it).
    -- Start-up preload: at most one real load (a short freeze) every this many
    -- seconds, so loading in isn't stuttery. Higher = smoother, but it takes
    -- longer until every creature can appear.
    PreloadSpacingSeconds = 3,
    -- Load gate: loading a creature/item type from disk freezes the game for a
    -- moment. At most one load every LoadGapSeconds, never within
    -- LoadQuietSeconds of an area streaming in. Swaps never wait for a load
    -- (they use what's already loaded). Higher = smoother, slower variety.
    LoadGapSeconds = 8,
    -- Frame budget: the mod spends at most TickBudgetSeconds per frame on
    -- swaps (the rest wait), and at most SwapTimeBudget looking for a spot
    -- where a new creature fits. Swaps slower than SlowSwapLogSeconds are
    -- logged with what took the time.
    TickBudgetSeconds = 0.04,
    SwapTimeBudget = 0.3,
    SlowSwapLogSeconds = 0.25,
    LoadQuietSeconds = 8,
    -- Item wipe: every ItemWipeMinutes, loose item drops on the floor are
    -- deleted, with a warning on screen ItemWipeWarnSeconds before. Only
    -- items that dropped during play; never items lying in the world from
    -- the start, held/worn items, deployables, or ItemWipeNever items.
    ItemWipe = true,
    ItemWipeMinutes = 10,
    ItemWipeWarnSeconds = 60,
    ItemWipeWarning = "Item drops will be deleted in 1 minute",
    ItemWipeDoneMessage = nil,      -- e.g. "Item drops have been deleted"
    ItemWipeNever = { "/Other/", "/Orb/", "/IncubatedEggs/", "Coin", "Seal", "Jewel",
                      "Tome", "Recipe", "Summoning", "Egg", "Key" },
    -- On-screen messages use the game's own notification banner (the player's
    -- NotificationComponent). func: "Notify_GenericString" or "Notify_GenericText".
    ScreenMessage = { func = "Notify_GenericString" },
    -- Performance log: every 15 s, how much time the mod used, its slowest
    -- step, and how many game freezes over PerfHitchSeconds there were.
    PerfLog = false,
    PerfHitchSeconds = 0.25,
    KeepLoadedCreatures = true,
    LoadChildCreatures = true,
    ChildParentSettleSeconds = 75,  -- wait after keeping a parent loaded
    ChildQuietSeconds = 5,      -- nothing streaming in for this long first
    ChildLoadGapSeconds = 5,    -- at most one child load per this many seconds
    BusyBurstSize = 8,          -- this many things appearing in 1 s = "busy"
    ChildParents = {
        ["/Game/Pawns/Animals/Dragonfly1/BP_Dragonfly1.BP_Dragonfly1_C"]                         = "/Game/Pawns/Animals/Dragonfly/BP_Damselfly.BP_Damselfly_C",
        ["/Game/Pawns/Animals/DragonflyNocturnal/BP_DragonflyNocturnal.BP_DragonflyNocturnal_C"] = "/Game/Pawns/Animals/Dragonfly/BP_Damselfly.BP_Damselfly_C",
        ["/Game/Pawns/Animals/GrasshopperNocturnal/BP_GrasshopperNocturnal.BP_GrasshopperNocturnal_C"] = "/Game/Pawns/Animals/Grasshopper/BP_Grasshopper.BP_Grasshopper_C",
        ["/Game/Pawns/Animals/Frog/BP_Toad_Green.BP_Toad_Green_C"]                               = "/Game/Pawns/Animals/Frog/BP_Toad.BP_Toad_C",
        ["/Game/Pawns/Animals/Mouse/BP_Mouse_White.BP_Mouse_White_C"]                            = "/Game/Pawns/Animals/Mouse/BP_Mouse.BP_Mouse_C",
        ["/Game/Pawns/Animals/MouseAlbino/BP_MouseAlbino.BP_MouseAlbino_C"]                      = "/Game/Pawns/Animals/Mouse/BP_Mouse.BP_Mouse_C",
        ["/Game/Pawns/Animals/MouseHoarder/BP_MouseHoarder.BP_MouseHoarder_C"]                   = "/Game/Pawns/Animals/Mouse/BP_Mouse.BP_Mouse_C",
        -- ants: built on the shared ant base (confirmed from the game files)
        ["/Game/Pawns/Animals/Ants/AntWarrior_Black/BP_AntWarrior_Black.BP_AntWarrior_Black_C"] = "/Game/Pawns/Animals/Ants/BP_BaseAnt.BP_BaseAnt_C",
        ["/Game/Pawns/Animals/Ants/AntWarrior_Red/BP_AntWarrior_Red.BP_AntWarrior_Red_C"] = "/Game/Pawns/Animals/Ants/BP_BaseAnt.BP_BaseAnt_C",
        ["/Game/Pawns/Animals/Ants/AntWorker_Black/BP_AntWorker_Black.BP_AntWorker_Black_C"] = "/Game/Pawns/Animals/Ants/BP_BaseAnt.BP_BaseAnt_C",
        ["/Game/Pawns/Animals/Ants/AntWorker_Red/BP_AntWorker_Red.BP_AntWorker_Red_C"] = "/Game/Pawns/Animals/Ants/BP_BaseAnt.BP_BaseAnt_C",
        ["/Game/Pawns/Animals/Ants/AntWarrior_Thief/BP_AWT.BP_AWT_C"] = "/Game/Pawns/Animals/Ants/BP_BaseAnt.BP_BaseAnt_C",
        ["/Game/Pawns/Animals/Ants/AntWarrior_Ghost/BP_Ant_Ghost.BP_Ant_Ghost_C"] = "/Game/Pawns/Animals/Ants/BP_BaseAnt.BP_BaseAnt_C",
    },
    -- Confirmed from the game files to be built on a shared template (like
    -- every normal spider), so safe to load even though the name matches a
    -- ChildTypePatterns word.
    SafeToLoad = { "BP_JumpingSpiderCrystallized_Summer", "BP_JumpingSpiderCrystalized_Winter" },
    KnownChildCreatures = {
        "BP_Dragonfly1", "BP_DragonflyNocturnal", "BP_GrasshopperNocturnal",
        "BP_Toad_Green", "BP_Mouse_White", "BP_MouseAlbino", "BP_MouseHoarder",
        "BP_BlueTit_Domesticated", "BP_AntWarrior", "BP_AntWorker", "BP_Ant_Ghost", "BP_AWT",
    },

    -- Creatures from hives (holes, ant hills, nests) spawn inside the hole.
    -- Anything the mod puts there that is still in the hole and not moving
    -- after StuckCheckSeconds is moved StuckTeleportDistance units out (100
    -- units = 1 m) with the game's safe teleport, which never puts it inside
    -- walls or trees. Up to 3 tries.
    StuckCheckSeconds = 5,
    StuckTeleportDistance = 400,

    -- If no random creature fits where an original spawned, remove the
    -- original (true) or keep it (false).
    RemoveIfNoRoom = true,

    -- Seconds between a creature spawning and the mod swapping it. The game
    -- marks a companion as yours a moment after it spawns, and the mod checks
    -- again right before swapping, so keep this at 1 or more.
    -- Rate cap: at most this many creature swaps per second. Matters when the
    -- game's own spawn rate is turned up. Extra spawns are skipped while more
    -- than BusyBacklog swaps are waiting.
    MaxSwapsPerSecond = 8,
    BusyBacklog = 20,
    SwapDelay = 1.5,

    -- Lift replacements a bit so a big creature doesn't clip into the
    -- ground where a small one stood.
    SpawnZOffset = 60,

    ----------------------------------------------------------------
    -- ITEMS  (pool: Scripts/pools.lua, 484 items)
    ----------------------------------------------------------------
    -- Only items that drop from HARVESTING are swapped. Smalland leaves a
    -- resource node (the game's BP_PA_* props: sprouts, twigs, sorrel, mauve
    -- plants, stone, flint, scrap metal, pyrite...) standing after you
    -- harvest it, so a drop counts as a harvest drop when it lands right
    -- beside a node. Harvest drops in testing landed 30-180 units away.
    HarvestRadius = 200,

    -- false: any drop beside a node counts (works in Smalland).
    -- true : the node must also be removed, hidden or have no collision.
    HarvestNeedsNodeGone = false,

    -- This many items appearing in the same second means an area is
    -- loading in (items already lying around), so they are left alone.
    LoadBurstSize = 6,

    -- Leave empty to count every resource node. To limit it to some nodes,
    -- list parts of their class names, e.g. { "Sprout", "Twig", "Flint" }.
    -- (DiscoveryMode logs the node names.)
    HarvestNodeFilter = {},

    -- Item types (folder names under /Game/Items/) to leave out of the pool:
    ItemPoolExclude = {
        -- "/Yuletide/",
        -- "/ArmorSets/",
    },
    -- How likely each kind of item is to come out of a harvest drop.
    -- 1 = normal, 0.25 = 75% less likely, 0 = never. Keys are parts of
    -- the item path (folder names under /Game/Items/).
    ItemWeights = {
        ["/ArmorSets/"]     = 0.25,   -- armor: 75% less often
        ["/Weapons/"]       = 0.25,   -- melee weapons
        ["/RangedWeapons/"] = 0.25,   -- bows and other ranged weapons
        ["/Staffs/"]        = 0.25,   -- staffs
        ["/Tools/"]         = 0.25,   -- tools
        ["/Schematic/"]     = 0.25,   -- schematics
    },

    -- Item types that are never replaced when they appear (arrows in
    -- flight, deployables being placed).
    ItemNeverReplace = { "/Projectiles/", "/Deployable/" },

    ----------------------------------------------------------------
    -- Logs any creature or item class that is not in pools.lua to
    -- UE4SS.log and adds it to the pool (saved in discovered_*.txt).
    -- Detailed logging for building/debugging the mod. OFF: it made entering
    -- new areas lag (it checked every new object against every resource node).
    DiscoveryMode = false,
    -- Add creature/item types met in the world that aren't in the lists yet.
    LearnNewTypes = true,
    -- Diagnostic: log unknown objects that appear next to resource nodes.
    ProbeDrops = false,
}
