# Changelog

## 1.1

- The Goshawk and the adult Rufous-bellied Tit are listed as bosses, so they're never swapped.
- New `BossesInMix` setting (default **false**): bosses, including the Goshawk and the adult Rufous-bellied Tit, no longer come out of swaps unless this is set to `true`. When it's on, those two appear at their rare chance (0.2% each) and the other bosses at normal odds. This replaces `AllowBossesInPool`, which still works.
- New `RandomizeBossColors` setting (default **false**): bosses get random colors only when this is `true`. Bosses are never swapped either way.
- The README explains how to turn both on in `config.lua`.

## 1.0 — first release

Everything below is new compared with the initial commit (README and license only).

### Creatures
- Every wild creature is swapped for a random one, about 70 creature types in all. This includes creatures found in the game files that weren't in the original list: salamanders, cicada, lizard, snail, the mouse variants, tarantulas, wasp tarantula, whip spider, crystal moth, crystal jumping spiders, the rufous chick, all six ants and the wild blue tit.
- Picks come from a shuffled deck: every type comes up once before any comes up twice, the same creature never comes up twice within 8 swaps, and all types come up equally often.
- 50% extra creature spawns.
- Bosses are never swapped and never picked: Spider Mom, Wasp Queen, WyrdWeaver and its Albino Scorpion, Ancient Frog, Rhino Beetle, Albino Spider, King Stag Beetle, Albino Whip Spider and Spider Boss.
- Rare spawns at 0.2% each: the Goshawk and the adult Rufous-bellied Tit. Both are bosses, so they're never swapped themselves.
- Pets are never touched. This covers tamed, ridden and stabled creatures, including ones the game marks as pets a moment after they appear.
- Tutorial ants keep their form but get random colors. Story companions, ghosts and NPCs are left alone.
- New creatures spawn where they fit, so they don't end up inside cliffs, trees or walls. A creature stuck in its spawn hole is moved about 4 m out.

### Items
- Only harvest drops are randomized: items that appear right where a resource node was harvested. Items you drop never change.
- Armor, weapons, tools and schematics are 75% less likely.
- Item wipe: every 10 minutes, loose drops are deleted, with the game's own on-screen notification one minute before ("Item drops will be deleted in 1 minute"). Items lying in the world from the start, held or worn items, deployables and quest-type items are never deleted.

### Colors
- Every color setting on a creature gets its own random color, from 12 color families with equal odds (pink included).
- A creature's colors never match: each comes from a different, non-neighbouring family, and a creature's main color differs from the last 3 creatures'.
- Colors are stored on the creature itself, so a tamed creature keeps them. F8 turns colors on and off.
- Fur, skin, feathers, glow-only bugs and bird bodies can all be recolored.

### Stability (crash fixes)
- "Child" creatures (ants, dragonflies, the nocturnal grasshopper, mouse variants, the green toad) crashed the game minutes after loading ("Could not find SuperStruct"). The game's memory cleanup was deleting their parent creature. The mod now keeps each child and its parents on the engine's keep-loaded list, and waits one full cleanup cycle before loading a child.
- The mod learns what each child is built on while the game runs (`child_parents.txt`), so new children are handled the same way.
- Creature types the mod loads are kept in memory, animation included. This also fixed the toad animation crash.
- Crash guard: a type that crashes while loading or first spawning is blocked from then on (`never_load.txt`).
- The mod remembers deleted creatures for 30 seconds, so a delayed swap never touches one.
- Swaps are capped at 8 per second, which keeps high in-game spawn settings from flooding the game.

### Performance (lag fixes)
- Entering a new area no longer lags. A debug check compared every new object with every resource node; it's now off, and resource nodes sit in a 10 m grid.
- Choosing a creature no longer stalls. Asking the game "is this type loaded?" is slow when it isn't, and a swap could ask about 1,000 times. "Not loaded" answers are now remembered for 60 seconds, leaving about 1 lookup per swap.
- The once-a-minute check that learns child creatures only looks at types known to be loaded, which removes a 2.5-second freeze every minute or so.
- Load gate: at most one creature or item type is loaded every 8 seconds, never while an area streams in, and swaps never wait on a load.
- Time budgets: each frame spends at most 40 ms on swaps, and each swap at most 0.3 s looking for a spot.
- World loading is faster: the mod's busy-area tracker works in constant time.
- Lua memory cleanup runs in generational mode, which avoids a periodic freeze.
- An optional performance log (`PerfLog`) shows the mod's cost and any game freezes every 15 seconds.

### Tools
- Ctrl+Shift+D logs the nearest wild creature (class, parents, materials and nearby objects) for bug reports.
- Ctrl+Shift+N shows a test on-screen message.
