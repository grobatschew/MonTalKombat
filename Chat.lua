-- MonTalKombat group chat window: ephemeral chat with party/raid members who run the addon
-- Nothing is saved; messages fade after a few minutes and are gone after a reload.
local MD = MonTalKombat.Compare
local win, msgs, edit, status
local log = {}            -- kept in memory so the window can be opened late
local unread = 0

local function stamp()
  return date("%H:%M")
end

local function line(name, text, mine)
  local col = mine and "ffd100" or "7fd4ff"
  return "|cff888888" .. stamp() .. "|r |cff" .. col .. name .. "|r: " .. text
end

local function updateStatus()
  if not status then return end
  local raid = GetNumRaidMembers() > 0
  local who = MD.PeerCount and MD.PeerCount() or 0
  local text = who .. " in your group run the addon."
  if raid then text = text .. " In a raid, messages go out only when you are out of combat." end
  status:SetText(text)
end

function MD.ChatReceived(name, text, mine)
  local entry = line(name, text, mine)
  table.insert(log, entry)
  while table.getn(log) > 100 do table.remove(log, 1) end
  if msgs then msgs:AddMessage(entry) end
  if not mine and not (win and win:IsShown()) then
    unread = unread + 1
    if MonTalKombat.RefreshBar then MonTalKombat.RefreshBar() end
  end
end

function MD.ChatUnread() return unread end
function MD.OnPeers() updateStatus() end

local function build()
  win = CreateFrame("Frame", "MonTalKombat2Chat", UIParent)
  win:SetWidth(400)
  win:SetHeight(260)
  win:SetPoint("CENTER", UIParent, "CENTER", 0, 20)
  win:SetFrameStrata("DIALOG")
  win:SetBackdrop({
    bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
    edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
    tile = true, tileSize = 32, edgeSize = 32,
    insets = { left = 11, right = 12, top = 12, bottom = 11 },
  })
  win:EnableMouse(true)
  win:SetMovable(true)
  win:RegisterForDrag("LeftButton")
  win:SetScript("OnDragStart", function() this:StartMoving() end)
  win:SetScript("OnDragStop", function() this:StopMovingOrSizing() end)
  win:Hide()
  table.insert(UISpecialFrames, "MonTalKombat2Chat")
  CreateFrame("Button", "MonTalKombat2ChatClose", win, "UIPanelCloseButton"):SetPoint("TOPRIGHT", win, "TOPRIGHT", -6, -6)

  local h = win:CreateFontString(nil, "ARTWORK", "GameFontNormal")
  h:SetPoint("TOPLEFT", win, "TOPLEFT", 20, -18)
  h:SetText("MonTalKombat - group chat")
  status = win:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
  status:SetPoint("TOPLEFT", win, "TOPLEFT", 20, -38)
  status:SetWidth(360)
  status:SetJustifyH("LEFT")

  msgs = CreateFrame("ScrollingMessageFrame", "MonTalKombat2ChatMsgs", win)
  msgs:SetPoint("TOPLEFT", win, "TOPLEFT", 20, -62)
  msgs:SetPoint("BOTTOMRIGHT", win, "BOTTOMRIGHT", -20, 50)
  msgs:SetFontObject(ChatFontNormal)
  msgs:SetJustifyH("LEFT")
  msgs:SetMaxLines(100)
  msgs:SetFading(true)
  msgs:SetTimeVisible(180)
  msgs:SetFadeDuration(4)
  msgs:EnableMouseWheel(true)
  msgs:SetScript("OnMouseWheel", function()
    if arg1 > 0 then this:ScrollUp() else this:ScrollDown() end
  end)
  for _, entry in ipairs(log) do msgs:AddMessage(entry) end

  edit = CreateFrame("EditBox", "MonTalKombat2ChatEdit", win, "InputBoxTemplate")
  edit:SetWidth(350)
  edit:SetHeight(20)
  edit:SetPoint("BOTTOMLEFT", win, "BOTTOMLEFT", 26, 20)
  edit:SetAutoFocus(false)
  edit:SetMaxLetters(200)
  edit:SetScript("OnEnterPressed", function()
    local text = this:GetText()
    if text and text ~= "" then MD.SendChat(text) end
    this:SetText("")
  end)
  edit:SetScript("OnEscapePressed", function() this:ClearFocus() end)

  win:SetScript("OnShow", function()
    unread = 0
    if MonTalKombat.RefreshBar then MonTalKombat.RefreshBar() end
    updateStatus()
  end)
end

function MD.ToggleChat()
  if not MD.db then return end
  if not win then build() end
  if win:IsShown() then win:Hide() else win:Show(); edit:SetFocus() end
end
