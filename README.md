# SmallandRandomizer

A UE4SS mod for **Smalland: Survive the Wilds** that randomizes creatures, item drops from harvesting and creature colors.

## What's new

### 1.1
- **Random colors are off by default.** Set `RandomizeColors = true` in `config.lua` (or press F8 in game) to turn them on.
- **Bosses stay out of the mix by default.** The Goshawk and the adult Rufous-bellied Tit are now bosses too. Set `BossesInMix = true` and every boss can come out of a swap at a rare 0.2% chance (`BossChance`).
- **Bosses are never recolored or swapped.**

### 1.0
- First release: random creatures (about 70 types, even odds, no repeats within 8 swaps), random harvest drops, random colors, a 10-minute item wipe with an on-screen warning, crash fixes for child creatures, and lag fixes.

Full details are in [CHANGELOG.md](CHANGELOG.md).

## Features

- **Random creatures.** Every wild creature that spawns is swapped for a random one. Picks are dealt from a shuffled deck: every creature type comes up once before any comes up twice, and the same creature never comes up twice within 8 swaps.
- **50% more creatures.** Each swap has a 50% chance to add an extra random creature nearby.
- **Random harvest drops.** Items that drop from harvesting (sprouts, twigs, sorrel, stone, flint, scrap metal, pyrite...) become random items. Items you drop from your inventory never change. Armor, weapons, tools and schematics are 75% less likely than other items.
- **Random colors (off by default).** Set `RandomizeColors = true` in `config.lua` (or press F8 in game) and every color setting on a creature (fur, skin, feathers, glow) gets its own random color, from 12 color families with equal odds (red, orange, yellow, lime, green, teal, cyan, blue, indigo, purple, magenta, pink). A creature's colors never match, and tamed creatures keep their colors.
- **Item wipe.** Every 10 minutes, loose item drops on the floor are deleted, with the game's own on-screen warning one minute before: "Item drops will be deleted in 1 minute".
- **Safe.** Pets (tamed, ridden or stabled) are never touched. Bosses are never swapped or recolored, and by default they don't come out of swaps either (that can be turned on in `config.lua`). Creatures don't spawn inside cliffs, trees or walls, and creatures stuck in their spawn hole are moved out.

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
| F8 | Random creature colors on/off (off by default) |
| Ctrl+Shift+D | Log details of the nearest wild creature (for bug reports) |
| Ctrl+Shift+N | Show a test on-screen message |

## Optional features (off by default)

These are **off** unless you set them to `true` in `SmallandRandomizer/Scripts/config.lua`. Open the file, change `false` to `true`, and restart the game.

| Setting | When set to `true` |
| --- | --- |
| `RandomizeColors = false` | Every creature gets random colors (fur, skin, feathers, glow). F8 also turns colors on/off in game. |
| `BossesInMix = false` | Bosses can come out of swaps, each at a rare 0.2% chance (the same as the Goshawk; change it with `BossChance`). |

## Bosses

Bosses are never swapped into something else and keep their own colors: Spider Mom, Wasp Queen, WyrdWeaver and its Albino Scorpion, Ancient Frog, Rhino Beetle, Albino Spider, King Stag Beetle, Albino Whip Spider, Spider Boss, Goshawk, adult Rufous-bellied Tit (the chick is not a boss). With `BossesInMix = true`, each one can come out of a swap at 0.2%.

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
