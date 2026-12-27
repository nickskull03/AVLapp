-- Show Deck feedback for grandMA3 (plugin version 1.5)
--
-- Sends what Show Deck can't otherwise know to the app over OSC: executor
-- names, fader positions, running states, current and next cue, and the page
-- the desk is on. Run it once to start, again to stop.
--
-- Uses OSC line OSC_LINE in Menu > In & Out > OSC (or the line you name when
-- calling it: Call Plugin 1 "2" uses line 2). That line needs Send on,
-- Enable Output on, and its Destination IP set to the iPad.
--
-- Messages (MA adds the line's prefix in front):
--   /Page<p>/Name<exec>    ,s  name of the object on the executor ("-" if none)
--   /Page<p>/Fader<exec>   ,i  fader or knob position, 0-100
--   /Page<p>/Active<exec>  ,i  1 while its playback runs
--   /Page<p>/Cue<exec>     ,s  current cue: number and name
--   /Page<p>/NextCue<exec> ,s  next cue
--   /CurrentPage           ,i  the page the desk is on
--
-- Written for grandMA3 2.x. Every lookup is guarded, so anything a software
-- version lacks is simply not sent, and errors are printed on the command
-- line instead of stopping silently. Based on the approach of
-- MA3_OSC_FEEDBACK by ArtGateOne.

local OSC_LINE = 1          -- which OSC line to send with (Call Plugin 1 "2" overrides it)
local COLUMNS = 15          -- executors x01-x15
local ROWS = {1, 2, 3, 4}   -- 1xx (under the fader), 2xx (fader), 3xx and 4xx (knobs)
local INTERVAL = 0.25       -- seconds between checks
local RESEND = 20           -- resend everything every this many checks

local VERSION = "1.5"
local line = OSC_LINE

local running = false
local sent = {}
local count = 0
local failures = 0

local function say(text)
  Printf("Show Deck: " .. text)
end

-- Commas and quotes would break the SendOSC command; spaces are fine.
local function clean(text)
  text = tostring(text or "")
  text = text:gsub('[,";]', ' ')
  text = text:gsub('%s+', ' ')
  text = text:gsub('^ ', '')
  text = text:gsub(' $', '')
  if text == "" then return "-" end
  return text
end

local function send(address, kind, value)
  local text = tostring(value)
  if sent[address] == text then return end
  sent[address] = text
  count = count + 1
  local result = Cmd(string.format('SendOSC %d "%s,%s,%s"', line, address, kind, text))
  if type(result) == "string" and result ~= "" and result:lower() ~= "ok" then
    failures = failures + 1
    if failures == 1 then say("MA refused " .. address .. ": " .. result) end
  end
end

local function safe(f, ...)
  local ok, result = pcall(f, ...)
  if ok then return result end
  return nil
end

-- A property by name, trying handle:Get("Name") first, then field access.
local function prop(handle, name)
  if not handle then return nil end
  local value = safe(function() return handle:Get(name) end)
  if value == nil then value = safe(function() return handle[name] end) end
  return value
end

local function currentPage()
  local page = safe(CurrentExecPage)
  local number = tonumber(prop(page, "No"))
  if number == nil then number = tonumber(prop(page, "Index")) end
  return number or 1
end

-- "3 Verse": a cue's number, then its name if it isn't just "Cue 3".
local function label(number, name)
  number = tostring(number or "")
  name = tostring(name or "")
  if number == "" and name == "" then return "-" end
  if name == "" or name == ("Cue " .. number) then return clean(number) end
  return clean(number .. " " .. name)
end

-- Current and next cue of a sequence.
local function cues(sequence)
  if not sequence then return "-", "-" end
  local cueNo = prop(sequence, "CueNo")
  if cueNo == nil or cueNo == "" then return "-", "-" end
  local current = label(cueNo, prop(sequence, "CueName"))
  local nextLabel = "-"
  local currentCue = prop(sequence, "CurrentCue")
  local children = safe(function() return sequence:Children() end) or {}
  for i, child in ipairs(children) do
    if child == currentCue and children[i + 1] then
      local nextCue = children[i + 1]
      nextLabel = label(prop(nextCue, "No"), prop(nextCue, "Name"))
      break
    end
  end
  return current, nextLabel
end

local function poll(pageNumber, exec)
  local executor = safe(GetExecutor, exec)
  local base = string.format("/Page%d/", pageNumber)
  -- Executors this console doesn't have (or that are empty) are skipped: MA
  -- refuses SendOSC for them. One that just became empty is cleared once.
  if not executor then
    local nameAddress = base .. "Name" .. exec
    if sent[nameAddress] and sent[nameAddress] ~= "-" then send(nameAddress, "s", "-") end
    return
  end
  local object = prop(executor, "Object")

  send(base .. "Name" .. exec, "s", clean(prop(object, "Name")))

  local fader = executor and safe(function() return executor:GetFader({}) end)
  if type(fader) == "number" then send(base .. "Fader" .. exec, "i", math.floor(fader + 0.5)) end

  -- Running = the sequence has a current cue. (HasActivePlayback floods the
  -- System Monitor with warnings on 2.x, so it isn't used.)
  local current, nextLabel = cues(object)
  send(base .. "Active" .. exec, "i", current ~= "-" and 1 or 0)
  send(base .. "Cue" .. exec, "s", current)
  send(base .. "NextCue" .. exec, "s", nextLabel)
end

local function check()
  local pageNumber = currentPage()
  send("/CurrentPage", "i", pageNumber)
  for _, row in ipairs(ROWS) do
    for column = 1, COLUMNS do
      poll(pageNumber, row * 100 + column)
    end
  end
  return pageNumber
end

local function mainloop()
  local checks = 0
  local first = true
  while running do
    local ok, result = pcall(check)
    if not ok then
      say("stopped by an error: " .. tostring(result))
      running = false
      return
    end
    if first then
      first = false
      say(string.format("sent %d messages on OSC line %d (page %d). If the app shows nothing, check that line's Destination IP, Send and Enable Output.", count, line, result))
    end
    checks = checks + 1
    if checks >= RESEND then
      checks = 0
      sent = {} -- so an app that just connected gets everything
    end
    coroutine.yield(INTERVAL)
  end
end

local function toggle(displayHandle, argument)
  if running then
    running = false
    say("stopped")
    return
  end
  line = tonumber(argument) or OSC_LINE
  running = true
  sent = {}
  count = 0
  failures = 0
  say(string.format("running on OSC line %d (plugin %s). Run the plugin again to stop.", line, VERSION))
  mainloop()
end

local function cleanup()
  running = false
end

return toggle, cleanup
