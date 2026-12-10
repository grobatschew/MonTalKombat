-- MonTalKombat comparison options window (same look as MonChat's)
local MD = MonTalKombat.Compare
local win, sizeBox, colBox, keepBox, rosterText
local checks = {}

local function checkbox(name, x, y, onClick)
  local c = CreateFrame("CheckButton", name, win, "UICheckButtonTemplate")
  c:SetWidth(22)
  c:SetHeight(22)
  c:SetPoint("TOPLEFT", win, "TOPLEFT", x, y)
  c.label = getglobal(name .. "Text")
  c:SetScript("OnClick", onClick)
  return c
end

local function button(name, text, width, x, y, onClick)
  local b = CreateFrame("Button", name, win, "UIPanelButtonTemplate")
  b:SetWidth(width)
  b:SetHeight(20)
  b:SetPoint("TOPLEFT", win, "TOPLEFT", x, y)
  b:SetText(text)
  b:SetScript("OnClick", onClick)
  return b
end

local function heading(text, x, y)
  local fs = win:CreateFontString(nil, "ARTWORK", "GameFontNormal")
  fs:SetPoint("TOPLEFT", win, "TOPLEFT", x, y)
  fs:SetText(text)
  return fs
end

local function numberBox(name, x, y, lo, hi, zeroOk, onDone)
  local e = CreateFrame("EditBox", name, win, "InputBoxTemplate")
  e:SetWidth(40)
  e:SetHeight(20)
  e:SetPoint("TOPLEFT", win, "TOPLEFT", x, y)
  e:SetAutoFocus(false)
  e:SetScript("OnEnterPressed", function() this:ClearFocus() end)
  e:SetScript("OnEscapePressed", function() this:ClearFocus() end)
  e:SetScript("OnEditFocusLost", function()
    local n = tonumber(this:GetText())
    if n and ((zeroOk and n == 0) or (n >= lo and n <= hi)) then onDone(n) end
    MD.RefreshOptions()
  end)
  return e
end

-- key in the saved table, label, column, row
local OPTIONS = {
  { "trackOthers", "Track other players of your class (group)", 0, 0 },
  { "timestamps", "Timestamps", 0, 1 },
  { "autoReset", "Clear the data at the start of each fight", 0, 2 },
  { "autoBoss", "Store boss fights automatically", 0, 3 },
  { "autoAll", "Store every fight automatically (Auto-store)", 0, 4 },
  { "keepBosses", "Keep boss fights (drop other fights first)", 0, 5 },
  { "sync", "Share my fight summaries with the group", 0, 6 },
  { "syncRaid", "... also in raids (only after the fight)", 0, 7 },
  { "syncAnnounce", "... print who takes part (on start, every 5 min)", 0, 8 },
  { "keepPeers", "Keep summaries received from others", 0, 9 },
  { "locked", "Lock window", 0, 10 },
}

function MD.RefreshOptions()
  if not win then return end
  local db = MD.db
  for key, c in pairs(checks) do c:SetChecked(db[key]) end
  colBox:SetText(tostring(db.maxCols))
  sizeBox:SetText(tostring(db.fontSize or 0))
  keepBox:SetText(tostring(db.maxFights or 50))
  local text = ""
  for _, name in ipairs(MD.Roster()) do
    if db.hidden[name] then name = name .. " (hidden)" end
    if text == "" then text = name else text = text .. ", " .. name end
  end
  rosterText:SetText(text)
end

local function build()
  win = CreateFrame("Frame", "MonTalKombat2Options", UIParent)
  win:SetWidth(400)
  win:SetHeight(508)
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
  table.insert(UISpecialFrames, "MonTalKombat2Options")
  CreateFrame("Button", "MonTalKombat2OptionsClose", win, "UIPanelCloseButton"):SetPoint("TOPRIGHT", win, "TOPRIGHT", -6, -6)

  heading("MonTalKombat - comparison", 20, -18)
  local info = win:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
  info:SetPoint("TOPLEFT", win, "TOPLEFT", 20, -38)
  info:SetWidth(360)
  info:SetJustifyH("LEFT")
  info:SetText("Compares you with the group members who share your class. Click a name above the columns to hide that player.")

  for i, o in ipairs(OPTIONS) do
    local c = checkbox("MonTalKombat2Option" .. i, 20, -72 - o[4] * 22, function()
      MD.db[this.key] = this:GetChecked() and true or false
      if this.key == "trackOthers" then MD.RefreshRoster() end
      if (this.key == "autoAll" or this.key == "sync") and MonTalKombat.RefreshBar then MonTalKombat.RefreshBar() end
      if this.key == "sync" and MD.db.sync then MD.SyncRoster() end
      MD.Layout()
    end)
    c.key = o[1]
    c.label:SetText(o[2])
    checks[o[1]] = c
  end

  heading("Players side by side", 20, -320)
  colBox = numberBox("MonTalKombat2Cols", 170, -316, 2, 5, false, function(n)
    MD.db.maxCols = n
    MD.Layout()
  end)
  local h1 = win:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
  h1:SetPoint("LEFT", colBox, "RIGHT", 8, 0)
  h1:SetText("2-5")

  heading("Font size", 20, -346)
  sizeBox = numberBox("MonTalKombat2FontSize", 170, -342, 6, 24, true, function(n)
    MD.db.fontSize = n
    MD.ApplyFont()
  end)
  local h2 = win:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
  h2:SetPoint("LEFT", sizeBox, "RIGHT", 8, 0)
  h2:SetText("6-24, 0 = same as chat")

  heading("Stored fights kept", 20, -372)
  keepBox = numberBox("MonTalKombat2Keep", 170, -368, 1, 100, false, function(n)
    MD.db.maxFights = n
    MD.TrimFights()
  end)
  local h3 = win:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
  h3:SetPoint("LEFT", keepBox, "RIGHT", 8, 0)
  h3:SetText("1-100")

  heading("Tracked now", 20, -398)
  rosterText = win:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
  rosterText:SetPoint("TOPLEFT", win, "TOPLEFT", 110, -401)
  rosterText:SetWidth(270)
  rosterText:SetJustifyH("LEFT")

  button("MonTalKombat2Reset", "Clear fight", 90, 20, -444, function() MD.Reset(); MD.Render() end)
  button("MonTalKombat2Show", "Show hidden", 90, 116, -444, function() MD.ShowAll(); MD.RefreshOptions() end)
  button("MonTalKombat2Pos", "Reset position", 100, 212, -444, function() MD.ResetPosition() end)
  button("MonTalKombat2OptFights", "Stored fights...", 120, 20, -470, function() MD.ShowFights() end)
  button("MonTalKombat2Test", "Self test", 70, 316, -444, function() MD.SelfTest(); MD.RefreshOptions() end)
end

function MD.ShowOptions()
  if not MD.db then return end
  if not win then build() end
  win:Show()
  MD.RefreshOptions()
end
