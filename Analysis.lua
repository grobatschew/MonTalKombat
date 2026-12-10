-- MonTalKombat ability analysis of one stored fight: group overview, you, and everyone whose data is there
local MD = MonTalKombat.Compare
local VISIBLE = 15
local win, titleFs, noteFs, srcFs, headFs, lines
local seg, sources, srcIdx, results, offset = nil, nil, 1, nil, 0
local allPer, allOverview = nil, nil

-- x, width, justify, header
local ABILITY_COLS = {
  { 0, 150, "LEFT", "Ability" },
  { 154, 38, "RIGHT", "Uses" },
  { 196, 46, "RIGHT", "Min" },
  { 246, 46, "RIGHT", "Max" },
  { 296, 50, "RIGHT", "Avg" },
  { 350, 54, "RIGHT", "DPS" },
  { 408, 50, "RIGHT", "Share" },
  { 462, 84, "RIGHT", "Crits" },
  { 550, 40, "RIGHT", "Miss" },
  { 594, 44, "RIGHT", "Dodge" },
  { 642, 44, "RIGHT", "Parry" },
  { 690, 50, "RIGHT", "Glance" },
  { 746, 78, "RIGHT", "Clip cost" },
  { 828, 58, "RIGHT", "Lost dmg" },
}
local OVERVIEW_COLS = {
  { 0, 150, "LEFT", "Player" },
  { 154, 90, "LEFT", "Class" },
  { 248, 80, "RIGHT", "Damage" },
  { 332, 64, "RIGHT", "DPS" },
  { 400, 80, "RIGHT", "Healing" },
  { 484, 64, "RIGHT", "HPS" },
  { 556, 80, "LEFT", "Data from" },
  { 640, 50, "RIGHT", "Share" },
}
local MAXCOLS = 14
local PIE_N, PIE_CELL = 23, 5
local PALETTE = {
  { 1.00, 0.82, 0.00 }, { 0.30, 0.75, 1.00 }, { 1.00, 0.45, 0.30 }, { 0.45, 0.90, 0.40 },
  { 0.75, 0.50, 1.00 }, { 1.00, 0.60, 0.85 }, { 0.30, 0.90, 0.85 },
}
local OTHER_COL = { 0.55, 0.55, 0.55 }
local pieCells, pieLegend, pieCaption = nil, nil, nil

local function newStat(name, kind)
  return { name = name, kind = kind, hits = 0, crits = 0, glances = 0, total = 0, min = nil, max = 0,
    miss = 0, dodge = 0, parry = 0, other = 0 }
end

local function uses(r) return r.hits + r.miss + r.dodge + r.parry + r.other end

-- totals per kind appended after the ability rows
local function addTotals(out)
  for _, kind in ipairs({ "dmg", "heal" }) do
    local t, any = newStat(kind == "dmg" and "Total damage" or "Total healing", kind), false
    t.isTotal = true
    for _, r in ipairs(out) do
      if not r.isTotal and r.kind == kind then
        any = true
        t.hits = t.hits + r.hits; t.crits = t.crits + r.crits; t.glances = t.glances + r.glances
        t.total = t.total + r.total; t.miss = t.miss + r.miss; t.dodge = t.dodge + r.dodge
        t.parry = t.parry + r.parry; t.other = t.other + r.other
        if r.clipN then t.clipN = (t.clipN or 0) + r.clipN; t.clipT = (t.clipT or 0) + r.clipT; t.lost = (t.lost or 0) + r.lost end
        if r.clipNA then t.clipNA = true end
        if r.max > t.max then t.max = r.max end
        if r.min and (not t.min or r.min < t.min) then t.min = r.min end
      end
    end
    if t.clipN then t.clipNA = nil end
    if any then table.insert(out, t) end
  end
  return out
end

-- ability rows of one player from the recorded actions of a stored fight
function MD.AnalyzeFight(s, who)
  local out = {}
  local me = who or MD.Me()
  local pi
  for i, n in ipairs(s.players) do if n == me then pi = i end end
  if not pi then return out end
  local dodgeL = string.lower(getglobal("DODGE") or "Dodge")
  local parryL = string.lower(getglobal("PARRY") or "Parry")
  local missL = string.lower(getglobal("MISS") or "Miss")
  local by = {}
  local ev = s.ev
  for i = 1, s.n do
    local b = (i - 1) * 6
    if ev[b + 2] == pi then
      local name = s.spells[ev[b + 3]]
      local code = ev[b + 4]
      local r = by[name]
      if not r then
        r = newStat(name, code == 2 and "heal" or "dmg")
        by[name] = r
        table.insert(out, r)
      end
      if code == 3 then
        local label = string.lower(s.labels[ev[b + 5]] or "miss")
        if label == dodgeL then r.dodge = r.dodge + 1
        elseif label == parryL then r.parry = r.parry + 1
        elseif label == missL then r.miss = r.miss + 1
        else r.other = r.other + 1 end
      else
        if code == 2 then r.kind = "heal" end
        local amount = ev[b + 5]
        r.hits = r.hits + 1
        r.total = r.total + amount
        if amount > r.max then r.max = amount end
        if not r.min or amount < r.min then r.min = amount end
        if ev[b + 6] == 1 then r.crits = r.crits + 1 elseif ev[b + 6] == 2 then r.glances = r.glances + 1 end
      end
    end
  end
  -- Auto Shot delays reported by MonClip (only for the person who recorded the fight):
  -- with a clip source every damage ability starts at 0, without one the cells show "-"
  if s.rec and s.rec.name == me then
    local has = s.clipSource or s.clips
    for _, r in ipairs(out) do
      if r.kind == "dmg" then
        if has then r.clipN, r.clipT, r.lost = 0, 0, 0 else r.clipNA = true end
      end
    end
  end
  if s.clips and s.rec and s.rec.name == me then
    local auto = nil
    for _, r in ipairs(out) do if r.name == "Auto Shot" and r.kind == "dmg" then auto = r end end
    local dur = s.dur
    if not dur or dur < 1 then dur = 1 end
    local autoDps = auto and auto.total / dur or 0
    for _, c in ipairs(s.clips) do
      local sec = c.d / 100
      if c.c == "spell" and c.s then
        local r = by[c.s]
        if not r then
          r = newStat(c.s, "dmg")
          by[c.s] = r
          table.insert(out, r)
        end
        r.clipN = (r.clipN or 0) + 1
        r.clipT = (r.clipT or 0) + sec
        r.lost = (r.lost or 0) + sec * autoDps
      else
        -- movement, range and unknown causes are rows of their own, so they appear in the table and in the total
        local label = c.s or "Unknown delay"
        if label == "Unknown" then label = "Unknown delay" end
        local r = by[label]
        if not r then
          r = newStat(label, "dmg")
          r.pseudo = true
          by[label] = r
          table.insert(out, r)
        end
        r.clipN = (r.clipN or 0) + 1
        r.clipT = (r.clipT or 0) + sec
        r.lost = (r.lost or 0) + sec * autoDps
      end
    end
  end
  table.sort(out, function(a, b)
    if a.total ~= b.total then return a.total > b.total end
    return a.name < b.name
  end)
  return addTotals(out)
end

-- ability rows of a player whose summary was sent by their own addon
function MD.AnalyzePeer(s, who)
  local p = s.peers and s.peers[who]
  if not p then return {} end
  local rows = MD.DecodeSummary(p.s)
  table.sort(rows, function(a, b)
    if a.total ~= b.total then return a.total > b.total end
    return a.name < b.name
  end)
  return addTotals(rows)
end

-- one line per player: from the recorded actions, or from the player's own summary when there is one
function MD.GroupOverview(s)
  local rows, seen = {}, {}
  local dur = s.dur
  if dur < 1 then dur = 1 end
  for i, name in ipairs(s.players) do
    local info = s.pinfo and s.pinfo[i] or {}
    seen[name] = true
    table.insert(rows, { name = name, class = info.c, dmg = info.d or 0, heal = info.h or 0, from = (name == MD.Me()) and "you" or "log" })
  end
  if s.peers then
    for name, p in pairs(s.peers) do
      local row
      for _, r in ipairs(rows) do if r.name == name then row = r end end
      if not row then row = { name = name }; table.insert(rows, row) end
      row.class, row.dmg, row.heal, row.from = p.c, p.d or 0, p.h or 0, "sync"
    end
  end
  table.sort(rows, function(a, b)
    if a.dmg ~= b.dmg then return a.dmg > b.dmg end
    return a.name < b.name
  end)
  for _, r in ipairs(rows) do r.dps, r.hps = r.dmg / dur, r.heal / dur end
  return rows
end

-- all stored fights together: per player the abilities summed over every fight they appear in.
-- DPS of a player is their total over the combined length of the fights they took part in.
function MD.AnalyzeAll()
  local fights = MD.db.fights
  local pseudo = { name = "All stored fights", dur = 0, all = true, nFights = table.getn(fights), players = {} }
  local per = {}      -- name -> { by = {key -> stat}, order = {stats}, dur, n, class, dmg, heal }
  local order = {}
  for _, s in ipairs(fights) do
    pseudo.dur = pseudo.dur + (s.dur or 0)
    for _, o in ipairs(MD.GroupOverview(s)) do
      local p = per[o.name]
      if not p then
        p = { by = {}, list = {}, dur = 0, n = 0, dmg = 0, heal = 0 }
        per[o.name] = p
        table.insert(order, o.name)
      end
      p.n = p.n + 1
      p.dur = p.dur + (s.dur or 0)
      p.class = o.class or p.class
      p.dmg = p.dmg + (o.dmg or 0)
      p.heal = p.heal + (o.heal or 0)
      local rows
      if s.peers and s.peers[o.name] then rows = MD.AnalyzePeer(s, o.name) else rows = MD.AnalyzeFight(s, o.name) end
      for _, r in ipairs(rows) do
        if not r.isTotal then
          local key = r.name .. "\1" .. r.kind
          local t = p.by[key]
          if not t then
            t = newStat(r.name, r.kind)
            t.pseudo = r.pseudo
            p.by[key] = t
            table.insert(p.list, t)
          end
          t.hits = t.hits + r.hits; t.crits = t.crits + r.crits; t.glances = t.glances + r.glances
          t.total = t.total + r.total; t.miss = t.miss + r.miss; t.dodge = t.dodge + r.dodge
          t.parry = t.parry + r.parry; t.other = t.other + r.other
          if r.clipN then
            t.clipNA = nil
            t.clipN = (t.clipN or 0) + r.clipN; t.clipT = (t.clipT or 0) + r.clipT; t.lost = (t.lost or 0) + r.lost
          elseif r.clipNA and not t.clipN then
            t.clipNA = true
          end
          if r.max > t.max then t.max = r.max end
          if r.min and (not t.min or r.min < t.min) then t.min = r.min end
        end
      end
    end
  end
  for _, name in ipairs(order) do
    local p = per[name]
    table.sort(p.list, function(a, b)
      if a.total ~= b.total then return a.total > b.total end
      return a.name < b.name
    end)
    p.rows = addTotals(p.list)
    for _, r in ipairs(p.rows) do r.dur = p.dur end
  end
  table.sort(order, function(a, b)
    if per[a].dmg ~= per[b].dmg then return per[a].dmg > per[b].dmg end
    return a < b
  end)
  local overview = {}
  for _, name in ipairs(order) do
    local p = per[name]
    local d = p.dur
    if d < 1 then d = 1 end
    table.insert(overview, { name = name, class = p.class, dmg = p.dmg, heal = p.heal, dps = p.dmg / d, hps = p.heal / d,
      from = p.n .. (p.n == 1 and " fight" or " fights") })
  end
  return pseudo, per, order, overview
end

local function cellsFor(r, dur)
  if r.dur then dur = r.dur end
  local n = uses(r)
  if r.pseudo then
    return { r.name, "-", "-", "-", "-", "-", "-", "-", "-", "-", "-", "-",
      r.clipN .. "x " .. string.format("%.2fs", r.clipT), "~" .. math.floor(r.lost + 0.5) }
  end
  local min, max, avg, dps, crit = "-", "-", "-", "-", "-"
  if r.hits > 0 then
    min, max = tostring(r.min or 0), tostring(r.max)
    avg = string.format("%.1f", r.total / r.hits)
    crit = r.crits .. " (" .. math.floor(100 * r.crits / r.hits + 0.5) .. "%)"
  end
  if r.total > 0 then dps = string.format("%.1f", r.total / dur) end
  local miss = tostring(r.miss)
  if r.other > 0 then miss = miss .. "+" .. r.other end
  local share = "-"
  if r.share then share = string.format("%.1f%%", r.share * 100) end
  local clip, lost = "", ""
  if r.clipN and r.clipN > 0 then
    clip = r.clipN .. "x " .. string.format("%.2fs", r.clipT)
    lost = "~" .. math.floor(r.lost + 0.5)
  elseif r.clipN then
    clip, lost = "0.00s", "0"
  elseif r.clipNA then
    clip, lost = "-", "-"
  end
  return { r.name, tostring(n), min, max, avg, dps, share, crit, miss, tostring(r.dodge), tostring(r.parry), tostring(r.glances), clip, lost }
end

local function overviewCells(r)
  local share = "-"
  if r.share then share = string.format("%.1f%%", r.share * 100) end
  return { r.name, r.class or "", tostring(r.dmg), string.format("%.1f", r.dps), tostring(r.heal), string.format("%.1f", r.hps), r.from, share }
end

local function applyColumns(cols)
  for c = 1, MAXCOLS do
    local col = cols[c]
    if col then
      headFs[c]:ClearAllPoints()
      headFs[c]:SetPoint("TOPLEFT", win, "TOPLEFT", 22 + col[1], -64)
      headFs[c]:SetWidth(col[2])
      headFs[c]:SetJustifyH(col[3])
      headFs[c]:SetText(col[4])
      headFs[c]:Show()
      for i = 1, VISIBLE do
        local fs = lines[i][c]
        fs:ClearAllPoints()
        fs:SetPoint("TOPLEFT", win, "TOPLEFT", 22 + col[1], -82 - (i - 1) * 16)
        fs:SetWidth(col[2])
        fs:SetJustifyH(col[3])
      end
    else
      headFs[c]:Hide()
      for i = 1, VISIBLE do lines[i][c]:SetText("") end
    end
  end
end

-- fills the share column and the colours, and draws the pie (a dot matrix: no rotated textures in 1.12)
local function drawPie(overview)
  local items, total, caption = {}, 0, ""
  for _, r in ipairs(results) do r.color = nil; r.share = nil end
  if overview then
    caption = "Damage by player"
    for _, r in ipairs(results) do
      if (r.dmg or 0) > 0 then table.insert(items, { r = r, name = r.name, v = r.dmg }); total = total + r.dmg end
    end
  else
    local pk = "dmg"
    local any = false
    for _, r in ipairs(results) do if not r.isTotal and r.kind == "dmg" and r.total > 0 then any = true end end
    if not any then pk = "heal" end
    caption = pk == "dmg" and "Share of damage" or "Share of healing"
    for _, r in ipairs(results) do
      if not r.isTotal and r.kind == pk and r.total > 0 then
        table.insert(items, { r = r, name = r.name, v = r.total }); total = total + r.total
      end
    end
    for _, r in ipairs(results) do
      if r.isTotal and ((pk == "dmg" and r.kind == "dmg") or (pk == "heal" and r.kind == "heal")) then r.share = 1 end
    end
  end
  local slices = {}
  local rest = 0
  for i, it in ipairs(items) do
    it.r.share = it.v / total
    if i <= table.getn(PALETTE) then
      it.r.color = PALETTE[i]
      table.insert(slices, { name = it.name, v = it.v, col = PALETTE[i] })
    else
      rest = rest + it.v
    end
  end
  if rest > 0 then table.insert(slices, { name = "other", v = rest, col = OTHER_COL }) end
  pieCaption:SetText(total > 0 and caption or "")
  -- slice boundaries as fractions of the full circle
  local acc, bounds = 0, {}
  for i, sl in ipairs(slices) do acc = acc + sl.v / total; bounds[i] = acc end
  local mid = (PIE_N + 1) / 2
  local rad = PIE_N / 2
  for gy = 1, PIE_N do
    for gx = 1, PIE_N do
      local cell = pieCells[(gy - 1) * PIE_N + gx]
      local dx, dy = gx - mid, mid - gy
      if total > 0 and dx * dx + dy * dy <= rad * rad then
        local a = math.atan2(dx, dy) / (2 * math.pi)     -- 0 at the top, clockwise
        if a < 0 then a = a + 1 end
        local k = 1
        while k < table.getn(slices) and a > bounds[k] do k = k + 1 end
        local c = slices[k].col
        cell:SetTexture(c[1], c[2], c[3], 1)
        cell:Show()
      else
        cell:Hide()
      end
    end
  end
  for i = 1, table.getn(pieLegend) do
    local sl = slices[i]
    if sl and total > 0 then
      local c = sl.col
      pieLegend[i]:SetText(string.format("|cff%02x%02x%02x%s|r  %.1f%%", math.floor(c[1] * 255), math.floor(c[2] * 255), math.floor(c[3] * 255),
        string.sub(sl.name, 1, 16), sl.v / total * 100))
    else
      pieLegend[i]:SetText("")
    end
  end
end

local function refresh()
  if not win or not win:IsShown() or not seg or not results then return end
  local src = sources[srcIdx]
  local overview = (src == "overview")
  drawPie(overview)
  applyColumns(overview and OVERVIEW_COLS or ABILITY_COLS)
  local n = table.getn(results)
  local maxOff = n - VISIBLE
  if maxOff < 0 then maxOff = 0 end
  if offset > maxOff then offset = maxOff end
  if offset < 0 then offset = 0 end
  if seg.all then
    titleFs:SetText(seg.name .. " (" .. seg.nFights .. ")  |cff888888" .. MD.mmss(seg.dur) .. " in total|r")
  else
    titleFs:SetText("Fight: " .. seg.name .. "  |cff888888" .. MD.mmss(seg.dur) .. "|r")
  end
  local label = overview and "Group overview" or src
  local note = ""
  if not overview and seg.all then
    note = " (summed over all stored fights they appear in)"
  elseif not overview then
    if seg.peers and seg.peers[src] then note = " (their own summary)" else note = " (from the recorded actions)" end
  end
  srcFs:SetText(label .. note .. "   |cff888888" .. srcIdx .. "/" .. table.getn(sources) .. "|r")
  for i = 1, VISIBLE do
    local r = results[offset + i]
    local cells
    if r then cells = overview and overviewCells(r) or cellsFor(r, seg.dur) end
    for c = 1, MAXCOLS do
      local text = ""
      if cells and cells[c] then
        text = cells[c]
        if c == 1 then
          if r.color then
            text = string.format("|cff%02x%02x%02x%s|r", math.floor(r.color[1] * 255), math.floor(r.color[2] * 255), math.floor(r.color[3] * 255), text)
          elseif not overview then
            if r.isTotal then text = "|cffffd100" .. text .. "|r"
            elseif r.kind == "heal" then text = "|cff4dff4d" .. text .. "|r" end
          end
        end
      end
      lines[i][c]:SetText(text)
    end
  end
  if n == 0 then
    noteFs:SetText("Nothing recorded for this one.")
  elseif overview then
    noteFs:SetText("Data from: you / log = recorded from your combat log, sync = the player's own summary sent by their addon. Wheel scrolls, < > change the view.")
  else
    if seg.all then
      noteFs:SetText("Summed over every stored fight the player appears in; DPS = total / combined length of those fights. < > change the player.")
    else
      noteFs:SetText("Uses = landed + avoided. Crit % is of landed hits. Miss shows +N for blocks, resists and immunes. DPS = total / fight length. Clip cost = Auto Shot time this ability delayed (from MonClip; Movement / Range rows are time lost without a shot spell; - = no clip source was active, 0.00s = no clipping), Lost dmg = that time x your Auto Shot DPS (estimate). < > change the player.")
    end
  end
end

local function load()
  offset = 0
  local src = sources[srcIdx]
  if seg.all then
    if src == "overview" then results = allOverview else results = allPer[src] and allPer[src].rows or {} end
  elseif src == "overview" then
    results = MD.GroupOverview(seg)
  elseif seg.peers and seg.peers[src] then
    results = MD.AnalyzePeer(seg, src)
  else
    results = MD.AnalyzeFight(seg, src)
  end
  refresh()
end

local function step(d)
  if not seg then return end
  srcIdx = srcIdx + d
  if srcIdx < 1 then srcIdx = table.getn(sources) end
  if srcIdx > table.getn(sources) then srcIdx = 1 end
  load()
end

local function build()
  win = CreateFrame("Frame", "MonTalKombat2Analysis", UIParent)
  win:SetWidth(1090)
  win:SetHeight(390)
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
  win:EnableMouseWheel(true)
  win:SetMovable(true)
  win:RegisterForDrag("LeftButton")
  win:SetScript("OnDragStart", function() this:StartMoving() end)
  win:SetScript("OnDragStop", function() this:StopMovingOrSizing() end)
  win:SetScript("OnMouseWheel", function() offset = offset - arg1; refresh() end)
  win:Hide()
  table.insert(UISpecialFrames, "MonTalKombat2Analysis")
  CreateFrame("Button", "MonTalKombat2AnalysisClose", win, "UIPanelCloseButton"):SetPoint("TOPRIGHT", win, "TOPRIGHT", -6, -6)

  titleFs = win:CreateFontString(nil, "ARTWORK", "GameFontNormal")
  titleFs:SetPoint("TOPLEFT", win, "TOPLEFT", 20, -18)

  local function arrow(name, text, x, d)
    local b = CreateFrame("Button", name, win, "UIPanelButtonTemplate")
    b:SetWidth(26)
    b:SetHeight(20)
    b:SetPoint("TOPLEFT", win, "TOPLEFT", x, -38)
    b:SetText(text)
    b:SetScript("OnClick", function() step(d) end)
  end
  arrow("MonTalKombat2AnalysisPrev", "<", 20, -1)
  arrow("MonTalKombat2AnalysisNext", ">", 48, 1)
  srcFs = win:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
  srcFs:SetPoint("TOPLEFT", win, "TOPLEFT", 84, -42)

  headFs, lines = {}, {}
  for c = 1, MAXCOLS do
    headFs[c] = win:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
  end
  local line = win:CreateTexture(nil, "ARTWORK")
  line:SetTexture(0.6, 0.6, 0.6, 0.6)
  line:SetHeight(1)
  line:SetPoint("TOPLEFT", win, "TOPLEFT", 20, -78)
  line:SetPoint("TOPRIGHT", win, "TOPRIGHT", -20, -78)
  for i = 1, VISIBLE do
    lines[i] = {}
    for c = 1, MAXCOLS do
      lines[i][c] = win:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    end
  end
  noteFs = win:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
  noteFs:SetPoint("BOTTOMLEFT", win, "BOTTOMLEFT", 22, 18)
  noteFs:SetWidth(1040)
  noteFs:SetJustifyH("LEFT")
  -- pie chart area on the right
  pieCaption = win:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
  pieCaption:SetPoint("TOPLEFT", win, "TOPLEFT", 950, -64)
  pieCells = {}
  for gy = 1, PIE_N do
    for gx = 1, PIE_N do
      local t = win:CreateTexture(nil, "ARTWORK")
      t:SetWidth(PIE_CELL)
      t:SetHeight(PIE_CELL)
      t:SetPoint("TOPLEFT", win, "TOPLEFT", 950 + (gx - 1) * PIE_CELL, -82 - (gy - 1) * PIE_CELL)
      t:Hide()
      pieCells[(gy - 1) * PIE_N + gx] = t
    end
  end
  pieLegend = {}
  for i = 1, table.getn(PALETTE) + 1 do
    local fs = win:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    fs:SetPoint("TOPLEFT", win, "TOPLEFT", 950, -82 - PIE_N * PIE_CELL - 10 - (i - 1) * 14)
    fs:SetWidth(125)
    fs:SetJustifyH("LEFT")
    pieLegend[i] = fs
  end
  win:SetScript("OnShow", refresh)
end

-- the views of a fight: the overview first, then you, then everyone else by damage
local function buildSources(s)
  local list = { "overview" }
  local rows = MD.GroupOverview(s)
  local me = MD.Me()
  local haveMe = false
  for _, r in ipairs(rows) do if r.name == me then haveMe = true end end
  if haveMe then table.insert(list, me) end
  for _, r in ipairs(rows) do
    if r.name ~= me then table.insert(list, r.name) end
  end
  return list
end

function MD.ShowAnalysis(idx)
  if not MD.db then return end
  local s = MD.db.fights[idx]
  if not s then return end
  if not win then build() end
  seg = s
  sources = buildSources(s)
  srcIdx = table.getn(sources) > 1 and 2 or 1     -- start with your own abilities
  win:Show()
  load()
end

-- abilities over everything that is stored
function MD.ShowAnalysisAll()
  if not MD.db then return false end
  if table.getn(MD.db.fights) == 0 then return false end
  if not win then build() end
  local pseudo, per, order, overview = MD.AnalyzeAll()
  seg, allPer, allOverview = pseudo, per, overview
  sources = { "overview" }
  local me = MD.Me()
  if per[me] then table.insert(sources, me) end
  for _, name in ipairs(order) do
    if name ~= me then table.insert(sources, name) end
  end
  srcIdx = table.getn(sources) > 1 and 2 or 1
  win:Show()
  load()
  return true
end
