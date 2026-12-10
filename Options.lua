-- MonTalKombat options window (same look as MonChat's)
local MD = MonTalKombat
local win, sizeBox
local checks, modes = {}, {}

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

local MODES = {
  { "both", "Icon + spell name" },
  { "name", "Spell name" },
  { "icon", "Icon only" },
}

-- key in the saved table, label, column (0 or 1), row
local OPTIONS = {
  { "showTarget", "Target name", 0, 0 },
  { "raidMark", "Target raid mark", 1, 0 },
  { "timestamps", "Timestamps", 0, 1 },
  { "school", "School colours", 1, 1 },
  { "healsIn", "Incoming heals", 0, 2 },
  { "healsOut", "Outgoing heals", 1, 2 },
  { "pet", "Pet damage", 0, 3 },
  { "casts", "Casts (start / abort)", 1, 3 },
  { "locked", "Lock window", 0, 4 },
  { "buffs", "Buff gains", 1, 4 },
  { "clips", "Auto Shot delays (MonClip)", 0, 5 },
}

local function update()
  local db = MD.db
  for _, m in ipairs(MODES) do modes[m[1]]:SetChecked(db.spellMode == m[1]) end
  for key, c in pairs(checks) do c:SetChecked(db[key]) end
  sizeBox:SetText(tostring(db.fontSize or 0))
end

local function build()
  win = CreateFrame("Frame", "MonTalKombatOptions", UIParent)
  win:SetWidth(380)
  win:SetHeight(432)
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
  table.insert(UISpecialFrames, "MonTalKombatOptions")
  CreateFrame("Button", "MonTalKombatOptionsClose", win, "UIPanelCloseButton"):SetPoint("TOPRIGHT", win, "TOPRIGHT", -6, -6)

  heading("MonTalKombat", 20, -18)

  heading("Spell", 20, -46)
  for i, m in ipairs(MODES) do
    local c = checkbox("MonTalKombatMode" .. i, 20 + (i - 1) * 118, -62, function()
      MD.db.spellMode = this.key
      MD.Layout()
      update()
    end)
    c.key = m[1]
    c.label:SetText(m[2])
    modes[m[1]] = c
  end

  heading("Show", 20, -96)
  for i, o in ipairs(OPTIONS) do
    local c = checkbox("MonTalKombatOption" .. i, 20 + o[3] * 175, -112 - o[4] * 22, function()
      MD.db[this.key] = this:GetChecked() and true or false
      MD.Layout()
      if MD.RefreshBar then MD.RefreshBar() end
    end)
    c.key = o[1]
    c.label:SetText(o[2])
    checks[o[1]] = c
  end

  local note = win:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
  note:SetPoint("TOPLEFT", win, "TOPLEFT", 20, -250)
  note:SetWidth(340)
  note:SetJustifyH("LEFT")
  note:SetText("The raid mark is the one on your current target, shown on lines that involve that target.")

  heading("Font size", 20, -280)
  sizeBox = CreateFrame("EditBox", "MonTalKombatFontSize", win, "InputBoxTemplate")
  sizeBox:SetWidth(40)
  sizeBox:SetHeight(20)
  sizeBox:SetPoint("TOPLEFT", win, "TOPLEFT", 100, -276)
  sizeBox:SetAutoFocus(false)
  sizeBox:SetScript("OnEnterPressed", function() this:ClearFocus() end)
  sizeBox:SetScript("OnEscapePressed", function() this:ClearFocus() end)
  sizeBox:SetScript("OnEditFocusLost", function()
    local n = tonumber(this:GetText())
    if n and (n == 0 or (n >= 6 and n <= 24)) then
      MD.db.fontSize = n
      MD.ApplyFont()
    end
    this:SetText(tostring(MD.db.fontSize or 0))
  end)
  local hint = win:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
  hint:SetPoint("LEFT", sizeBox, "RIGHT", 8, 0)
  hint:SetText("6-24, 0 = same as chat")

  button("MonTalKombatClear", "Clear log", 100, 20, -320, function() MD.Clear() end)
  button("MonTalKombatReset", "Reset position", 110, 128, -320, function() MD.ResetPosition() end)
  button("MonTalKombatTest", "Self test", 100, 246, -320, function() MD.SelfTest() end)

  heading("Comparison and fights", 20, -356)
  local function compareButton(name, text, x, fn)
    button(name, text, 108, x, -380, function()
      if MD.Compare.db then fn(MD.Compare) end
    end)
  end
  compareButton("MonTalKombatCompareWin", "Compare window", 20, function(c) c.ToggleWindow() end)
  compareButton("MonTalKombatCompareOpt", "Compare options", 134, function(c) c.ShowOptions() end)
  compareButton("MonTalKombatCompareFights", "Stored fights", 248, function(c) c.ShowFights() end)
end

function MD.ShowOptions()
  if not MD.db then return end
  if not win then build() end
  win:Show()
  update()
end
