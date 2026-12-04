-- Kinetra Labs CC:HQ Speakers music player
-- Put this file on a ComputerCraft computer as startup.lua.
-- Attach two Speaker peripherals to the computer (any sides/cables work).
-- The streams are public radio streams; the script picks one at random,
-- sends it to both speakers, and retries with another stream if it ends.

local streams = {
  { name = "Groove Salad", url = "https://ice1.somafm.com/groovesalad-128-mp3" },
  { name = "Drone Zone", url = "https://ice1.somafm.com/dronezone-128-mp3" },
  { name = "Lush", url = "https://ice1.somafm.com/lush-128-mp3" },
  { name = "Indie Pop Rocks", url = "https://ice1.somafm.com/indiepop-128-mp3" },
  { name = "Chillits", url = "https://ice1.somafm.com/chillits-128-mp3" },
}

local function speakers()
  local found = {}
  for _, name in ipairs(peripheral.getNames()) do
    if peripheral.getType(name) == "speaker" then
      found[#found + 1] = peripheral.wrap(name)
    end
  end
  if #found < 2 then
    error("Connect two CC: Tweaked speaker peripherals first.")
  end
  return found[1], found[2]
end

local left, right = speakers()
math.randomseed(os.epoch("utc"))
local last = 0

local function play(stream)
  for _, speaker in ipairs({ left, right }) do
    pcall(speaker.speakerStop)
    -- This HQ Speakers build accepts only the URL as speakerPlay's argument.
    if speaker.speakerVolume then pcall(speaker.speakerVolume, 1.0) end
    local ok, result = pcall(speaker.speakerPlay, stream.url)
    if not ok or result == false then
      print("Speaker error: " .. tostring(result))
      return false
    end
    if speaker.setLooping then pcall(speaker.setLooping, true) end
  end
  return true
end

print("Kinetra music player online - two speakers")
while true do
  local index
  repeat index = math.random(#streams) until #streams == 1 or index ~= last
  last = index
  local stream = streams[index]
  print("Playing: " .. stream.name)
  if not play(stream) then
    print("Stream failed; trying another...")
    sleep(3)
  else
    -- A stream normally runs forever. This fallback handles disconnects.
    sleep(300)
  end
end
