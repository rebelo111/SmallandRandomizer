SMALLAND RANDOMIZER  v1.0
=========================
A UE4SS Lua mod for Smalland: Survive the Wilds.

- Every wild creature that spawns becomes a random creature.
- Items that drop from harvesting become random items.
- Random colors on every creature (off by default; F8 or RandomizeColors).
- 50% more creature spawns.

REQUIREMENTS
- UE4SS (v3 or newer) installed for Smalland.

INSTALL
1. Install UE4SS in the folder that holds the game's .exe:
   ...\SMALLAND\SMALLAND\Binaries\Win64
2. Copy the "SmallandRandomizer" folder into the UE4SS Mods folder:
   ...\Binaries\Win64\ue4ss\Mods\   (older UE4SS: ...\Binaries\Win64\Mods\)
3. Make sure the folder contains enabled.txt (it does by default), or add
   this line to Mods\mods.txt:   SmallandRandomizer : 1
4. Back up your saves before playing:
   %LOCALAPPDATA%\SMALLAND\Saved\SaveGames

HOTKEYS
Ctrl+Shift+R  turn the mod on/off
Ctrl+Shift+T  show status in the UE4SS log
F8            random creature colors on/off (off by default)
Ctrl+Shift+D  log details of the nearest wild creature (for bug reports)
Ctrl+Shift+N  show a test on-screen message

CREATURES
- Every wild creature is swapped for a random one. Picks are dealt from a
  shuffled deck: every type comes up once before any comes up twice, and the
  same creature never comes up twice within 8 swaps. About a minute after you
  load a world, every creature type in the pool can turn up anywhere.
- Bosses are never swapped or recolored: Spider Mom, Wasp Queen, WyrdWeaver
  and its albino scorpion, Ancient Frog, Rhino Beetle, Albino Spider, King
  Stag Beetle, Albino Whip Spider, Spider Boss, Goshawk, adult
  Rufous-bellied Tit.

OPTIONAL FEATURES (OFF BY DEFAULT)
Turn one on by setting it to true in Scripts\config.lua, then restart:
  RandomizeColors = true   every creature gets random colors (F8 in game
                           also turns colors on/off)
  BossesInMix = true       bosses can come out of swaps: every boss spawns
                           at a 0.2% chance (change with BossChance)

- Your pets (tamed, ridden or stabled creatures) are never touched.
- Tutorial ants stay ants but get random colors.
- Story companions and ghosts are left alone.
- Creatures are placed so they don't end up inside cliffs, trees or walls.
  Creatures stuck in the hole they spawned from are moved about 4 m out.
- "Variant" creatures (ants, dragonflies, nocturnal grasshopper, green toad,
  white/albino/hoarder mice) are built on another creature. The mod keeps
  them and the creature they're built on in memory (the engine's own
  keep-loaded list) so the game can't crash on them later, and loads them a
  few minutes in.
- Start-up: creature types load one at a time, at most one every 3 seconds
  (PreloadSpacingSeconds), so loading in stays smooth. Every creature can
  appear after about 5 minutes.
- Loaded creature types are kept in memory (KeepLoadedCreatures). No effect
  on frame rate; uses some extra RAM. Set it to false on low-RAM PCs.

ITEMS
- Only harvest drops change: an item is swapped when it appears right where
  a resource (sprout, twig, sorrel, stone, flint, scrap metal...) was just
  harvested. Items you drop from your inventory never change.
- Armor, weapons, tools and schematics are 75% less likely than other items.

ITEM WIPE
- Every 10 minutes, loose item drops on the floor are deleted. One minute
  before, the game shows "Item drops will be deleted in 1 minute".
- Only items that dropped during play (harvest drops, items you drop, loot).
  Never: items lying in the world from the start, items you hold or wear,
  deployables, and quest-type items (coins, seals, jewels, tomes, recipes,
  eggs, summoning pebbles, keys).
- ItemWipe, ItemWipeMinutes, ItemWipeWarning, ItemWipeNever in config.lua.

COLORS
- Every color slot on a creature gets its own random color, from 12 color
  families with equal odds (red, orange, yellow, lime, green, teal, cyan,
  blue, indigo, purple, magenta, pink). A creature's colors never match:
  each comes from a different, non-neighbouring family. Its main color also
  differs from the last few creatures'.
- Colors are written into the creature's own color record, so a creature
  you tame keeps its colors.

CRASH SAFETY
If the game ever crashes while the mod is loading a creature type, that type
is written to never_load.txt on the next start and is never loaded again.
Delete never_load.txt to give those types another try.

SETTINGS
Everything is in Scripts\config.lua (spawn rate, item weights, bosses, rare
creatures, colors...). Each setting has a comment explaining it.

FILES THE MOD CREATES (safe to delete)
never_load.txt, child_creatures.txt, discovered_creatures.txt,
discovered_items.txt, loading_now.txt

MULTIPLAYER
Install on the host or dedicated server. Untested with other players.

BUG REPORTS
Please include ue4ss\UE4SS.log from the session (lines start with
[SmallandRandomizer]).
