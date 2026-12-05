-- Kinetra Labs CC:HQ Speakers music player
-- Put this file on a ComputerCraft computer as startup.lua.
-- Attach two or more Speaker peripherals (any sides/cables work).
-- The streams are public radio streams; the script picks one at random,
-- sends it to both speakers, and retries with another stream if it ends.

local streams = {
  { name = "Groove Salad", url = "https://ice1.somafm.com/groovesalad-128-mp3", vocal = true },
  { name = "Lush", url = "https://ice1.somafm.com/lush-128-mp3", vocal = true },
  { name = "Indie Pop Rocks", url = "https://ice1.somafm.com/indiepop-128-mp3", vocal = true },
  { name = "Chillits", url = "https://ice1.somafm.com/chillits-128-mp3", vocal = false },
  -- These two endpoints answer on plain port 80; CC:Tweaked blocks the old 8043/8000 URLs.
  { name = "Radio Russia (verified)", url = "http://icecast.vgtrk.cdnvideo.ru/rrzonam_mp3_128kbps", vocal = true },
  { name = "Mayak Russian Classics (verified)", url = "http://icecast.vgtrk.cdnvideo.ru/mayakfm_mp3_128kbps", vocal = true },
  { name = "Secret Agent", url = "https://ice1.somafm.com/secretagent-128-mp3", vocal = true },
  { name = "DEF CON Radio", url = "https://ice1.somafm.com/defcon-128-mp3", vocal = false },
  { name = "Metal Detector", url = "https://ice1.somafm.com/metal-128-mp3", vocal = true },
}

-- Additional language stations are kept separate from the core channels, but rotate exactly like them.
local extras = {
  { name = "German Radio", url = "https://st01.sslstream.dlf.de/dlf/01/128/mp3/stream.mp3", vocal = true },
  { name = "German Pop Radio", url = "http://1a-deutschpop.radionetz.de/1a-deutschpop.mp3", vocal = true },
  { name = "Russian Radio", url = "http://icecast.vgtrk.cdnvideo.ru/rrzonam_mp3_128kbps", vocal = true },
  { name = "Russian Classics", url = "http://icecast.vgtrk.cdnvideo.ru/mayakfm_mp3_128kbps", vocal = true },
  { name = "Kazakh Radio", url = "https://icecast.luxfm.kz/luxfm", vocal = true },
  { name = "Kazakh Folk Radio", url = "https://radiobulbul.stream.laut.fm/radiobulbul", vocal = true },
  { name = "English Chill Radio", url = "https://ice1.somafm.com/groovesalad-128-mp3", vocal = false },
}

for _, extra in ipairs(extras) do streams[#streams + 1] = extra end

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
local front = allSpeakers
math.randomseed(os.epoch("utc"))
local last = 0
local singing = false
local phraseUntil = 0
local danceStyle = 1
local styleUntil = 0
local beatRate = 1.8
local requestedIndex = nil

local function danceStep(t)
  if not animatronic or not singing then return end
  local now = os.epoch("utc") / 1000
  if now > phraseUntil then
    -- Change choreography at phrase boundaries, but never permanently stop.
    singing = singing
    phraseUntil = now + math.random(2, 6)
    danceStyle = math.random(1, 9)
    styleUntil = now + math.random(4, 12)
  end
  if now > styleUntil then
    danceStyle = math.random(1, 9)
    styleUntil = now + math.random(4, 12)
  end
  -- Keep one stable tempo for the whole track so movement locks to the beat.
  local beat = math.sin(t * math.pi * beatRate)
  local halfBeat = math.sin(t * math.pi * beatRate * 0.5)
  local sway = halfBeat * 12
  pcall(animatronic.setTransition, "linear")
  pcall(animatronic.setFace, "happy")
  if danceStyle == 1 then
    pcall(animatronic.setHeadRot, beat * 14, sway, 0)
    pcall(animatronic.setBodyRot, 0, sway * 0.45, beat * 8)
    pcall(animatronic.setLeftArmRot, -25 + beat * 42, 0, -15 + sway)
    pcall(animatronic.setRightArmRot, 25 - beat * 42, 0, 15 - sway)
  elseif danceStyle == 2 then
    pcall(animatronic.setHeadRot, sway * 0.6, beat * 12, beat * 4)
    pcall(animatronic.setBodyRot, beat * 10, 0, sway * 0.3)
    pcall(animatronic.setLeftArmRot, beat * 55, -12, 20)
    pcall(animatronic.setRightArmRot, -beat * 55, 12, -20)
  elseif danceStyle == 3 then
    pcall(animatronic.setHeadRot, beat * 18, 0, sway * 0.5)
    pcall(animatronic.setBodyRot, 0, beat * 18, 0)
    pcall(animatronic.setLeftArmRot, -40 + math.abs(beat) * 70, 0, -20)
    pcall(animatronic.setRightArmRot, 40 - math.abs(beat) * 70, 0, 20)
  elseif danceStyle == 4 then
    pcall(animatronic.setHeadRot, beat * 8, sway * 1.2, 0)
    pcall(animatronic.setBodyRot, beat * 14, sway * 0.4, beat * 5)
    pcall(animatronic.setLeftArmRot, -60 + beat * 20, 0, sway)
    pcall(animatronic.setRightArmRot, 20 + beat * 60, 0, -sway)
  elseif danceStyle == 5 then
    pcall(animatronic.setHeadRot, beat * 22, beat * 16, 0)
    pcall(animatronic.setBodyRot, 0, beat * 24, 0)
    pcall(animatronic.setLeftArmRot, beat * 75, 0, beat * 25)
    pcall(animatronic.setRightArmRot, -beat * 75, 0, -beat * 25)
  elseif danceStyle == 6 then
    -- One-arm wave / audience interaction.
    pcall(animatronic.setHeadRot, beat * 10, sway * 0.6, 0)
    pcall(animatronic.setBodyRot, 0, sway * 0.25, 0)
    pcall(animatronic.setLeftArmRot, -15 + math.abs(beat) * 70, 0, -20)
    pcall(animatronic.setRightArmRot, 12 + beat * 12, 0, 8)
  elseif danceStyle == 7 then
    -- Pointing and a dramatic lean.
    pcall(animatronic.setHeadRot, -8 + beat * 12, -beat * 18, 0)
    pcall(animatronic.setBodyRot, 0, -beat * 20, beat * 10)
    pcall(animatronic.setLeftArmRot, 12 + beat * 16, 0, 8)
    pcall(animatronic.setRightArmRot, -15 + beat * 18, -beat * 55, 0)
  elseif danceStyle == 8 then
    -- Singing into an imaginary microphone, then opening both arms.
    local open = (math.sin(t * math.pi * 0.7) + 1) * 0.5
    pcall(animatronic.setHeadRot, -10 + beat * 8, sway * 0.5, 0)
    pcall(animatronic.setBodyRot, beat * 8, 0, sway * 0.3)
    pcall(animatronic.setLeftArmRot, -35 + open * 50, 0, -12)
    pcall(animatronic.setRightArmRot, -35 + open * 50, 0, 12)
  else
    -- Big stage bow / clap-like alternating arms.
    local clap = math.abs(math.sin(t * math.pi * 1.8))
    pcall(animatronic.setHeadRot, 12 + clap * 22, beat * 10, 0)
    pcall(animatronic.setBodyRot, 18 * math.abs(beat), 0, beat * 12)
    pcall(animatronic.setLeftArmRot, -55 + clap * 45, 0, -10)
    pcall(animatronic.setRightArmRot, 55 - clap * 45, 0, 10)
  end
  pcall(animatronic.push)
end

local function playOn(group, stream, volume)
  -- HQ Speakers synchronizes the entire attached speaker group in one packet.
  local leader = group[1] and group[1].device
  -- Always stop the previous loop before starting a new source; otherwise a
  -- song change can leave the old stream playing underneath the new one.
  if leader and leader.speakerStopAll then pcall(leader.speakerStopAll) end
  for _, speaker in ipairs(group) do
    if speaker.device and speaker.device.speakerStop then pcall(speaker.device.speakerStop) end
  end
  if leader and leader.speakerPlayAll then
    if leader.speakerVolumeAll then pcall(leader.speakerVolumeAll, volume) end
    local ok, result = pcall(leader.speakerPlayAll, stream.url)
    if ok and result ~= false then
      if leader.setLoopingAll then pcall(leader.setLoopingAll, true) end
      return true
    end
    print("Synchronized speaker call failed; using individual fallback: " .. tostring(result))
  end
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

local function playWithFallback(stream, volume)
  local candidates = { stream }
  for _, other in ipairs(streams) do
    if other ~= stream then candidates[#candidates + 1] = other end
  end
  for _, candidate in ipairs(candidates) do
    if playOn(front, candidate, volume) then
      print("Source: " .. candidate.name)
      return true
    end
    print("Unavailable: " .. candidate.name)
  end
  return false
end

local function detectVocals(stream)
  if not stream.vocal then return false end
  local device = front[1] and front[1].device
  if device and device.getStreamTitle then
    local ok, title = pcall(device.getStreamTitle)
    if ok and type(title) == "string" and title ~= "" then
      local lower = string.lower(title)
      if lower:find("instrumental") or lower:find("ambient") then return false end
      if lower:find("vocal") or lower:find("voice") or lower:find("singer") then return true end
    end
  end
  return true -- vocal-labelled station; phrase gating adds natural pauses
end

print("Kinetra music online - one clean stream on " .. #front .. " speakers")
print("Loaded " .. #extras .. " additional language radio sources")
if animatronic then print("Animatronic singer connected") end
print("Controls: N = next, P = previous, R = random")
while true do
  local index = requestedIndex
  requestedIndex = nil
  if not index then repeat index = math.random(#streams) until #streams == 1 or index ~= last end
  last = index
  local stream = streams[index]
  local nextIndex = index % #streams + 1
  print("Playing: " .. stream.name .. " | Next: " .. streams[nextIndex].name)
  singing = detectVocals(stream)
  phraseUntil = 0
  beatRate = 1.55 + math.random() * 0.55
  local ok = playWithFallback(stream, 1.0)
  if not ok then
    print("Stream failed; trying another...")
    sleep(3)
  else
    -- Keep dancing while accepting live keyboard song controls.
    local function danceLoop()
      for tick = 1, 600 do danceStep(tick / 2); sleep(0.5) end
    end
    local function controlLoop()
      while true do
        local _, key = os.pullEvent("key")
        if key == keys.n then
          requestedIndex = index % #streams + 1
          print("Next: " .. streams[requestedIndex].name)
          return
        elseif key == keys.p then
          requestedIndex = (index - 2) % #streams + 1
          print("Previous: " .. streams[requestedIndex].name)
          return
        elseif key == keys.r then
          repeat requestedIndex = math.random(#streams) until #streams == 1 or requestedIndex ~= index
          print("Random: " .. streams[requestedIndex].name)
          return
        end
      end
    end
    parallel.waitForAny(danceLoop, controlLoop)
  end
end
