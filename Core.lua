-- MonTalKombat core (WoW 1.12 / Lua 5.0)
-- A slim take on EavesDrop: what happens to you on the left, what you deal on the right.
-- No libraries: combat messages are parsed straight from the game's own format strings.
MonTalKombat = {}
local MD = MonTalKombat

local TAB_H = 18
local PAD = 6
local MAX_EVENTS = 300
local MAX_ROWS = 60
-- opacity of the frame background and border; text stays fully solid (same as MonChat)
local ALPHA_IDLE, ALPHA_COMBAT = 0.9, 0.25

local COL = {
  dmgIn = { 1, 0.35, 0.35 },
  dmgOut = { 1, 0.82, 0 },
  heal = { 0.3, 1, 0.3 },
  miss = { 0.65, 0.65, 0.65 },
  pet = { 0.55, 0.8, 1 },
  mid = { 0.6, 0.6, 0.6 },
  detail = { 0.75, 0.75, 0.75 },
  spell = { 1, 1, 1 },
  buff = { 0.4, 0.9, 1 },
  cast = { 0.95, 0.95, 0.6 },
  abort = { 1, 0.5, 0.1 },
  stamp = { 0.53, 0.53, 0.53 },
}

-- damage school colours, keyed by lower-case school name
local SCHOOL = {}
do
  local rgb = {
    { "Physical", nil },
    { "Holy", { 1, 1, 0.5 } },
    { "Fire", { 1, 0.5, 0.1 } },
    { "Nature", { 0.5, 1, 0.3 } },
    { "Frost", { 0.45, 0.75, 1 } },
    { "Shadow", { 0.7, 0.5, 0.9 } },
    { "Arcane", { 0.9, 0.8, 1 } },
  }
  for i, s in ipairs(rgb) do
    local name = getglobal("SPELL_SCHOOL" .. (i - 1) .. "_CAP") or s[1]
    if s[2] then SCHOOL[string.lower(name)] = s[2] end
  end
end

-- Buffs that get a line when you gain them (matched on the name, case-insensitive).
-- Add more names here.
local TRACKED_BUFFS = { "Rapid Fire", "Furious Howl", "Quick Shots", "Berserking", "Combat Squawk", "Battle Squawk" }
local TRACK = {}
for _, name in ipairs(TRACKED_BUFFS) do TRACK[string.lower(name)] = true end

local function defaults()
  return {
    version = 1,
    enabled = true,
    locked = false,
    width = 460, height = 220,
    fontSize = 0,       -- 0 = same as the Blizzard chat
    timestamps = true,
    school = true,      -- colour spell damage by school
    pet = true,         -- show your pet's damage (right side, blue)
    healsIn = true,     -- heals on you (left)
    healsOut = true,    -- your heals on others (right)
    spellMode = "both", -- "both" = icon + spell name, "name", "icon"
    showTarget = true,  -- the target column
    raidMark = true,    -- raid mark of your current target, next to the spell icon
    casts = true,       -- start / abort of your own casts
    buffs = true,       -- gains of the buffs in TRACKED_BUFFS
    clips = true,       -- Auto Shot delays reported by MonClip (shot spell, movement, range)
  }
end

local db
local events = {}      -- newest last
local scroll = 0       -- how many events the view is scrolled back
local rows = {}
local icons = {}   -- one icon texture per row
MD.rows = rows
MD.icons = icons
local nRows = 1
local rowH = 14

local function say(msg)
  DEFAULT_CHAT_FRAME:AddMessage("|cff33ff99MonTalKombat:|r " .. msg)
end

---------------------------------------------------------------- parsing
local function escape(s)
  return (string.gsub(s, "([%^%$%(%)%%%.%[%]%*%+%-%?])", "%%%1"))
end

-- Turn a game format string ("You hit %s for %d.") into a Lua pattern.
-- Returns the pattern and, for each capture, which format argument it holds
-- (they differ from capture order only in formats that use %2$s style).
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

local MELEE, SPELL, PET_MELEE, PET_SPELL = {}, {}, {}, {}
local formatCount = 0

-- fields: name of each format argument, in argument order
-- props: dir ("in"/"out"), kind ("dmg"/"heal"/"miss"), plus optional label/spell/pet
local function add(set, global, fields, props, crit)
  local fmt = getglobal(global)
  if not fmt then return end
  local pat, order = compile(fmt)
  table.insert(set, { pat = pat, order = order, fields = fields, p = props, crit = crit })
  formatCount = formatCount + 1
end

-- A damage line comes in four flavours: normal/crit, with or without a school suffix.
local function hits(set, prefix, suffix, fields, props)
  local withSchool = {}
  for i, f in ipairs(fields) do withSchool[i] = f end
  table.insert(withSchool, "school")
  add(set, prefix .. suffix, fields, props, false)
  add(set, prefix .. "CRIT" .. suffix, fields, props, true)
  add(set, prefix .. "SCHOOL" .. suffix, withSchool, props, false)
  add(set, prefix .. "CRITSCHOOL" .. suffix, withSchool, props, true)
end

local DMG_OUT = { dir = "out", kind = "dmg" }
local DMG_IN = { dir = "in", kind = "dmg" }
local HEAL_OUT = { dir = "out", kind = "heal" }
local HEAL_IN = { dir = "in", kind = "heal" }
local PET_OUT = { dir = "out", kind = "dmg", pet = true }

local function buildFormats()
  -- melee
  hits(MELEE, "COMBATHIT", "SELFOTHER", { "target", "amount" }, DMG_OUT)
  hits(MELEE, "COMBATHIT", "OTHERSELF", { "source", "amount" }, DMG_IN)
  -- spells
  hits(SPELL, "SPELLLOG", "SELFOTHER", { "spell", "target", "amount" }, DMG_OUT)
  hits(SPELL, "SPELLLOG", "OTHERSELF", { "source", "spell", "amount" }, DMG_IN)
  -- damage over time
  add(SPELL, "PERIODICAURADAMAGESELFOTHER", { "target", "amount", "school", "spell" }, DMG_OUT)
  add(SPELL, "PERIODICAURADAMAGEOTHERSELF", { "amount", "school", "source", "spell" }, DMG_IN)
  add(SPELL, "PERIODICAURADAMAGESELFSELF", { "amount", "school", "spell" }, DMG_IN)
  -- damage shields
  add(SPELL, "DAMAGESHIELDSELFOTHER", { "amount", "school", "target" }, { dir = "out", kind = "dmg", spell = "Reflect" })
  add(SPELL, "DAMAGESHIELDOTHERSELF", { "source", "amount", "school" }, { dir = "in", kind = "dmg", spell = "Reflect" })
  -- heals
  -- order matters below: the longer, more specific wording has to be tried first
  -- ("critically heals" before "heals", "heals you" before "heals <target>")
  add(SPELL, "HEALEDCRITSELFSELF", { "spell", "amount" }, HEAL_IN, true)
  add(SPELL, "HEALEDSELFSELF", { "spell", "amount" }, HEAL_IN, false)
  add(SPELL, "HEALEDCRITSELFOTHER", { "spell", "target", "amount" }, HEAL_OUT, true)
  add(SPELL, "HEALEDSELFOTHER", { "spell", "target", "amount" }, HEAL_OUT, false)
  add(SPELL, "HEALEDCRITOTHERSELF", { "source", "spell", "amount" }, HEAL_IN, true)
  add(SPELL, "HEALEDOTHERSELF", { "source", "spell", "amount" }, HEAL_IN, false)
  add(SPELL, "PERIODICAURAHEALSELFOTHER", { "target", "amount", "spell" }, HEAL_OUT)
  add(SPELL, "PERIODICAURAHEALOTHERSELF", { "amount", "source", "spell" }, HEAL_IN)
  add(SPELL, "PERIODICAURAHEALSELFSELF", { "amount", "spell" }, HEAL_IN)

  -- buff gained ("You gain Rapid Fire."); has to come after the heal formats that also start with "You gain"
  add(SPELL, "AURAADDEDSELFHELPFUL", { "spell" }, { dir = "in", kind = "buff", label = "Gained" })

  -- environment (falling, lava ...)
  local env = { "FALLING", "FIRE", "LAVA", "DROWNING", "SLIME", "FATIGUE" }
  for _, name in ipairs(env) do
    local props = { dir = "in", kind = "dmg", env = true, spell = string.upper(string.sub(name, 1, 1)) .. string.lower(string.sub(name, 2)) }
    add(MELEE, "VSENVIRONMENTALDAMAGE_" .. name .. "_SELF", { "amount" }, props, false)
    add(SPELL, "VSENVIRONMENTALDAMAGE_" .. name .. "_SELF", { "amount" }, props, false)
  end

  -- melee misses: the label is what happened to the attack
  add(MELEE, "MISSEDSELFOTHER", { "target" }, { dir = "out", kind = "miss", label = "Miss" })
  add(MELEE, "MISSEDOTHERSELF", { "source" }, { dir = "in", kind = "miss", label = "Miss" })
  local vs = { "ABSORB", "BLOCK", "DEFLECT", "DODGE", "EVADE", "IMMUNE", "PARRY", "RESIST" }
  for _, v in ipairs(vs) do
    local label = getglobal(v) or (string.upper(string.sub(v, 1, 1)) .. string.lower(string.sub(v, 2)))
    add(MELEE, "VS" .. v .. "SELFOTHER", { "target" }, { dir = "out", kind = "miss", label = label })
    add(MELEE, "VS" .. v .. "OTHERSELF", { "source" }, { dir = "in", kind = "miss", label = label })
    add(PET_MELEE, "VS" .. v .. "OTHEROTHER", { "source", "target" }, { dir = "out", kind = "miss", label = label, pet = true })
  end

  -- spell misses
  local sm = {
    { "SPELLMISS", "Miss" }, { "SPELLRESISTED", "Resist" }, { "SPELLDODGED", "Dodge" },
    { "SPELLPARRIED", "Parry" }, { "SPELLEVADED", "Evade" }, { "SPELLDEFLECTED", "Deflect" },
    { "SPELLBLOCKED", "Block" }, { "SPELLIMMUNE", "Immune" }, { "SPELLABSORBED", "Absorb" },
    { "SPELLREFLECTED", "Reflect" },
  }
  for _, m in ipairs(sm) do
    add(SPELL, m[1] .. "SELFOTHER", { "spell", "target" }, { dir = "out", kind = "miss", label = m[2] })
    add(SPELL, m[1] .. "OTHERSELF", { "source", "spell" }, { dir = "in", kind = "miss", label = m[2] })
  end

  -- pet
  hits(PET_MELEE, "COMBATHIT", "OTHEROTHER", { "source", "target", "amount" }, PET_OUT)
  add(PET_MELEE, "MISSEDOTHEROTHER", { "source", "target" }, { dir = "out", kind = "miss", label = "Miss", pet = true })
  hits(PET_SPELL, "SPELLLOG", "OTHEROTHER", { "source", "spell", "target", "amount" }, PET_OUT)
end
buildFormats()

-- "You hit X for 100. (20 resisted) (crushing)" -> text without the brackets, plus them
local function stripTrailers(msg)
  local notes = ""
  while true do
    local s, e, rest, group = string.find(msg, "^(.-) (%b())$")
    if not s then break end
    msg = rest
    if notes == "" then notes = group else notes = group .. " " .. notes end
  end
  return msg, notes
end

local function setFor(ev)
  if string.find(ev, "^CHAT_MSG_COMBAT_PET") then return PET_MELEE end
  if string.find(ev, "^CHAT_MSG_SPELL_PET") then return PET_SPELL end
  if string.find(ev, "^CHAT_MSG_COMBAT_") then return MELEE end
  return SPELL
end

---------------------------------------------------------------- icons
-- Your own spells (and your pet's) come from the spellbook, so they are always right.
-- Everything else, mostly spells cast at you, comes from the name table in Icons.lua.
local ICON_PATH = "Interface\\Icons\\"
local book = {}

local function scanBook(bookType)
  local i = 1
  while true do
    local name = GetSpellName(i, bookType)
    if not name then break end
    local tex = GetSpellTexture(i, bookType)
    if tex then book[name] = tex end
    i = i + 1
  end
end

function MD.ScanSpells()
  scanBook(BOOKTYPE_SPELL)
  if HasPetSpells and HasPetSpells() then scanBook(BOOKTYPE_PET) end
end

local function iconFor(spell)
  if not spell then return nil end
  if book[spell] then return book[spell] end
  local name = MonTalKombatIcons and MonTalKombatIcons[spell]
  if name then return ICON_PATH .. name end
  return nil
end

---------------------------------------------------------------- frame
local main = CreateFrame("Frame", "MonTalKombatFrame", UIParent)
MD.frame = main
main:SetFrameStrata("LOW")
main:SetWidth(460)
main:SetHeight(220)
main:SetPoint("BOTTOMRIGHT", UIParent, "BOTTOMRIGHT", -20, 90)
main:SetBackdrop({
  bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
  edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
  tile = true, tileSize = 16, edgeSize = 12,
  insets = { left = 3, right = 3, top = 3, bottom = 3 },
})
local alpha = ALPHA_IDLE
local bar          -- the button panel under the window (created below)
local function paintFrame()
  main:SetBackdropColor(0, 0, 0, alpha)
  main:SetBackdropBorderColor(0.5, 0.5, 0.5, alpha)
  if bar then
    bar:SetBackdropColor(0, 0, 0, alpha)
    bar:SetBackdropBorderColor(0.5, 0.5, 0.5, alpha)
  end
end
paintFrame()
main:SetMovable(true)
main:SetResizable(true)
main:SetMinResize(220, 90)
main:SetClampedToScreen(true)
main:EnableMouse(true)
main:EnableMouseWheel(true)

local header = CreateFrame("Frame", "MonTalKombatHeader", main)
header:SetHeight(TAB_H)
header:SetPoint("TOPLEFT", main, "TOPLEFT", PAD, -4)
header:SetPoint("TOPRIGHT", main, "TOPRIGHT", -PAD, -4)
header:EnableMouse(true)

local function headerLabel(point, text)
  local fs = header:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
  fs:SetPoint(point, header, point, 0, 0)
  fs:SetText(text)
  return fs
end
local title = header:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
title:SetPoint("CENTER", header, "CENTER", 0, 0)
title:SetText("MonTalKombat")

-- small panel under the window: auto-store and shortcuts to the comparison module
bar = CreateFrame("Frame", "MonTalKombatBar", main)
bar:SetHeight(24)
bar:SetPoint("TOPLEFT", main, "BOTTOMLEFT", 0, -2)
bar:SetPoint("TOPRIGHT", main, "BOTTOMRIGHT", 0, -2)
bar:SetBackdrop({
  bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
  edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
  tile = true, tileSize = 16, edgeSize = 12,
  insets = { left = 3, right = 3, top = 3, bottom = 3 },
})
paintFrame()
local barButtons = {}
local barOrder = {}
local function barButton(key, text, width, x, onClick)
  local b = CreateFrame("Button", "MonTalKombatBar" .. key, bar)
  b:SetWidth(width)
  b:SetHeight(18)
  b:SetPoint("TOPLEFT", bar, "TOPLEFT", x, -3)
  b.w = width
  table.insert(barOrder, b)
  b.label = b:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
  b.label:SetPoint("CENTER", b, "CENTER", 0, 0)
  b.label:SetText(text)
  b:SetScript("OnClick", onClick)
  barButtons[key] = b
  return b
end
local function compare() return MonTalKombat.Compare end
barButton("Auto", "Auto-store", 68, PAD, function()
  local c = compare()
  if c and c.db then c.AutoStoreToggle() end
end)
barButton("Sync", "Sync", 40, PAD + 72, function()
  local c = compare()
  if c and c.db then c.SyncToggle() end
end)
barButton("Clip", "Clip", 36, PAD + 116, function()
  db.clips = not db.clips
  say("clip " .. (db.clips and "on" or "off"))
  MD.RefreshBar()
end)
barButton("Store", "Store", 40, PAD + 98, function()
  local c = compare()
  if not c or not c.db then return end
  local seg = c.StoreFight(nil, false, true)
  if seg then say("stored: " .. seg.name .. " (" .. c.mmss(seg.dur) .. ")") else say("nothing to store yet.") end
end)
barButton("Fights", "Fights", 40, PAD + 142, function()
  local c = compare()
  if c and c.db then c.ShowFights() end
end)
barButton("Compare", "Compare", 52, PAD + 186, function()
  local c = compare()
  if c and c.db then c.ToggleWindow() end
end)

-- place the buttons in as many lines as the window width requires
function MD.LayoutBar()
  local width = main:GetWidth()
  if type(width) ~= "number" or width <= 0 then return end
  local total, cell = PAD, 0
  for _, b in ipairs(barOrder) do
    total = total + b.w + 4
    if b.w > cell then cell = b.w end
  end
  local line = 0
  if total - 4 + PAD <= width then
    -- everything fits in one line: packed
    local x = PAD
    for _, b in ipairs(barOrder) do
      b:SetWidth(b.w)
      b.label:ClearAllPoints()
      b.label:SetPoint("CENTER", b, "CENTER", 0, 0)
      b:ClearAllPoints()
      b:SetPoint("TOPLEFT", bar, "TOPLEFT", x, -3)
      x = x + b.w + 4
    end
  else
    -- wrapped: equal-width cells, so the buttons of every line are lined up in columns
    local cols = math.floor((width - PAD * 2 + 4) / (cell + 4))
    if cols < 1 then cols = 1 end
    for i, b in ipairs(barOrder) do
      local col = math.mod(i - 1, cols)
      line = math.floor((i - 1) / cols)
      b:SetWidth(cell)
      b.label:ClearAllPoints()
      b.label:SetPoint("LEFT", b, "LEFT", 2, 0)   -- text starts at the left edge of its cell
      b:ClearAllPoints()
      b:SetPoint("TOPLEFT", bar, "TOPLEFT", PAD + col * (cell + 4), -(3 + line * 20))
    end
  end
  bar:SetHeight(4 + (line + 1) * 20)
  MD.barLines = line + 1
end

function MD.RefreshBar()
  MD.LayoutBar()
  local c = compare()
  -- the toggles are green when on and red when off
  local function paint(key, on)
    if on then barButtons[key].label:SetTextColor(0.4, 1, 0.4) else barButtons[key].label:SetTextColor(1, 0.3, 0.3) end
  end
  paint("Auto", c and c.db and c.db.autoAll)
  paint("Sync", c and c.db and c.db.sync)
  paint("Clip", db and db.clips)
  if not (c and c.GetClipSource and c.GetClipSource()) then
    barButtons.Clip.label:SetTextColor(0.5, 0.5, 0.5)   -- grey: no clip source (MonClip with SuperWoW or Quiver) is running
  end
end

local line = main:CreateTexture(nil, "ARTWORK")
line:SetTexture(0.6, 0.6, 0.6, 0.6)
line:SetHeight(1)
line:SetPoint("TOPLEFT", header, "BOTTOMLEFT", 0, -1)
line:SetPoint("TOPRIGHT", header, "BOTTOMRIGHT", 0, -1)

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

local grip = CreateFrame("Button", "MonTalKombatGrip", main)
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

---------------------------------------------------------------- rows
local function fontInfo()
  local font, size, flags = ChatFrame1:GetFont()
  if not font then font = STANDARD_TEXT_FONT end
  if db and db.fontSize and db.fontSize > 0 then size = db.fontSize end
  return font, size or 12, flags or ""
end

local amts = {}     -- one damage/amount column entry per row
local amtW = 0
local textHidden = false -- true when the window is too narrow for the source/spell/target text
local stamps = {}   -- one timestamp column entry per row
MD.stamps = stamps
local marks = {}    -- one raid mark texture per row
local bands = {}    -- one background band per row (combat start/end)
MD.marks = marks
local tsW = 0        -- width of the timestamp column (0 when timestamps are off)
local iconW, iconSpace, markSpace = 12, 0, 0
local RAID_ICONS = "Interface\\TargetingFrame\\UI-RaidTargetingIcons"

local function getRow(i)
  if not rows[i] then
    local font, size, flags = fontInfo()
    local bg = main:CreateTexture(nil, "ARTWORK") -- created first so the text is drawn over it
    bg:Hide()
    bands[i] = bg
    local fs = main:CreateFontString(nil, "ARTWORK", "ChatFontNormal")
    fs:SetFont(font, size, flags)
    rows[i] = fs
    local st = main:CreateFontString(nil, "ARTWORK", "ChatFontNormal")
    st:SetFont(font, size, flags)
    st:SetJustifyH("LEFT")
    stamps[i] = st
    local am = main:CreateFontString(nil, "ARTWORK", "ChatFontNormal")
    am:SetFont(font, size, flags)
    am:SetJustifyH("RIGHT")
    amts[i] = am
    local tex = main:CreateTexture(nil, "ARTWORK")
    tex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    tex:Hide()
    icons[i] = tex
    local mk = main:CreateTexture(nil, "ARTWORK")
    mk:SetTexture(RAID_ICONS)
    mk:Hide()
    marks[i] = mk
  end
  return rows[i]
end

local function short(s)
  if s and string.len(s) > 16 then return string.sub(s, 1, 14) .. ".." end
  return s
end

local function paint(col, text)
  return string.format("|cff%02x%02x%02x%s|r",
    math.floor(col[1] * 255 + 0.5), math.floor(col[2] * 255 + 0.5), math.floor(col[3] * 255 + 0.5), text)
end

local ARROW = nil
local function arrow()
  if not ARROW then ARROW = paint(COL.stamp, " > ") end
  return ARROW
end

-- "source > spell > target > damage"; the timestamp has its own column.
local function formatEvent(e)
  if e.dir == "mid" then return paint(e.col or COL.mid, e.text), "" end

  local src, tgt
  if e.dir == "in" then
    src = e.source or (e.env and "Environment") or "You"
    tgt = "You"
  else
    if e.pet then src = "Pet" else src = "You" end
    tgt = e.target or "?"
    if e.kind == "cast" then tgt = e.target or "-" end
  end
  local spell = e.spell or "Melee"

  local col, amount
  if e.kind == "buff" then
    col, amount = COL.buff, e.label
  elseif e.kind == "clip" then
    col, amount = COL.abort, e.label
  elseif e.kind == "cast" then
    if e.label == "Casting" then col = COL.cast else col = COL.abort end
    amount = e.label
  elseif e.kind == "miss" then
    col, amount = COL.miss, e.label
  elseif e.kind == "heal" then
    col, amount = COL.heal, "+" .. e.amount
  else
    if e.pet then col = COL.pet elseif e.dir == "in" then col = COL.dmgIn else col = COL.dmgOut end
    if db.school and e.school and SCHOOL[string.lower(e.school)] then col = SCHOOL[string.lower(e.school)] end
    if e.dir == "in" then amount = "-" .. e.amount else amount = e.amount end
  end
  if e.crit then amount = "*" .. amount .. "*" end
  amount = paint(col, amount)
  local noteTxt = nil
  if e.note and e.note ~= "" then noteTxt = paint(COL.detail, e.note) end

  local parts = { paint(COL.detail, short(src)) }
  -- icon-only mode still falls back to the name when there is no icon to show
  if db.spellMode ~= "icon" or not e.icon then table.insert(parts, paint(COL.spell, spell)) end
  if db.showTarget then table.insert(parts, paint(COL.detail, short(tgt))) end
  if noteTxt then table.insert(parts, noteTxt) end
  local a = arrow()
  local out = parts[1]
  for i = 2, table.getn(parts) do out = out .. a .. parts[i] end
  return out, amount
end

function MD.Render()
  if not db then return end
  local count = table.getn(events)
  local maxScroll = count - nRows
  if maxScroll < 0 then maxScroll = 0 end
  if scroll > maxScroll then scroll = maxScroll end
  if scroll < 0 then scroll = 0 end
  for i = 1, nRows do
    local fs = rows[i]
    local e = events[count - scroll - (i - 1)]
    if e then
      if e.dir == "in" then fs:SetJustifyH("LEFT")
      elseif e.dir == "out" then fs:SetJustifyH("RIGHT")
      else fs:SetJustifyH("CENTER") end
      local txt, amt = formatEvent(e)
      if textHidden then fs:SetText("") else fs:SetText(txt) end
      amts[i]:SetText(amt or "")
      if db.timestamps then
        stamps[i]:SetText(paint(COL.stamp, date("%H:%M:%S", e.time)))
      else
        stamps[i]:SetText("")
      end
    else
      fs:SetText("")
      amts[i]:SetText("")
      stamps[i]:SetText("")
    end
    local tex = icons[i]
    local y = PAD + (i - 1) * rowH + 1
    if e and e.icon and db.spellMode ~= "name" and e.dir ~= "mid" then
      tex:ClearAllPoints()
      if e.dir == "in" then
        tex:SetPoint("BOTTOMLEFT", main, "BOTTOMLEFT", PAD + tsW + amtW, y)
      else
        tex:SetPoint("BOTTOMRIGHT", main, "BOTTOMRIGHT", -PAD, y)
      end
      tex:SetTexture(e.icon)
      tex:Show()
    else
      tex:Hide()
    end
    local bg = bands[i]
    if e and e.band then
      bg:SetTexture(e.band[1], e.band[2], e.band[3], e.band[4])
      bg:Show()
    else
      bg:Hide()
    end
    local mk = marks[i]
    if e and e.mark and db.raidMark and e.dir ~= "mid" then
      local l = math.mod(e.mark - 1, 4) * 0.25
      local t = math.floor((e.mark - 1) / 4) * 0.25
      mk:SetTexCoord(l, l + 0.25, t, t + 0.25)
      mk:ClearAllPoints()
      if e.dir == "in" then
        mk:SetPoint("BOTTOMLEFT", main, "BOTTOMLEFT", PAD + tsW + amtW + iconSpace, y)
      else
        mk:SetPoint("BOTTOMRIGHT", main, "BOTTOMRIGHT", -(PAD + iconSpace), y)
      end
      mk:Show()
    else
      mk:Hide()
    end
  end
  if scroll > 0 then
    title:SetText("MonTalKombat |cff888888(" .. scroll .. " newer)|r")
  else
    title:SetText("MonTalKombat")
  end
end

function MD.Layout()
  local font, size = fontInfo()
  rowH = math.floor(size + 3)
  local avail = main:GetHeight() - TAB_H - 4 - 2 - PAD - PAD
  nRows = math.floor(avail / rowH)
  if nRows < 1 then nRows = 1 end
  if nRows > MAX_ROWS then nRows = MAX_ROWS end
  getRow(1)
  tsW = 0
  if db and db.timestamps then
    -- digits are not all equally wide, so measure a few and keep the widest
    local samples = { "00:00:00", "08:08:08", "88:88:88", "20:20:20" }
    for _, sample in ipairs(samples) do
      stamps[1]:SetText(sample)
      local w = stamps[1]:GetStringWidth()
      if type(w) == "number" and w > tsW then tsW = w end
    end
    if tsW <= 0 then tsW = size * 4.8 end
    tsW = math.floor(tsW) + 10
  end
  amtW = 0
  for _, sample in ipairs({ "*-8888*", "+8888", "Resisted", "Casting" }) do
    stamps[1]:SetText(sample)
    local w = stamps[1]:GetStringWidth()
    if type(w) == "number" and w > amtW then amtW = w end
  end
  if amtW <= 0 then amtW = size * 4.5 end
  amtW = math.floor(amtW) + 8
  stamps[1]:SetText("")
  iconW = rowH - 2
  iconSpace, markSpace = 0, 0
  if db and db.spellMode ~= "name" then iconSpace = iconW + 3 end -- room for an icon at either end
  if db and db.raidMark and GetRaidTargetIndex then markSpace = iconW + 3 end
  -- narrowest useful window: timestamp, amount (4 digits) and one icon; below ~3 characters
  -- of room the source/spell/target text is dropped
  local minW = math.floor(PAD * 2 + tsW + amtW + iconW + 3 + 4)
  if main.SetMinResize then main:SetMinResize(minW, 90) end
  local curW = main:GetWidth()
  if type(curW) == "number" and curW > 0 then
    local room = curW - (PAD * 2 + tsW + amtW + iconSpace + markSpace)
    textHidden = room < size * 6
  else
    textHidden = false
  end
  for i = 1, nRows do
    local fs = getRow(i)
    local y = PAD + (i - 1) * rowH
    stamps[i]:ClearAllPoints()
    stamps[i]:SetPoint("BOTTOMLEFT", main, "BOTTOMLEFT", PAD, y)
    stamps[i]:SetHeight(rowH)
    stamps[i]:Show()
    amts[i]:ClearAllPoints()
    amts[i]:SetPoint("BOTTOMLEFT", main, "BOTTOMLEFT", PAD + tsW, y)
    amts[i]:SetWidth(amtW - 6)
    amts[i]:SetHeight(rowH)
    amts[i]:Show()
    fs:ClearAllPoints()
    fs:SetPoint("BOTTOMLEFT", main, "BOTTOMLEFT", PAD + tsW + amtW + iconSpace + markSpace, y)
    fs:SetPoint("BOTTOMRIGHT", main, "BOTTOMRIGHT", -(PAD + iconSpace + markSpace), y)
    fs:SetHeight(rowH)
    fs:Show()
    icons[i]:SetWidth(iconW)
    icons[i]:SetHeight(iconW)
    marks[i]:SetWidth(iconW)
    marks[i]:SetHeight(iconW)
    bands[i]:ClearAllPoints()
    bands[i]:SetPoint("BOTTOMLEFT", main, "BOTTOMLEFT", PAD - 2, y)
    bands[i]:SetPoint("BOTTOMRIGHT", main, "BOTTOMRIGHT", -(PAD - 2), y)
    bands[i]:SetHeight(rowH)
  end
  for i = nRows + 1, table.getn(rows) do rows[i]:Hide(); stamps[i]:Hide(); amts[i]:Hide(); icons[i]:Hide(); marks[i]:Hide(); bands[i]:Hide() end
  MD.Render()
end

function MD.ApplyFont()
  local font, size, flags = fontInfo()
  for i = 1, table.getn(rows) do rows[i]:SetFont(font, size, flags); stamps[i]:SetFont(font, size, flags); amts[i]:SetFont(font, size, flags) end
  MD.Layout()
end

main:SetScript("OnSizeChanged", function() MD.LayoutBar(); MD.Layout() end)
main:SetScript("OnMouseWheel", function()
  if arg1 > 0 then
    if IsShiftKeyDown() then scroll = 100000 else scroll = scroll + 1 end
  else
    if IsShiftKeyDown() then scroll = 0 else scroll = scroll - 1 end
  end
  MD.Render()
end)

---------------------------------------------------------------- events
-- The mark belongs to your current target, so it only goes on rows that involve that mob.
local function markFor(e)
  if not db.raidMark or not GetRaidTargetIndex or e.dir == "mid" then return nil end
  local name = UnitName("target")
  if not name then return nil end
  if e.kind == "cast" or e.target == name or e.source == name then return GetRaidTargetIndex("target") end
  return nil
end

local function push(e)
  e.time = time()
  e.mark = markFor(e)
  table.insert(events, e)
  if table.getn(events) > MAX_EVENTS then table.remove(events, 1) end
  if scroll > 0 then scroll = scroll + 1 end -- keep the view where it is while reading back
  MD.Render()
end

function MD.Clear()
  events = {}
  scroll = 0
  MD.Render()
end

-- text colour and a coloured band across the row, so these stand out from the damage lines
local WHITE = { 1, 1, 1 }
local function mid(text, band)
  push({ dir = "mid", text = text, col = WHITE, band = band })
end

---------------------------------------------------------------- casts
-- 1.12 has no UNIT_SPELLCAST_* events; the older SPELLCAST_* ones only cover spells with a
-- cast time or a channel, which is what is wanted here. A failed attempt to cast something
-- else (SPELLCAST_FAILED) is ignored on purpose: it can fire while a cast carries on.
local casting = nil     -- { spell, target, stopped = GetTime() once it ended }
local channel = nil     -- { spell, target, start, duration }

-- one late Auto Shot from MonClip: "You > Aimed Shot + Movement > Auto Shot > -0.62s" (all time lost since the previous Auto Shot)
function MD.LogClip(cause, seconds, iconSpell)
  if not db or not db.clips then return end
  push({ dir = "out", kind = "clip", label = string.format("-%.2fs", seconds), spell = cause, target = "Auto Shot", icon = iconFor(iconSpell or cause) })
end

local function logCast(label, spell, target)
  if not db.casts then return end
  push({ dir = "out", kind = "cast", label = label, spell = spell, target = target, icon = iconFor(spell) })
end

local function target()
  local name = UnitName("target")
  if name and name ~= "" then return name end
  return nil
end

function MD.CastEvent(ev, a1, a2)
  if ev == "SPELLCAST_START" then
    casting = { spell = a1, target = target() }
    logCast("Casting", a1, casting.target)
  elseif ev == "SPELLCAST_STOP" then
    if casting and not casting.stopped then casting.stopped = GetTime() end
  elseif ev == "SPELLCAST_INTERRUPTED" then
    if casting and (not casting.stopped or GetTime() - casting.stopped < 0.3) then
      logCast("Aborted", casting.spell, casting.target)
      casting = nil
    end
  elseif ev == "SPELLCAST_CHANNEL_START" then
    channel = { spell = a2, target = target(), start = GetTime(), duration = (tonumber(a1) or 0) / 1000 }
    logCast("Casting", a2, channel.target)
  elseif ev == "SPELLCAST_CHANNEL_STOP" then
    -- stopping a channel early is the only way to tell an abort from a finished channel
    if channel and GetTime() - channel.start < channel.duration - 0.4 then
      logCast("Aborted", channel.spell, channel.target)
    end
    channel = nil
  end
end

-- Returns true when the message was understood.
function MD.Parse(ev, msg)
  if not msg or not db then return false end
  local set = setFor(ev)
  local text, notes = stripTrailers(msg)
  for i = 1, table.getn(set) do
    local sp = set[i]
    local caps = { string.find(text, sp.pat) }
    if caps[1] then
      local d = {}
      for k = 1, table.getn(sp.order) do
        d[sp.fields[sp.order[k]]] = caps[2 + k]
      end
      local p = sp.p
      if p.kind == "heal" then
        if p.dir == "in" and not db.healsIn then return true end
        if p.dir == "out" and not db.healsOut then return true end
      end
      if p.pet and not db.pet then return true end
      if p.kind == "buff" then
        d.spell = string.gsub(d.spell, " %(%d+%)$", "") -- "Quick Shots (2)" -> stacks are not told apart
        if not db.buffs or not TRACK[string.lower(d.spell)] then return true end
      end
      push({
        dir = p.dir, kind = p.kind, label = p.label, pet = p.pet, env = p.env, crit = sp.crit,
        spell = d.spell or p.spell, source = d.source, target = d.target,
        amount = d.amount, school = d.school, note = notes,
        icon = iconFor(d.spell or p.spell),
      })
      return true
    end
  end
  return false
end

local EVENTS = {
  "CHAT_MSG_COMBAT_SELF_HITS", "CHAT_MSG_COMBAT_SELF_MISSES",
  "CHAT_MSG_COMBAT_CREATURE_VS_SELF_HITS", "CHAT_MSG_COMBAT_CREATURE_VS_SELF_MISSES",
  "CHAT_MSG_COMBAT_HOSTILEPLAYER_HITS", "CHAT_MSG_COMBAT_HOSTILEPLAYER_MISSES",
  "CHAT_MSG_COMBAT_FRIENDLYPLAYER_HITS", "CHAT_MSG_COMBAT_FRIENDLYPLAYER_MISSES",
  "CHAT_MSG_COMBAT_PET_HITS", "CHAT_MSG_COMBAT_PET_MISSES",
  "CHAT_MSG_SPELL_SELF_DAMAGE", "CHAT_MSG_SPELL_SELF_BUFF",
  "CHAT_MSG_SPELL_CREATURE_VS_SELF_DAMAGE", "CHAT_MSG_SPELL_CREATURE_VS_SELF_BUFF",
  "CHAT_MSG_SPELL_HOSTILEPLAYER_DAMAGE", "CHAT_MSG_SPELL_HOSTILEPLAYER_BUFF",
  "CHAT_MSG_SPELL_FRIENDLYPLAYER_DAMAGE", "CHAT_MSG_SPELL_FRIENDLYPLAYER_BUFF",
  "CHAT_MSG_SPELL_PARTY_DAMAGE", "CHAT_MSG_SPELL_PARTY_BUFF",
  "CHAT_MSG_SPELL_PERIODIC_SELF_DAMAGE", "CHAT_MSG_SPELL_PERIODIC_SELF_BUFFS",
  "CHAT_MSG_SPELL_PERIODIC_CREATURE_DAMAGE", "CHAT_MSG_SPELL_PERIODIC_HOSTILEPLAYER_DAMAGE",
  "CHAT_MSG_SPELL_PERIODIC_FRIENDLYPLAYER_DAMAGE", "CHAT_MSG_SPELL_PERIODIC_FRIENDLYPLAYER_BUFFS",
  "CHAT_MSG_SPELL_PERIODIC_PARTY_DAMAGE", "CHAT_MSG_SPELL_PERIODIC_PARTY_BUFFS",
  "CHAT_MSG_SPELL_DAMAGESHIELDS_ON_SELF", "CHAT_MSG_SPELL_DAMAGESHIELDS_ON_OTHERS",
  "CHAT_MSG_SPELL_PET_DAMAGE",
}

local frame = CreateFrame("Frame")
frame:RegisterEvent("VARIABLES_LOADED")
frame:RegisterEvent("PLAYER_ENTERING_WORLD")
frame:RegisterEvent("PLAYER_REGEN_DISABLED")
frame:RegisterEvent("PLAYER_REGEN_ENABLED")
frame:RegisterEvent("PLAYER_DEAD")
frame:RegisterEvent("SPELLCAST_START")
frame:RegisterEvent("SPELLCAST_STOP")
frame:RegisterEvent("SPELLCAST_INTERRUPTED")
frame:RegisterEvent("SPELLCAST_CHANNEL_START")
frame:RegisterEvent("SPELLCAST_CHANNEL_STOP")
frame:RegisterEvent("SPELLS_CHANGED")
frame:RegisterEvent("UNIT_PET")
for _, ev in ipairs(EVENTS) do frame:RegisterEvent(ev) end

local function load()
  if type(MonTalKombatDB) ~= "table" then MonTalKombatDB = {} end
  -- one 'heals' switch used to cover both directions; carry its value over
  if MonTalKombatDB.healsIn == nil and MonTalKombatDB.heals ~= nil then
    MonTalKombatDB.healsIn = MonTalKombatDB.heals
    MonTalKombatDB.healsOut = MonTalKombatDB.heals
  end
  MonTalKombatDB.heals = nil
  for k, v in pairs(defaults()) do
    if MonTalKombatDB[k] == nil then MonTalKombatDB[k] = v end
  end
  db = MonTalKombatDB
  MD.db = db
  if db.enabled then
    restorePosition()
    MD.ApplyFont()
    MD.RefreshBar()
  else
    main:Hide()
  end
end

frame:SetScript("OnEvent", function()
  if event == "VARIABLES_LOADED" then
    load()
  elseif not db or not db.enabled then
    return
  elseif string.find(event, "^SPELLCAST_") then
    MD.CastEvent(event, arg1, arg2)
  elseif event == "SPELLS_CHANGED" then
    MD.ScanSpells()
  elseif event == "UNIT_PET" then
    if arg1 == "player" then MD.ScanSpells() end
  elseif event == "PLAYER_ENTERING_WORLD" then
    MD.ScanSpells()
    alpha = UnitAffectingCombat("player") and ALPHA_COMBAT or ALPHA_IDLE
    paintFrame()
    MD.ApplyFont() -- other addons may have changed the chat font by now
  elseif event == "PLAYER_REGEN_DISABLED" then
    alpha = ALPHA_COMBAT
    paintFrame()
    mid("---- COMBAT START ----", { 0.85, 0.15, 0.15, 0.6 })
  elseif event == "PLAYER_REGEN_ENABLED" then
    alpha = ALPHA_IDLE
    paintFrame()
    mid("---- COMBAT END ----", { 0.15, 0.6, 0.2, 0.6 })
  elseif event == "PLAYER_DEAD" then
    mid("---- YOU DIED ----", { 0.45, 0, 0, 0.8 })
  else
    MD.Parse(event, arg1)
  end
end)

---------------------------------------------------------------- slash
-- Feeds the game's own sample sentences through the parser, so a wrong assumption
-- about this client's message formats shows up as a failure here.
local function selfTest()
  local tests = {
    { "CHAT_MSG_COMBAT_SELF_HITS", "COMBATHITSELFOTHER", "Test Dummy", 120 },
    { "CHAT_MSG_COMBAT_SELF_HITS", "COMBATHITCRITSELFOTHER", "Test Dummy", 240 },
    { "CHAT_MSG_COMBAT_CREATURE_VS_SELF_HITS", "COMBATHITOTHERSELF", "Defias Thug", 85 },
    { "CHAT_MSG_COMBAT_CREATURE_VS_SELF_HITS", "COMBATHITSCHOOLOTHERSELF", "Defias Thug", 40, "Fire" },
    { "CHAT_MSG_SPELL_SELF_DAMAGE", "SPELLLOGSELFOTHER", "Arcane Shot", "Test Dummy", 310 },
    { "CHAT_MSG_SPELL_SELF_DAMAGE", "SPELLLOGCRITSCHOOLSELFOTHER", "Arcane Shot", "Test Dummy", 620, "Arcane" },
    { "CHAT_MSG_SPELL_CREATURE_VS_SELF_DAMAGE", "SPELLLOGSCHOOLOTHERSELF", "Defias Mage", "Fireball", 150, "Fire" },
    { "CHAT_MSG_SPELL_PERIODIC_SELF_DAMAGE", "PERIODICAURADAMAGESELFOTHER", "Test Dummy", 30, "Nature", "Serpent Sting" },
    { "CHAT_MSG_SPELL_PERIODIC_SELF_DAMAGE", "PERIODICAURADAMAGEOTHERSELF", 25, "Shadow", "Defias Mage", "Curse" },
    { "CHAT_MSG_SPELL_PERIODIC_FRIENDLYPLAYER_BUFFS", "HEALEDOTHERSELF", "Priest", "Flash Heal", 400 },
    { "CHAT_MSG_SPELL_SELF_BUFF", "HEALEDCRITSELFOTHER", "Healing Wave", "Tank", 900 },
    { "CHAT_MSG_SPELL_PERIODIC_SELF_BUFFS", "AURAADDEDSELFHELPFUL", "Rapid Fire" },
    { "CHAT_MSG_COMBAT_SELF_MISSES", "VSDODGESELFOTHER", "Test Dummy" },
    { "CHAT_MSG_COMBAT_CREATURE_VS_SELF_MISSES", "MISSEDOTHERSELF", "Defias Thug" },
    { "CHAT_MSG_SPELL_SELF_DAMAGE", "SPELLRESISTEDSELFOTHER", "Arcane Shot", "Test Dummy" },
    { "CHAT_MSG_COMBAT_PET_HITS", "COMBATHITOTHEROTHER", "Rex", "Test Dummy", 45 },
    { "CHAT_MSG_SPELL_PET_DAMAGE", "SPELLLOGOTHEROTHER", "Rex", "Claw", "Test Dummy", 60 },
  }
  local ok, bad = 0, 0
  for _, t in ipairs(tests) do
    local fmt = getglobal(t[2])
    if fmt then
      local msg = string.format(fmt, t[3], t[4], t[5], t[6])
      if t[2] == "COMBATHITOTHERSELF" then msg = msg .. " (12 absorbed)" end
      if MD.Parse(t[1], msg) then ok = ok + 1 else bad = bad + 1; say("not understood: " .. msg) end
    else
      say("this client has no " .. t[2])
    end
  end
  say(formatCount .. " message formats loaded; test sentences understood: " .. ok .. ", not: " .. bad)
end

MD.SelfTest = selfTest

function MD.ResetPosition()
  local d = defaults()
  db.x, db.y, db.width, db.height = nil, nil, d.width, d.height
  restorePosition()
  MD.Layout()
end

local TOGGLES = { time = "timestamps", school = "school", pet = "pet", healsin = "healsIn", healsout = "healsOut", casts = "casts", buffs = "buffs", clips = "clips", target = "showTarget", mark = "raidMark" }

local COMPARE_CMDS = { fights = true, store = true, analyze = true, view = true, replay = true, pause = true, live = true,
  delete = true, timeline = true, summary = true, export = true, sync = true }

SLASH_MONTALKOMBAT1 = "/montalkombat"
SLASH_MONTALKOMBAT2 = "/mtk"
SlashCmdList["MONTALKOMBAT"] = function(msg)
  msg = string.lower(msg or "")
  if msg == "" then MD.ShowOptions() return end
  local cmd, arg = msg, ""
  local s, e, a, b = string.find(msg, "^(%S+)%s+(.*)$")
  if s then cmd, arg = a, b end
  if cmd == "lock" or cmd == "unlock" then
    db.locked = (cmd == "lock")
    say("window " .. cmd .. "ed.")
  elseif cmd == "reset" then
    MD.ResetPosition()
  elseif cmd == "clear" then
    MD.Clear()
  elseif cmd == "size" then
    local n = tonumber(arg)
    if n and (n == 0 or (n >= 6 and n <= 24)) then
      db.fontSize = n
      MD.ApplyFont()
    else
      say("/mtk size 6-24, or 0 for the chat font size.")
    end
  elseif cmd == "test" then
    selfTest()
  elseif cmd == "spell" then
    if arg == "both" or arg == "name" or arg == "icon" then
      db.spellMode = arg
      MD.Layout()
    else
      say("/mtk spell both, name or icon")
    end
  elseif TOGGLES[cmd] then
    local key = TOGGLES[cmd]
    db[key] = not db[key]
    say(cmd .. (db[key] and " on" or " off"))
    MD.Layout()
    if MD.RefreshBar then MD.RefreshBar() end
  elseif cmd == "off" or cmd == "on" then
    db.enabled = (cmd == "on")
    ReloadUI()
  elseif cmd == "compare" then
    if arg == "" then MD.Compare.ToggleWindow() else MD.Compare.Slash(arg) end
  elseif COMPARE_CMDS[cmd] then
    MD.Compare.Slash(msg)
  elseif cmd == "autostore" then
    MD.Compare.AutoStoreToggle()
    say("auto-store " .. (MD.Compare.db.autoAll and "on" or "off"))
  else
    say("/mtk (options), lock, unlock, reset, clear, size N, spell both|name|icon, test, off, on; toggles: time, school, pet, healsin, healsout, casts, buffs, clips, target, mark")
    say("comparison and fights: /mtk compare (window), fights, store [name], autostore, analyze N, view N, replay N, pause, live, delete N|all, export N|all, sync, timeline, summary; /mtk compare <anything else> for its other commands")
  end
end
