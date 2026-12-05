-- Farmer v4: start directly above a crop, chest behind, at flight height.
local crops={
 ['minecraft:wheat']={7,'minecraft:wheat_seeds'},
 ['minecraft:carrots']={7,'minecraft:carrot'},
 ['minecraft:potatoes']={7,'minecraft:potato'},
 ['minecraft:beetroots']={3,'minecraft:beetroot_seeds'},
 ['minecraft:nether_wart']={3,'minecraft:nether_wart'},
 ['farmersdelight:tomatoes']={3,'farmersdelight:tomato_seeds'},
 ['farmersdelight:budding_tomatoes']={99,'farmersdelight:tomato_seeds'},
 ['farmersdelight:cabbages']={7,'farmersdelight:cabbage_seeds'},
 ['farmersdelight:onions']={7,'farmersdelight:onion'},
 ['farmersdelight:rice_panicles']={3,'farmersdelight:rice'},
 ['farmersdelight:rice']={99,'farmersdelight:rice'},
}
-- Unknown age-bearing plants remain traversable, but are never harvested
-- without a known maturity threshold and replant item.
local function isCrop(d)
 return d and (crops[d.name] or (d.state and d.state.age~=nil))
end
local function fuel()
 local f=turtle.getFuelLevel()
 if f=='unlimited' or f>100 then return true end
 for i=1,16 do
  local d=turtle.getItemDetail(i)
  if d and (d.name=='minecraft:coal' or d.name=='minecraft:charcoal') then
   turtle.select(i); turtle.refuel(8)
  end
 end
 return turtle.getFuelLevel()>0
end
local function move(fn)
 while not fuel() do print('Add coal to turtle inventory'); sleep(5) end
 local ok,why=fn()
 return ok,why
end
local function harvest()
 local ok,d=turtle.inspectDown()
 local c=ok and crops[d.name]
 if not c then return false end
 if d.state and tonumber(d.state.age)==c[1] then
  local dug,why=turtle.digDown()
  if not dug then print('Harvest blocked: '..tostring(why)); return true end
  for i=1,16 do
   local item=turtle.getItemDetail(i)
   if item and item.name==c[2] then
    turtle.select(i)
    local planted,err=turtle.placeDown()
    if not planted then print('Replant failed: '..tostring(err)) end
    return true
   end
  end
  print('Missing seeds: '..c[2])
 end
 return true
end
local function unload()
 turtle.turnRight(); turtle.turnRight()
 local ok,d=turtle.inspect()
 if ok and (d.name=='minecraft:chest' or d.name=='minecraft:trapped_chest') then
  for i=1,16 do
   local item=turtle.getItemDetail(i)
   if item and item.name~='minecraft:coal' and item.name~='minecraft:charcoal' then
    turtle.select(i); turtle.drop()
   end
  end
 else print('Put output chest behind starting position at turtle height') end
 turtle.turnRight(); turtle.turnRight()
end
print('Farmer v4: crop boundaries, backtracking, obstacle avoidance')
while true do
 local visited={['0,0']=true}
 local count=0
 local function explore(x,z,dir,depth)
  count=count+1
  harvest()
  local dx={0,1,0,-1}; local dz={-1,0,1,0}
  for turn=1,4 do
   local nx,nz=x+dx[dir+1],z+dz[dir+1]
   local key=nx..','..nz
   if depth<128 and count<1024 and not visited[key] then
    visited[key]=true
    if not turtle.detect() and move(turtle.forward) then
     local ok,d=turtle.inspectDown()
     if ok and isCrop(d) then
      explore(nx,nz,dir,depth+1)
     else print('Farm edge: back and turn') end
     local back,why=move(turtle.back)
     if not back then error('Return blocked; leave turtle here: '..tostring(why)) end
    end
   end
   turtle.turnRight(); dir=(dir+1)%4
  end
 end
 explore(0,0,0,0)
 unload()
 print('Round complete: '..count..' crop cells. Waiting 30s')
 sleep(30)
end
