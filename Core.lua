-- VendorPoint: Vendor, Repair, Reagents, Ammo, class Trainer and Mailbox icons on the bag window, plus an optional
-- floating frame; Options.lua picks which show. A click pins the nearest friendly NPC of that
-- kind (or the nearest mailbox) on the map, named, through WaypointUI when it's installed.
-- Shift-click pins the next one; right-click opens a menu to pick which buttons show and arrows/bullets. NPC flags and spawns come
-- from QuestieDB. The pick: the nearest few as the bird flies, then ranked by the walk there
-- (Nav.lua: terrain, walls and roads), with a nudge for your own zone and for towns.
local ADDON, VP = ...
local NN = {}
_G.VendorPoint = NN

local function Print(msg)
  DEFAULT_CHAT_FRAME:AddMessage("|cff33ccffVendorPoint|r: " .. tostring(msg))
end

---------------------------------------------------------------------------
-- Data from QuestieDB
---------------------------------------------------------------------------
-- Deployable bots. Questie kept spots where a player once dropped one, so they're not there.
local CAMP_BOT = {
  [14337] = true,  -- Field Repair Bot 74A
  [242498] = true, -- Reagent Bot
  [254695] = true, -- Repair Bot
}

-- Reagent and ammo vendors have no NPC flag of their own. They're the NPCs QuestieDB lists
-- as selling these items (the same item lists Questie's own Reagents / Ammo map filters use).
local REAGENT_ITEMS = {
  17031, 17032, 17020,                             -- Mage: Rune of Teleportation, Rune of Portals, Arcane Powder
  17030,                                           -- Shaman: Ankh
  17029, 17028,                                    -- Priest: Sacred Candle, Holy Candle
  21177, 17033,                                    -- Paladin: Symbol of Kings, Symbol of Divinity
  5565, 16583,                                     -- Warlock: Infernal Stone, Demonic Figurine
  17034, 17026, 17035, 17021, 17038, 17036, 17037, -- Druid: seeds and berries
}
local ARROW_ITEMS = { 2512, 2515, 3030, 11285, 19316, 28053, 28056 } -- Rough ... Jagged, Ice Threaded
local BULLET_ITEMS = { 2516, 2519, 3033, 11284, 19317, 28060, 28061 } -- Light Shot ... Accurate Slugs, Ice Threaded

-- Classes that can fire a bow or gun get the Ammo button by default.
local SHOOTERS = { HUNTER = true, WARRIOR = true, ROGUE = true }

-- key: the setting; label: button text; flag: QuestieDB npcFlag, or items: what they sell.
-- The ammo button looks up arrow or bullet vendors (AmmoKind), picked in the right-click menu.
local KINDS = {
  { key = "vendor", label = "Vendor", flag = "VENDOR", noun = "vendor" },
  { key = "repair", label = "Repair", flag = "REPAIR", noun = "repairer" },
  { key = "reagent", label = "Reagents", items = REAGENT_ITEMS, noun = "reagent vendor" },
  { key = "ammo", label = "Ammo", ammo = true },
  { key = "trainer", label = "Trainer", noun = "class trainer" },
  { key = "mailbox", label = "Mailbox", noun = "mailbox" },
}
local AMMO = {
  arrow = { label = "Arrows", noun = "arrow vendor", items = ARROW_ITEMS },
  bullet = { label = "Bullets", noun = "bullet vendor", items = BULLET_ITEMS },
}

-- Arrows or bullets: the saved choice, else whatever the ranged slot holds (gun = bullets).
local function AmmoKind()
  local saved = VendorPointCharDB and VendorPointCharDB.ammo
  if AMMO[saved] then return saved end
  local id = GetInventoryItemID and GetInventoryItemID("player", 18)
  local info = id and ((C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant)
  if info then
    local _, _, _, _, _, classID, subclassID = info(id)
    if classID == 2 and subclassID == 3 then return "bullet" end
  end
  return "arrow"
end

-- The places list a kind reads ("vendor", "repair", "reagent", "arrow", "bullet").
local function DataKey(k) return k.ammo and AmmoKind() or k.key end
local function Noun(k) return k.ammo and AMMO[AmmoKind()].noun or k.noun end
local function Label(k) return k.ammo and AMMO[AmmoKind()].label or k.label end

local function KindEnabled(k)
  local v = VendorPointCharDB and VendorPointCharDB.buttons and VendorPointCharDB.buttons[k.key]
  if v ~= nil then return v end
  if k.ammo then
    local _, class = UnitClass("player")
    return SHOOTERS[class] == true
  end
  return true
end

-- places[kind] = { { id, name, uiMapID, x, y, cont, wx, wy }, ... }. nil until built.
local places
local building = false

local function ForMyFaction(f)
  if not f or f == "" or f == "AH" then return true end
  local mine = UnitFactionGroup("player")
  if f == "A" or f == "Alliance" then return mine == "Alliance" end
  if f == "H" or f == "Horde" then return mine == "Horde" end
  return true
end

-- Hostility from the NPC's faction template: QuestieDB ships the game's FactionTemplate
-- EnemyGroup masks (1 = players, 2 = Alliance, 4 = Horde, 8 = monsters).
local function QuestieFactionTemplates()
  local loader = QuestieLoader
  if not (loader and loader.ImportModule) then return nil end
  local ok, qdb = pcall(loader.ImportModule, loader, "QuestieDB")
  return ok and type(qdb) == "table" and type(qdb.factionTemplate) == "table" and qdb.factionTemplate or nil
end

-- Friendly to this character? friendlyToFaction ("A", "H", "AH") decides when Questie has it.
-- Without it, the faction template's enemy mask does: hostile to players or to our side = out.
-- An NPC with neither is kept, as Questie's own townsfolk map does.
local function FriendlyNpc(id, templates, myMask)
  local f = NpcDB.friendlyToFaction and NpcDB.friendlyToFaction(id)
  if f then return ForMyFaction(f) end
  local fid = templates and NpcDB.factionID and NpcDB.factionID(id)
  local enemies = fid and templates[fid]
  if type(enemies) == "number" and myMask then
    return bit.band(enemies, 1 + myMask) == 0
  end
  return true
end

local function WorldPos(uiMapID, x, y)
  if not (C_Map and C_Map.GetWorldPosFromMapPos and CreateVector2D) then return nil end
  local ok, cont, pos = pcall(C_Map.GetWorldPosFromMapPos, uiMapID, CreateVector2D(x / 100, y / 100))
  if ok and cont and pos then return cont, pos.x, pos.y end
end

local function QuestieZoneDB()
  local loader = QuestieLoader
  if not (loader and loader.ImportModule) then return nil end
  local ok, zone = pcall(loader.ImportModule, loader, "ZoneDB")
  if ok and type(zone) == "table" and type(zone.GetUiMapIdByAreaId) == "function" then return zone end
end

-- nil plus a reason when QuestieDB can't answer.
local function DataReady()
  if not (LibQuestieDB and NpcDB) then return nil, "Questie's database isn't loaded." end
  if type(NpcDB.GetAllIds) ~= "function" or type(NpcDB.npcFlags) ~= "function"
    or type(NpcDB.spawns) ~= "function" or type(NpcDB.name) ~= "function"
    or (LibQuestieDB.RequireContract and not LibQuestieDB.RequireContract(4)) then
    return nil, "Questie's database is too old for this addon."
  end
  local flags = LibQuestieDB.Enum and LibQuestieDB.Enum.npcFlags
  if type(flags) ~= "table" then return nil, "Questie's database has no NPC flags." end
  local zone = QuestieZoneDB()
  if not zone then return nil, "Questie isn't ready yet." end
  return flags, zone
end

local canPin = {}
local function CanPinMap(uiMap)
  local v = canPin[uiMap]
  if v == nil then
    if C_Map.CanSetUserWaypointOnMap then
      local ok, can = pcall(C_Map.CanSetUserWaypointOnMap, uiMap)
      v = ok and can and true or false
    else
      v = true
    end
    canPin[uiMap] = v
  end
  return v
end

-- One pass over every NPC, spread over frames. Calls done(ok, err) when finished.
local doneCallbacks = {}
local function Build(done)
  if places then if done then done(true) end return end
  if done then doneCallbacks[#doneCallbacks + 1] = done end
  if building then return end

  local flags, zone = DataReady()
  if not flags then
    local cbs = doneCallbacks; doneCallbacks = {}
    for _, cb in ipairs(cbs) do cb(false, zone) end
    return
  end

  local masks = {}
  for _, k in ipairs(KINDS) do if k.flag then masks[k.key] = flags[k.flag] end end
  -- sells[npcId] = { reagent = true, arrow = true, ... } from QuestieDB's item vendor lists.
  local sells = {}
  local function AddSellers(key, items)
    if not (ItemDB and type(ItemDB.vendors) == "function") then return end
    for _, item in ipairs(items) do
      local ok, npcs = pcall(ItemDB.vendors, item)
      if ok and type(npcs) == "table" then
        for _, npc in ipairs(npcs) do
          sells[npc] = sells[npc] or {}
          sells[npc][key] = true
        end
      end
    end
  end
  for _, k in ipairs(KINDS) do if k.items then AddSellers(k.key, k.items) end end
  for key, a in pairs(AMMO) do AddSellers(key, a.items) end
  -- Class trainers for this character's class: Questie's own list for this client (its
  -- Townsfolk module, which also counts hunter pet and warlock demon trainers), plus any
  -- trainer-flagged NPC titled "<Class> Trainer" that list misses.
  local _, classToken = UnitClass("player")
  local trainerOf = {}
  local okT, townsfolk = pcall(QuestieLoader.ImportModule, QuestieLoader, "Townsfolk")
  if okT and type(townsfolk) == "table" and type(townsfolk.GetClassTrainers) == "function" then
    local okL, all = pcall(townsfolk.GetClassTrainers)
    local mineList = okL and type(all) == "table" and classToken and all[classToken]
    if type(mineList) == "table" then
      for _, npc in ipairs(mineList) do trainerOf[npc] = true end
    end
  end
  local trainerTitle = classToken and (classToken:sub(1, 1) .. classToken:sub(2):lower() .. " Trainer")
  local trainerFlag = flags.TRAINER
  -- Townsfolk: several of these close together is a town or camp, with roads to it.
  local serviceMask = 0
  for _, f in ipairs({ "VENDOR", "REPAIR", "INNKEEPER", "FLIGHT_MASTER", "BANKER", "AUCTIONEER", "STABLEMASTER" }) do
    if flags[f] then serviceMask = bit.bor(serviceMask, flags[f]) end
  end
  local out = { vendor = {}, repair = {}, reagent = {}, arrow = {}, bullet = {}, trainer = {}, mailbox = {}, service = {} }
  local ids = NpcDB.GetAllIds()
  local templates = QuestieFactionTemplates()
  local mine = UnitFactionGroup("player")
  local myMask = (mine == "Alliance" and 2) or (mine == "Horde" and 4) or nil
  building = true

  -- Calls add(p) for every pinnable spot in a QuestieDB spawn list ({ [areaId] = { {x, y}, ... } }).
  local function ForEachSpot(spawns, add)
    if type(spawns) ~= "table" then return end
    for areaId, spots in pairs(spawns) do
      local okMap, uiMap = pcall(zone.GetUiMapIdByAreaId, zone, areaId)
      if okMap and type(uiMap) == "number" and uiMap > 0 and type(spots) == "table" and CanPinMap(uiMap) then
        for s = 1, #spots do
          local spot = spots[s]
          local x, y = type(spot) == "table" and spot[1], type(spot) == "table" and spot[2]
          if type(x) == "number" and type(y) == "number" and x > 0 and x <= 100 and y > 0 and y <= 100 then
            local cont, wx, wy = WorldPos(uiMap, x, y)
            if cont then add({ uiMapID = uiMap, x = x, y = y, cont = cont, wx = wx, wy = wy }) end
          end
        end
      end
    end
  end

  -- Mailboxes are game objects, not NPCs: Questie's own mailbox list for this client plus
  -- every object QuestieDB names "Mailbox". Faction-only ones go by their faction template.
  local mailboxIds, seen = {}, {}
  local function AddMailbox(oid)
    if type(oid) == "number" and not seen[oid] then seen[oid] = true; mailboxIds[#mailboxIds + 1] = oid end
  end
  if okT and type(townsfolk) == "table" and type(townsfolk.GetMailboxes) == "function" then
    local okM, list = pcall(townsfolk.GetMailboxes)
    if okM and type(list) == "table" then for _, oid in ipairs(list) do AddMailbox(oid) end end
  end
  local objects = type(ObjectDB) == "table" and type(ObjectDB.spawns) == "function" and ObjectDB or nil
  if objects and type(objects.IdsByName) == "function" then
    local okN, list = pcall(objects.IdsByName, "Mailbox")
    if okN and type(list) == "table" then for _, oid in ipairs(list) do AddMailbox(oid) end end
  end

  local co = coroutine.create(function()
    if objects then
      for _, oid in ipairs(mailboxIds) do
        local okF, fid = pcall(objects.factionID or function() end, oid)
        local enemies = okF and templates and fid and fid ~= 0 and templates[fid]
        if not (type(enemies) == "number" and myMask and bit.band(enemies, 1 + myMask) ~= 0) then
          local okS, spawns = pcall(objects.spawns, oid)
          ForEachSpot(okS and spawns, function(p)
            p.id, p.name = oid, "Mailbox"
            out.mailbox[#out.mailbox + 1] = p
          end)
        end
      end
    end
    for i = 1, #ids do
      local id = ids[i]
      local f = not CAMP_BOT[id] and NpcDB.npcFlags(id)
      local sold = not CAMP_BOT[id] and sells[id]
      if type(f) ~= "number" then f = 0 end
      local isTrainer = trainerOf[id]
      if not isTrainer and trainerFlag and trainerTitle and bit.band(f, trainerFlag) ~= 0
        and type(NpcDB.subName) == "function" then
        isTrainer = NpcDB.subName(id) == trainerTitle
      end
      if f > 0 or sold or isTrainer then
        local isVendor = masks.vendor and bit.band(f, masks.vendor) ~= 0
        local isRepair = masks.repair and bit.band(f, masks.repair) ~= 0
        local isService = bit.band(f, serviceMask) ~= 0
        if isService or sold or isTrainer then
          local name = NpcDB.name(id)
          if type(name) == "string" and name ~= "" and name:sub(1, 5) ~= "[DND]"
            and FriendlyNpc(id, templates, myMask) then
            ForEachSpot(NpcDB.spawns(id), function(p)
              p.id, p.name = id, name
              if isVendor then out.vendor[#out.vendor + 1] = p end
              if isRepair then out.repair[#out.repair + 1] = p end
              if sold then for key in pairs(sold) do out[key][#out[key] + 1] = p end end
              if isTrainer then out.trainer[#out.trainer + 1] = p end
              if isService then out.service[#out.service + 1] = p end
            end)
          end
        end
      end
      if i % 500 == 0 then coroutine.yield() end
    end
  end)

  local ticker
  ticker = C_Timer.NewTicker(0, function()
    local ok, err = coroutine.resume(co)
    local finished = coroutine.status(co) == "dead"
    if not ok or finished then
      ticker:Cancel()
      building = false
      if ok then places = out end
      local cbs = doneCallbacks; doneCallbacks = {}
      for _, cb in ipairs(cbs) do cb(ok, not ok and ("lookup failed: " .. tostring(err)) or nil) end
    end
  end)
end

---------------------------------------------------------------------------
-- Nearest
---------------------------------------------------------------------------
local function PlayerWorld()
  local mapID = C_Map.GetBestMapForUnit("player")
  local pos = mapID and C_Map.GetPlayerMapPosition(mapID, "player")
  if not pos then return nil end
  local x, y = pos:GetXY()
  return WorldPos(mapID, x * 100, y * 100)
end

local function ZoneName(uiMapID)
  local info = C_Map.GetMapInfo(uiMapID)
  return info and info.name or ("map " .. tostring(uiMapID))
end

-- The zone a map belongs to (a subzone or city climbs to its zone).
local zoneOf = {}
local function ZoneOf(uiMapID)
  if not uiMapID then return nil end
  local z = zoneOf[uiMapID]
  if z == nil then
    local info = C_Map.GetMapInfo(uiMapID)
    local zoneType = Enum and Enum.UIMapType and Enum.UIMapType.Zone or 3
    while info and info.mapType and info.mapType > zoneType and info.parentMapID and info.parentMapID > 0 do
      info = C_Map.GetMapInfo(info.parentMapID)
    end
    z = info and info.mapID or uiMapID
    zoneOf[uiMapID] = z
  end
  return z
end

-- Nav.lua's data is in UnitPosition's order (x north, y west). C_Map's world positions should
-- be too; checked once against UnitPosition where the game gives it, swapped if not.
local swapXY
local function NavXY(x, y)
  if swapXY == nil then
    local ok, ux, uy = pcall(UnitPosition, "player")
    local _, wx, wy = PlayerWorld()
    if ok and type(ux) == "number" and type(uy) == "number" and wx then
      swapXY = math.abs(ux - wy) + math.abs(uy - wx) < math.abs(ux - wx) + math.abs(uy - wy)
    end
  end
  if swapXY then return y, x end
  return x, y
end

local SHORTLIST = 8    -- this many nearest as the bird flies get their walk worked out
local OTHER_ZONE = 1.1 -- a walk into another zone counts this much longer (zone edges are often ridges)
local TOWN = 0.9       -- ... and one into a town or camp this much shorter
local TOWN_YARDS = 80  -- townsfolk this close together make a town
local NO_WALK = 3      -- no walk found: counts as this many times the bird's distance

local function IsTown(cont, p)
  local seen, n = {}, 0
  for _, s in ipairs(places.service) do
    if s.cont == cont and s.id ~= p.id and not seen[s.id]
      and math.abs(s.wx - p.wx) < TOWN_YARDS and math.abs(s.wy - p.wy) < TOWN_YARDS
      and (s.wx - p.wx) ^ 2 + (s.wy - p.wy) ^ 2 < TOWN_YARDS * TOWN_YARDS then
      seen[s.id] = true
      n = n + 1
      if n >= 2 then return true end
    end
  end
  return false
end

-- This continent's NPCs of `kind`, best first, one entry per NPC (its nearest spawn):
-- { place, dist (bird yards), walk (yards on foot, or nil), how ("direct" / "road"), town }.
-- Remembered until you move ~10 yards. nil plus a reason when there's no player position.
local rankCache = {}
local function Ranked(kind)
  local pc, px, py = PlayerWorld()
  if not pc then return nil, "Can't tell where you are here." end
  local key = kind .. ":" .. pc .. ":" .. math.floor(px / 10) .. ":" .. math.floor(py / 10)
  if rankCache[kind] and rankCache[kind].key == key then return rankCache[kind].list end

  local best = {}
  for _, p in ipairs(places[kind]) do
    if p.cont == pc then
      local d = math.sqrt((p.wx - px) ^ 2 + (p.wy - py) ^ 2)
      local b = best[p.id]
      if not b or d < b.dist then best[p.id] = { place = p, dist = d } end
    end
  end
  local list = {}
  for _, e in pairs(best) do list[#list + 1] = e end
  table.sort(list, function(a, b) return a.dist < b.dist end)

  local nav = VP.Nav and VP.Nav.Knows(pc) and VP.Nav.From(pc, NavXY(px, py))
  local myZone = ZoneOf(C_Map.GetBestMapForUnit("player"))
  local n = math.min(SHORTLIST, #list)
  for i = 1, n do
    local e = list[i]
    local score = e.dist
    if nav then
      local ok, walk, how = pcall(nav.Walk, NavXY(e.place.wx, e.place.wy))
      if ok then e.walk, e.how = walk, how end
      e.noWalk = not e.walk
      score = e.walk or e.dist * NO_WALK
    end
    if myZone and ZoneOf(e.place.uiMapID) ~= myZone then score = score * OTHER_ZONE end
    e.town = IsTown(pc, e.place)
    if e.town then score = score * TOWN end
    e.score = score
  end
  local head = {}
  for i = 1, n do head[i] = list[i] end
  table.sort(head, function(a, b) return a.score < b.score end)
  for i = 1, n do list[i] = head[i] end

  rankCache[kind] = { key = key, list = list }
  return list
end

-- "140 yd" / "140 yd by road (90 direct)" / "90 yd, no walk found"
local function Distance(e)
  if not e.walk then
    if e.noWalk then return string.format("%d yd, no walk found", e.dist) end
    return string.format("%d yd", e.dist)
  end
  local s = string.format("%d yd", e.walk)
  if e.how == "road" then s = s .. " by road" end
  if e.walk > e.dist * 1.15 + 10 then s = s .. string.format(" (%d direct)", e.dist) end
  return s
end

local function Pin(p)
  if not (C_Map.SetUserWaypoint and UiMapPoint and UiMapPoint.CreateFromCoordinates) then
    Print("Map pins aren't available in this client.")
    return false
  end
  -- WaypointUI names the waypoint. A plain Blizzard pin has no name, and WaypointUI would
  -- show it as "Map Pin". WaypointUI's call also sets the Blizzard pin. Coordinates are 0-100.
  local nav = WaypointUIAPI and WaypointUIAPI.Navigation
  local named = false
  if nav and nav.NewUserNavigation then
    local ok, res = pcall(nav.NewUserNavigation, { name = p.name, mapID = p.uiMapID, x = p.x, y = p.y })
    named = ok and res ~= nil
  end
  if not named then
    C_Map.SetUserWaypoint(UiMapPoint.CreateFromCoordinates(p.uiMapID, p.x / 100, p.y / 100))
    if C_SuperTrack and C_SuperTrack.SetSuperTrackedUserWaypoint then
      C_SuperTrack.SetSuperTrackedUserWaypoint(true)
    end
  end
  return true
end

-- Shift-click steps down the list. It starts over on a plain click or after you move ~50 yards.
local cycle = { kind = nil, index = 0, wx = nil, wy = nil }

local function PinNearest(kindInfo, next)
  local key = DataKey(kindInfo)
  local list, why = Ranked(key)
  if not list then Print(why) return end
  if #list == 0 then Print("No " .. Noun(kindInfo) .. " on this continent in Questie's data.") return end

  local _, px, py = PlayerWorld()
  local moved = not cycle.wx or math.sqrt((px - cycle.wx) ^ 2 + (py - cycle.wy) ^ 2) > 50
  if next and cycle.kind == key and not moved then
    cycle.index = cycle.index % #list + 1
  else
    cycle.index = 1
    cycle.wx, cycle.wy = px, py
  end
  cycle.kind = key

  local e = list[cycle.index]
  local p = e.place
  if Pin(p) then
    Print(string.format("%s #%d: %s, %s (%.0f, %.0f) - %s%s.", Label(kindInfo), cycle.index, p.name,
      ZoneName(p.uiMapID), p.x, p.y, Distance(e), e.town and ", in town" or ""))
  end
end

local UpdateAmmoIcons -- set in the bag window section

-- Arrows or bullets for the Ammo button. Saved per character.
local function SetAmmo(which)
  VendorPointCharDB.ammo = which or (AmmoKind() == "arrow" and "bullet" or "arrow")
  if UpdateAmmoIcons then UpdateAmmoIcons() end
  if VP.RefreshOptions then VP.RefreshOptions() end
  Print("Ammo button now finds " .. AMMO[VendorPointCharDB.ammo].noun .. "s.")
end

-- Left-click pins (shift: the next one); right-click opens the button menu (VP.ShowMenu).
local function OnKindClick(kindInfo, button, owner)
  if button == "RightButton" then
    if VP.ShowMenu then VP.ShowMenu(owner) end
    return
  end
  local next = IsShiftKeyDown()
  local run = function(k) PinNearest(k, next) end
  if places then run(kindInfo) return end
  Print("Reading Questie's NPC list...")
  Build(function(ok, err)
    if ok then run(kindInfo) else Print(err) end
  end)
end

---------------------------------------------------------------------------
-- Tooltip (shared by the bag icons and the floating frame)
---------------------------------------------------------------------------
local function ShowTooltip(btn, kindInfo, anchor)
  GameTooltip:SetOwner(btn, anchor or "ANCHOR_TOP")
  GameTooltip:AddLine("Nearest " .. Noun(kindInfo))
  if places then
    local list = Ranked(DataKey(kindInfo))
    if list and #list > 0 then
      for i = 1, math.min(3, #list) do
        local p = list[i].place
        GameTooltip:AddDoubleLine(p.name, ZoneName(p.uiMapID) .. "  " .. Distance(list[i]), 1, 1, 1, 0.8, 0.8, 0.8)
      end
    else
      GameTooltip:AddLine("None on this continent.", 0.8, 0.8, 0.8)
    end
  else
    GameTooltip:AddLine("Click to look it up.", 0.8, 0.8, 0.8)
  end
  GameTooltip:AddLine("Click: pin the nearest. Shift-click: the next one.", 0.5, 0.8, 1, true)
  GameTooltip:AddLine("Right-click: choose buttons" .. (kindInfo.ammo and ", arrows or bullets." or "."), 0.5, 0.8, 1, true)
  GameTooltip:Show()
end

-- Redraws the tooltip if it's up on this button (after the ammo switch).
local function RefreshTooltip(btn, kindInfo, anchor)
  if GameTooltip:IsOwned(btn) then ShowTooltip(btn, kindInfo, anchor) end
end

---------------------------------------------------------------------------
-- Bag window icons
---------------------------------------------------------------------------
-- Two icon buttons that sit on the edge of whichever bag window is open:
-- EllesmereUI Bags, Baganator, or Blizzard's (combined or backpack). They show and
-- hide with it. Nothing is changed inside those addons' frames.
local bagBar
local inBaganatorRow = false -- true once our buttons are in Baganator's bottom row
local hooked = {}   -- frames we've hooked OnShow/OnHide on
local candidates = {}

local SIDES = {
  bottom = { "TOPLEFT", "BOTTOMLEFT", 0, -2, "LEFT", "RIGHT", 2, 0, "ANCHOR_BOTTOM" },
  top    = { "BOTTOMLEFT", "TOPLEFT", 0, 2, "LEFT", "RIGHT", 2, 0, "ANCHOR_TOP" },
  left   = { "TOPRIGHT", "TOPLEFT", -2, 0, "TOP", "BOTTOM", 0, -2, "ANCHOR_LEFT" },
  right  = { "TOPLEFT", "TOPRIGHT", 2, 0, "TOP", "BOTTOM", 0, -2, "ANCHOR_RIGHT" },
}

local function Side()
  return SIDES[VendorPointCharDB.side or "bottom"] or SIDES.bottom
end

-- Bag windows in order of preference. Baganator names its frames per skin
-- ("Baganator_SingleViewBackpackViewFrame" .. skin), so those are found by prefix.
local function FindCandidates()
  local list = {}
  local function add(f)
    if type(f) == "table" and f.IsVisible and f.HookScript then list[#list + 1] = f end
  end
  add(_G.EUI_MainBagFrame)
  -- Baganator gets its own buttons in its bottom row instead (RegisterBaganator).
  if not inBaganatorRow then
    for name, f in pairs(_G) do
      if type(name) == "string" and (name:find("^Baganator_SingleViewBackpackViewFrame")
        or name:find("^Baganator_CategoryViewBackpackViewFrame")) then
        add(f)
      end
    end
  end
  add(_G.ContainerFrameCombinedBags)
  add(_G.ContainerFrame1)
  return list
end

-- How many bag buttons are turned on in the options.
local function ShownCount()
  local n = 0
  for _, b in ipairs(bagBar.buttons) do if KindEnabled(b.kind) then n = n + 1 end end
  return n
end

local function LayoutButtons(w, h, point, relPoint, dx, dy)
  local prev
  for _, b in ipairs(bagBar.buttons) do
    local on = KindEnabled(b.kind)
    b:SetShown(on)
    if on then
      b:SetSize(w, h)
      b:ClearAllPoints()
      if prev then b:SetPoint(point, prev, relPoint, dx, dy) else b:SetPoint(point, bagBar) end
      prev = b
    end
  end
end

-- EllesmereUI Bags: sit in the header's icon row, left of the leftmost shown icon
-- (Sell Junk / junk coin / Quick Actions / Show Bags / Sort). Then whatever EllesmereUI
-- bounds by that edge (the search box on its Forever skin, the title otherwise)
-- is pointed at our icons instead. Runs after every SyncHeaderIcons.
local function PlaceInEUIHeader()
  local eui = _G.EUI_Bags
  local header = eui and eui.Header
  if not (header and eui._bagsBtn) then return false end
  local edge
  for _, b in ipairs({ eui._sellJunkBtn, eui._junkBtn, eui._quickBtn, eui._bagsBtn, eui._sortBtn }) do
    if b and b:IsShown() then edge = b; break end
  end
  edge = edge or eui._searchBox
  if not edge then return false end

  bagBar:SetParent(header)
  bagBar:ClearAllPoints()
  bagBar:SetPoint("RIGHT", edge, "LEFT", -6, 0)
  bagBar:SetFrameLevel(header:GetFrameLevel() + 5)
  -- With every button turned off the bar stays as a 1 px spacer, so EllesmereUI's search box
  -- keeps its anchor.
  local n = ShownCount()
  bagBar:SetSize(math.max(1, 28 * n + 4 * (n - 1)), 22)
  LayoutButtons(28, 22, "LEFT", "RIGHT", 4, 0)
  bagBar.tipAnchor = "ANCHOR_BOTTOM"
  bagBar:Show()

  local search = eui._searchBox
  if header._foreverToolsY and search and edge ~= search then
    search:ClearAllPoints()
    search:SetPoint("LEFT", header, "TOPLEFT", 45, header._foreverToolsY)
    search:SetPoint("RIGHT", bagBar, "LEFT", -6, 0)
  elseif not header._foreverToolsY and eui.FitHeaderText then
    eui._hdrEdge = bagBar
    pcall(eui.FitHeaderText, eui)
  end
  return true
end

-- Blizzard's combined bags: in the gap left of the search box, under the portrait.
-- Button width fits whatever room the search box leaves.
local function PlaceInCombinedBags(target)
  local search = _G.BagItemSearchBox
  if not (search and search:IsVisible()) then return false end
  local sl, tl = search:GetLeft(), target:GetLeft()
  if not (sl and tl) or sl <= tl then return false end
  local n = ShownCount()
  if n == 0 then bagBar:Hide(); return true end
  local room = sl - tl - 14            -- frame border on the left, gap before the search
  local w = math.min(28, math.floor((room - 2 * (n - 1)) / n))
  if w < 16 then return false end
  bagBar:SetParent(target)
  bagBar:ClearAllPoints()
  bagBar:SetPoint("RIGHT", search, "LEFT", -8, 0)
  bagBar:SetFrameLevel(target:GetFrameLevel() + 20)
  bagBar:SetSize(w * n + 2 * (n - 1), 20)
  LayoutButtons(w, 20, "LEFT", "RIGHT", 2, 0)
  bagBar.tipAnchor = "ANCHOR_TOP"
  bagBar:Show()
  return true
end

local LOW_STRATA = { BACKGROUND = true, LOW = true, MEDIUM = true }

local function Place()
  if not bagBar then return end
  local target
  for _, f in ipairs(candidates) do
    if f:IsVisible() then target = f; break end
  end
  if not target then bagBar:Hide(); return end

  if not VendorPointCharDB.side then
    if target == _G.EUI_MainBagFrame and PlaceInEUIHeader() then return end
    if target == _G.ContainerFrameCombinedBags and PlaceInCombinedBags(target) then return end
  end

  local s = Side()
  bagBar:SetParent(UIParent)
  bagBar:ClearAllPoints()
  bagBar:SetPoint(s[1], target, s[2], s[3], s[4])
  -- Outside the window there's other UI around (action bar art). Sit above it.
  local strata = target:GetFrameStrata()
  bagBar:SetFrameStrata(LOW_STRATA[strata] and "HIGH" or strata)
  bagBar:SetFrameLevel(target:GetFrameLevel() + 20)
  local n = ShownCount()
  if n == 0 then bagBar:Hide(); return end
  if s[5] == "LEFT" then bagBar:SetSize(32 * n + 2 * (n - 1), 24) else bagBar:SetSize(32, 24 * n + 2 * (n - 1)) end
  LayoutButtons(32, 24, s[5], s[6], s[7], s[8])
  bagBar.tipAnchor = s[9]
  bagBar:Show()
end

-- Runs a frame later: a parent's OnShow fires before its children report visible.
local function PlaceSoon() C_Timer.After(0, Place) end

local euiHooked = false
local function Rescan()
  candidates = FindCandidates()
  for _, f in ipairs(candidates) do
    if not hooked[f] then
      hooked[f] = true
      f:HookScript("OnShow", PlaceSoon)
      f:HookScript("OnHide", PlaceSoon)
    end
  end
  -- EllesmereUI re-lays its header icons on merchant open/close, option changes and
  -- profile swaps. Follow it so our icons stay left of the leftmost one.
  if not euiHooked and type(_G.EUI_Bags) == "table" and type(_G.EUI_Bags.SyncHeaderIcons) == "function" then
    euiHooked = true
    hooksecurefunc(_G.EUI_Bags, "SyncHeaderIcons", function() Place() end)
  end
  Place()
end

-- The game's own map symbols for these NPCs (Questie's townsfolk menu uses the same
-- tracking art), so the vendor bag isn't mistaken for EllesmereUI's junk coin. They're
-- cut-out symbols; square item icons crowd the button edges. Arrows and bullets share
-- the ammunition symbol (there's no bullet one); the tooltip says which.
local BAG_ICONS = {
  vendor = "Interface\\GossipFrame\\VendorGossipIcon",
  repair = "Interface\\Minimap\\Tracking\\Repair",
  reagent = "Interface\\Minimap\\Tracking\\Reagents",
  arrow = "Interface\\Minimap\\Tracking\\Ammunition",
  bullet = "Interface\\Minimap\\Tracking\\Ammunition",
  trainer = "Interface\\Minimap\\Tracking\\Class",
  mailbox = "Interface\\Minimap\\Tracking\\Mailbox",
}

local function KindIcon(k) return BAG_ICONS[DataKey(k)] end

-- Every button made for a kind, wherever it lives, so the ammo switch and the options
-- can reach them: { button, kind, set = function(button) redraws its icon or label }.
local made = {}
local baganatorAPI

UpdateAmmoIcons = function()
  for _, m in ipairs(made) do
    if m.kind.ammo then
      m.set(m.button)
      RefreshTooltip(m.button, m.kind, m.anchor and m.anchor())
    end
  end
end

local function Track(b, k, set, anchor)
  made[#made + 1] = { button = b, kind = k, set = set, anchor = anchor }
  set(b)
end

local function CreateBagBar()
  bagBar = CreateFrame("Frame", "VendorPointBagBar", UIParent)
  bagBar:SetSize(54, 26)
  bagBar.buttons = {}
  for _, k in ipairs(KINDS) do
    -- The game's red panel button with the symbol on it, same as in Baganator's row.
    local b = CreateFrame("Button", nil, bagBar, "UIPanelButtonTemplate")
    b.kind = k
    b:SetSize(28, 22)
    b.icon = b:CreateTexture(nil, "OVERLAY")
    b.icon:SetSize(16, 16)
    b.icon:SetPoint("CENTER")
    Track(b, k, function(self) self.icon:SetTexture(KindIcon(k)) end, function() return bagBar.tipAnchor end)
    b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    b:SetScript("OnClick", function(self, button) OnKindClick(k, button, self) end)
    b:SetScript("OnEnter", function(self) ShowTooltip(self, k, bagBar.tipAnchor) end)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    b:SetScript("OnMouseDown", function(self) self.icon:SetPoint("CENTER", 1, -1) end)
    b:SetScript("OnMouseUp", function(self) self.icon:SetPoint("CENTER") end)
    bagBar.buttons[#bagBar.buttons + 1] = b
  end
  bagBar:Hide()
end

-- Baganator: our buttons in its backpack's bottom-left row, through its own API
-- (Baganator.API.RegisterRegion), styled by the active Baganator skin like its others.
local baganatorButtons = {}
local function RegisterBaganator()
  local api = Baganator and Baganator.API
  if not (api and api.RegisterRegion) then return end
  baganatorAPI = api
  -- Built under a hidden holder so they never flash on screen; Baganator reparents
  -- them into its row (it only places buttons whose own shown flag is set).
  local holder = CreateFrame("Frame")
  holder:Hide()
  for _, k in ipairs(KINDS) do
    local b = CreateFrame("Button", nil, holder, "UIPanelButtonTemplate")
    b.kind = k
    b:SetSize(32, 22)
    b.Icon = b:CreateTexture(nil, "ARTWORK")
    b.Icon:SetSize(16, 16)
    b.Icon:SetPoint("CENTER")
    Track(b, k, function(self) self.Icon:SetTexture(KindIcon(k)) end, function() return "ANCHOR_TOP" end)
    if Baganator.Skins and Baganator.Skins.AddFrame then
      pcall(Baganator.Skins.AddFrame, "IconButton", b, { "vendorpoint" })
    end
    b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    b:SetScript("OnClick", function(self, button) OnKindClick(k, button, self) end)
    b:SetScript("OnEnter", function(self) ShowTooltip(self, k, "ANCHOR_TOP") end)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    b:SetShown(KindEnabled(k))
    api.RegisterRegion("VendorPoint " .. k.label, "vendorpoint_" .. k.key, "backpack", "bottom_left", b)
    baganatorButtons[#baganatorButtons + 1] = b
  end
  inBaganatorRow = true
  if api.RequestLayoutUpdate then api.RequestLayoutUpdate() end
end

---------------------------------------------------------------------------
-- Floating frame (off by default; /vp frame)
---------------------------------------------------------------------------
local frame

local function SavePos()
  local point, _, relPoint, x, y = frame:GetPoint(1)
  VendorPointCharDB.pos = { point, relPoint, x, y }
end

local function ApplyPos()
  frame:ClearAllPoints()
  local p = VendorPointCharDB.pos
  if p then frame:SetPoint(p[1], UIParent, p[2], p[3], p[4])
  else frame:SetPoint("CENTER", UIParent, "CENTER", 0, 0) end
end

-- Lines up the turned-on buttons and sizes the frame to them.
local function LayoutFloating()
  local prev, n = nil, 0
  for _, b in ipairs(frame.buttons) do
    local on = KindEnabled(b.kind)
    b:SetShown(on)
    if on then
      b:ClearAllPoints()
      if prev then b:SetPoint("LEFT", prev, "RIGHT", 4, 0) else b:SetPoint("LEFT", frame, "LEFT", 6, 0) end
      prev, n = b, n + 1
    end
  end
  frame:SetSize(math.max(1, n) * 82 + 8, 34)
end

local function CreateFloating()
  frame = CreateFrame("Frame", "VendorPointFrame", UIParent, "BackdropTemplate")
  frame:SetSize(172, 34)
  frame:SetFrameStrata("DIALOG")
  frame:SetClampedToScreen(true)
  frame:SetBackdrop({
    bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
    edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
    tile = true, tileSize = 16, edgeSize = 12,
    insets = { left = 3, right = 3, top = 3, bottom = 3 },
  })
  frame:SetBackdropColor(0, 0, 0, 0.7)
  frame:SetBackdropBorderColor(0.6, 0.6, 0.6, 1)
  frame:SetMovable(true)
  frame:EnableMouse(true)
  frame:RegisterForDrag("LeftButton")
  local function StartMove() if not VendorPointCharDB.locked then frame:StartMoving() end end
  local function StopMove() frame:StopMovingOrSizing(); SavePos() end
  frame:SetScript("OnDragStart", StartMove)
  frame:SetScript("OnDragStop", StopMove)

  frame.buttons = {}
  for _, k in ipairs(KINDS) do
    local b = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
    b.kind = k
    b:SetSize(78, 22)
    Track(b, k, function(self) self:SetText(Label(k)) end)
    b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    b:SetScript("OnClick", function(self, button) OnKindClick(k, button, self) end)
    b:SetScript("OnEnter", function(self) ShowTooltip(self, k) end)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    b:RegisterForDrag("LeftButton")
    b:SetScript("OnDragStart", StartMove)
    b:SetScript("OnDragStop", StopMove)
    frame.buttons[#frame.buttons + 1] = b
  end
  LayoutFloating()

  ApplyPos()
  frame:SetShown(VendorPointCharDB.floating == true)
end

-- After a button is turned on or off in the options: every place they live follows.
local function ApplyButtons()
  if bagBar then Place() end
  for _, b in ipairs(baganatorButtons) do b:SetShown(KindEnabled(b.kind)) end
  if baganatorAPI and baganatorAPI.RequestLayoutUpdate then pcall(baganatorAPI.RequestLayoutUpdate) end
  if frame then LayoutFloating() end
end

-- For Options.lua.
VP.KINDS = KINDS
VP.KindEnabled = KindEnabled
VP.SetKindEnabled = function(k, on)
  -- The right-click menu lives on the buttons, so the last one can't go.
  if not on then
    local others = 0
    for _, o in ipairs(KINDS) do if o ~= k and KindEnabled(o) then others = others + 1 end end
    if others == 0 then
      Print("Keep at least one button: the right-click menu lives on them.")
      if VP.RefreshOptions then VP.RefreshOptions() end
      return
    end
  end
  VendorPointCharDB.buttons = VendorPointCharDB.buttons or {}
  VendorPointCharDB.buttons[k.key] = on and true or false
  ApplyButtons()
  if VP.RefreshOptions then VP.RefreshOptions() end
end
VP.AmmoKind = AmmoKind
VP.SetAmmo = SetAmmo
VP.FloatingShown = function() return VendorPointCharDB.floating == true end
VP.SetFloating = function(on)
  VendorPointCharDB.floating = on and true or false
  if frame then frame:SetShown(VendorPointCharDB.floating) end
  if VP.RefreshOptions then VP.RefreshOptions() end
end

-- Right-click on any button: tick which buttons show, arrows or bullets for Ammo, the
-- floating frame, and a link to the full options page. Blizzard's menu (MenuUtil), the
-- same one EllesmereUI Bags and Baganator use; the options page if it's missing.
VP.ShowMenu = function(owner)
  GameTooltip:Hide()
  if not (MenuUtil and MenuUtil.CreateContextMenu) then
    if VP.OpenOptions then VP.OpenOptions() end
    return
  end
  MenuUtil.CreateContextMenu(owner or UIParent, function(_, root)
    root:CreateTitle("VendorPoint buttons")
    for _, k in ipairs(KINDS) do
      root:CreateCheckbox(k.label,
        function() return KindEnabled(k) end,
        function() VP.SetKindEnabled(k, not KindEnabled(k)) end)
    end
    root:CreateDivider()
    root:CreateTitle("Ammo looks for")
    for _, which in ipairs({ "arrow", "bullet" }) do
      root:CreateRadio(AMMO[which].label,
        function() return AmmoKind() == which end,
        function() SetAmmo(which) end)
    end
    root:CreateDivider()
    root:CreateCheckbox("Floating frame",
      function() return VP.FloatingShown() end,
      function() VP.SetFloating(not VP.FloatingShown()) end)
    root:CreateButton("Options...", function() if VP.OpenOptions then VP.OpenOptions() end end)
  end)
end

---------------------------------------------------------------------------
-- Events and slash command
---------------------------------------------------------------------------
local ev = CreateFrame("Frame")
ev:RegisterEvent("ADDON_LOADED")
ev:RegisterEvent("PLAYER_ENTERING_WORLD")
ev:RegisterEvent("PLAYER_EQUIPMENT_CHANGED")
ev:SetScript("OnEvent", function(self, event, arg1)
  -- A new bow or gun changes what the ammo button looks for, unless you picked one.
  if event == "PLAYER_EQUIPMENT_CHANGED" then
    if arg1 == 18 and VendorPointCharDB and not VendorPointCharDB.ammo then UpdateAmmoIcons() end
    return
  end
  if event == "ADDON_LOADED" and arg1 == ADDON then
    self:UnregisterEvent("ADDON_LOADED")
    VendorPointCharDB = VendorPointCharDB or {}
    VendorPointDB = VendorPointDB or {}
    VendorPointDB.hidden = nil -- 1.2-1.3 right-click hide list; hiding is gone
    VendorPointCharDB.hidden = nil -- 0.1.0 key, replaced by .floating
    local ok, err = pcall(CreateBagBar)
    if not ok then Print("Couldn't build the bag icons: " .. tostring(err)) end
    ok, err = pcall(RegisterBaganator)
    if not ok then Print("Couldn't add the Baganator buttons: " .. tostring(err)) end
    ok, err = pcall(CreateFloating)
    if not ok then Print("Couldn't build the frame: " .. tostring(err)) end
  elseif event == "PLAYER_ENTERING_WORLD" then
    self:UnregisterEvent("PLAYER_ENTERING_WORLD")
    -- Bag addons build their windows at login. Look twice in case one is late.
    C_Timer.After(1, Rescan)
    C_Timer.After(6, Rescan)
    -- Baganator replaces ToggleAllBags at login, so hook it after that. A bag window
    -- built on first open is picked up here.
    C_Timer.After(2, function()
      for _, fn in ipairs({ "ToggleAllBags", "OpenAllBags", "ToggleBackpack", "OpenBackpack" }) do
        if type(_G[fn]) == "function" then hooksecurefunc(fn, function() C_Timer.After(0, Rescan) end) end
      end
    end)
    -- Build the NPC list in the background so the first click and tooltip are instant.
    -- A miss here (Questie still starting) is fine: the first click tries again.
    C_Timer.After(8, function() if not places then Build() end end)
  end
end)

local function Help()
  Print("/vp vendor | repair | reagent | ammo | trainer | mailbox - pin the nearest")
  Print("/vp arrows | bullets - what the ammo button looks for")
  Print("/vp config - choose which buttons show (or right-click a button)")
  Print("/vp side inside | bottom | top | left | right - where the bag icons sit")
  Print("/vp frame - show/hide the floating frame; /vp lock | unlock | reset")
end

SLASH_VENDORPOINT1 = "/vp"
SLASH_VENDORPOINT2 = "/vendorpoint"
SlashCmdList.VENDORPOINT = function(msg)
  msg = (msg or ""):lower():match("^%s*(.-)%s*$")
  local cmd, arg = msg:match("^(%S*)%s*(.-)$")
  if cmd == "vendor" or cmd == "repair" or cmd == "reagent" or cmd == "reagents" or cmd == "ammo" or cmd == "trainer" or cmd == "mailbox" or cmd == "mail" then
    cmd = (cmd == "reagents" and "reagent") or (cmd == "mail" and "mailbox") or cmd
    for _, k in ipairs(KINDS) do if k.key == cmd then OnKindClick(k) end end
  elseif cmd == "arrows" or cmd == "bullets" then
    SetAmmo(cmd == "arrows" and "arrow" or "bullet")
  elseif cmd == "config" or cmd == "options" then
    if VP.OpenOptions then VP.OpenOptions() else Print("The options page isn't available in this client.") end
  elseif cmd == "side" then
    if arg == "header" or arg == "inside" then
      VendorPointCharDB.side = nil; Place(); Print("Bag icons back inside the bag window where there's a spot for them.")
    elseif SIDES[arg] then
      VendorPointCharDB.side = arg; Place(); Print("Bag icons now sit " .. arg .. " of the bag window.")
    else
      Print("/vp side inside | bottom | top | left | right")
    end
  elseif not frame then
    Print("The floating frame wasn't built. Check chat for the error from login.")
  elseif cmd == "frame" then
    VendorPointCharDB.floating = not frame:IsShown()
    frame:SetShown(VendorPointCharDB.floating)
    if VP.RefreshOptions then VP.RefreshOptions() end
    Print(VendorPointCharDB.floating and "Floating frame shown." or "Floating frame hidden.")
  elseif cmd == "lock" then
    VendorPointCharDB.locked = true; Print("Frame locked.")
  elseif cmd == "unlock" then
    VendorPointCharDB.locked = false; Print("Frame unlocked. Drag it to move.")
  elseif cmd == "reset" then
    VendorPointCharDB.pos = nil; VendorPointCharDB.floating = true
    ApplyPos(); frame:Show(); Print("Floating frame reset to the middle of the screen.")
  else
    Help()
  end
end
