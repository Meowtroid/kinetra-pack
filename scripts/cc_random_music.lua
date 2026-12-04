-- Kinetra Labs CC:HQ Speakers music player
-- Put this file on a ComputerCraft computer as startup.lua.
-- Attach two or more Speaker peripherals (any sides/cables work).
-- The streams are public radio streams; the script picks one at random,
-- sends it to both speakers, and retries with another stream if it ends.

local streams = {
  { name = "Groove Salad", url = "https://ice1.somafm.com/groovesalad-128-mp3" },
  { name = "Lush", url = "https://ice1.somafm.com/lush-128-mp3" },
  { name = "Indie Pop Rocks", url = "https://ice1.somafm.com/indiepop-128-mp3" },
  { name = "Chillits", url = "https://ice1.somafm.com/chillits-128-mp3" },
}
local backgroundStreams = {
  { name = "Chill background", url = "https://ice1.somafm.com/chillits-128-mp3" },
  { name = "Lush background", url = "https://ice1.somafm.com/lush-128-mp3" },
}

local function speakers()
  local found = {}
  for _, name in ipairs(peripheral.getNames()) do
    if peripheral.getType(name) == "speaker" then
      found[#found + 1] = { name = name, device = peripheral.wrap(name) }
    end
  end
  if #found < 2 then
    error("Connect at least two CC: Tweaked speaker peripherals first.")
  end
  return found
end

local allSpeakers = speakers()
local animatronic = peripheral.find("animatronic")
local front, background = {}, {}
for _, item in ipairs(allSpeakers) do
  local name = string.lower(item.name or "")
  if name:find("back") or name:find("rear") or name:find("corner") then
    background[#background + 1] = item
  else
    front[#front + 1] = item
  end
end
if #front == 0 then front = allSpeakers end
math.randomseed(os.epoch("utc"))
local last = 0

local function danceStep(t)
  if not animatronic then return end
  local beat = math.sin(t * math.pi * 2)
  local sway = math.sin(t * math.pi) * 8
  pcall(animatronic.setTransition, "linear")
  pcall(animatronic.setFace, "happy")
  pcall(animatronic.setHeadRot, beat * 8, sway, 0)
  pcall(animatronic.setBodyRot, 0, sway * 0.35, beat * 4)
  pcall(animatronic.setLeftArmRot, -18 + beat * 26, 0, -10 + sway)
  pcall(animatronic.setRightArmRot, 18 - beat * 26, 0, 10 - sway)
  pcall(animatronic.push)
end

local function playOn(group, stream, volume)
  for _, speaker in ipairs(group) do
    local device = speaker.device
    pcall(device.speakerStop)
    -- This HQ Speakers build accepts only the URL as speakerPlay's argument.
    if device.speakerVolume then pcall(device.speakerVolume, volume) end
    local ok, result = pcall(device.speakerPlay, stream.url)
    if not ok or result == false then
      print("Speaker error: " .. tostring(result))
      return false
    end
    if device.setLooping then pcall(device.setLooping, true) end
  end
  return true
end

print("Kinetra surround music online - front/voice/instruments: " .. #front .. ", background corners: " .. #background)
if animatronic then print("Animatronic singer connected") end
while true do
  local index
  repeat index = math.random(#streams) until #streams == 1 or index ~= last
  last = index
  local stream = streams[index]
  print("Playing: " .. stream.name)
  local bg = backgroundStreams[math.random(#backgroundStreams)]
  local ok = playOn(front, stream, 1.0)
  if #background > 0 then ok = playOn(background, bg, 0.35) and ok end
  if not ok then
    print("Stream failed; trying another...")
    sleep(3)
  else
    -- Keep the singer moving while the stream plays.
    for tick = 1, 600 do
      danceStep(tick / 2)
      sleep(0.5)
    end
  end
end
