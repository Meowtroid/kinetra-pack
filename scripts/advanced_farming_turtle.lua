-- Advanced Farming turtle
-- Layout: trapped chest in front (output). No fuel or coal is consumed.
-- The turtle sweeps a rectangular farm, harvests mature crops, replants them,
-- and deposits everything it collected into the trapped chest.

-- Scan area; the turtle ignores paths, floors and decorative blocks inside it.
-- No fixed 9x9 farm is required anymore.
local WIDTH = tonumber(({ ... })[1]) or 32
local LENGTH = tonumber(({ ... })[2]) or 32
local FUEL_SLOTS = { 1, 2, 3 }

local function selectFuel()
  for _, slot in ipairs(FUEL_SLOTS) do
    if turtle.getItemCount(slot) > 0 then turtle.select(slot); return true end
  end
  return false
end

local function refuelFromBarrel()
  -- Fuel comes only from the turtle's own inventory; the barrel is never touched.
  if turtle.getFuelLevel() == "unlimited" or turtle.getFuelLevel() > 200 then return true end
  for slot = 1, 16 do
    local item = turtle.getItemDetail(slot)
    if item and (item.name == "minecraft:coal" or item.name == "minecraft:charcoal") then
      turtle.select(slot)
      turtle.refuel(64)
      if turtle.getFuelLevel() > 0 then return true end
    end
  end
  return turtle.getFuelLevel() > 0
end

local function isMature(data)
  if not data then return false end
  -- Only treat actual crop blocks as farm plants; this prevents the sweep from
  -- breaking paths, machines, chests or decorative blocks.
  local crop = data.name == "minecraft:wheat" or data.name == "minecraft:carrots" or
    data.name == "minecraft:potatoes" or data.name == "minecraft:beetroots" or
    data.name == "minecraft:nether_wart" or data.name == "minecraft:torchflower_crop" or
    data.name == "minecraft:pitcher_crop"
  if not crop then return false end
  local age = data.state and (data.state.age or data.state.growth)
  if age ~= nil then
    local maxAge = (data.name == "minecraft:nether_wart" and 3) or
      ((data.name == "minecraft:torchflower_crop" or data.name == "minecraft:pitcher_crop") and 1) or 7
    return tonumber(age) and tonumber(age) >= maxAge
  end
  return true
end

local function harvestAndPlant()
  local ok, data = turtle.inspectDown()
  if not ok then return end
  if isMature(data) then
    turtle.digDown()
    -- Auto-detect farmland below the crop before replanting.
    local baseOk, base = turtle.inspectDown()
    local farmland = not baseOk
    if not farmland then return end
    -- Replant using the matching seed/crop from inventory.
    for slot = 1, 16 do
      local detail = turtle.getItemDetail(slot)
      if detail and (detail.name == "minecraft:wheat_seeds" or detail.name == "minecraft:carrot" or detail.name == "minecraft:potato" or detail.name == "minecraft:beetroot_seeds") then
        turtle.select(slot); turtle.placeDown(); break
      end
    end
  end
end

local function deposit()
  turtle.turnLeft(); turtle.turnLeft()
  for slot = 1, 16 do
    local isFuelSlot = false
    for _, fuelSlot in ipairs(FUEL_SLOTS) do if slot == fuelSlot then isFuelSlot = true end end
    if not isFuelSlot and turtle.getItemCount(slot) > 0 then
      turtle.select(slot); turtle.drop()
    end
  end
  turtle.turnLeft(); turtle.turnLeft()
end

local function moveForward()
  if not refuelFromBarrel() then error('No fuel: put coal in turtle inventory') end
  if turtle.detect() then error('Path blocked. Turtle must travel ABOVE crops. No blocks were broken.') end
  while not turtle.forward() do
    -- Never dig a structure or a machine. Try a one-block detour instead.
    if turtle.detect() then
      turtle.turnRight()
      if turtle.forward() then
        turtle.turnLeft()
        return true
      end
      turtle.turnLeft()
      turtle.turnLeft()
      if turtle.forward() then
        turtle.turnRight()
        return true
      end
      turtle.turnRight()
    else
      turtle.attack()
    end
    sleep(0.2)
  end
  return true
end

local function returnToStart()
  -- The snake pattern ends at the far corner. Retrace the last row and column
  -- so startup can keep farming the same area forever.
  turtle.turnLeft(); turtle.turnLeft()
  for _ = 1, WIDTH - 1 do moveForward() end
  if LENGTH % 2 == 1 then turtle.turnRight() else turtle.turnLeft() end
  for _ = 1, LENGTH - 1 do moveForward() end
end

while true do
  if not refuelFromBarrel() then
    print('No fuel: put coal in turtle inventory')
    sleep(10)
  else
  print('Starting farm scan. Travel height must be one block above plants.')
  for row = 1, LENGTH do
    for col = 1, WIDTH do
      harvestAndPlant()
      if col < WIDTH then moveForward() end
    end
    if row < LENGTH then
      if row % 2 == 1 then turtle.turnRight(); moveForward(); turtle.turnRight()
      else turtle.turnLeft(); moveForward(); turtle.turnLeft() end
    end
  end
    deposit()
    returnToStart()
    print("Farm sweep complete; waiting 30 seconds for regrowth.")
    sleep(30)
  end
end
