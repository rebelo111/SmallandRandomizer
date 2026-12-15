# SmallandRandomizer

A UE4SS mod for **Smalland: Survive the Wilds** that randomizes creatures, item drops from harvesting and creature colors.

## Features

- **Random creatures.** Every wild creature that spawns is swapped for a random one. Picks are dealt from a shuffled deck: every creature type comes up once before any comes up twice, and the same creature never comes up twice within 8 swaps.
- **50% more creatures.** Each swap has a 50% chance to add an extra random creature nearby.
- **Random harvest drops.** Items that drop from harvesting (sprouts, twigs, sorrel, stone, flint, scrap metal, pyrite...) become random items. Items you drop from your inventory never change. Armor, weapons, tools and schematics are 75% less likely than other items.
- **Random colors.** Every color setting on a creature gets its own random color, from 12 color families with equal odds (red, orange, yellow, lime, green, teal, cyan, blue, indigo, purple, magenta, pink). A creature's colors never match, and tamed creatures keep their colors.
- **Item wipe.** Every 10 minutes, loose item drops on the floor are deleted, with the game's own on-screen warning one minute before: "Item drops will be deleted in 1 minute".
- **Safe.** Pets (tamed, ridden or stabled) are never touched. Bosses are never swapped, and by default they don't come out of swaps or get random colors (both can be turned on in `config.lua`). Creatures don't spawn inside cliffs, trees or walls, and creatures stuck in their spawn hole are moved out.

## Install

1. Install [UE4SS](https://github.com/UE4SS-RE/RE-UE4SS) for Smalland, in the folder that holds the game's .exe: `...\SMALLAND\SMALLAND\Binaries\Win64`
2. Copy the `SmallandRandomizer` folder from this repo into the UE4SS Mods folder: `...\Binaries\Win64\ue4ss\Mods\` (older UE4SS: `...\Binaries\Win64\Mods\`)
3. The folder already contains `enabled.txt`, so the mod is on. Alternatively, add `SmallandRandomizer : 1` to `Mods\mods.txt`.
4. Back up your saves first: `%LOCALAPPDATA%\SMALLAND\Saved\SaveGames`

## Hotkeys

| Keys | What it does |
| --- | --- |
| Ctrl+Shift+R | Turn the mod on/off |
| Ctrl+Shift+T | Show status in the UE4SS log |
| F8 | Random creature colors on/off |
| Ctrl+Shift+D | Log details of the nearest wild creature (for bug reports) |
| Ctrl+Shift+N | Show a test on-screen message |

## Bosses

Bosses are never swapped into something else. Two options for them are **off by default**:

| Setting in `SmallandRandomizer/Scripts/config.lua` | When set to `true` |
| --- | --- |
| `BossesInMix = false` | Bosses can come out of swaps. The Goshawk and the adult Rufous-bellied Tit appear at their rare chance (0.2% each, see `RareCreatures`), and the other bosses at normal odds. |
| `RandomizeBossColors = false` | Bosses get random colors too (they're still never swapped). |

To turn one on, open `config.lua`, change `false` to `true`, and restart the game.

Bosses: Spider Mom, Wasp Queen, WyrdWeaver and its Albino Scorpion, Ancient Frog, Rhino Beetle, Albino Spider, King Stag Beetle, Albino Whip Spider, Spider Boss, Goshawk, adult Rufous-bellied Tit (the chick is not a boss).

## Settings

Everything is in `SmallandRandomizer/Scripts/config.lua`, and each setting has a comment explaining it. Some useful ones:

- `ExtraCreatureChance`: extra spawns (0.5 = 50% more)
- `NoRepeatWithin`: how many swaps before the same creature can come up again
- `ItemWeights`: how likely each kind of item is
- `ItemWipe`, `ItemWipeMinutes`, `ItemWipeNever`: the item wipe
- `LoadGapSeconds`: how often the mod may load a new creature or item type. Each load is a short freeze, so a higher value is smoother but adds variety more slowly.
- `KeepLoadedCreatures`: keep loaded creature types in memory. This prevents crashes but uses some extra RAM. Set it to false on low-RAM PCs.
- `PerfLog`: log the mod's performance every 15 seconds (for finding lag)

## How it stays stable

- **Child creatures** are creatures built on another creature, such as ants, dragonflies and mouse variants. The mod keeps them and their parent creature on the engine's own keep-loaded list, so the game's memory cleanup can't delete the parent and crash the game later.
- **Loading** a creature or item type freezes the game for a moment. The mod loads at most one every 8 seconds, never while an area is streaming in, and swaps never wait on a load.
- **Crash guard.** If the game ever crashes while the mod is loading or first spawning a creature type, that type is written to `never_load.txt` on the next start and never loaded again.

## Files the mod creates (safe to delete)

`never_load.txt`, `child_creatures.txt`, `child_parents.txt`, `discovered_creatures.txt`, `discovered_items.txt`, `loading_now.txt`

## Bug reports

Please include `ue4ss\UE4SS.log` from the session. The mod's lines start with `[SmallandRandomizer]`.

## Credits

- [UE4SS](https://github.com/UE4SS-RE/RE-UE4SS)
- Creature and item lists from [Clover](https://github.com/rebelo111/Clover)

See [CHANGELOG.md](CHANGELOG.md) for the full list of changes.
