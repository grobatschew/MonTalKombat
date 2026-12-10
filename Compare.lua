-- MonTalKombat comparison module (WoW 1.12 / Lua 5.0)
-- Tracks you plus the party/raid members who share your class, and compares what they do.
-- Sees only what the game reports to you in the combat log; no libraries.
MonTalKombat.Compare = {}
local MD = MonTalKombat.Compare

local TAB_H = 18
local PAD = 6
local MAX_COLS = 5
local MAX_ROWS = 60
local MAX_EVENTS = 3000      -- live actions kept (also the most one stored fight can hold)
-- opacity of the frame background and border; text stays fully solid (same as MonChat)
local ALPHA_IDLE, ALPHA_COMBAT = 1, 1   -- this window stays opaque (the log window is the one that fades)

local COL = {
  dmg = { 1, 0.82, 0 },
  heal = { 0.3, 1, 0.3 },
  miss = { 0.65, 0.65, 0.65 },
  stamp = { 0.53, 0.53, 0.53 },
  name = { 1, 1, 1 },
  me = { 1, 0.82, 0 },
  lead = { 0.4, 1, 0.4 },
  dim = { 0.75, 0.75, 0.75 },
}

local function defaults()
  return {
    version = 1,
    schema = 2,          -- layout of the stored fights, see DATA-FORMAT.md
    shown = false,       -- comparison window visible (data is collected either way)
    trackOthers = true,  -- also track same-class party/raid members
    locked = false,
    width = 760, height = 260,
    fontSize = 0,        -- 0 = same as the Blizzard chat
    view = "timeline",   -- "timeline" or "summary"
    timestamps = true,
    autoReset = true,    -- start fresh when you enter combat
    maxCols = 4,         -- how many players are shown side by side (2-5)
    hidden = {},         -- players hidden by clicking their name
    dpsWindow = 1,       -- replay DPS graph: rolling interval in seconds (1 or 2)
    dpsSpan = 30,        -- replay DPS graph: seconds of history shown (15, 30, 60)
    fights = {},         -- stored fights, oldest first
    autoBoss = true,     -- store boss fights automatically when they end
    autoAll = false,     -- store every combat segment automatically (the "Auto-store" button)
    sync = true,         -- share your fight summaries with party/raid members who run the addon
    syncRaid = true,     -- ... also in raids (only after the fight)
    syncAnnounce = false, -- print who takes part in sync when it is turned on and every 5 minutes
    keepPeers = true,    -- keep the summaries received from others with the stored fights
    maxFights = 50,      -- how many stored fights are kept
    keepBosses = true,   -- when the limit is hit, drop non-boss fights first
  }
end

local db
local me = "?"
local roster = { }       -- you first, then same-class group members
local tracked = {}       -- name -> true
local data = {}          -- name -> { events = {}, spells = {}, dmg = 0, heal = 0 }
local fightTime, segStart = 0, nil
local feed = {}          -- every recorded action of every tracked player, oldest first
local clipFeed = {}      -- Auto Shot delays reported by MonClip: { t, s = spell or label, d = seconds, c = "spell"|"range"|"move"|"other" }
local dirty = false
local scroll, sscroll = 0, 0
local nRows, rowH = 1, 14
local tsW = 0
local fightStartT, fightEndT = nil, nil     -- GetTime() of the current/last fight
local segBoss = nil       -- name of a boss seen in the current fight
local storedThis = false  -- the current fight is already stored
local inCombat = false
local pendingAt = nil     -- auto-store waits a moment so the last log lines arrive
local fmeta = nil         -- description of the current fight: zone, group, roster, deaths (taken at combat start)
local bossKilled, bossKilledT = false, nil
-- Bosses whose fight is one sequence that ends with his death, not when combat drops (adds, pulls, resets)
local SEQUENCE_BOSSES = { ["King Gordok"] = true }
local SEQUENCE_TIMEOUT = 300     -- seconds out of combat after which an unfinished sequence is closed
local sequenceHold = nil         -- name of the boss while such a sequence is open
local holdSince = nil            -- when combat last ended during it
local tdmg = {}           -- damage per enemy name in the current fight (names a stored fight)
local cache = nil         -- expanded stored fight being viewed (nil = live)
local replay = nil        -- { pos, speed, playing, i } while a stored fight is replaying

-- what the renderers read: the live fight, or the stored fight being viewed
local function srcData() if cache then return cache.data end return data end
local function srcFeed() if cache then return cache.feed end return feed end
local function srcN() if cache then return cache.n end return table.getn(feed) end

local function say(msg)
  DEFAULT_CHAT_FRAME:AddMessage("|cff33ff99MonTalKombat:|r " .. msg)
end

---------------------------------------------------------------- parsing
local function escape(s)
  return (string.gsub(s, "([%^%$%(%)%%%.%[%]%*%+%-%?])", "%%%1"))
end

-- game format string ("You hit %s for %d.") -> Lua pattern + which format argument each capture holds
local function compile(fmt)
  local pat, order, n, pos = "^", {}, 0, 1
  while true do
    local s, e, num = string.find(fmt, "%%(%d*)%$?[sd]", pos)
    if not s then break end
    pat = pat .. escape(string.sub(fmt, pos, s - 1))
    n = n + 1
    if num ~= "" then order[n] = tonumber(num) else order[n] = n end
    if string.sub(fmt, e, e) == "d" then pat = pat .. "(%d+)" else pat = pat .. "(.+)" end
    pos = e + 1
  end
  pat = pat .. escape(string.sub(fmt, pos)) .. "$"
  return pat, order
end

local MELEE, SPELL = {}, {}
local formatCount = 0

-- props: kind ("dmg"/"heal"/"miss"), selfSrc (you are the source), selfTgt (you are the target),
--        spell (fixed name, e.g. "Melee"), label (for misses)
local function add(set, global, fields, props, crit)
  local fmt = getglobal(global)
  if not fmt then return end
  local pat, order = compile(fmt)
  table.insert(set, { pat = pat, order = order, fields = fields, p = props, crit = crit })
  formatCount = formatCount + 1
end

local function hits(set, prefix, suffix, fields, props)
  local withSchool = {}
  for i, f in ipairs(fields) do withSchool[i] = f end
  table.insert(withSchool, "school")
  add(set, prefix .. suffix, fields, props, false)
  add(set, prefix .. "CRIT" .. suffix, fields, props, true)
  add(set, prefix .. "SCHOOL" .. suffix, withSchool, props, false)
  add(set, prefix .. "CRITSCHOOL" .. suffix, withSchool, props, true)
end

local function heals(set, prefix, suffix, fields, props)
  add(set, prefix .. "CRIT" .. suffix, fields, props, true) -- "critically heals" has to come first
  add(set, prefix .. suffix, fields, props, false)
end

local function buildFormats()
  -- melee
  hits(MELEE, "COMBATHIT", "SELFOTHER", { "target", "amount" }, { kind = "dmg", selfSrc = true, spell = "Melee" })
  hits(MELEE, "COMBATHIT", "OTHEROTHER", { "source", "target", "amount" }, { kind = "dmg", spell = "Melee" })
  add(MELEE, "MISSEDSELFOTHER", { "target" }, { kind = "miss", selfSrc = true, spell = "Melee", label = "Miss" })
  add(MELEE, "MISSEDOTHEROTHER", { "source", "target" }, { kind = "miss", spell = "Melee", label = "Miss" })
  local vs = { "ABSORB", "BLOCK", "DEFLECT", "DODGE", "EVADE", "IMMUNE", "PARRY", "RESIST" }
  for _, v in ipairs(vs) do
    local label = getglobal(v) or (string.upper(string.sub(v, 1, 1)) .. string.lower(string.sub(v, 2)))
    add(MELEE, "VS" .. v .. "SELFOTHER", { "target" }, { kind = "miss", selfSrc = true, spell = "Melee", label = label })
    add(MELEE, "VS" .. v .. "OTHEROTHER", { "source", "target" }, { kind = "miss", spell = "Melee", label = label })
  end

  -- spell damage
  hits(SPELL, "SPELLLOG", "SELFOTHER", { "spell", "target", "amount" }, { kind = "dmg", selfSrc = true })
  hits(SPELL, "SPELLLOG", "OTHEROTHER", { "source", "spell", "target", "amount" }, { kind = "dmg" })
  add(SPELL, "PERIODICAURADAMAGESELFOTHER", { "target", "amount", "school", "spell" }, { kind = "dmg", selfSrc = true })
  add(SPELL, "PERIODICAURADAMAGEOTHEROTHER", { "target", "amount", "school", "source", "spell" }, { kind = "dmg" })

  -- heals; order inside each group matters ("heals you" before "heals <target>", yours before theirs)
  heals(SPELL, "HEALED", "SELFSELF", { "spell", "amount" }, { kind = "heal", selfSrc = true, selfTgt = true })
  heals(SPELL, "HEALED", "SELFOTHER", { "spell", "target", "amount" }, { kind = "heal", selfSrc = true })
  heals(SPELL, "HEALED", "OTHERSELF", { "source", "spell", "amount" }, { kind = "heal", selfTgt = true })
  heals(SPELL, "HEALED", "OTHEROTHER", { "source", "spell", "target", "amount" }, { kind = "heal" })
  add(SPELL, "PERIODICAURAHEALOTHERSELF", { "amount", "source", "spell" }, { kind = "heal", selfTgt = true })
  add(SPELL, "PERIODICAURAHEALSELFSELF", { "amount", "spell" }, { kind = "heal", selfSrc = true, selfTgt = true })
  add(SPELL, "PERIODICAURAHEALSELFOTHER", { "target", "amount", "spell" }, { kind = "heal", selfSrc = true })
  add(SPELL, "PERIODICAURAHEALOTHEROTHER", { "target", "amount", "source", "spell" }, { kind = "heal" })

  -- spell misses
  local sm = {
    { "SPELLMISS", "Miss" }, { "SPELLRESISTED", "Resist" }, { "SPELLDODGED", "Dodge" },
    { "SPELLPARRIED", "Parry" }, { "SPELLEVADED", "Evade" }, { "SPELLDEFLECTED", "Deflect" },
    { "SPELLBLOCKED", "Block" }, { "SPELLIMMUNE", "Immune" }, { "SPELLABSORBED", "Absorb" },
    { "SPELLREFLECTED", "Reflect" },
  }
  for _, m in ipairs(sm) do
    add(SPELL, m[1] .. "SELFOTHER", { "spell", "target" }, { kind = "miss", selfSrc = true, label = m[2] })
    add(SPELL, m[1] .. "OTHEROTHER", { "source", "spell", "target" }, { kind = "miss", label = m[2] })
  end
end
buildFormats()

-- "You hit X for 100. (20 resisted)" -> text without the trailing brackets
local function stripTrailers(msg)
  while true do
    local s, e, rest = string.find(msg, "^(.-) (%b())$")
    if not s then break end
    msg = rest
  end
  return msg
end

---------------------------------------------------------------- players and data
local function playerData(name)
  if not data[name] then data[name] = { spells = {}, dmg = 0, heal = 0 } end
  return data[name]
end

function MD.RefreshRoster()
  me = UnitName("player") or "?"
  local myClass = UnitClass("player")
  local others, seen = {}, { [me] = true }
  local function consider(unit)
    if not db or not db.trackOthers then return end
    local name = UnitName(unit)
    if name and not seen[name] and UnitClass(unit) == myClass then
      seen[name] = true
      table.insert(others, name)
    end
  end
  local raid = GetNumRaidMembers()
  if raid > 0 then
    for i = 1, raid do consider("raid" .. i) end
  else
    for i = 1, GetNumPartyMembers() do consider("party" .. i) end
  end
  table.sort(others)
  roster = { me }
  tracked = { [me] = true }
  for _, name in ipairs(others) do
    table.insert(roster, name)
    tracked[name] = true
  end
  dirty = true
  if MD.OnRoster then MD.OnRoster() end
end

local function visible()
  local list = {}
  local limit = db and db.maxCols or 4
  local names = roster
  if cache then names = cache.players end
  for _, name in ipairs(names) do
    if table.getn(list) < limit and not (db and db.hidden[name]) then table.insert(list, name) end
  end
  if table.getn(list) == 0 then list[1] = names[1] or me end
  return list
end

local function fightDuration()
  if cache then return cache.dur end
  local t = fightTime
  if segStart then t = t + (GetTime() - segStart) end
  if t < 1 then t = 1 end
  return t
end

function MD.Reset()
  data = {}
  feed = {}
  clipFeed = {}
  fightTime = 0
  tdmg = {}
  if segStart then segStart = GetTime() end
  if inCombat then fightStartT = GetTime() end
  scroll, sscroll = 0, 0
  dirty = true
end

-- MonClip says which source measures Auto Shot timing: "superwow", "quiver" or nil (none)
local clipSource = nil
function MD.ClipSource(mode)
  clipSource = mode
  if MonTalKombat.RefreshBar then MonTalKombat.RefreshBar() end
end
function MD.GetClipSource() return clipSource end

-- called by MonClip once per late Auto Shot: total time lost since the previous Auto Shot, and the causes
function MD.ClipShot(total, causes)
  if MonTalKombat.LogClip and total and total > 0 then MonTalKombat.LogClip(table.concat(causes, " + "), total, causes[1]) end
end

-- called by the MonClip addon for every cause of a late Auto Shot (any size of delay)
function MD.ClipEvent(name, delay, cause)
  if not db or not delay or delay <= 0 then return end
  table.insert(clipFeed, { t = GetTime(), s = name, d = delay, c = cause or "other" })
  while table.getn(clipFeed) > 300 do table.remove(clipFeed, 1) end
end

local LBL_DODGE = string.lower(getglobal("DODGE") or "Dodge")
local LBL_PARRY = string.lower(getglobal("PARRY") or "Parry")
local LBL_MISS = string.lower(getglobal("MISS") or "Miss")

-- adds one action to a data table (name -> { spells, dmg, heal })
local function accumulate(dd, e)
  local d = dd[e.player]
  if not d then d = { spells = {}, dmg = 0, heal = 0 }; dd[e.player] = d end
  local sp = d.spells[e.spell]
  if not sp then
    sp = { kind = "dmg", hits = 0, crits = 0, misses = 0, total = 0, max = 0 }
    d.spells[e.spell] = sp
  end
  if e.kind == "miss" then
    sp.misses = sp.misses + 1      -- every avoided attack; dodges, parries and other kinds are also counted below
    local l = string.lower(e.label or "miss")
    if l == LBL_DODGE then sp.dodges = (sp.dodges or 0) + 1
    elseif l == LBL_PARRY then sp.parries = (sp.parries or 0) + 1
    elseif l ~= LBL_MISS then sp.others = (sp.others or 0) + 1 end
  else
    if e.kind == "heal" then sp.kind = "heal"; d.heal = d.heal + e.amount else d.dmg = d.dmg + e.amount end
    sp.hits = sp.hits + 1
    sp.total = sp.total + e.amount
    if e.crit then sp.crits = sp.crits + 1 end
    if e.glance then sp.glances = (sp.glances or 0) + 1 end
    if e.amount > sp.max then sp.max = e.amount end
    if not sp.min or e.amount < sp.min then sp.min = e.amount end
  end
end

local function record(src, e)
  playerData(src)
  e.player = src
  e.t = GetTime()
  table.insert(feed, e)
  if table.getn(feed) > MAX_EVENTS then table.remove(feed, 1) end
  accumulate(data, e)
  if e.kind == "dmg" and e.target and e.target ~= me and not tracked[e.target] then
    tdmg[e.target] = (tdmg[e.target] or 0) + e.amount
  end
  if scroll > 0 then scroll = scroll + 1 end
  dirty = true
end

local function setFor(ev)
  if string.find(ev, "^CHAT_MSG_COMBAT_") then return MELEE end
  return SPELL
end

-- Returns true when the message was understood (whether or not it was about a tracked player).
function MD.Parse(ev, msg)
  if not msg or not db then return false end
  local set = setFor(ev)
  local text = stripTrailers(msg)
  local glance = string.find(string.lower(msg), "%(glancing%)") and true or false
  for i = 1, table.getn(set) do
    local sp = set[i]
    local caps = { string.find(text, sp.pat) }
    if caps[1] then
      local d = {}
      for k = 1, table.getn(sp.order) do d[sp.fields[sp.order[k]]] = caps[2 + k] end
      local p = sp.p
      if p.selfSrc then d.source = me end
      if p.selfTgt then d.target = me end
      if d.source and tracked[d.source] then
        record(d.source, {
          kind = p.kind, spell = d.spell or p.spell or "?", label = p.label, crit = sp.crit, glance = glance,
          amount = tonumber(d.amount) or 0, target = d.target, school = d.school,
          time = time(),
        })
      end
      return true
    end
  end
  return false
end

---------------------------------------------------------------- frame
local main = CreateFrame("Frame", "MonTalKombat2Frame", UIParent)
MD.frame = main
main:SetFrameStrata("LOW")
main:SetWidth(760)
main:SetHeight(260)
main:SetPoint("BOTTOMRIGHT", UIParent, "BOTTOMRIGHT", -20, 90)
main:SetBackdrop({
  bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
  edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
  tile = true, tileSize = 16, edgeSize = 12,
  insets = { left = 3, right = 3, top = 3, bottom = 3 },
})
do -- opaque backing: the tooltip background texture is partly see-through
  local solid = main:CreateTexture(nil, "BACKGROUND")
  solid:SetTexture(0.04, 0.04, 0.05, 1)
  solid:SetPoint("TOPLEFT", main, "TOPLEFT", 3, -3)
  solid:SetPoint("BOTTOMRIGHT", main, "BOTTOMRIGHT", -3, 3)
end
local alpha = ALPHA_IDLE
local dpsBar
local function paintFrame()
  main:SetBackdropColor(0, 0, 0, alpha)
  main:SetBackdropBorderColor(0.5, 0.5, 0.5, alpha)
  if dpsBar then
    dpsBar:SetBackdropColor(0, 0, 0, alpha)
    dpsBar:SetBackdropBorderColor(0.5, 0.5, 0.5, alpha)
  end
end
paintFrame()
main:SetMovable(true)
main:SetResizable(true)
main:SetMinResize(360, 120)
main:SetClampedToScreen(true)
main:EnableMouse(true)
main:EnableMouseWheel(true)

local header = CreateFrame("Frame", "MonTalKombat2Header", main)
header:SetHeight(TAB_H)
header:SetPoint("TOPLEFT", main, "TOPLEFT", PAD, -4)
header:SetPoint("TOPRIGHT", main, "TOPRIGHT", -PAD, -4)
header:EnableMouse(true)

local title = header:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
title:SetPoint("CENTER", header, "CENTER", 0, 0)
title:SetText("Compare")

local tabs = {}
local function tab(view, text, x)
  local b = CreateFrame("Button", "MonTalKombat2Tab" .. view, header)
  b:SetHeight(TAB_H)
  b:SetWidth(64)
  b:SetPoint("LEFT", header, "LEFT", x, 0)
  b.label = b:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
  b.label:SetPoint("CENTER", b, "CENTER", 0, 0)
  b.label:SetText(text)
  b.view = view
  b:SetScript("OnClick", function() MD.SetView(this.view) end)
  tabs[view] = b
end
tab("timeline", "Timeline", 0)
tab("summary", "Summary", 66)

local gear = CreateFrame("Button", "MonTalKombat2Gear", header)
gear:SetWidth(20)
gear:SetHeight(TAB_H)
gear:SetPoint("RIGHT", header, "RIGHT", -16, 0)
gear.label = gear:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
gear.label:SetPoint("CENTER", gear, "CENTER", 0, 0)
gear.label:SetText("[+]")
gear:SetScript("OnClick", function() MD.ShowOptions() end)

-- graph above the window, shown while a fight replays: rolling DPS of each shown player over time
local GRAPH_H, GRAPH_STEP, GRAPH_LEFT = 110, 4, 44
local SPANS = { 15, 30, 60 }
local LINE_COL = {
  { 1, 0.82, 0 }, { 0.3, 0.8, 1 }, { 0.4, 1, 0.4 }, { 1, 0.45, 0.75 }, { 0.8, 0.6, 1 },
}
dpsBar = CreateFrame("Frame", "MonTalKombat2DpsBar", main)
dpsBar:SetHeight(GRAPH_H)
dpsBar:SetPoint("BOTTOMLEFT", main, "TOPLEFT", 0, 2)
dpsBar:SetPoint("BOTTOMRIGHT", main, "TOPRIGHT", 0, 2)
dpsBar:SetBackdrop({
  bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
  edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
  tile = true, tileSize = 16, edgeSize = 12,
  insets = { left = 3, right = 3, top = 3, bottom = 3 },
})

do -- opaque backing: the tooltip background texture is partly see-through
  local solid = dpsBar:CreateTexture(nil, "BACKGROUND")
  solid:SetTexture(0.04, 0.04, 0.05, 1)
  solid:SetPoint("TOPLEFT", dpsBar, "TOPLEFT", 3, -3)
  solid:SetPoint("BOTTOMRIGHT", dpsBar, "BOTTOMRIGHT", -3, 3)
end
dpsBar:Hide()
paintFrame()
local plot = CreateFrame("Frame", "MonTalKombat2DpsPlot", dpsBar)
plot:SetPoint("TOPLEFT", dpsBar, "TOPLEFT", GRAPH_LEFT, -24)
plot:SetPoint("BOTTOMRIGHT", dpsBar, "BOTTOMRIGHT", -PAD - 2, 8)
local function graphButton(name, x, onClick)
  local b = CreateFrame("Button", name, dpsBar)
  b:SetHeight(16)
  b:SetWidth(54)
  b:SetPoint("TOPRIGHT", dpsBar, "TOPRIGHT", x, -5)
  b.text = b:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
  b.text:SetPoint("RIGHT", b, "RIGHT", 0, 0)
  b:SetScript("OnClick", onClick)
  return b
end
local dpsLabel = graphButton("MonTalKombat2DpsLabel", -PAD, function()
  db.dpsWindow = (db.dpsWindow == 2) and 1 or 2
  dirty = true
end)
local spanLabel = graphButton("MonTalKombat2DpsSpan", -PAD - 60, function()
  local cur = 1
  for i = 1, table.getn(SPANS) do if SPANS[i] == db.dpsSpan then cur = i end end
  db.dpsSpan = SPANS[cur + 1] or SPANS[1]
  dirty = true
end)
local legend = dpsBar:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
legend:SetPoint("TOPLEFT", dpsBar, "TOPLEFT", PAD + 2, -7)
legend:SetJustifyH("LEFT")
local axisTop = dpsBar:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
axisTop:SetPoint("TOPRIGHT", plot, "TOPLEFT", -4, 0)
local axisBottom = dpsBar:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
axisBottom:SetPoint("BOTTOMRIGHT", plot, "BOTTOMLEFT", -4, 0)
local gridLow = plot:CreateTexture(nil, "BACKGROUND")
gridLow:SetTexture(0.6, 0.6, 0.6, 0.5)
gridLow:SetHeight(1)
gridLow:SetPoint("BOTTOMLEFT", plot, "BOTTOMLEFT", 0, 0)
gridLow:SetPoint("BOTTOMRIGHT", plot, "BOTTOMRIGHT", 0, 0)
local gridMid = plot:CreateTexture(nil, "BACKGROUND")
gridMid:SetTexture(0.6, 0.6, 0.6, 0.18)
gridMid:SetHeight(1)
gridMid:SetPoint("LEFT", plot, "LEFT", 0, 0)
gridMid:SetPoint("RIGHT", plot, "RIGHT", 0, 0)
local lineTex = {}      -- [column][point] -> texture
MD.lineTex = lineTex

local function headButton(name, text, width, x, onClick)
  local b = CreateFrame("Button", name, header)
  b:SetWidth(width)
  b:SetHeight(TAB_H)
  b:SetPoint("RIGHT", header, "RIGHT", x, 0)
  b.label = b:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
  b.label:SetPoint("CENTER", b, "CENTER", 0, 0)
  b.label:SetText(text)
  b:SetScript("OnClick", onClick)
  return b
end
local fightsBtn = headButton("MonTalKombat2FightsBtn", "Fights", 40, -38, function() MD.ShowFights() end)
local liveBtn = headButton("MonTalKombat2LiveBtn", "Live", 30, -80, function() MD.ViewLive() end)
liveBtn:Hide()

headButton("MonTalKombat2CloseBtn", "x", 14, 0, function() MD.HideWindow() end)

local line = main:CreateTexture(nil, "ARTWORK")
line:SetTexture(0.6, 0.6, 0.6, 0.6)
line:SetHeight(1)
line:SetPoint("TOPLEFT", header, "BOTTOMLEFT", 0, -1)
line:SetPoint("TOPRIGHT", header, "BOTTOMRIGHT", 0, -1)

local empty = main:CreateFontString(nil, "ARTWORK", "ChatFontNormal")
empty:SetPoint("CENTER", main, "CENTER", 0, -10)
empty:SetWidth(300)
empty:SetJustifyH("CENTER")

local function savePosition()
  if not db then return end
  db.x, db.y = main:GetLeft(), main:GetBottom()
  db.width, db.height = main:GetWidth(), main:GetHeight()
end

local function restorePosition()
  main:ClearAllPoints()
  if db.x and db.y then
    main:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", db.x, db.y)
  else
    main:SetPoint("BOTTOMRIGHT", UIParent, "BOTTOMRIGHT", -20, 90)
  end
  main:SetWidth(db.width)
  main:SetHeight(db.height)
end

local function startMove()
  if db and (not db.locked or IsShiftKeyDown()) then
    main:StartMoving()
    main.moving = true
  end
end
local function stopMove()
  if main.moving then
    main:StopMovingOrSizing()
    main.moving = nil
    savePosition()
  end
end
header:SetScript("OnMouseDown", function()
  if arg1 == "RightButton" then MD.ShowOptions() else startMove() end
end)
header:SetScript("OnMouseUp", stopMove)

local grip = CreateFrame("Button", "MonTalKombat2Grip", main)
grip:SetWidth(12)
grip:SetHeight(12)
grip:SetPoint("TOPRIGHT", main, "TOPRIGHT", 5, 5)
grip:SetNormalTexture("Interface\\Buttons\\UI-SliderBar-Button-Horizontal")
grip:SetScript("OnMouseDown", function()
  if db and (not db.locked or IsShiftKeyDown()) then
    main:StartSizing("TOPRIGHT")
    main.moving = true
  end
end)
grip:SetScript("OnMouseUp", stopMove)
grip:SetFrameLevel(main:GetFrameLevel() + 10)

---------------------------------------------------------------- grid
local grid = {}
MD.grid = grid       -- grid[r] = { lab = FontString, cell = { FontString x MAX_COLS } }
local heads = {}      -- column header buttons

local function fontInfo()
  local font, size, flags = ChatFrame1:GetFont()
  if not font then font = STANDARD_TEXT_FONT end
  if db and db.fontSize and db.fontSize > 0 then size = db.fontSize end
  return font, size or 12, flags or ""
end

local function newText(justify)
  local font, size, flags = fontInfo()
  local fs = main:CreateFontString(nil, "ARTWORK", "ChatFontNormal")
  fs:SetFont(font, size, flags)
  fs:SetJustifyH(justify)
  return fs
end

local function getRow(r)
  if not grid[r] then
    local row = { lab = newText("LEFT"), cell = {} }
    for c = 1, MAX_COLS do row.cell[c] = newText("LEFT") end
    grid[r] = row
  end
  return grid[r]
end

local function getHead(c)
  if not heads[c] then
    local b = CreateFrame("Button", "MonTalKombat2Head" .. c, main)
    b.label = newText("LEFT")
    b.label:SetPoint("LEFT", b, "LEFT", 0, 0)
    b:SetScript("OnClick", function()
      if this.player and table.getn(visible()) > 1 then
        db.hidden[this.player] = true
        MD.Layout()
      end
    end)
    heads[c] = b
  end
  return heads[c]
end

local function paint(col, text)
  return string.format("|cff%02x%02x%02x%s|r",
    math.floor(col[1] * 255 + 0.5), math.floor(col[2] * 255 + 0.5), math.floor(col[3] * 255 + 0.5), text)
end

local function clip(text, n)
  if string.len(text) > n then
    if n < 3 then n = 3 end
    return string.sub(text, 1, n - 2) .. ".."
  end
  return text
end

local players, nc, colW, LW, budget, charW = {}, 1, 100, 0, 20, 7
local probe = nil

function MD.Layout()
  if not db then return end
  local font, size = fontInfo()
  if not probe then
    probe = newText("LEFT")
    probe:Hide()
  end
  probe:SetFont(font, size, "")
  rowH = math.floor(size + 3)
  local avail = main:GetHeight() - TAB_H - 4 - 2 - rowH - PAD - PAD
  nRows = math.floor(avail / rowH)
  if nRows < 1 then nRows = 1 end
  if nRows > MAX_ROWS then nRows = MAX_ROWS end

  players = visible()
  nc = table.getn(players)
  tsW = 0
  if db.timestamps then
    -- digits are not all equally wide, so measure a few and keep the widest
    for _, sample in ipairs({ "00:00:00", "08:08:08", "88:88:88", "20:20:20" }) do
      probe:SetText(sample)
      local w = probe:GetStringWidth()
      if type(w) == "number" and w > tsW then tsW = w end
    end
    if tsW <= 0 then tsW = size * 4.8 end
    tsW = math.floor(tsW) + 10
  end
  if db.view == "summary" then LW = 120 else LW = tsW end
  colW = math.floor((main:GetWidth() - PAD * 2 - LW) / nc)
  charW = size * 0.55
  budget = math.floor((colW - 4) / charW)

  for view, b in pairs(tabs) do
    if view == db.view then b.label:SetTextColor(1, 0.82, 0) else b.label:SetTextColor(0.6, 0.6, 0.6) end
  end

  for c = 1, MAX_COLS do
    local h = getHead(c)
    if c <= nc then
      h.player = players[c]
      h:ClearAllPoints()
      h:SetPoint("TOPLEFT", main, "TOPLEFT", PAD + LW + (c - 1) * colW, -(TAB_H + 6))
      h:SetWidth(colW - 4)
      h:SetHeight(rowH)
      local nm = clip(players[c], budget)
      if players[c] == me then h.label:SetText(paint(COL.me, nm)) else h.label:SetText(paint(COL.name, nm)) end
      h:Show()
    else
      h:Hide()
    end
  end

  for r = 1, nRows do
    local row = getRow(r)
    local y = PAD + (r - 1) * rowH
    row.lab:ClearAllPoints()
    row.lab:SetPoint("BOTTOMLEFT", main, "BOTTOMLEFT", PAD, y)
    row.lab:SetWidth(LW > 0 and LW - 4 or 1)
    row.lab:SetJustifyH("LEFT")
    row.lab:SetHeight(rowH)
    for c = 1, MAX_COLS do
      local fs = row.cell[c]
      if c <= nc then
        fs:ClearAllPoints()
        fs:SetPoint("BOTTOMLEFT", main, "BOTTOMLEFT", PAD + LW + (c - 1) * colW, y)
        fs:SetWidth(colW - 4)
        fs:SetHeight(rowH)
        fs:Show()
      else
        fs:Hide()
      end
    end
    row.lab:Show()
  end
  for r = nRows + 1, table.getn(grid) do
    grid[r].lab:Hide()
    for c = 1, MAX_COLS do grid[r].cell[c]:Hide() end
  end
  MD.Render()
end

function MD.ApplyFont()
  local font, size, flags = fontInfo()
  for r = 1, table.getn(grid) do
    grid[r].lab:SetFont(font, size, flags)
    for c = 1, MAX_COLS do grid[r].cell[c]:SetFont(font, size, flags) end
  end
  for c = 1, table.getn(heads) do heads[c].label:SetFont(font, size, flags) end
  empty:SetFont(font, size, flags)
  MD.Layout()
end

---------------------------------------------------------------- rendering
local function amountText(e)
  local text, col
  if e.kind == "miss" then
    text, col = e.label or "Miss", COL.miss
  elseif e.kind == "heal" then
    text, col = "+" .. e.amount, COL.heal
  else
    text, col = tostring(e.amount), COL.dmg
  end
  if e.crit then text = "*" .. text .. "*" end
  return text, col
end

-- one cell: spell and amount; the timestamp sits in the shared column on the left
local function timelineCell(e)
  local amount, col = amountText(e)
  local spell = clip(e.spell, budget - string.len(amount) - 1)
  return paint(COL.name, spell) .. " " .. paint(col, amount)
end

local function renderTimeline()
  local column = {}
  for c = 1, nc do column[players[c]] = c end
  -- walk back from the newest action; only actions of the shown players take a row
  local skip = scroll
  local r = 1
  local feed, nfeed = srcFeed(), srcN()
  local i = nfeed
  local shown = 0
  for k = 1, nfeed do if column[feed[k].player] then shown = shown + 1 end end
  local maxScroll = shown - nRows
  if maxScroll < 0 then maxScroll = 0 end
  if scroll > maxScroll then scroll = maxScroll end
  if scroll < 0 then scroll = 0 end
  skip = scroll
  local filled = {}
  while r <= nRows and i >= 1 do
    local e = feed[i]
    local c = column[e.player]
    if c then
      if skip > 0 then
        skip = skip - 1
      else
        filled[r] = { e = e, c = c }
        r = r + 1
      end
    end
    i = i - 1
  end
  for row = 1, nRows do
    local g = grid[row]
    local f = filled[row]
    for c = 1, nc do g.cell[c]:SetText("") end
    if f then
      g.lab:SetText(db.timestamps and paint(COL.stamp, date("%H:%M:%S", f.e.time)) or "")
      g.cell[f.c]:SetText(timelineCell(f.e))
    else
      g.lab:SetText("")
    end
  end
  if scroll > 0 then title:SetText(MD.TitleText() .. " " .. paint(COL.stamp, "(" .. scroll .. " newer)"))
  else title:SetText(MD.TitleText()) end
end

-- one summary line: label + one value per shown player; the best value is tinted green
local function summaryItems()
  local items = {}
  local data = srcData()
  local dur = fightDuration()
  local function fixed(label, fn, plain)
    local vals, best, bestV, withData = {}, nil, 0, 0
    for c = 1, nc do
      local d = data[players[c]]
      local v = d and fn(d) or 0
      vals[c] = v
      if v > 0 then withData = withData + 1 end
      if v > bestV then best, bestV = c, v end
    end
    local cells = {}
    for c = 1, nc do
      local text = plain(vals[c])
      if best == c and withData > 1 then cells[c] = paint(COL.lead, text) else cells[c] = paint(COL.name, text) end
    end
    table.insert(items, { label = paint(COL.me, label), cells = cells })
  end
  fixed("Damage", function(d) return d.dmg end, function(v) return tostring(v) end)
  fixed("DPS", function(d) return d.dmg / dur end, function(v) return string.format("%.1f", v) end)
  fixed("Healing", function(d) return d.heal end, function(v) return tostring(v) end)

  -- spells, biggest total first
  local names, totals = {}, {}
  for c = 1, nc do
    local d = data[players[c]]
    if d then
      for spell, sp in pairs(d.spells) do
        if not totals[spell] then totals[spell] = 0; table.insert(names, spell) end
        totals[spell] = totals[spell] + sp.total
      end
    end
  end
  table.sort(names, function(a, b)
    if totals[a] ~= totals[b] then return totals[a] > totals[b] end
    return a < b
  end)
  for _, spell in ipairs(names) do
    local best, bestV, withData = nil, 0, 0
    for c = 1, nc do
      local d = data[players[c]]
      local sp = d and d.spells[spell]
      if sp and sp.total > 0 then withData = withData + 1 end
      if sp and sp.total > bestV then best, bestV = c, sp.total end
    end
    local cells, kind = {}, "dmg"
    for c = 1, nc do
      local d = data[players[c]]
      local sp = d and d.spells[spell]
      if not sp then
        cells[c] = paint(COL.stamp, "-")
      else
        if sp.kind == "heal" then kind = "heal" end
        -- total, hits, average hit, crit rate; the tail is dropped when the column is narrow
        local text = tostring(sp.total)
        if sp.hits > 0 then
          if budget >= 10 then text = text .. "  " .. sp.hits .. "x" end
          if budget >= 15 then text = text .. "  ~" .. math.floor(sp.total / sp.hits + 0.5) end
          if budget >= 20 then text = text .. "  " .. math.floor(100 * sp.crits / sp.hits + 0.5) .. "%" end
        end
        if sp.misses > 0 and sp.hits == 0 then text = sp.misses .. " miss" end
        if best == c and withData > 1 then cells[c] = paint(COL.lead, text) else cells[c] = paint(COL.name, text) end
      end
    end
    local _, fsize = fontInfo()
    local label = clip(spell, math.floor((LW - 4) / (fsize * 0.55)))
    table.insert(items, { label = paint(kind == "heal" and COL.heal or COL.dim, label), cells = cells })
  end
  return items
end

local function renderSummary()
  local items = summaryItems()
  local maxScroll = table.getn(items) - nRows
  if maxScroll < 0 then maxScroll = 0 end
  if sscroll > maxScroll then sscroll = maxScroll end
  if sscroll < 0 then sscroll = 0 end
  for slot = 1, nRows do
    local row = grid[nRows - slot + 1]   -- slot 1 is the top line
    local item = items[slot + sscroll]
    if item then
      row.lab:SetText(item.label)
      for c = 1, nc do row.cell[c]:SetText(item.cells[c]) end
    else
      row.lab:SetText("")
      for c = 1, nc do row.cell[c]:SetText("") end
    end
  end
  if sscroll > 0 then title:SetText(MD.TitleText() .. " " .. paint(COL.stamp, "(+" .. sscroll .. ")"))
  else title:SetText(MD.TitleText()) end
end

---------------------------------------------------------------- stored fights
local MAX_STORE = 3000
local SPEEDS = { 1, 2, 4, 8 }

local function mmss(t)
  t = math.floor(t + 0.5)
  return string.format("%d:%02d", math.floor(t / 60), math.mod(t, 60))
end
MD.mmss = mmss

function MD.TitleText()
  if not cache then return "Compare" end
  local text = "Stored: " .. clip(cache.seg.name, 22)
  if replay then
    text = text .. " " .. paint(COL.stamp, (replay.playing and ">" or "||") .. " " .. mmss(replay.pos)
      .. "/" .. mmss(cache.seg.dur) .. " x" .. SPEEDS[replay.speed])
  else
    text = text .. " " .. paint(COL.stamp, mmss(cache.seg.dur))
  end
  return text
end

local function fightsChanged()
  if MD.RefreshFights then MD.RefreshFights() end
  dirty = true
end

---------------------------------------------------------------- fight description
local ADDON_VERSION = "2.2"

local function zoneNames()
  local zone, sub = "", ""
  if GetRealZoneText then zone = GetRealZoneText() or "" end
  if zone == "" and GetZoneText then zone = GetZoneText() or "" end
  if GetSubZoneText then sub = GetSubZoneText() or "" end
  return zone, sub
end

local function groupInfo()
  local raid = GetNumRaidMembers()
  if raid > 0 then return "raid", raid end
  local party = GetNumPartyMembers()
  if party > 0 then return "party", party + 1 end
  return "solo", 1
end

-- everyone in your group: name, class, level, raid subgroup
local function rosterSnapshot()
  local list = {}
  local raid = GetNumRaidMembers()
  if raid > 0 and GetRaidRosterInfo then
    for i = 1, raid do
      local name, rank, subgroup, level, class = GetRaidRosterInfo(i)
      if name then table.insert(list, { n = name, c = class, l = level, g = subgroup }) end
    end
  else
    table.insert(list, { n = me, c = UnitClass("player"), l = UnitLevel("player"), g = 1 })
    for i = 1, GetNumPartyMembers() do
      local unit = "party" .. i
      local name = UnitName(unit)
      if name then table.insert(list, { n = name, c = UnitClass(unit), l = UnitLevel(unit), g = 1 }) end
    end
  end
  return list
end

local function captureMeta()
  local zone, sub = zoneNames()
  local gtype, size = groupInfo()
  fmeta = { zone = zone, subzone = sub, groupType = gtype, groupSize = size, roster = rosterSnapshot(), deaths = {} }
  bossKilled, bossKilledT = false, nil
end

-- "%s dies." style game strings -> pattern whose first capture is the name
local function deathPattern(name, fallback)
  local g = getglobal(name) or fallback
  g = string.gsub(g, "%%%d?%$?s", "\1")
  g = escape(g)
  g = string.gsub(g, "\1", "(.+)")
  return "^" .. g .. "$"
end
local KILL_PATS
local function killName(msg)
  if not KILL_PATS then
    KILL_PATS = {
      deathPattern("UNITDIESOTHER", "%s dies."),
      deathPattern("PARTYKILLOTHER", "%s is slain by %s!"),
      deathPattern("SELFKILLOTHER", "You have slain %s!"),
    }
  end
  for _, p in ipairs(KILL_PATS) do
    local s, e, name = string.find(msg, p)
    if name then return name end
  end
  return nil
end

-- closes an open sequence (boss died, timeout, left the zone) and stores it like a normal fight end
local function releaseSequence(why)
  if not sequenceHold then return end
  local boss = sequenceHold
  sequenceHold, holdSince = nil, nil
  if why then say(boss .. " sequence closed: " .. why .. ".") end
  if not inCombat then
    if not storedThis and (db.autoAll or (segBoss and db.autoBoss)) then pendingAt = GetTime() + 1.5 end
    if MD.SyncFightEnded then MD.SyncFightEnded() end
  end
end

-- boss and group member deaths during a fight
function MD.OnDeath(ev, msg)
  if not fmeta or not msg then return end
  local name = killName(msg)
  if not name then return end
  if ev == "CHAT_MSG_COMBAT_FRIENDLY_DEATH" then
    table.insert(fmeta.deaths, { n = name, t = GetTime() })
  elseif segBoss and name == segBoss then
    bossKilled, bossKilledT = true, GetTime()
    if sequenceHold then
      fightEndT = GetTime()
      releaseSequence("he died")
    end
  end
end

function MD.OnPlayerDead()
  if fmeta then table.insert(fmeta.deaths, { n = me, t = GetTime() }) end
end

-- Packs the actions of the current fight into flat number lists (small in the saved file).
-- name/boss are optional; returns the stored fight or nil when there was nothing to store.
function MD.StoreFight(name, boss, keep)
  if not db then return nil end
  local t0 = fightStartT
  local list = {}
  for i = 1, table.getn(feed) do
    local e = feed[i]
    if not t0 or e.t >= t0 then table.insert(list, e) end
  end
  local count = table.getn(list)
  if count == 0 then return nil end
  while count > MAX_STORE do table.remove(list, 1); count = count - 1 end
  t0 = list[1].t
  if fightStartT and fightStartT < t0 and fightStartT > t0 - 30 then t0 = fightStartT end

  local players, spells, labels, pidx, sidx, lidx = {}, {}, {}, {}, {}, {}
  local ev = {}
  local pdmg, pheal = {}, {}
  for i = 1, count do
    local e = list[i]
    if not pidx[e.player] then table.insert(players, e.player); pidx[e.player] = table.getn(players) end
    if not sidx[e.spell] then table.insert(spells, e.spell); sidx[e.spell] = table.getn(spells) end
    local kind, amount = 1, e.amount
    if e.kind == "heal" then kind = 2
    elseif e.kind == "miss" then
      kind = 3
      local l = e.label or "Miss"
      if not lidx[l] then table.insert(labels, l); lidx[l] = table.getn(labels) end
      amount = lidx[l]
    end
    if kind == 1 then pdmg[e.player] = (pdmg[e.player] or 0) + amount
    elseif kind == 2 then pheal[e.player] = (pheal[e.player] or 0) + amount end
    table.insert(ev, math.floor((e.t - t0) * 10 + 0.5))
    table.insert(ev, pidx[e.player])
    table.insert(ev, sidx[e.spell])
    table.insert(ev, kind)
    table.insert(ev, amount)
    table.insert(ev, e.crit and 1 or (e.glance and 2 or 0))
  end

  local last = list[count].t - t0
  local dur = last
  if fightStartT then
    local stop = fightEndT
    if inCombat or not stop or stop < fightStartT then stop = GetTime() end
    if stop - t0 > dur then dur = stop - t0 end
  end
  if dur < 1 then dur = 1 end

  local best, bestV = nil, -1
  for target, v in pairs(tdmg) do
    if v > bestV then best, bestV = target, v end
  end
  local seg = {
    name = name or segBoss or best or "Fight",
    boss = (boss or segBoss ~= nil) and true or false,
    time = time() - math.floor(GetTime() - t0 + 0.5),
    dur = dur, n = count,
    players = players, spells = spells, labels = labels, ev = ev,
    keep = keep and true or nil, -- stored by hand: never dropped by the limit while others can go
  }
  -- description of the fight for the web side (see DATA-FORMAT.md)
  if not fmeta then captureMeta() end
  local classOf = {}
  for _, r in ipairs(fmeta.roster) do classOf[r.n] = r.c end
  local realm = GetRealmName and GetRealmName() or ""
  seg.v = 2
  seg.id = realm .. "-" .. me .. "-" .. seg.time
  seg.addon = "MonTalKombat " .. ADDON_VERSION
  seg.rec = { name = me, realm = realm, class = UnitClass("player"), level = UnitLevel("player") }
  seg.zone, seg.subzone = fmeta.zone, fmeta.subzone
  seg.groupType, seg.groupSize, seg.roster = fmeta.groupType, fmeta.groupSize, fmeta.roster
  seg.bossName = segBoss
  if segBoss then
    if bossKilled then seg.outcome = "kill" elseif inCombat then seg.outcome = "partial" else seg.outcome = "wipe" end
  else
    seg.outcome = ""
  end
  if bossKilledT then seg.killedAt = math.floor((bossKilledT - t0) * 10 + 0.5) end
  local clips = {}
  for _, c in ipairs(clipFeed) do
    if c.t >= t0 - 1 then
      local at = math.floor((c.t - t0) * 10 + 0.5)
      if at < 0 then at = 0 end
      table.insert(clips, { t = at, s = c.s, d = math.floor(c.d * 100 + 0.5), c = c.c })
    end
  end
  if table.getn(clips) > 0 then seg.clips = clips end
  seg.clipSource = clipSource
  seg.pinfo = {}
  for i, p in ipairs(players) do
    seg.pinfo[i] = { c = classOf[p], d = pdmg[p] or 0, h = pheal[p] or 0 }
  end
  seg.deaths = {}
  for _, d in ipairs(fmeta.deaths) do
    table.insert(seg.deaths, { n = d.n, t = math.floor((d.t - t0) * 10 + 0.5) })
  end
  seg.enemies = {}
  local names = {}
  for target in pairs(tdmg) do table.insert(names, target) end
  table.sort(names, function(a, b) return tdmg[a] > tdmg[b] end)
  for i = 1, table.getn(names) do
    if i > 10 then break end
    table.insert(seg.enemies, { n = names[i], d = tdmg[names[i]] })
  end
  if GetBuildInfo then
    local version, build = GetBuildInfo()
    seg.client = tostring(version) .. " (" .. tostring(build) .. ")"
  end
  if MD.ClaimPeers then MD.ClaimPeers(seg) end
  table.insert(db.fights, seg)
  MD.TrimFights()
  if not inCombat then storedThis = true; sequenceHold, holdSince = nil, nil end
  fightsChanged()
  return seg
end

-- drops fights over the limit: the oldest non-boss fight first when keepBosses is on, else the oldest
function MD.TrimFights()
  local limit = db.maxFights or 50
  while table.getn(db.fights) > limit do
    local victim = nil
    -- first choice: oldest fight that is neither kept by hand nor (with keepBosses) a boss
    for i = 1, table.getn(db.fights) do
      local f = db.fights[i]
      if not f.keep and not (db.keepBosses and f.boss) then victim = i; break end
    end
    -- then the oldest boss fight that was not kept by hand
    if not victim then
      for i = 1, table.getn(db.fights) do
        if not db.fights[i].keep then victim = i; break end
      end
    end
    -- everything is kept by hand: the limit still wins, oldest goes
    if not victim then victim = 1 end
    MD.DeleteFight(victim)
  end
end

-- stored fight -> list of actions like the live feed has
local function expand(seg)
  local all = {}
  local ev = seg.ev
  for i = 1, seg.n do
    local b = (i - 1) * 6
    local off = ev[b + 1] / 10
    local kind = ev[b + 4]
    local e = {
      player = seg.players[ev[b + 2]], spell = seg.spells[ev[b + 3]],
      kind = "dmg", amount = ev[b + 5], crit = (ev[b + 6] == 1), glance = (ev[b + 6] == 2),
      time = seg.time + math.floor(off), off = off,
    }
    if kind == 2 then e.kind = "heal"
    elseif kind == 3 then e.kind = "miss"; e.label = seg.labels[e.amount]; e.amount = 0 end
    all[i] = e
  end
  return all
end

-- players whose own addon sent a summary: that summary is the truth for them, the locally recorded actions are ignored
local function syncedSet(seg)
  local set = nil
  if seg.peers then
    for _, name in ipairs(seg.players) do
      if seg.peers[name] then set = set or {}; set[name] = true end
    end
  end
  return set
end

-- put the synced totals of those players into the displayed data
local function injectPeers()
  if not cache or not cache.synced then return end
  for name in pairs(cache.synced) do
    local p = cache.seg.peers[name]
    local d = { spells = {}, dmg = p.d or 0, heal = p.h or 0 }
    for _, r in ipairs(MD.DecodeSummary(p.s)) do
      d.spells[r.name] = { kind = r.kind, hits = r.hits, crits = r.crits, glances = r.glances,
        misses = r.miss + r.dodge + r.parry + r.other, dodges = r.dodge, parries = r.parry, others = r.other,
        total = r.total, min = r.min, max = r.max }
    end
    cache.data[name] = d
  end
end

local function openFight(idx)
  local seg = db.fights[idx]
  if not seg then return nil end
  local all = expand(seg)
  local synced = syncedSet(seg)
  if synced then
    local kept = {}
    for _, e in ipairs(all) do if not synced[e.player] then table.insert(kept, e) end end
    all = kept
  end
  cache = { idx = idx, seg = seg, feed = all, cnt = table.getn(all), synced = synced, n = 0, data = {}, dur = seg.dur, players = seg.players }
  replay = nil
  scroll, sscroll = 0, 0
  return cache
end

function MD.ViewFight(idx)
  if not openFight(idx) then return end
  MD.ShowWindow()
  for i = 1, cache.cnt do accumulate(cache.data, cache.feed[i]) end
  injectPeers()
  cache.n = cache.cnt
  MD.Layout()
  fightsChanged()
end

function MD.StartReplay(idx)
  if not openFight(idx) then return end
  MD.ShowWindow()
  cache.dur = 1
  replay = { pos = 0, speed = 1, playing = true, i = 0 }
  MD.Layout()
  fightsChanged()
end

function MD.ViewLive()
  if not cache then return end
  cache, replay = nil, nil
  scroll, sscroll = 0, 0
  MD.Layout()
  fightsChanged()
end

local function advance(dt)
  local r = replay
  local total = cache.cnt
  r.pos = r.pos + dt
  local added = 0
  while r.i < total and cache.feed[r.i + 1].off <= r.pos do
    r.i = r.i + 1
    accumulate(cache.data, cache.feed[r.i])
    added = added + 1
  end
  cache.n = r.i
  if scroll > 0 then scroll = scroll + added end
  if r.pos >= cache.seg.dur and r.i >= total then
    r.pos = cache.seg.dur
    r.playing = false
    injectPeers()      -- the synced players' own totals appear once the replay is over
  end
  cache.dur = r.pos
  if cache.dur < 1 then cache.dur = 1 end
  dirty = true
end

function MD.TogglePause()
  if not replay then return end
  if replay.playing then
    replay.playing = false
  elseif replay.i >= cache.cnt and replay.pos >= cache.seg.dur then
    MD.StartReplay(cache.idx)      -- finished: play again from the start
    return
  else
    replay.playing = true
  end
  fightsChanged()
end

function MD.CycleSpeed()
  if not replay then return end
  replay.speed = replay.speed + 1
  if replay.speed > table.getn(SPEEDS) then replay.speed = 1 end
  fightsChanged()
end

function MD.ReplayInfo()
  return replay, SPEEDS
end

function MD.DeleteFight(idx)
  if not db.fights[idx] then return end
  if cache then
    if cache.idx == idx then MD.ViewLive()
    elseif cache.idx > idx then cache.idx = cache.idx - 1 end
  end
  table.remove(db.fights, idx)
  fightsChanged()
end

function MD.DeleteAllFights()
  db.fights = {}
  MD.ViewLive()
  fightsChanged()
end

function MD.Viewing() return cache end
function MD.Me() return me end

---------------------------------------------------------------- boss detection
local function isBoss(unit)
  if not UnitExists(unit) or not UnitCanAttack("player", unit) then return false end
  local c = UnitClassification(unit)
  if c == "worldboss" then return true end
  return UnitLevel(unit) == -1 and c ~= "normal" and c ~= "trivial" and c ~= nil
end

local function scanBoss()
  if segBoss then return end
  local units = { "target", "targettarget", "pettarget" }
  local raid = GetNumRaidMembers()
  if raid > 0 then
    for i = 1, raid do table.insert(units, "raid" .. i .. "target") end
  else
    for i = 1, GetNumPartyMembers() do table.insert(units, "party" .. i .. "target") end
  end
  for _, unit in ipairs(units) do
    if isBoss(unit) then
      segBoss = UnitName(unit) or "Boss"
      return
    end
    -- named sequence bosses are not always classified as bosses
    if UnitExists(unit) and UnitCanAttack("player", unit) and SEQUENCE_BOSSES[UnitName(unit) or ""] then
      segBoss = UnitName(unit)
      return
    end
  end
end

local function runPending()
  pendingAt = nil
  if not storedThis and (db.autoAll or (db.autoBoss and segBoss)) then
    local seg = MD.StoreFight(nil, segBoss ~= nil)
    if seg then say("stored " .. (seg.boss and "boss fight" or "fight") .. ": " .. seg.name .. " (" .. mmss(seg.dur) .. ")") end
  end
end

-- cumulative damage per player of the stored fight, for fast rolling-DPS lookups
local function buildSeries()
  local ser = {}
  for _, name in ipairs(cache.players) do ser[name] = { offs = {}, cum = {}, n = 0 } end
  for i = 1, cache.cnt do
    local e = cache.feed[i]
    if e.kind == "dmg" then
      local t = ser[e.player]
      t.n = t.n + 1
      t.offs[t.n] = e.off
      t.cum[t.n] = (t.cum[t.n - 1] or 0) + e.amount
    end
  end
  cache.series = ser
end

local function cumAt(t, x)
  local lo, hi = 0, t.n
  while lo < hi do
    local mid = math.floor((lo + hi + 1) / 2)
    if t.offs[mid] <= x then lo = mid else hi = mid - 1 end
  end
  if lo == 0 then return 0 end
  return t.cum[lo]
end

local function updateDpsBar()
  if not (cache and replay) then dpsBar:Hide() return end
  dpsBar:Show()
  if not cache.series then buildSeries() end
  local W = db.dpsWindow == 2 and 2 or 1
  local span = db.dpsSpan or 30
  dpsLabel.text:SetText("DPS " .. W .. "s")
  spanLabel.text:SetText(span .. "s view")
  local pw = plot:GetWidth()
  if type(pw) ~= "number" or pw < 40 then pw = 300 end
  local ph = plot:GetHeight()
  if type(ph) ~= "number" or ph < 20 then ph = 70 end
  local P = math.floor(pw / GRAPH_STEP)
  if P < 8 then P = 8 end
  local pos = replay.pos
  -- values[c][k]; points in the future (t > pos) are not drawn
  local vals, vmax = {}, 1
  for c = 1, nc do
    local ser = cache.series[players[c]]
    vals[c] = {}
    for k = 1, P do
      local t = pos - span + (k - 1) * span / (P - 1)
      if t <= pos and ser then
        local v = (cumAt(ser, t) - cumAt(ser, t - W)) / W
        if t < 0 then v = 0 end
        vals[c][k] = v
        if v > vmax then vmax = v end
      end
    end
  end
  replay.peak = replay.peak or {}
  local text = ""
  for c = 1, nc do
    local name = players[c]
    local now = vals[c][P] or 0
    if now > (replay.peak[name] or 0) then replay.peak[name] = now end
    local col = LINE_COL[c] or LINE_COL[1]
    text = text .. paint(col, name .. " " .. string.format("%.0f", now)) .. paint(COL.stamp, " pk " .. string.format("%.0f", replay.peak[name] or 0)) .. "   "
  end
  legend:SetText(text)
  axisTop:SetText(string.format("%.0f", vmax))
  axisBottom:SetText("0")
  for c = 1, nc do
    lineTex[c] = lineTex[c] or {}
    local col = LINE_COL[c] or LINE_COL[1]
    local prevY
    for k = 1, P do
      local v = vals[c][k]
      local tx = lineTex[c][k]
      if v then
        if not tx then
          tx = plot:CreateTexture(nil, "ARTWORK")
          lineTex[c][k] = tx
        end
        local y = math.floor(v / vmax * (ph - 3) + 0.5)
        local lo, hi = y, y
        if prevY then
          if prevY < y then lo = prevY else hi = prevY end
        end
        tx:SetTexture(col[1], col[2], col[3], 0.95)
        tx:ClearAllPoints()
        tx:SetPoint("BOTTOMLEFT", plot, "BOTTOMLEFT", (k - 1) * GRAPH_STEP, lo)
        tx:SetWidth(GRAPH_STEP)
        tx:SetHeight(hi - lo + 2)
        tx:Show()
        prevY = y
      elseif tx then
        tx:Hide()
      end
    end
    for k = P + 1, table.getn(lineTex[c]) do lineTex[c][k]:Hide() end
  end
  for c = nc + 1, table.getn(lineTex) do
    for k = 1, table.getn(lineTex[c]) do lineTex[c][k]:Hide() end
  end
end

function MD.Render()
  if not db or table.getn(grid) < nRows then return end
  if db.view == "summary" then renderSummary() else renderTimeline() end
  if cache then liveBtn:Show() else liveBtn:Hide() end
  updateDpsBar()
  if table.getn(roster) <= 1 and not cache then
    empty:SetText(paint(COL.dim, "No group member shares your class.\nYour own actions are still tracked."))
    if table.getn(feed) == 0 then empty:Show() else empty:Hide() end
  else
    empty:Hide()
  end
end

function MD.SetView(view)
  db.view = view
  MD.Layout()
end

main:SetScript("OnSizeChanged", function() MD.Layout() end)
main:SetScript("OnMouseWheel", function()
  if db.view == "summary" then
    if arg1 > 0 then
      if IsShiftKeyDown() then sscroll = 0 else sscroll = sscroll - 1 end
    else
      if IsShiftKeyDown() then sscroll = 100000 else sscroll = sscroll + 1 end
    end
  else
    if arg1 > 0 then
      if IsShiftKeyDown() then scroll = 100000 else scroll = scroll + 1 end
    else
      if IsShiftKeyDown() then scroll = 0 else scroll = scroll - 1 end
    end
  end
  MD.Render()
end)

local acc, scanAcc = 0, 0
local function onUpdate()
  if not db then return end
  if MD.SyncTick then MD.SyncTick(arg1) end
  if replay and replay.playing then advance(arg1 * SPEEDS[replay.speed]) end
  if pendingAt and GetTime() >= pendingAt then runPending() end
  if sequenceHold and holdSince and not inCombat and GetTime() - holdSince > SEQUENCE_TIMEOUT then
    releaseSequence("no combat for " .. math.floor(SEQUENCE_TIMEOUT / 60) .. " minutes")
  end
  if inCombat and not segBoss then
    scanAcc = scanAcc + arg1
    if scanAcc >= 1 then scanAcc = 0; scanBoss() end
  end
  acc = acc + arg1
  if acc < 0.2 then return end
  acc = 0
  if dirty and db.shown then
    dirty = false
    MD.Render()
  end
end

-- your own numbers for the current fight, for the group sync (nil when you did nothing)
function MD.LiveSummary()
  if not fightStartT then return nil end
  local tmp = {}
  for i = 1, table.getn(feed) do
    local e = feed[i]
    if e.player == me and e.t >= fightStartT then accumulate(tmp, e) end
  end
  local d = tmp[me]
  if not d then return nil end
  local stop = fightEndT or GetTime()
  if stop < fightStartT then stop = GetTime() end
  return {
    st = math.floor(time() - (GetTime() - fightStartT) + 0.5), dur = stop - fightStartT,
    class = UnitClass("player"), dmg = d.dmg, heal = d.heal, spells = d.spells,
  }
end

function MD.InCombat() return inCombat end

function MD.OnRoster()
  if MD.SyncRoster then MD.SyncRoster() end
  if db then MD.Layout() end
  if MD.RefreshOptions then MD.RefreshOptions() end
end

---------------------------------------------------------------- events
local EVENTS = {
  "CHAT_MSG_COMBAT_SELF_HITS", "CHAT_MSG_COMBAT_SELF_MISSES",
  "CHAT_MSG_SPELL_SELF_DAMAGE", "CHAT_MSG_SPELL_SELF_BUFF",
  "CHAT_MSG_SPELL_PERIODIC_SELF_DAMAGE", "CHAT_MSG_SPELL_PERIODIC_SELF_BUFFS",
  "CHAT_MSG_COMBAT_PARTY_HITS", "CHAT_MSG_COMBAT_PARTY_MISSES",
  "CHAT_MSG_SPELL_PARTY_DAMAGE", "CHAT_MSG_SPELL_PARTY_BUFF",
  "CHAT_MSG_SPELL_PERIODIC_PARTY_DAMAGE", "CHAT_MSG_SPELL_PERIODIC_PARTY_BUFFS",
  "CHAT_MSG_COMBAT_FRIENDLYPLAYER_HITS", "CHAT_MSG_COMBAT_FRIENDLYPLAYER_MISSES",
  "CHAT_MSG_SPELL_FRIENDLYPLAYER_DAMAGE", "CHAT_MSG_SPELL_FRIENDLYPLAYER_BUFF",
  "CHAT_MSG_SPELL_PERIODIC_FRIENDLYPLAYER_DAMAGE", "CHAT_MSG_SPELL_PERIODIC_FRIENDLYPLAYER_BUFFS",
}

local frame = CreateFrame("Frame")
frame:SetScript("OnUpdate", onUpdate)     -- the window may be hidden; replays and auto-store still run
frame:RegisterEvent("VARIABLES_LOADED")
frame:RegisterEvent("PLAYER_ENTERING_WORLD")
frame:RegisterEvent("PARTY_MEMBERS_CHANGED")
frame:RegisterEvent("RAID_ROSTER_UPDATE")
frame:RegisterEvent("PLAYER_REGEN_DISABLED")
frame:RegisterEvent("PLAYER_REGEN_ENABLED")
frame:RegisterEvent("PLAYER_TARGET_CHANGED")
frame:RegisterEvent("PLAYER_DEAD")
frame:RegisterEvent("CHAT_MSG_ADDON")
frame:RegisterEvent("CHAT_MSG_COMBAT_HOSTILE_DEATH")
frame:RegisterEvent("CHAT_MSG_COMBAT_FRIENDLY_DEATH")
for _, ev in ipairs(EVENTS) do frame:RegisterEvent(ev) end

local function load()
  if type(MonTalKombatDB) ~= "table" then MonTalKombatDB = {} end
  if type(MonTalKombatDB.compare) ~= "table" then MonTalKombatDB.compare = {} end
  local saved = MonTalKombatDB.compare
  for k, v in pairs(defaults()) do
    if saved[k] == nil then saved[k] = v end
  end
  db = saved
  MD.db = db
  restorePosition()
  MD.RefreshRoster()
  MD.ApplyFont()
  if db.shown then main:Show() else main:Hide() end
  if MonTalKombat.RefreshBar then MonTalKombat.RefreshBar() end
end

frame:SetScript("OnEvent", function()
  if event == "VARIABLES_LOADED" then
    load()
  elseif not db then
    return
  elseif event == "PLAYER_ENTERING_WORLD" then
    inCombat = UnitAffectingCombat("player") and true or false
    if inCombat and not fightStartT then fightStartT = GetTime() end
    alpha = inCombat and ALPHA_COMBAT or ALPHA_IDLE
    paintFrame()
    MD.RefreshRoster()
    MD.ApplyFont()
    if sequenceHold and fmeta and GetRealZoneText and GetRealZoneText() ~= fmeta.zone then
      releaseSequence("you left the zone")
    end
  elseif event == "PARTY_MEMBERS_CHANGED" or event == "RAID_ROSTER_UPDATE" then
    MD.RefreshRoster()
  elseif event == "PLAYER_TARGET_CHANGED" then
    if inCombat then scanBoss() end
  elseif event == "PLAYER_REGEN_DISABLED" then
    if sequenceHold then
      -- the sequence goes on: same fight, nothing is reset
      inCombat = true
      alpha = ALPHA_COMBAT
      paintFrame()
      fightEndT, holdSince = nil, nil
      segStart = GetTime()
    else
    if pendingAt then runPending() end
    if MD.SyncCombatStart then MD.SyncCombatStart() end
    inCombat = true
    alpha = ALPHA_COMBAT
    paintFrame()
    fightStartT, fightEndT = GetTime(), nil
    segBoss, storedThis, tdmg = nil, false, {}
    captureMeta()
    if db.autoReset then MD.Reset() end
    segStart = GetTime()
    scanBoss()
    end
  elseif event == "PLAYER_REGEN_ENABLED" then
    inCombat = false
    fightEndT = GetTime()
    if segBoss and SEQUENCE_BOSSES[segBoss] and not bossKilled then
      -- the sequence stays open until he dies
      sequenceHold, holdSince = segBoss, GetTime()
      say(segBoss .. ": sequence stays open until he dies.")
    else
      if not storedThis and (db.autoAll or (segBoss and db.autoBoss)) then pendingAt = GetTime() + 1.5 end
      if MD.SyncFightEnded then MD.SyncFightEnded() end
    end
    alpha = ALPHA_IDLE
    paintFrame()
    if segStart then fightTime = fightTime + (GetTime() - segStart); segStart = nil end
    dirty = true
  elseif event == "CHAT_MSG_ADDON" then
    if MD.SyncReceive then MD.SyncReceive(arg1, arg2, arg3, arg4) end
  elseif event == "PLAYER_DEAD" then
    MD.OnPlayerDead()
  elseif event == "CHAT_MSG_COMBAT_HOSTILE_DEATH" or event == "CHAT_MSG_COMBAT_FRIENDLY_DEATH" then
    MD.OnDeath(event, arg1)
  elseif not db.trackOthers and not string.find(event, "_SELF_") then
    return      -- other players' messages are not needed when only you are tracked
  else
    MD.Parse(event, arg1)
  end
end)

---------------------------------------------------------------- slash
-- Feeds the game's own sample sentences through the parser, with a made-up same-class player.
local function selfTest()
  local buddy = "Test Buddy"
  tracked[buddy] = true
  table.insert(roster, buddy)
  local tests = {
    { "CHAT_MSG_COMBAT_SELF_HITS", "COMBATHITSELFOTHER", "Boar", 120 },
    { "CHAT_MSG_COMBAT_SELF_HITS", "COMBATHITCRITSELFOTHER", "Boar", 240 },
    { "CHAT_MSG_SPELL_SELF_DAMAGE", "SPELLLOGSCHOOLSELFOTHER", "Arcane Shot", "Boar", 310, "Arcane" },
    { "CHAT_MSG_SPELL_SELF_BUFF", "HEALEDCRITSELFSELF", "Renew", 80 },
    { "CHAT_MSG_COMBAT_PARTY_HITS", "COMBATHITOTHEROTHER", buddy, "Boar", 100 },
    { "CHAT_MSG_COMBAT_PARTY_HITS", "COMBATHITCRITOTHEROTHER", buddy, "Boar", 200 },
    { "CHAT_MSG_SPELL_PARTY_DAMAGE", "SPELLLOGOTHEROTHER", buddy, "Arcane Shot", "Boar", 280 },
    { "CHAT_MSG_SPELL_PARTY_DAMAGE", "SPELLLOGCRITSCHOOLOTHEROTHER", buddy, "Arcane Shot", "Boar", 560, "Arcane" },
    { "CHAT_MSG_SPELL_PERIODIC_PARTY_DAMAGE", "PERIODICAURADAMAGEOTHEROTHER", "Boar", 30, "Nature", buddy, "Serpent Sting" },
    { "CHAT_MSG_SPELL_PARTY_BUFF", "HEALEDOTHEROTHER", buddy, "Renew", "Tank", 90 },
    { "CHAT_MSG_SPELL_PARTY_BUFF", "HEALEDCRITOTHERSELF", buddy, "Flash Heal", 400 },
    { "CHAT_MSG_COMBAT_PARTY_MISSES", "VSDODGEOTHEROTHER", buddy, "Boar" },
    { "CHAT_MSG_SPELL_PARTY_DAMAGE", "SPELLRESISTEDOTHEROTHER", buddy, "Arcane Shot", "Boar" },
  }
  local ok, bad = 0, 0
  for _, t in ipairs(tests) do
    local fmt = getglobal(t[2])
    if fmt then
      local msg = string.format(fmt, t[3], t[4], t[5], t[6], t[7], t[8])
      if MD.Parse(t[1], msg) then ok = ok + 1 else bad = bad + 1; say("not understood: " .. msg) end
    else
      say("this client has no " .. t[2])
    end
  end
  say(formatCount .. " message formats loaded; test sentences understood: " .. ok .. ", not: " .. bad
    .. ". 'Test Buddy' disappears at the next roster change; /mtk compare reset clears the data.")
  MD.Layout()
end
MD.SelfTest = selfTest

function MD.ResetPosition()
  local d = defaults()
  db.x, db.y, db.width, db.height = nil, nil, d.width, d.height
  restorePosition()
  MD.Layout()
end

function MD.ShowAll()
  db.hidden = {}
  MD.Layout()
end

function MD.Roster() return roster end

-- the small panel under the log window shows the auto-store state
function MD.AutoStoreToggle()
  if not db then return end
  db.autoAll = not db.autoAll
  if MonTalKombat.RefreshBar then MonTalKombat.RefreshBar() end
  if MD.RefreshOptions then MD.RefreshOptions() end
end

function MD.ShowWindow()
  if not db then return end
  db.shown = true
  main:Show()
  dirty = true
  MD.Layout()
end

function MD.HideWindow()
  if not db then return end
  db.shown = false
  main:Hide()
end

function MD.ToggleWindow()
  if not db then return end
  if db.shown then MD.HideWindow() else MD.ShowWindow() end
end

-- called by /mtk for everything about the comparison window
function MD.Slash(msg)
  msg = string.lower(msg or "")
  if msg == "" then MD.ShowOptions() return end
  local cmd, arg = msg, ""
  local s, e, a, b = string.find(msg, "^(%S+)%s+(.*)$")
  if s then cmd, arg = a, b end
  if cmd == "timeline" or cmd == "summary" then
    MD.ShowWindow()
    MD.SetView(cmd)
  elseif cmd == "reset" or cmd == "clear" then
    MD.Reset()
    MD.Render()
    say("current fight cleared.")
  elseif cmd == "fights" then
    MD.ShowFights()
  elseif cmd == "store" then
    local seg = MD.StoreFight(arg ~= "" and arg or nil, false, true)
    if seg then say("stored: " .. seg.name .. " (" .. MD.mmss(seg.dur) .. ")") else say("nothing to store yet.") end
  elseif cmd == "live" then
    MD.ViewLive()
  elseif cmd == "view" or cmd == "replay" then
    local n = tonumber(arg) or table.getn(db.fights)
    if not db.fights[n] then say("no stored fight " .. tostring(n) .. ". /mtk fights lists them.")
    elseif cmd == "view" then MD.ViewFight(n) else MD.StartReplay(n) end
  elseif cmd == "analyze" and arg == "all" then
    if not MD.ShowAnalysisAll() then say("nothing stored yet.") end
  elseif cmd == "analyze" then
    local n = tonumber(arg) or table.getn(db.fights)
    if db.fights[n] then MD.ShowAnalysis(n) else say("no stored fight " .. tostring(n) .. ".") end
  elseif cmd == "pause" then
    MD.TogglePause()
  elseif cmd == "delete" then
    if arg == "all" then MD.DeleteAllFights()
    elseif db.fights[tonumber(arg) or 0] then MD.DeleteFight(tonumber(arg))
    else say("/mtk delete N or /mtk delete all") end
  elseif cmd == "show" then
    MD.ShowAll()
  elseif cmd == "lock" or cmd == "unlock" then
    db.locked = (cmd == "lock")
    say("window " .. cmd .. "ed.")
  elseif cmd == "position" then
    MD.ResetPosition()
  elseif cmd == "size" then
    local n = tonumber(arg)
    if n and (n == 0 or (n >= 6 and n <= 24)) then
      db.fontSize = n
      MD.ApplyFont()
    else
      say("/mtk compare size 6-24, or 0 for the chat font size.")
    end
  elseif cmd == "test" then
    selfTest()
  elseif cmd == "sync" and arg == "announce" then
    db.syncAnnounce = not db.syncAnnounce
    say("sync announcements " .. (db.syncAnnounce and "on" or "off") .. ".")
    if MD.RefreshOptions then MD.RefreshOptions() end
  elseif cmd == "sync" then
    MD.SyncStatus()
  elseif cmd == "export" then
    local n = tonumber(arg)
    if arg == "all" then MD.ShowExport(nil)
    elseif n then MD.ShowExport(n)
    elseif table.getn(db.fights) > 0 then MD.ShowExport(table.getn(db.fights))
    else say("nothing stored yet.") end
  elseif cmd == "options" then
    MD.ShowOptions()
  elseif cmd == "track" then
    db.trackOthers = not db.trackOthers
    MD.RefreshRoster()
    say("tracking other same-class players " .. (db.trackOthers and "on" or "off"))
  else
    say("/mtk compare [options, sync, export N|all, timeline, summary, fights, store [name], analyze N, view N, replay N, pause, live, delete N|all, reset, show, track, lock, unlock, position, size N, test]")
  end
end
