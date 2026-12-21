-- While autorunning, the strafe keys and Left/Right arrows turn instead of strafing. The
-- game has no autorun state API, so it is tracked from the movement functions the key
-- bindings call. Bindings can't change in combat: keys strafe for the whole fight.
local TURN = { STRAFELEFT = "TURNLEFT", STRAFERIGHT = "TURNRIGHT" }

local function Keys()
  local keys = { LEFT = "TURNLEFT", RIGHT = "TURNRIGHT" }
  for strafe, turn in pairs(TURN) do
    for _, key in ipairs({ GetBindingKey(strafe) }) do keys[key] = turn end
  end
  return keys
end

local owner = CreateFrame("Frame")
local autorun = false
local applied = false

-- Rebinding a held key strands its movement: the key-up goes to the new action, so the old
-- turn or strafe never stops. Wait until the keys are up.
local function AnyHeld()
  for key in pairs(Keys()) do
    if IsKeyDown(key) then return true end
  end
  return false
end

local function Swap()
  if autorun then
    for key, action in pairs(Keys()) do SetOverrideBinding(owner, false, key, action) end
  else
    ClearOverrideBindings(owner)
  end
  applied = autorun
end

local function Apply()
  if InCombatLockdown() or autorun == applied then
    owner:SetScript("OnUpdate", nil)
  elseif AnyHeld() then
    owner:SetScript("OnUpdate", Apply)
  else
    owner:SetScript("OnUpdate", nil)
    Swap()
  end
end

-- Stuck alert (off by default): running into a wall fires no event and speed stays up, so
-- compare positions. Position is nil in instances and can't be read in a fight: no alert there.
local STUCK_SECONDS, MOVED_YARDS = 1.5, 1
local db
local ticker, anchorX, anchorY, anchorAt, alerted

local function Position()
  if InCombatLockdown() or IsFalling() then return end
  local x, y = UnitPosition("player")
  if issecretvalue(x) or issecretvalue(y) or not x then return end
  return x, y
end

local function CheckStuck()
  local x, y = Position()
  if not x then
    anchorX = nil
    return
  end
  if not anchorX or (x - anchorX) ^ 2 + (y - anchorY) ^ 2 >= MOVED_YARDS ^ 2 then
    anchorX, anchorY, anchorAt, alerted = x, y, GetTime(), false
  elseif not alerted and GetTime() - anchorAt >= STUCK_SECONDS then
    alerted = true
    PlaySound(SOUNDKIT.RAID_WARNING, "Master")
    UIErrorsFrame:AddMessage("Autorun: you're stuck", 1, 0.82, 0)
  end
end

local function WatchStuck()
  local want = autorun and db and db.stuck
  if want and not ticker then
    anchorX = nil
    ticker = C_Timer.NewTicker(0.25, CheckStuck)
  elseif ticker and not want then
    ticker:Cancel()
    ticker = nil
  end
end

local function Set(on)
  autorun = on
  Apply()
  WatchStuck()
end

-- Autorun asked for while rooted, or a state we missed (both mouse buttons): not moving.
-- Speed is secret in combat: can't tell then, so trust the key press.
local function Verify()
  if not autorun then return end
  local speed = GetUnitSpeed("player")
  if not issecretvalue(speed) and speed == 0 then Set(false) end
end

local function Started()
  Set(true)
  C_Timer.After(0.5, Verify)
end

hooksecurefunc("StartAutoRun", Started)
hooksecurefunc("StopAutoRun", function() Set(false) end)
hooksecurefunc("ToggleAutoRun", function()
  if autorun then Set(false) else Started() end
end)
hooksecurefunc("MoveForwardStart", function() Set(false) end)
hooksecurefunc("MoveBackwardStart", function() Set(false) end)

owner:RegisterEvent("PLAYER_STOPPED_MOVING")
owner:RegisterEvent("PLAYER_ENTERING_WORLD")
owner:RegisterEvent("PLAYER_REGEN_DISABLED")
owner:RegisterEvent("PLAYER_REGEN_ENABLED")
owner:SetScript("OnEvent", function(_, event)
  if event == "PLAYER_REGEN_DISABLED" then
    -- last moment protected calls are still allowed; a held key keeps turning for the fight
    if applied and not AnyHeld() then
      ClearOverrideBindings(owner)
      applied = false
    end
  elseif event == "PLAYER_REGEN_ENABLED" then
    Apply()
  else
    Set(false)
  end
end)

------------------------------------------------------------------------------ options
local NAME = "MeioAutorun"
local SLASH = "/meioautorun"
local category, stuckSetting

local function Print(msg) print("|cffb090ff" .. NAME .. ":|r " .. msg) end
local function Cmd(text) return "|cffffd100" .. SLASH .. " " .. text .. "|r" end
local function OnOff(on) return on and "|cff80ff80on|r" or "|cffff8080off|r" end

local function Help()
  Print("your strafe keys and Left/Right arrows turn you while you autorun")
  print("  " .. Cmd("stuck on||off") .. " - a sound when autorun runs you into something (now "
    .. OnOff(db.stuck) .. ")")
  print("  " .. Cmd("settings") .. " - open the Settings panel")
  print("  " .. Cmd("help") .. " - this list")
  print("  Settings: Esc > Options > AddOns > " .. NAME .. " (" .. Cmd("settings") .. ")")
end

local function RegisterSettings()
  if not (Settings and Settings.RegisterVerticalLayoutCategory) then return end
  local c = Settings.RegisterVerticalLayoutCategory(NAME)
  stuckSetting = Settings.RegisterAddOnSetting(c, "MEIOAUTORUN_STUCK", "stuck", db,
    Settings.VarType.Boolean, "Stuck alert", false)
  stuckSetting:SetValueChangedCallback(WatchStuck)
  Settings.CreateCheckbox(c, stuckSetting, "A sound and a line on screen when you autorun but"
    .. " haven't moved for a second and a half. Not in combat or in dungeons, where the game"
    .. " doesn't say where you are. " .. SLASH .. " stuck on||off does the same.")
  Settings.RegisterAddOnCategory(c)
  category = c
end

local login = CreateFrame("Frame")
login:RegisterEvent("PLAYER_LOGIN")
login:SetScript("OnEvent", function()
  MeioAutorunDB = MeioAutorunDB or {}
  db = MeioAutorunDB
  if db.stuck == nil then db.stuck = false end
  local ok, err = pcall(RegisterSettings)
  if not ok then geterrorhandler()(err) end
  WatchStuck()
end)

SLASH_MEIOAUTORUN1 = SLASH
SlashCmdList.MEIOAUTORUN = function(msg)
  local word, arg = strtrim(msg or ""):lower():match("^(%S*)%s*(.-)$")
  if word == "stuck" and (arg == "on" or arg == "off") then
    if stuckSetting then
      stuckSetting:SetValue(arg == "on")
    else
      db.stuck = arg == "on"
      WatchStuck()
    end
    Print("stuck alert " .. OnOff(db.stuck))
  elseif word == "settings" or word == "options" then
    if category then Settings.OpenToCategory(category:GetID()) else Help() end
  else
    if word ~= "" and word ~= "help" and word ~= "?" then
      Print(('unknown command "%s"'):format(word))
    end
    Help()
  end
end

MeioAutoRunTurn = { IsAutoRunning = function() return autorun end }
