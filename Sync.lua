-- MonTalKombat group sync (WoW 1.12 / Lua 5.0)
-- Talks to party/raid members who run the addon over the addon channel (SendAddonMessage):
--   * after each fight, a summary of your own abilities, which the others attach to their stored fight
-- In raids nothing is sent while you are in combat; summaries wait for the fight to end and are spread out
-- over a random delay so that forty people do not send at once.
local MD = MonTalKombat.Compare

-- Fields are separated by "^": a pipe character in an addon message makes the client complain about an invalid
-- escape code in the chat message, so no message may contain one.
local PREFIX = "MTK1"
local CHUNK = 200            -- characters of summary per message (limit is 254 with the header)
local GAP = 0.35             -- seconds between two messages (about 700 characters per second at most)
local MAX_SPELLS = 25
local STALE = 180            -- data waiting longer than this is dropped
local VERSION = "2.2"
math.randomseed(time())

local queue = {}             -- { kind = "data", msg, at }
local nextSend = 0
local peers = {}             -- name -> { ver, seen }
MD.peers = peers
local inbox = {}             -- received summaries without a stored fight yet
local partial = {}           -- "sender|start" -> summary being received
local pending = nil          -- own summary waiting to be sent: { calcAt, sendAt, msgs }
local helloAt, lastHello = nil, -1000
local announceAt = nil      -- when the next "who takes part" line is printed
local ANNOUNCE_EVERY = 300

local function say(msg)
  DEFAULT_CHAT_FRAME:AddMessage("|cff33ff99MonTalKombat:|r " .. msg)
end

-- "RAID" or "PARTY" (and whether it is a raid); nil when you are alone
local function channel()
  if GetNumRaidMembers() > 0 then return "RAID", true end
  if GetNumPartyMembers() > 0 then return "PARTY", false end
  return nil
end

local function canSend()
  return SendAddonMessage ~= nil
end

local function push(kind, msg)
  table.insert(queue, { kind = kind, msg = msg, at = GetTime() })
end

local function clean(s)
  s = tostring(s or "")
  s = string.gsub(s, "[|;~^]", "_")
  return s
end

---------------------------------------------------------------- summaries
-- spells table of a live fight -> list of messages
local function encode(sum)
  local list = {}
  for name, sp in pairs(sum.spells) do table.insert(list, { name = name, sp = sp }) end
  table.sort(list, function(a, b)
    if a.sp.total ~= b.sp.total then return a.sp.total > b.sp.total end
    return a.name < b.name
  end)
  local parts = {}
  for i = 1, table.getn(list) do
    if i > MAX_SPELLS then break end
    local sp = list[i].sp
    local dodges, parries, others = sp.dodges or 0, sp.parries or 0, sp.others or 0
    local plain = sp.misses - dodges - parries - others
    if plain < 0 then plain = 0 end
    table.insert(parts, string.format("%s~%s~%d~%d~%d~%d~%d~%d~%d~%d~%d~%d",
      string.sub(clean(list[i].name), 1, 28), sp.kind == "heal" and "h" or "d", sp.hits, sp.crits, sp.glances or 0,
      plain, dodges, parries, others, sp.total, sp.min or 0, sp.max))
  end
  local body = table.concat(parts, ";")
  local chunks = {}
  local pos = 1
  while pos <= string.len(body) do
    table.insert(chunks, string.sub(body, pos, pos + CHUNK - 1))
    pos = pos + CHUNK
  end
  local n = table.getn(chunks)
  local msgs = { string.format("F^%d^%d^%s^%d^%d^%d", sum.st, math.floor(sum.dur * 10 + 0.5), clean(sum.class), sum.dmg, sum.heal, n) }
  for i = 1, n do
    table.insert(msgs, string.format("D^%d^%d^%s", sum.st, i, chunks[i]))
  end
  return msgs
end
MD.EncodeSummary = encode

-- stored text -> list of ability rows (same fields the analysis window uses)
function MD.DecodeSummary(s)
  local rows = {}
  for entry in string.gfind(s or "", "[^;]+") do
    local f = {}
    for part in string.gfind(entry, "[^~]+") do table.insert(f, part) end
    if table.getn(f) >= 12 then
      local r = {
        name = f[1], kind = (f[2] == "h") and "heal" or "dmg",
        hits = tonumber(f[3]) or 0, crits = tonumber(f[4]) or 0, glances = tonumber(f[5]) or 0,
        miss = tonumber(f[6]) or 0, dodge = tonumber(f[7]) or 0, parry = tonumber(f[8]) or 0, other = tonumber(f[9]) or 0,
        total = tonumber(f[10]) or 0, min = tonumber(f[11]), max = tonumber(f[12]) or 0,
      }
      if r.hits == 0 then r.min = nil end
      table.insert(rows, r)
    end
  end
  return rows
end

---------------------------------------------------------------- sending
function MD.SyncFightEnded()
  local db = MD.db
  if not db or not db.sync or not canSend() then return end
  local ch, raid = channel()
  if not ch then return end
  if raid and not db.syncRaid then return end
  local now = GetTime()
  local delay = 0
  if raid then delay = 3 + math.random() * 27 elseif GetNumPartyMembers() > 0 then delay = math.random() * 2 end
  pending = { calcAt = now + 1.5, sendAt = now + 1.5 + delay }
end

-- a new fight begins: finish the summary of the last one first, while its data still exists
function MD.SyncCombatStart()
  if pending and not pending.msgs then
    local sum = MD.LiveSummary()
    if sum then pending.msgs = encode(sum) else pending = nil end
  end
end

local function sendHello()
  local db = MD.db
  if not db or not db.sync or not canSend() or not channel() then return end
  lastHello = GetTime()
  push("data", "H^" .. VERSION)
end

-- the group changed: tell the others we are here (spread out in raids)
function MD.SyncRoster()
  local db = MD.db
  if not db or not db.sync or not canSend() then return end
  local ch, raid = channel()
  if not ch then
    queue = {}
    for name in pairs(peers) do peers[name] = nil end
    return
  end
  if helloAt then return end
  local delay = 1 + math.random() * 2
  if raid then delay = 2 + math.random() * 20 end
  helloAt = GetTime() + delay
end

-- the Sync button in the panel under the log window
function MD.SyncToggle()
  local db = MD.db
  if not db then return end
  db.sync = not db.sync
  if db.sync then
    MD.SyncRoster()
  else
    queue = {}
    pending = nil
    helloAt = nil
  end
  say("sync " .. (db.sync and "on" or "off") .. ".")
  if MonTalKombat.RefreshBar then MonTalKombat.RefreshBar() end
  if MD.RefreshOptions then MD.RefreshOptions() end
end

-- chat line: who in the group runs the addon
local function announce()
  local names = {}
  for name, p in pairs(peers) do table.insert(names, name .. " (" .. p.ver .. ")") end
  table.sort(names)
  if table.getn(names) == 0 then
    say("sync: nobody else in your group runs the addon.")
  else
    say("sync: taking part (" .. table.getn(names) .. "): " .. table.concat(names, ", "))
  end
end

-- called every frame
function MD.SyncTick()
  local db = MD.db
  if not db then return end
  local now = GetTime()
  local ch, raid = channel()

  -- optional: print the participants a while after sync was turned on, then every 5 minutes
  if db.sync and db.syncAnnounce then
    if not announceAt then announceAt = now + (raid and 45 or 25) end   -- gives the answers time to arrive
    if now >= announceAt then
      announceAt = now + ANNOUNCE_EVERY
      if ch then announce() end
    end
  else
    announceAt = nil
  end

  if pending then
    if not pending.msgs and now >= pending.calcAt then
      local sum = MD.LiveSummary()
      if sum then pending.msgs = encode(sum) else pending = nil end
    end
    if pending and pending.msgs and now >= pending.sendAt and ch and not (raid and MD.InCombat()) then
      for _, m in ipairs(pending.msgs) do push("data", m) end
      pending = nil
    end
  end
  if helloAt and now >= helloAt and not (raid and MD.InCombat()) then
    helloAt = nil
    sendHello()
  end

  -- throw old data away
  while queue[1] and queue[1].kind == "data" and now - queue[1].at > STALE do table.remove(queue, 1) end
  if table.getn(queue) == 0 or now < nextSend then return end
  if not ch then queue = {} return end
  if raid and MD.InCombat() then return end      -- in raids nothing goes out during a fight
  local item = table.remove(queue, 1)
  SendAddonMessage(PREFIX, item.msg, ch)
  nextSend = now + GAP
end

---------------------------------------------------------------- receiving
function MD.AttachPeer(entry)
  local db = MD.db
  -- the stored fight that started closest to the sender's fight (clocks differ a little)
  local best, bestDiff
  for i = 1, table.getn(db.fights) do
    local diff = math.abs(db.fights[i].time - entry.st)
    if diff <= 30 and (not bestDiff or diff <= bestDiff) then best, bestDiff = db.fights[i], diff end
  end
  if best then
    best.peers = best.peers or {}
    best.peers[entry.from] = { c = entry.class, d = entry.dmg, h = entry.heal, u = entry.dur, s = entry.s }
    if MD.RefreshFights then MD.RefreshFights() end
    return true
  end
  entry.at = GetTime()
  table.insert(inbox, entry)
  while table.getn(inbox) > 80 do table.remove(inbox, 1) end
  return false
end

-- a fight has just been stored: attach the summaries that arrived before it
function MD.ClaimPeers(seg)
  local now = GetTime()
  for i = table.getn(inbox), 1, -1 do
    local e = inbox[i]
    if now - e.at > 240 then
      table.remove(inbox, i)
    elseif math.abs(seg.time - e.st) <= 30 then
      seg.peers = seg.peers or {}
      seg.peers[e.from] = { c = e.class, d = e.dmg, h = e.heal, u = e.dur, s = e.s }
      table.remove(inbox, i)
    end
  end
end

local function fields(msg)
  local f, pos = {}, 1
  while true do
    local s = string.find(msg, "^", pos, true)
    if not s then table.insert(f, string.sub(msg, pos)) break end
    table.insert(f, string.sub(msg, pos, s - 1))
    pos = s + 1
  end
  return f
end

function MD.SyncReceive(prefix, msg, dist, sender)
  local db = MD.db
  if not db or prefix ~= PREFIX or type(msg) ~= "string" or not sender then return end
  if sender == UnitName("player") then return end
  if string.sub(msg, 2, 2) ~= "^" then return end
  local kind = string.sub(msg, 1, 1)
  local now = GetTime()

  if kind == "H" then
    local known = peers[sender] ~= nil
    peers[sender] = { ver = string.sub(msg, 3, 12), seen = now }
    if not known and db.sync and now - lastHello > 60 and not helloAt then
      helloAt = now + 1 + math.random() * 8     -- answer, so a newcomer learns who is here
    end

  elseif (kind == "F" or kind == "D") and db.keepPeers then
    -- drop half-received summaries that never finished
    for key, p in pairs(partial) do
      if now - p.at > 90 then partial[key] = nil end
    end
    local f = fields(string.sub(msg, 3))
    local st = tonumber(f[1])
    if not st then return end
    local key = sender .. "|" .. st
    if kind == "F" then
      local dur, n = tonumber(f[2]), tonumber(f[6])
      if not dur or not n or n < 0 or n > 30 then return end
      partial[key] = {
        at = now, st = st, dur = dur / 10, class = string.sub(f[3] or "", 1, 20),
        dmg = tonumber(f[4]) or 0, heal = tonumber(f[5]) or 0, n = n, got = 0, chunks = {},
      }
    else
      local p = partial[key]
      local i = tonumber(f[2])
      if not p or not i or i < 1 or i > p.n or p.chunks[i] then return end
      -- the chunk is everything after the second separator
      local s, e = string.find(string.sub(msg, 3), "^[^%^]*%^[^%^]*%^")
      p.chunks[i] = string.sub(msg, 3 + e)
      p.got = p.got + 1
    end
    local p = partial[key]
    if p and p.got == p.n then
      partial[key] = nil
      local text = ""
      for i = 1, p.n do text = text .. p.chunks[i] end
      MD.AttachPeer({ from = sender, st = p.st, dur = p.dur, class = p.class, dmg = p.dmg, heal = p.heal, s = text })
    end
  end
end

function MD.SyncStatus()
  local db = MD.db
  local names = {}
  for name, p in pairs(peers) do table.insert(names, name .. " (" .. p.ver .. ")") end
  table.sort(names)
  local ch, raid = channel()
  say("sync " .. (db.sync and "on" or "off") .. (raid and (db.syncRaid and ", raids after the fight" or ", raids off") or "")
    .. "; channel " .. (ch or "none") .. "; queue " .. table.getn(queue) .. "; addon users seen: "
    .. (table.getn(names) > 0 and table.concat(names, ", ") or "none"))
end

function MD.PeerCount()
  local n = 0
  for _ in pairs(peers) do n = n + 1 end
  return n
end
