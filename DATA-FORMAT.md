# MonTalKombat stored fights: data format (schema 2, addon 2.2)

Two ways to get the data out for a web interface:

1. **Export window** (in game): `/mtk export N`, `/mtk export all`, or the Export buttons in the Fights window. It shows JSON
   (described below); press *Select all*, Ctrl+C and paste it into the web page. Several fights come as `{"schema":2,"fights":[...]}`.
2. **The saved-variables file**: `WTF/Account/<ACCOUNT>/<Realm>/<Character>/SavedVariables/MonTalKombat.lua`, written when you log out or
   `/reload`. It is a plain Lua table literal: `MonTalKombatDB = { compare = { fights = { {...}, {...} } , ... } }`. Every fight
   is one table with the fields in the "Stored fight" section (the Lua names are the short ones, e.g. `n`, `c`, `l`, `g`).

## JSON (one fight)

```
{
  "schema": 2,
  "id": "Realm-Character-1796584765",       // stable per character: realm, name, start epoch
  "addon": "MonTalKombat 2.2",
  "client": "1.12.1 (5875)",
  "recordedBy": { "name": "Rex", "realm": "...", "class": "Hunter", "level": 60 },
  "fight": {
    "name": "Ragnaros",                      // boss name, else the enemy that took most damage, or the name you gave
    "boss": true,                            // a boss was seen in this fight
    "bossName": "Ragnaros",                  // null when no boss was seen
    "outcome": "kill",                       // "kill" | "wipe" (boss seen, no kill message) | "partial" (stored while still in combat) | null
    "startEpoch": 1796584765,                // seconds, UTC epoch of the first action
    "startLocal": "2026-12-06T19:19:25",     // same moment in the game computer's local time
    "durationSec": 187.4,
    "zone": "Molten Core", "subzone": "...", // GetRealZoneText / GetSubZoneText at combat start
    "groupType": "raid",                     // "solo" | "party" | "raid"
    "groupSize": 40,
    "bossKilledAtSec": 183.2                 // null unless a kill was seen
  },
  "enemies": [ { "name": "Ragnaros", "damage": 912345 } ],      // damage taken by enemy from tracked players, top 10
  "players": [ { "name": "Rex", "class": "Hunter", "damage": 123456, "healing": 0 } ],   // tracked players; index = player number in events
  "peers": [ { "name": "Zed", "class": "Mage", "damage": 54321, "healing": 0, "durationSec": 187.1,   // summaries sent by other players' own addons (can be empty)
               "abilities": [ { "name": "Fireball", "kind": "damage", "hits": 40, "crits": 9, "glances": 0, "miss": 1, "dodge": 0, "parry": 0,
                                "otherAvoided": 2, "total": 51000, "min": 700, "max": 1900 } ] } ],
  "roster": [ { "name": "Rex", "class": "Hunter", "level": 60, "subgroup": 1 } ],        // the whole group at combat start
  "clipSource": "superwow",   // what measured the Auto Shots: "superwow", "quiver" or null (none, then clips = [] means unknown, not "no clipping")
  "clips": [ { "atSec": 12.4, "cause": "spell", "spell": "Aimed Shot", "delaySec": 0.42 } ],   // Auto Shot delays from the MonClip addon (empty without it); cause: spell | range | movement | other; spell only for "spell"
  "deaths": [ { "name": "Bob", "atSec": 61.4 } ],                // group member deaths seen in the combat log
  "spells": [ "Melee", "Arcane Shot" ],                          // index = spell number in events
  "avoidLabels": [ "Miss", "Dodge", "Parry" ],                   // index = label number for avoided attacks
  "events": {
    "columns": ["tenthsOfSec","player","spell","kind","amount","flag"],
    "kinds": { "1": "damage", "2": "heal", "3": "avoided" },
    "flags": { "0": "none", "1": "crit", "2": "glancing" },
    "count": 1204,
    "data": [ 0,1,2,1,310,0,  5,2,2,1,150,1,  ... ]              // flat: 6 numbers per action
  }
}
```

### Events
`data` holds `count * 6` numbers; action *i* (0-based) is `data[6i .. 6i+5]`:

| column | meaning |
| --- | --- |
| tenthsOfSec | time since the start of the fight in tenths of a second (divide by 10) |
| player | 1-based index into `players` |
| spell | 1-based index into `spells` (melee is "Melee") |
| kind | 1 damage, 2 heal, 3 avoided (miss, dodge, parry, resist ...) |
| amount | damage or healing done; for kind 3 a 1-based index into `avoidLabels` |
| flag | 0 none, 1 crit, 2 glancing blow |

Hits and crits are damage/heals that landed. Avoided attacks never carry damage. DoT ticks are damage events named after the spell.
Derived numbers (DPS, crit rate, min/max ...) are not stored; compute them from the events (duration = `durationSec`).

## Stored fight (Lua, in `MonTalKombatDB.compare.fights`)
`v` (2), `id`, `addon`, `client`, `rec` {name, realm, class, level}, `name`, `boss` (true/false), `bossName`, `outcome` ("kill", "wipe", "partial", ""),
`time` (start epoch), `dur`, `zone`, `subzone`, `groupType`, `groupSize`, `roster` {n, c, l, g}, `players`, `pinfo` {c class, d damage, h healing, parallel to `players`},
`enemies` {n, d}, `peers` {[name] = {c class, d damage, h healing, u duration in seconds, s ability string}} (ability string: entries `name~d|h~hits~crits~glances~miss~dodge~parry~other~total~min~max` joined by `;`), `clips` {t tenths of a second, s spell or label, d hundredths of a second, c "spell"|"range"|"move"|"other"} (only with MonClip), `deaths` {n, t tenths of a second}, `killedAt` (tenths of a second), `spells`, `labels`, `n` (action count), `ev` (the flat list).
Fights stored by version 2.0 and earlier (no `v`) only have `name`, `boss`, `time`, `dur`, `n`, `players`, `spells`, `labels`, `ev`; the exporter writes the missing fields as `null`.

## Notes
- The game gives no kill message for some bosses; "wipe" therefore means "boss seen, no kill seen".
- Zone names are what the game client reports (English or localised); the web side can map them to raid names.
- Only actions the game reports in your combat log are stored (range limits apply to other players).
- The fight list is capped (default 50, bosses kept first) and each fight holds at most 3000 actions.

## Group sync (addon channel, prefix "MTK1")
Fields are separated by `^` (a `|` in an addon message makes the client report an invalid escape code).
`H^version` presence; `F^start^durTenths^class^damage^healing^chunks` and `D^start^i^text` carry the ability string
of one member's fight in chunks of 200 characters. `start` is the sender's fight start (UTC epoch); the receiver attaches the summary to
the stored fight that started closest to it (within 30 seconds). Everything is advisory data from other players' clients.
