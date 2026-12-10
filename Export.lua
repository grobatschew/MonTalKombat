-- MonTalKombat: stored fights as JSON, for a web interface (copy the text out of the window)
local MD = MonTalKombat.Compare

---------------------------------------------------------------- JSON writing
local function str(s)
  s = tostring(s)
  s = string.gsub(s, "\\", "\\\\")
  s = string.gsub(s, "\"", "\\\"")
  s = string.gsub(s, "[%c]", function(c) return string.format("\\u%04x", string.byte(c)) end)
  return "\"" .. s .. "\""
end

local function num(n)
  if n == nil then return "null" end
  if n == math.floor(n) then return string.format("%d", n) end
  return string.format("%.2f", n)
end

local function opt(s)
  if s == nil or s == "" then return "null" end
  return str(s)
end

local function list(items)
  return "[" .. table.concat(items, ",") .. "]"
end

local function iso(t)
  return date("%Y-%m-%dT%H:%M:%S", t)
end

-- one stored fight -> JSON text (schema 2; older fights get what they have)
function MD.FightJSON(seg)
  local parts = {}
  local function add(key, value) table.insert(parts, str(key) .. ":" .. value) end

  add("schema", "2")
  add("id", opt(seg.id))
  add("addon", opt(seg.addon))
  add("client", opt(seg.client))
  local rec = seg.rec or {}
  add("recordedBy", "{" .. str("name") .. ":" .. opt(rec.name) .. "," .. str("realm") .. ":" .. opt(rec.realm) .. ","
    .. str("class") .. ":" .. opt(rec.class) .. "," .. str("level") .. ":" .. num(rec.level) .. "}")

  local f = {}
  table.insert(f, str("name") .. ":" .. str(seg.name))
  table.insert(f, str("boss") .. ":" .. (seg.boss and "true" or "false"))
  table.insert(f, str("bossName") .. ":" .. opt(seg.bossName))
  table.insert(f, str("outcome") .. ":" .. opt(seg.outcome))
  table.insert(f, str("startEpoch") .. ":" .. num(seg.time))
  table.insert(f, str("startLocal") .. ":" .. str(iso(seg.time)))
  table.insert(f, str("durationSec") .. ":" .. num(seg.dur))
  table.insert(f, str("zone") .. ":" .. opt(seg.zone))
  table.insert(f, str("subzone") .. ":" .. opt(seg.subzone))
  table.insert(f, str("groupType") .. ":" .. opt(seg.groupType))
  table.insert(f, str("groupSize") .. ":" .. num(seg.groupSize))
  table.insert(f, str("bossKilledAtSec") .. ":" .. (seg.killedAt and num(seg.killedAt / 10) or "null"))
  add("fight", "{" .. table.concat(f, ",") .. "}")

  local enemies = {}
  for _, e in ipairs(seg.enemies or {}) do
    table.insert(enemies, "{" .. str("name") .. ":" .. str(e.n) .. "," .. str("damage") .. ":" .. num(e.d) .. "}")
  end
  add("enemies", list(enemies))

  local players = {}
  for i, name in ipairs(seg.players) do
    local info = seg.pinfo and seg.pinfo[i] or {}
    local pe = seg.peers and seg.peers[name]
    if pe then info = { c = pe.c or info.c, d = pe.d, h = pe.h } end   -- the player's own numbers win
    table.insert(players, "{" .. str("name") .. ":" .. str(name) .. "," .. str("class") .. ":" .. opt(info.c) .. ","
      .. str("damage") .. ":" .. num(info.d) .. "," .. str("healing") .. ":" .. num(info.h) .. "}")
  end
  add("players", list(players))

  local roster = {}
  for _, r in ipairs(seg.roster or {}) do
    table.insert(roster, "{" .. str("name") .. ":" .. str(r.n) .. "," .. str("class") .. ":" .. opt(r.c) .. ","
      .. str("level") .. ":" .. num(r.l) .. "," .. str("subgroup") .. ":" .. num(r.g) .. "}")
  end
  add("roster", list(roster))

  local peers = {}
  local pnames = {}
  for name in pairs(seg.peers or {}) do table.insert(pnames, name) end
  table.sort(pnames)
  for _, name in ipairs(pnames) do
    local p = seg.peers[name]
    local abilities = {}
    for _, r in ipairs(MD.DecodeSummary(p.s)) do
      table.insert(abilities, "{" .. str("name") .. ":" .. str(r.name) .. "," .. str("kind") .. ":" .. str(r.kind == "heal" and "heal" or "damage") .. ","
        .. str("hits") .. ":" .. num(r.hits) .. "," .. str("crits") .. ":" .. num(r.crits) .. "," .. str("glances") .. ":" .. num(r.glances) .. ","
        .. str("miss") .. ":" .. num(r.miss) .. "," .. str("dodge") .. ":" .. num(r.dodge) .. "," .. str("parry") .. ":" .. num(r.parry) .. ","
        .. str("otherAvoided") .. ":" .. num(r.other) .. "," .. str("total") .. ":" .. num(r.total) .. ","
        .. str("min") .. ":" .. num(r.min) .. "," .. str("max") .. ":" .. num(r.max) .. "}")
    end
    table.insert(peers, "{" .. str("name") .. ":" .. str(name) .. "," .. str("class") .. ":" .. opt(p.c) .. ","
      .. str("damage") .. ":" .. num(p.d) .. "," .. str("healing") .. ":" .. num(p.h) .. ","
      .. str("durationSec") .. ":" .. num(p.u) .. "," .. str("abilities") .. ":" .. list(abilities) .. "}")
  end
  add("peers", list(peers))

  local clips = {}
  local CAUSE = { spell = "spell", range = "range", move = "movement", sight = "lineOfSight", facing = "facing", other = "other" }
  for _, c in ipairs(seg.clips or {}) do
    table.insert(clips, "{" .. str("atSec") .. ":" .. num(c.t / 10) .. "," .. str("cause") .. ":" .. str(CAUSE[c.c] or "other") .. ","
      .. str("spell") .. ":" .. (c.c == "spell" and str(c.s) or "null") .. "," .. str("delaySec") .. ":" .. num(c.d / 100) .. "}")
  end
  add("clips", list(clips))
  add("clipSource", seg.clipSource and str(seg.clipSource) or "null")   -- null: no clip source was running, [] then means unknown

  local deaths = {}
  for _, d in ipairs(seg.deaths or {}) do
    table.insert(deaths, "{" .. str("name") .. ":" .. str(d.n) .. "," .. str("atSec") .. ":" .. num(d.t / 10) .. "}")
  end
  add("deaths", list(deaths))

  local spells, labels = {}, {}
  for _, s in ipairs(seg.spells) do table.insert(spells, str(s)) end
  for _, l in ipairs(seg.labels) do table.insert(labels, str(l)) end
  add("spells", list(spells))
  add("avoidLabels", list(labels))

  -- events: flat list, 6 numbers per action (see DATA-FORMAT.md)
  local ev = {}
  for i = 1, table.getn(seg.ev) do ev[i] = string.format("%d", seg.ev[i]) end
  add("events", "{" .. str("columns") .. ":[\"tenthsOfSec\",\"player\",\"spell\",\"kind\",\"amount\",\"flag\"],"
    .. str("kinds") .. ":{\"1\":\"damage\",\"2\":\"heal\",\"3\":\"avoided\"},"
    .. str("flags") .. ":{\"0\":\"none\",\"1\":\"crit\",\"2\":\"glancing\"},"
    .. str("count") .. ":" .. num(seg.n) .. ","
    .. str("data") .. ":[" .. table.concat(ev, ",") .. "]}")

  return "{" .. table.concat(parts, ",") .. "}"
end

-- idx = one stored fight, or nil for all of them
function MD.ExportJSON(idx)
  local db = MD.db
  if idx then
    local seg = db.fights[idx]
    if not seg then return nil end
    return MD.FightJSON(seg)
  end
  local all = {}
  for i, seg in ipairs(db.fights) do all[i] = MD.FightJSON(seg) end
  return "{\"schema\":2,\"fights\":[" .. table.concat(all, ",") .. "]}"
end

---------------------------------------------------------------- window
local win, edit, scroll, info

local function build()
  win = CreateFrame("Frame", "MonTalKombat2Export", UIParent)
  win:SetWidth(540)
  win:SetHeight(380)
  win:SetPoint("CENTER", UIParent, "CENTER", 0, 20)
  win:SetFrameStrata("DIALOG")
  win:SetBackdrop({
    bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
    edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
    tile = true, tileSize = 32, edgeSize = 32,
    insets = { left = 11, right = 12, top = 12, bottom = 11 },
  })
  do -- opaque backing: the dialog background texture is partly see-through
    local solid = win:CreateTexture(nil, "BACKGROUND")
    solid:SetTexture(0.07, 0.07, 0.09, 1)
    solid:SetPoint("TOPLEFT", win, "TOPLEFT", 11, -11)
    solid:SetPoint("BOTTOMRIGHT", win, "BOTTOMRIGHT", -12, 11)
  end
  win:EnableMouse(true)
  win:SetMovable(true)
  win:RegisterForDrag("LeftButton")
  win:SetScript("OnDragStart", function() this:StartMoving() end)
  win:SetScript("OnDragStop", function() this:StopMovingOrSizing() end)
  win:Hide()
  table.insert(UISpecialFrames, "MonTalKombat2Export")
  CreateFrame("Button", "MonTalKombat2ExportClose", win, "UIPanelCloseButton"):SetPoint("TOPRIGHT", win, "TOPRIGHT", -6, -6)

  local h = win:CreateFontString(nil, "ARTWORK", "GameFontNormal")
  h:SetPoint("TOPLEFT", win, "TOPLEFT", 20, -18)
  h:SetText("MonTalKombat - export")
  info = win:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
  info:SetPoint("TOPLEFT", win, "TOPLEFT", 20, -38)
  info:SetWidth(480)
  info:SetJustifyH("LEFT")

  scroll = CreateFrame("ScrollFrame", "MonTalKombat2ExportScroll", win, "UIPanelScrollFrameTemplate")
  scroll:SetPoint("TOPLEFT", win, "TOPLEFT", 20, -70)
  scroll:SetPoint("BOTTOMRIGHT", win, "BOTTOMRIGHT", -40, 52)
  edit = CreateFrame("EditBox", "MonTalKombat2ExportEdit", scroll)
  edit:SetMultiLine(true)
  edit:SetAutoFocus(false)
  edit:SetFontObject(ChatFontNormal)
  edit:SetWidth(440)
  edit:SetHeight(200)
  edit:SetMaxLetters(0)
  edit:SetScript("OnEscapePressed", function() this:ClearFocus() end)
  scroll:SetScrollChild(edit)

  local b = CreateFrame("Button", "MonTalKombat2ExportSelect", win, "UIPanelButtonTemplate")
  b:SetWidth(120)
  b:SetHeight(22)
  b:SetPoint("BOTTOMLEFT", win, "BOTTOMLEFT", 20, 18)
  b:SetText("Select all")
  b:SetScript("OnClick", function() edit:SetFocus(); edit:HighlightText() end)
end

function MD.ShowExport(idx)
  if not MD.db then return end
  local text = MD.ExportJSON(idx)
  if not text then
    DEFAULT_CHAT_FRAME:AddMessage("|cff33ff99MonTalKombat:|r no such stored fight.")
    return
  end
  if not win then build() end
  local what = idx and ("fight #" .. idx .. " (" .. MD.db.fights[idx].name .. ")") or (table.getn(MD.db.fights) .. " fights")
  info:SetText("JSON for " .. what .. ", " .. string.len(text) .. " characters. Press Select all, then Ctrl+C, and paste it into the web page.")
  edit:SetText(text)
  edit:SetHeight(math.max(200, math.ceil(string.len(text) / 55) * 14 + 20))
  win:Show()
  edit:SetFocus()
  edit:HighlightText()
end
