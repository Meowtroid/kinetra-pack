-- Advanced Farming turtle
-- Layout: barrel behind the turtle (fuel), trapped chest in front (output).
-- The turtle sweeps a rectangular farm, harvests mature crops, replants them,
-- and deposits everything it collected into the trapped chest.

local WIDTH = tonumber(({ ... })[1]) or 9
local LENGTH = tonumber(({ ... })[2]) or 9
local FUEL_SLOTS = { 1, 2, 3 }

local function selectFuel()
  for _, slot in ipairs(FUEL_SLOTS) do
    if turtle.getItemCount(slot) > 0 then turtle.select(slot); return true end
  end
  return false
end

local function refuelFromBarrel()
  if turtle.getFuelLevel() > 200 then return true end
  -- Pull coal/charcoal from the barrel behind the turtle.
  if peripheral then
    local barrel = peripheral.wrap("back")
    if barrel and barrel.list then
      for slot, item in pairs(barrel.list()) do
        if item.name == "minecraft:coal" or item.name == "minecraft:charcoal" then
          turtle.suck(64)
          break
        end
      end
    end
  end
  if selectFuel() then turtle.refuel(1) end
  return turtle.getFuelLevel() > 0
end

local function isMature(data)
  if not data then return false end
  local age = data.state and (data.state.age or data.state.growth)
  if age ~= nil then return tonumber(age) and tonumber(age) >= 7 end
  return data.name == "minecraft:carrots" or data.name == "minecraft:potatoes" or data.name == "minecraft:wheat"
end

local function harvestAndPlant()
  local ok, data = turtle.inspectDown()
  if not ok then return end
  if isMature(data) then
    turtle.digDown()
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
  while not turtle.forward() do
    if turtle.detect() then turtle.dig() else turtle.attack() end
    sleep(0.2)
  end
end

assert(refuelFromBarrel(), "Put coal or charcoal in the barrel behind the turtle")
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
print("Farm sweep complete; crops replanted and output deposited.")
