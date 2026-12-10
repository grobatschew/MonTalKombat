-- MonTalKombat stored fights window: view, replay, delete
local MD = MonTalKombat.Compare
local ROWS = 8
local win, rows, status, speedBtn, pauseBtn, deleteAllBtn
local offset, sel = 0, nil
local armedAt = nil

local function button(name, text, width, x, y, onClick)
  local b = CreateFrame("Button", name, win, "UIPanelButtonTemplate")
  b:SetWidth(width)
  b:SetHeight(20)
  b:SetPoint("TOPLEFT", win, "TOPLEFT", x, y)
  b:SetText(text)
  b:SetScript("OnClick", onClick)
  return b
end

local function rowText(idx, seg)
  local mark = seg.boss and "|cffff5050B|r " or ""
  local result = ""
  if seg.outcome == "kill" then result = " |cff4dff4dkill|r" elseif seg.outcome == "wipe" then result = " |cffff5050wipe|r" end
  local where = ""
  if seg.zone and seg.zone ~= "" then where = "  " .. seg.zone end
  if seg.groupSize and seg.groupSize > 1 then where = where .. " (" .. seg.groupSize .. ")" end
  if seg.peers then
    local n = 0
    for _ in pairs(seg.peers) do n = n + 1 end
    if n > 0 then where = where .. " +" .. n .. " synced" end
  end
  return idx .. ". " .. mark .. seg.name .. result .. "  |cff888888" .. MD.mmss(seg.dur) .. "  "
    .. date("%d/%m %H:%M", seg.time) .. where .. "|r"
end

function MD.RefreshFights()
  if not win or not win:IsShown() then return end
  local fights = MD.db.fights
  local n = table.getn(fights)
  if sel and sel > n then sel = nil end
  local maxOff = n - ROWS
  if maxOff < 0 then maxOff = 0 end
  if offset > maxOff then offset = maxOff end
  if offset < 0 then offset = 0 end
  for i = 1, ROWS do
    local r = rows[i]
    local idx = n - offset - i + 1          -- newest first
    local seg = fights[idx]
    if seg then
      r.idx = idx
      r.text:SetText(rowText(idx, seg))
      r:Show()
      if idx == sel then r.bg:Show() else r.bg:Hide() end
    else
      r.idx = nil
      r:Hide()
    end
  end
  local viewing = MD.Viewing()
  local replay, speeds = MD.ReplayInfo()
  local line = n .. " stored (keeps " .. (MD.db.maxFights or 50) .. "). "
  if viewing then line = line .. "Showing #" .. viewing.idx .. ": " .. viewing.seg.name .. "." else line = line .. "Showing the live fight." end
  status:SetText(line)
  if replay then
    speedBtn:SetText("Speed x" .. speeds[replay.speed])
    pauseBtn:SetText(replay.playing and "Pause" or "Play")
  else
    speedBtn:SetText("Speed")
    pauseBtn:SetText("Pause")
  end
  if armedAt then deleteAllBtn:SetText("Sure? Click") else deleteAllBtn:SetText("Delete all") end
  if n == 0 and not rows[1]:IsShown() then
    rows.hint:Show()
  else
    rows.hint:Hide()
  end
end

local function build()
  win = CreateFrame("Frame", "MonTalKombat2Fights", UIParent)
  win:SetWidth(420)
  win:SetHeight(415)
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
  win:SetScript("OnMouseWheel", function()
    offset = offset - arg1
    MD.RefreshFights()
  end)
  win:SetScript("OnUpdate", function()
    if armedAt and GetTime() - armedAt > 4 then armedAt = nil; MD.RefreshFights() end
  end)
  win:SetScript("OnShow", function() MD.RefreshFights() end)
  win:Hide()
  table.insert(UISpecialFrames, "MonTalKombat2Fights")
  CreateFrame("Button", "MonTalKombat2FightsClose", win, "UIPanelCloseButton"):SetPoint("TOPRIGHT", win, "TOPRIGHT", -6, -6)

  local h = win:CreateFontString(nil, "ARTWORK", "GameFontNormal")
  h:SetPoint("TOPLEFT", win, "TOPLEFT", 20, -18)
  h:SetText("MonTalKombat - stored fights")
  status = win:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
  status:SetPoint("TOPLEFT", win, "TOPLEFT", 20, -38)
  status:SetWidth(380)
  status:SetJustifyH("LEFT")

  rows = {}
  for i = 1, ROWS do
    local r = CreateFrame("Button", "MonTalKombat2FightRow" .. i, win)
    r:SetWidth(380)
    r:SetHeight(16)
    r:SetPoint("TOPLEFT", win, "TOPLEFT", 20, -58 - (i - 1) * 17)
    r.bg = r:CreateTexture(nil, "BACKGROUND")
    r.bg:SetAllPoints(r)
    r.bg:SetTexture(0.3, 0.5, 1, 0.35)
    r.bg:Hide()
    r:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight")
    r.text = r:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    r.text:SetPoint("LEFT", r, "LEFT", 2, 0)
    r.text:SetJustifyH("LEFT")
    r.text:SetWidth(374)
    r:SetScript("OnClick", function()
      sel = this.idx
      MD.RefreshFights()
    end)
    r:SetScript("OnDoubleClick", function()
      if this.idx then MD.StartReplay(this.idx) end
    end)
    rows[i] = r
  end
  rows.hint = win:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
  rows.hint:SetPoint("TOPLEFT", win, "TOPLEFT", 24, -64)
  rows.hint:SetWidth(370)
  rows.hint:SetJustifyH("LEFT")
  rows.hint:SetText("Nothing stored yet. Boss fights are stored automatically (see options); press Store current to keep any fight.")

  local function need(fn)
    return function()
      if sel then fn(sel) else DEFAULT_CHAT_FRAME:AddMessage("|cff33ff99MonTalKombat:|r pick a fight in the list first.") end
    end
  end
  button("MonTalKombat2FightView", "View", 60, 20, -200, need(MD.ViewFight))
  button("MonTalKombat2FightReplay", "Replay", 60, 84, -200, need(MD.StartReplay))
  pauseBtn = button("MonTalKombat2FightPause", "Pause", 60, 148, -200, function() MD.TogglePause() end)
  speedBtn = button("MonTalKombat2FightSpeed", "Speed", 80, 212, -200, function() MD.CycleSpeed() end)
  button("MonTalKombat2FightLive", "Live", 60, 296, -200, function() MD.ViewLive() end)

  button("MonTalKombat2FightStore", "Store current", 100, 20, -228, function()
    local seg = MD.StoreFight(nil, false, true)
    if not seg then DEFAULT_CHAT_FRAME:AddMessage("|cff33ff99MonTalKombat:|r nothing to store yet.") end
  end)
  button("MonTalKombat2FightClear", "Clear current", 100, 124, -228, function() MD.Reset(); MD.Render() end)
  button("MonTalKombat2FightDelete", "Delete", 70, 228, -228, need(function(i) MD.DeleteFight(i) end))
  deleteAllBtn = button("MonTalKombat2FightDeleteAll", "Delete all", 90, 302, -228, function()
    if armedAt then
      armedAt = nil
      MD.DeleteAllFights()
    else
      armedAt = GetTime()
      MD.RefreshFights()
    end
  end)

  button("MonTalKombat2FightAnalyze", "Analyze abilities", 130, 20, -256, need(function(i) MD.ShowAnalysis(i) end))
  button("MonTalKombat2FightExport", "Export fight", 100, 156, -256, need(function(i) MD.ShowExport(i) end))
  button("MonTalKombat2FightExportAll", "Export all", 90, 262, -256, function() MD.ShowExport(nil) end)
  button("MonTalKombat2FightAnalyzeAll", "Analyze all fights", 130, 20, -284, function()
    if not MD.ShowAnalysisAll() then DEFAULT_CHAT_FRAME:AddMessage("|cff33ff99MonTalKombat:|r nothing stored yet.") end
  end)

  local tip = win:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
  tip:SetPoint("TOPLEFT", win, "TOPLEFT", 20, -316)
  tip:SetWidth(380)
  tip:SetJustifyH("LEFT")
  tip:SetText("Click a fight to select it, double-click to replay. View shows it complete; Replay plays it back with the original timing (Pause / Speed). Clear current empties the live fight only. Analyze abilities shows a group overview and the abilities of you and the others (uses, damage range, crits, misses, dodges, parries, glancing blows) in the selected fight; Analyze all fights does the same summed over everything stored. Mouse wheel scrolls the list.")
end

function MD.ShowFights()
  if not MD.db then return end
  if not win then build() end
  if win:IsShown() then win:Hide() else win:Show() end
end
