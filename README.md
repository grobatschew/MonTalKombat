# MonTalKombat (WoW 1.12)

A small combat log in the style of EavesDrop, without its libraries.
What happens to you is on the left, what you deal is on the right, newest at the bottom.

By Xermon of KronosV. Made with Claude, Anthropic's AI assistant.
Created and tested on the KronosV realm with the 1.12 client.

- **Left (Incoming)**: damage you take (red, `-123`), heals on you (green, `+123`; `/mtk healsin` toggles), misses against you.
- **Right (Dealt)**: your damage (gold), your heals on others (green; `/mtk healsout` toggles), your misses, and your pet's damage (blue).
- Every line reads `source > spell > target > damage` (`You > Arcane Shot > Boar > 310`,
  `Defias Mage > Fireball > You > -150`). Melee shows as `Melee`, falling and lava as `Environment`.
  `*123*` is a crit; brackets after the amount (resisted, absorbed, crushing, glancing) are kept.
- Right after the timestamp comes a fixed damage/amount column (coloured, `-` for incoming, `+` for heals, `*crit*`), then the `source > spell > target` text (notes such as resists follow the target).
- Timestamps are a fixed column on the far left of every row. Incoming events are left-aligned and dealt
  events right-aligned in the space to the right of it.
- **Spell display** (options window or `/mtk spell both|name|icon`): icon + spell name, spell name only, or
  icon only (a line with no icon, such as melee, shows the name instead). The icon sits at the start of an
  incoming line and at the right edge of a dealt one.
- **Target name** (`/mtk target`): turns the target column on or off, e.g. `You > Arcane Shot > 310`.
- **Target raid mark** (`/mtk mark`): the raid mark on your current target, drawn next to the spell icon. It only
  appears on lines that involve that target (your cast at it, hits on it, hits from it), and is the mark it had
  when the line was logged.
- Spell damage is coloured by school (fire orange, frost blue ...); `/mtk school` turns that off.
- Your casts: `You > Aimed Shot > Wolf > Casting` when a cast with a cast time or channel begins, and
  `... > Aborted` when it is interrupted, cancelled or you move (a channel stopped early counts too).
  Instant spells are not logged as casts. `/mtk casts` turns this off.
- Combat start, combat end and your death are full-width coloured bands (red, green, dark red) with white text.
- Buff gains: `You > Rapid Fire > You > Gained` (left side) for Rapid Fire, Furious Howl, Quick Shots, Berserking and
  Combat Squawk / Battle Squawk. The list is `TRACKED_BUFFS` at the top of `Core.lua`; `/mtk buffs` turns it off.
  Based on the "You gain X." message, so it only sees gains the game reports in your combat log.


## Comparison window, stored fights and replay (merged in from MonTalKombat2)
A second window next to the log. Open it with the **Compare** button in the panel under the log window, `/mtk compare`,
or the options. The data is collected whether or not the window is open, so auto-store and fights always work.
When the log window is narrower than the panel's buttons need, the buttons wrap onto two or more lines and the panel grows taller. Optional (off by default): the comparison options have a checkbox that prints in the chat who in your group takes part in sync, about 25 s (45 s in a raid) after sync is turned on and then every 5 minutes (`/mtk compare sync announce` toggles it).

The panel under the log window has the toggles **Auto-store** (on = every combat segment is stored when it ends; off = only boss
fights, if that option is on), **Sync** (share fight summaries with the group) and **Clip** (shows or hides Auto Shot delays from MonClip
in the log; same as `/mtk clips`), green = on, red = off. Then the buttons **Store** (keep the current fight now), **Fights** (the list)
and **Compare** (show or hide the comparison window).

### Who is tracked
You, plus every party or raid member of your class (re-checked whenever the group changes). Tracking other players is an option (*Track other players of your class*, on by default; `/mtk compare track`); with it off only you are tracked.
It only knows what the game reports to you in the combat log, so people far away or outside the
range of your "combat log range" setting may be missing. Other players' cast starts are not visible
to the game, so only landed hits, crits, misses, heals and damage-over-time ticks are compared.

### Two views (tabs at the top left)
- **Timeline**: one column per player, one line per action in time order, with the timestamp in a
  shared column on the left: `12:34:56 | Aimed Shot 310 |  | Multi-Shot *140*`. Crits have asterisks, heals are green with `+`.
- **Summary**: one line per spell, one column per player: total damage or healing, number of hits,
  average hit and crit rate (the right-hand parts are dropped when the columns are narrow). The top lines are total damage,
  DPS and total healing. The best value in each line is green when two or more players have data.

Click a name above a column to hide that player; **Show hidden** in the options (or `/mtk compare show`) brings them back.
By default up to 4 players are shown (2-5 in the options).

### Fights: store, replay, clear
The window shows the **live** fight unless you open a stored one. The **Fights** button in the title bar (or `/mtk fights`,
or *Stored fights...* in the options) opens the list: newest first, boss fights marked with a red B.
- **Store current** keeps the fight you are looking at (a fight is everything since you last entered combat). Boss fights
  are stored by themselves when combat ends (*Store boss fights automatically*, on by default), and with **Auto-store** on, every fight is. A boss is a world-boss
  classified or skull-level elite target of you, your pet or any group member. The fight is named after the boss, or
  after the enemy that took the most damage.
- **View** shows a stored fight complete, in both Timeline and Summary. **Replay** (or double-click) plays it back with the
  original timing, filling in the timeline and summary as it goes; **Pause / Play** and **Speed** (x1, x2, x4, x8) control it.
  **Live** (also the Live button in the title bar) goes back to the current fight, which keeps recording while you look at a stored one.
- **Clear current** (also *Clear fight* in the options and `/mtk compare reset`) empties only the live fight. *Clear the data at the start
  of each fight* does that automatically when combat begins (untick it to keep adding up).
- **Group sync** (needs the addon on the other side; `/mtk sync` shows who was seen): after every fight each member's addon sends
  a summary of their own abilities (uses, min/max, crits, misses, dodges, parries, glancing blows) to the party or raid, and
  the others attach it to their stored fight. **Analyze abilities** then has a group overview (damage, DPS, healing, HPS per
  player) and a page per player, using their own numbers. In **raids nothing is sent while you are in combat**: summaries
  wait for the fight to end and go out after a random delay of up to about 30 seconds so that 40 people do not
  send at once. Options: *Share my fight summaries*, *also in raids*, *Keep summaries received from others*.
- **Export fight / Export all** (`/mtk export N|all`) show the data as JSON to copy into a web page; every stored fight carries
  descriptive data too: date and time, zone, group type and size, the group roster with classes, boss name, kill or wipe, duration,
  deaths and enemies. The layout is described in `DATA-FORMAT.md`; the same data is in the saved-variables file
  (`WTF/Account/.../SavedVariables/MonTalKombat.lua`).
- **Delete** removes the selected stored fight; **Delete all** needs a second click. The options set how many are kept (default 50). When the limit is hit, non-boss fights are dropped first, oldest first
  (*Keep boss fights*, on by default; off = plain oldest first). Stored fights are saved per character between sessions (up to 3000 actions each).
- The analysis window has a **Share** column (each ability's part of the player's total damage, or healing if there is no damage) and a pie chart on the right with a legend; the seven biggest slices get a colour (also used for the names in the table), the rest is grey "other". The group overview shows the same per player.
- **Analyze all fights** (button in the list, or `/mtk analyze all`) is the same analysis summed over every stored fight: per player the abilities of all fights they appear in, DPS = total / combined length of those fights, and an overview with totals per player.
- **Analyze abilities** (button in the list, or `/mtk analyze N`) shows, for the selected fight, a group overview and a page per player
  (you, other tracked players from your combat log, and synced summaries): uses
  (landed + avoided), min / max / average hit, DPS (total / fight length), crits as a count and a percentage of landed hits,
  misses, dodges, parries and glancing blows, plus totals for damage and healing. "Miss +N" counts blocks, resists and immunes.
  Glancing blows are only known for fights recorded with this version.
- While a fight replays, a line graph appears above the window: one coloured line per shown player showing rolling DPS
  (damage in the last 1 or 2 seconds divided by that window) over the last 15, 30 or 60 seconds, scrolling along with the replay.
  The legend gives each player's current and peak DPS; the scale on the left follows the highest value visible.
  Click "DPS 1s" in the corner to switch the window between 1 and 2 seconds, and "30s view" to cycle the history length.
DPS uses the time you spent in combat, so it is only a rough guide for fights you were not part of.


## Use
- Drag the header to move, the top-right knob to resize. When locked, hold Shift.
- Mouse wheel scrolls back; Shift+wheel jumps to the oldest or newest. The header says how many newer lines there are.
- Right-click the header, or type `/mtk`, for the options window (also has Clear log, Reset position and Self test).
- Keeps the last 300 events. They are not saved between sessions (stored fights are).

## Look
Same as MonChat: tooltip background and border, the chat font and size, 90% solid out of combat and
25% in combat (text stays solid). The opacity values are at the top of `Core.lua`.

## Commands
`/mtk` or `/montalkombat`:
`lock`, `unlock`, `reset`, `clear`, `size 6-24` (0 = chat size), `spell both|name|icon`, `test`, `off`, `on`.
Comparison: `compare` (show/hide the window), `autostore`, `fights`, `store [name]`, `analyze N|all`, `view N`, `replay N`, `pause`, `live`,
`delete N|all`, `export N|all`, `sync` (who was seen), `timeline`, `summary`;
`compare <command>` reaches the rest (`options`, `track`, `reset`, `show`, `lock`, `unlock`, `position`, `size N`, `test`, `sync announce`). `/mtk2` no longer exists.
Without a number, `view`, `replay`, `analyze` and `export` use the newest stored fight.
Toggles: `time`, `school`, `pet`, `healsin`, `healsout`, `casts`, `buffs`, `clips`, `target`, `mark`.

`/mtk test` runs sample sentences built from the game's own message formats through the parser and
reports how many were understood, so a client with different wording shows up straight away.

## Notes
- It reads the combat chat messages, so it only sees what the game sends. If periodic damage or
  heals are missing, check the Combat options in Interface Options (Advanced) - same as EavesDrop.
- Run it instead of EavesDrop, not alongside it (disable EavesDrop on the character select screen).
- Icons: your own and your pet's spells come from your spellbook; others from the name table in `Icons.lua`
  (taken from EavesDrop's Babble-Spell). Melee hits, falling damage and unknown spells have no icon.
- Not shown (EavesDrop had them): buffs/debuffs other than the tracked buff gains above, mana gains, XP/honor/rep, kills.

## Auto Shot clipping (needs the MonClip addon, 0.3.0 or newer)

MonClip hands every late Auto Shot to this addon. The delays are stored with the fight (and exported as `clips`). In the
analysis window, each ability you used gets **Clip cost** (how many times it delayed your Auto Shot and the total time) and
**Lost dmg** (that time multiplied by your Auto Shot DPS in the fight, an estimate). The line at the top of your page adds the
Auto Shot time lost to movement, range and unknown causes. Only your own abilities have this data; synced summaries of
other players do not carry it.

Clip source: MonClip reports which source measures your shots (SuperWoW, Quiver or none). It is stored on each fight as
`clipSource` (and exported). In the analysis, fights with a source show `0.00s` where you did not clip, fights without one
show `-`. The Clip button in the panel is grey while no source is running.

## King Gordok (sequence boss)
Fights against King Gordok are one sequence that ends when he dies, not when combat drops: leaving combat does not store
the fight, the next combat continues the same fight (nothing is reset), and the fight is stored (as a kill) when he dies.
If there is no combat for 5 minutes or you leave the zone, the sequence is closed and stored (as a wipe). Storing by hand
also closes it. The length of the stored fight includes the pauses. More bosses can be added to `SEQUENCE_BOSSES` at the
top of `Compare.lua`.
