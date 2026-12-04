-- Options > AddOns > VendorPoint: which buttons show, what the Ammo button looks for, and the
-- floating frame. All per character. /vp config opens it; right-clicking a button
-- gives the same choices in a menu.
local ADDON, VP = ...

local page = CreateFrame("Frame")
page.name = "VendorPoint"
local checks = {}
local category

local function Refresh()
  for _, cb in ipairs(checks) do cb:SetChecked(cb.get() and true or false) end
end
VP.RefreshOptions = Refresh

local function Check(label, tip, get, set)
  local cb = CreateFrame("CheckButton", nil, page, "UICheckButtonTemplate")
  cb:SetSize(26, 26)
  cb.get = get
  cb.label = cb:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  cb.label:SetPoint("LEFT", cb, "RIGHT", 4, 0)
  cb.label:SetText(label)
  cb:SetScript("OnClick", function(self)
    set(self:GetChecked() and true or false)
    Refresh()
  end)
  if tip then
    cb:SetScript("OnEnter", function(self)
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      GameTooltip:SetText(label)
      GameTooltip:AddLine(tip, 1, 1, 1, true)
      GameTooltip:Show()
    end)
    cb:SetScript("OnLeave", function() GameTooltip:Hide() end)
  end
  checks[#checks + 1] = cb
  return cb
end

local function Heading(text, anchor, y)
  local h = page:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  h:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, y)
  h:SetText(text)
  return h
end

local TIPS = {
  vendor = "Any merchant.",
  repair = "Merchants who repair.",
  reagent = "Merchants who sell class reagents: runes and powder, candles, symbols, ankhs, seeds and berries.",
  ammo = "Merchants who sell arrows or bullets (choose below, or right-click any button).",
  trainer = "Your class's trainer (hunters also get pet trainers, warlocks demon trainers).",
  mailbox = "The nearest mailbox your faction can use.",
}

local built = false
local function Build()
  if built then return end
  built = true
  local title = page:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
  title:SetPoint("TOPLEFT", 16, -16)
  title:SetText("VendorPoint")
  local sub = page:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  sub:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -6)
  sub:SetText("Buttons on your bag window that pin the nearest NPC of each kind. Settings are for this character.")

  local prev = Heading("Buttons", sub, -18)
  local gap = -6
  for _, k in ipairs(VP.KINDS) do
    local cb = Check("Show " .. k.label, TIPS[k.key],
      function() return VP.KindEnabled(k) end,
      function(on) VP.SetKindEnabled(k, on) end)
    cb:SetPoint("TOPLEFT", prev, "BOTTOMLEFT", prev.label and 0 or -2, gap)
    prev, gap = cb, -2
  end

  local ammoHead = Heading("Ammo button looks for", prev, -14)
  local arrows = Check("Arrows (bows and crossbows)", nil,
    function() return VP.AmmoKind() == "arrow" end,
    function() VP.SetAmmo("arrow") end)
  arrows:SetPoint("TOPLEFT", ammoHead, "BOTTOMLEFT", -2, -6)
  local bullets = Check("Bullets (guns)", nil,
    function() return VP.AmmoKind() == "bullet" end,
    function() VP.SetAmmo("bullet") end)
  bullets:SetPoint("TOPLEFT", arrows, "BOTTOMLEFT", 0, -2)

  local otherHead = Heading("Other", bullets, -14)
  local float = Check("Show the floating frame", "A small movable frame with the same buttons, for when the bags are closed. /vp lock, unlock and reset move it.",
    function() return VP.FloatingShown() end,
    function(on) VP.SetFloating(on) end)
  float:SetPoint("TOPLEFT", otherHead, "BOTTOMLEFT", -2, -6)

  local note = page:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  note:SetPoint("TOPLEFT", float, "BOTTOMLEFT", 2, -14)
  note:SetJustifyH("LEFT")
  note:SetText("Where the buttons sit on the bag window: /vp side inside | bottom | top | left | right")
end

page:SetScript("OnShow", function()
  Build()
  Refresh()
end)

if Settings and Settings.RegisterCanvasLayoutCategory then
  category = Settings.RegisterCanvasLayoutCategory(page, "VendorPoint")
  Settings.RegisterAddOnCategory(category)
end

VP.OpenOptions = function()
  if category and Settings and Settings.OpenToCategory then
    Settings.OpenToCategory(category:GetID())
  end
end
