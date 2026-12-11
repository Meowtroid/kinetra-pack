-- ============================================================
--  startup.lua  –  Create Factory Control
--  DirectGPU and Tom's GPU; non-blocking startup
-- ============================================================

local CONFIG = {
    resolution         = 48,
    refresh_rate       = 1.2,
    auto_store_interval = 5 * 60,
    max_item_lines     = 22,
    gpu_name           = "", -- optional explicit GPU name, e.g. directgpu_0
    directgpu_monitor  = "", -- optional exact monitor peripheral name
    startup_store_budget = 20,
    item_silo_names     = {}, -- exact names only needed if auto-detection misses a silo
    xp_barrel_names     = {}, -- blank: all connected normal Minecraft barrels
    inbound_names       = {}, -- blank: connected chests and Shulker Boxes
    process_buffer_name = "", -- blank: first item silo; otherwise first inbound chest
    supra_interval     = 5,
    recipe_timeout     = 2.5, -- seconds for each read-only peripheral lookup
    recipe_scan_budget = 20,  -- maximum time per background sweep
    recipe_detail_limit = 32, -- never inspect the whole pack recipe-by-recipe
    recipe_page_limit  = 64,
    supra_batch        = 32, -- 1-32
    supra_core_name    = "", -- leave blank to detect exactly one core
    supra_vault_names  = {}, -- optionally supply exact storage peripheral names
}

-- ===================== GPU BACKENDS =====================
-- DirectGPU needs a display id plus RGB components. Tom's GPU does not.
local gpu, gpuName
local screenW, screenH = 360, 216
local nextGpuTry = 0

local function rgb(c)
    return math.floor(c / 65536) % 256, math.floor(c / 256) % 256, c % 256
end

local function bindGPU()
    local names = peripheral.getNames()
    local configured = CONFIG.gpu_name
    if configured ~= "" then names = {configured} end
    for _, name in ipairs(names) do
        local p = peripheral.wrap(name)
        if p and p.autoDetectAndCreateDisplay and p.fillRect and p.drawText and p.updateDisplay then
            -- Let DirectGPU derive the framebuffer from the actual monitor geometry.
            local monitor = CONFIG.directgpu_monitor
            local args = monitor ~= "" and {monitor} or {}
            local scale = 1
            if type(p.autoDetectMonitorInfo)=="function" then
                local success, geometry = pcall(p.autoDetectMonitorInfo, table.unpack(args))
                if success and type(geometry)=="table" and type(geometry.height)=="number"
                    and type(geometry.width)=="number" and geometry.height>0 and geometry.width>0 then
                    scale=math.max(0.1,math.min(1,216/(164*geometry.height),960/(164*geometry.width)))
                end
            end
            args[#args+1]=scale
            local ok, display=pcall(p.autoDetectAndCreateDisplay,table.unpack(args))
            local sized, info=pcall(p.getDisplayInfo,display)
            if ok and type(display)=="number" and sized and type(info)=="table"
                and type(info.pixelWidth)=="number" and type(info.pixelHeight)=="number"
                and info.pixelWidth>0 and info.pixelHeight>0 then
                -- Retire only the old factory's fixed-size overlay on this same monitor.
                if type(p.listDisplays)=="function" and type(p.removeDisplay)=="function"
                    and info.x~=nil and info.y~=nil and info.z~=nil and info.facing~=nil then
                    local listed, ids=pcall(p.listDisplays)
                    if listed and type(ids)=="table" then
                        for _,id in pairs(ids) do
                            if id~=display then
                                local found, old=pcall(p.getDisplayInfo,id)
                                if found and type(old)=="table" and old.x==info.x and old.y==info.y
                                    and old.z==info.z and old.facing==info.facing and old.width==info.width
                                    and old.height==info.height and old.pixelWidth==360 and old.pixelHeight==216 then
                                    pcall(p.removeDisplay,id)
                                end
                            end
                        end
                    end
                end
                gpuName = name
                gpu = {
                    getSize = function() return info.pixelWidth,info.pixelHeight end,
                    fill = function(color) return p.clear(display,rgb(color)) end,
                    filledRectangle = function(x,y,w,h,color)
                        return p.fillRect(display,x,y,w,h,rgb(color))
                    end,
                    drawText = function(x,y,txt,color)
                        local r,g,b = rgb(color)
                        return p.drawText(display,txt,x,y,r,g,b,"Monospaced",8,"normal")
                    end,
                    sync = function() return p.updateDisplay(display) end
                }
                return true
            end
        end
    end
    for _, name in ipairs(names) do
        local p = peripheral.wrap(name)
        if p and p.getSize and p.filledRectangle and p.drawText and p.sync and not p.fillRect then
            if p.refreshSize then pcall(p.refreshSize) end
            if p.setSize then pcall(p.setSize,CONFIG.resolution) end
            local ok, w, h = pcall(p.getSize)
            if ok and type(w)=="number" and type(h)=="number" and w>0 and h>0 then
                gpu, gpuName = p, name
                screenW, screenH = w,h
                return true
            end
        end
    end
    return false
end

local function display()
    if gpu and peripheral.isPresent(gpuName) then return true end
    gpu, gpuName = nil,nil
    if os.clock() < nextGpuTry then return false end
    nextGpuTry = os.clock() + 5
    return bindGPU()
end

local function fill(c)
    if not gpu then return end
    if gpu.fill then gpu.fill(c or 0x0B0B14)
    else gpu.filledRectangle(0,0,screenW,screenH,c or 0x0B0B14) end
end
local function rect(x,y,w,h,c)
    if gpu and w>0 and h>0 then
        gpu.filledRectangle(math.floor(x),math.floor(y),math.floor(w),math.floor(h),c)
    end
end
local function text(x,y,str,c)
    if gpu and y<screenH and x<screenW then
        gpu.drawText(math.max(0,math.floor(x)),math.max(0,math.floor(y)),tostring(str),c or 0xFFFFFF)
    end
end
local function sync() if gpu then gpu.sync() end end

-- Colors
local BG, PANEL, PANEL2, ACCENT, GREEN, RED, YELLOW, WHITE, GRAY, DARK =
    0x0B0B14, 0x14141F, 0x1C1C2A, 0x3B82F6, 0x22C55E, 0xEF4444, 0xEAB308, 0xF1F5F9, 0x94A3B8, 0x1E293B

-- ===================== INVENTORIES =====================
local function isIgnored(id)
    return id == "create:experience_nugget" or
        (type(id) == "string" and id:match(":experience_nugget$") ~= nil)
end

local function isSupraCore(name)
    return peripheral.hasType(name, "ccuc_supra_core")
end

local function isInventory(p)
    return p and (type(p.list) == "function" or type(p.pushItems) == "function")
end

local function getAllInventories()
    local invs = {}
    for _, name in ipairs(peripheral.getNames()) do
        local p = peripheral.wrap(name)
        if isInventory(p) and not isSupraCore(name) then table.insert(invs, {name = name, peri = p}) end
    end
    return invs
end

local function isSmartVault(name)
    local lower = name:lower()
    return (lower:find("smart") and lower:find("vault")) or lower:find("smart_vault") or lower:find("smartvault")
end

local function getSmartVaults()
    local vaults = {}
    for _, name in ipairs(peripheral.getNames()) do
        if isSmartVault(name) then
            local p = peripheral.wrap(name)
            if isInventory(p) and not isSupraCore(name) then table.insert(vaults, {name = name, peri = p}) end
        end
    end
    return vaults
end

local function collectItems(invs)
    local totals = {}
    for _, inv in ipairs(invs) do
        local ok, list = pcall(function()
            if type(inv.peri.list) == "function" then return inv.peri.list() end
        end)
        if ok and type(list) == "table" then
            for slot, item in pairs(list) do
                if item and item.name then
                    local key = item.name
                    if not totals[key] then
                        local display = item.name
                        pcall(function()
                            local d = inv.peri.getItemDetail(slot)
                            if d and d.displayName then display = d.displayName end
                        end)
                        totals[key] = {count = 0, display = display, name = item.name}
                    end
                    totals[key].count = totals[key].count + (item.count or 0)
                end
            end
        end
    end
    local sorted = {}
    for _, v in pairs(totals) do table.insert(sorted, v) end
    table.sort(sorted, function(a,b) return a.count > b.count end)
    return sorted
end

-- ===================== STRESS + BRASS =====================
local stressometer = peripheral.find("Create_Stressometer")
local brassDepot = nil
for _, name in ipairs(peripheral.getNames()) do
    local lower = name:lower()
    if lower:find("brass") or (lower:find("depot") and (lower:find("petrol") or lower:find("parts"))) then
        brassDepot = peripheral.wrap(name)
        break
    end
end

local function requestItem(itemName, amount, sources, target)
    if not target then return false, "no target" end
    if (isIgnored(itemName) or itemName=="create:experience_block") or isSupraCore(peripheral.getName(target)) then return false, "ignored item or target" end
    local remaining, movedTotal = amount, 0
    for _, inv in ipairs(sources) do
        if remaining <= 0 then break end
        local ok, list = pcall(function()
            if type(inv.peri.list) == "function" then return inv.peri.list() end
        end)
        if ok and list then
            for slot, item in pairs(list) do
                if item and item.name == itemName and remaining > 0 then
                    local toMove = math.min(item.count or 0, remaining)
                    if toMove > 0 then
                        local success, moved = pcall(function()
                            return inv.peri.pushItems(peripheral.getName(target), slot, toMove)
                        end)
                        if success and type(moved) == "number" and moved > 0 then
                            remaining = remaining - moved
                            movedTotal = movedTotal + moved
                        end
                    end
                end
            end
        end
    end
    return movedTotal > 0, movedTotal
end

-- ================ STORAGE ROUTING AND SUPRA CORE ================
local supraMessage, lastStoreMessage = "Core: waiting", "Storage: waiting"
local supraJob
local probe -- read-only time-boxed call; defined below
local pinBlockedUntil={}
local cursor = 1
local XP_NUGGET, XP_BLOCK = "create:experience_nugget", "create:experience_block"
local DEBRIS,SCRAP,GOLD,GOLD_BLOCK,NETHERITE =
    "minecraft:ancient_debris","minecraft:netherite_scrap","minecraft:gold_ingot",
    "minecraft:gold_block","minecraft:netherite_ingot"

local function readSlots(p)
    if not p or type(p.list)~="function" then return nil end
    local ok, slots = pcall(p.list)
    if ok and type(slots)=="table" then return slots end
end
local function namedSet(list)
    local result={}
    for _, name in ipairs(list) do result[name]=true end
    return result
end
local function isBarrel(name)
    local key = name:lower()
    return peripheral.hasType(name,"minecraft:barrel") or key:match("^minecraft:barrel_%d+$")~=nil
        or key:match("^barrel_%d+$")~=nil
end
local function getStorage()
    local selectors = {
        vault=namedSet(CONFIG.supra_vault_names), silo=namedSet(CONFIG.item_silo_names),
        barrel=namedSet(CONFIG.xp_barrel_names), inbound=namedSet(CONFIG.inbound_names)
    }
    local vaults, silos, barrels, ordinary, byName, buffer = {}, {}, {}, {}, {}, nil
    for _, entry in ipairs(getAllInventories()) do
        local n,p=entry.name,entry.peri
        local t=type(peripheral.getType(n))=="string" and peripheral.getType(n):lower() or ""
        local k=n:lower()
        if p.list and p.pushItems and p.pullItems then
            local normalBarrel=isBarrel(n)
            local targetBarrel=normalBarrel and (#CONFIG.xp_barrel_names==0 or selectors.barrel[n])
            local vault=selectors.vault[n] or (#CONFIG.supra_vault_names==0 and (isSmartVault(n) or isSmartVault(t)))
            local silo=selectors.silo[n] or (#CONFIG.item_silo_names==0 and
                (k:find("silo",1,true) or t:find("silo",1,true)))
            local inbound=selectors.inbound[n] or (#CONFIG.inbound_names==0 and
                (k:find("chest",1,true) or t:find("chest",1,true) or k:find("shulker",1,true) or t:find("shulker",1,true)))
            if targetBarrel then barrels[#barrels+1]=entry
            elseif not normalBarrel then
                if vault then vaults[#vaults+1]=entry
                elseif silo then silos[#silos+1]=entry
                elseif inbound or CONFIG.process_buffer_name==n then ordinary[#ordinary+1]=entry end
            end
            if CONFIG.process_buffer_name==n and not normalBarrel and not vault then buffer=entry end
            byName[n]=entry
        end
    end
    local function sort(list) table.sort(list,function(a,b)return a.name<b.name end) end
    sort(vaults);sort(silos);sort(barrels);sort(ordinary)
    if CONFIG.process_buffer_name=="" then buffer=silos[1] or ordinary[1] end
    return vaults,silos,barrels,ordinary,byName,buffer
end
local function join(...)
    local out, seen = {},{}
    for _, list in ipairs({...}) do
        for _, v in ipairs(list) do
            if not seen[v.name] then seen[v.name]=true;out[#out+1]=v end
        end
    end
    return out
end
local function movedBy(fn,...)
    local ok,n=pcall(fn,...)
    return ok and type(n)=="number" and n>0 and n or 0
end
local function snapshot(list)
    local src={}
    for _, v in ipairs(list) do
        src[#src+1]={name=v.name,peri=v.peri,slots=readSlots(v.peri) or {}}
    end
    return src
end
local function amountIn(src,id)
    local n=0
    for _,v in ipairs(src) do
        for _, item in pairs(v.slots) do if item.name==id then n=n+item.count end end
    end
    return n
end
local function outputTargets(job,id)
    if id==XP_BLOCK then return job.barrels end
    if id==XP_NUGGET or isIgnored(id) then return {} end
    if job.result==id then return job.targets end
    -- Do not silently route unexpected output.
    return {}
end
local function pullCore(coreName, slot, count, targets)
    local left=count
    for _,v in ipairs(targets) do
        if left<=0 then break end
        left=left-movedBy(v.peri.pullItems,coreName,slot,left)
    end
    return left
end
local function finishSupra(core,name,lookup)
    if not supraJob or supraJob.name~=name then return false end
    local job=supraJob
    local list=readSlots(core)
    if not list then return false end
    for slot=12,29 do
        local item=list[slot]
        if item then
            local currentTargets={}
            for _,v in ipairs(outputTargets(job,item.name)) do
                if lookup[v.name] then currentTargets[#currentTargets+1]=lookup[v.name] end
            end
            if pullCore(name,slot,item.count,currentTargets)>0 then return false end
        end
    end
    for slot=1,11 do
        local item=list[slot]
        local remaining=item and item.count or 0
        if remaining>0 then
            for _,e in ipairs(job.inputs[slot] or {}) do
                local source=lookup[e.name]
                if source and item.name==e.id and remaining>0 then
                    local n=math.min(remaining,e.count)
                    local moved=movedBy(source.peri.pullItems,name,slot,n,e.slot)
                    if moved<n then moved=moved+movedBy(source.peri.pullItems,name,slot,n-moved) end
                    remaining=remaining-moved
                    e.count=e.count-moved
                end
            end
            if remaining>0 then return false end
        end
    end
    local fresh=readSlots(core)
    if not fresh or next(fresh) then return false end
    supraJob=nil
    return true
end
local function stage(src,id,amount,slot)
    local total=0
    supraJob.inputs[slot]={}
    for _,v in ipairs(src) do
        for from,item in pairs(v.slots) do
            if total>=amount then return total end
            if item.name==id and item.count>0 then
                local moved=movedBy(v.peri.pushItems,supraJob.name,from,math.min(amount-total,item.count),slot)
                if moved>0 then
                    item.count=item.count-moved
                    total=total+moved
                    local trail=supraJob.inputs[slot]
                    trail[#trail+1]={name=v.name,id=id,slot=from,count=moved}
                end
            end
        end
    end
    return total
end

local function craftBatch(c,src,id,grid,batch,result,targets,provisional)
    if batch<1 then return 0,true end
    supraJob={name=c.name,result=result,targets=targets,barrels=c.barrels,inputs={}}
    local okToRun=true
    for slot=1,9 do
        if grid[slot] and stage(src,grid[slot],batch,slot)~=batch then okToRun=false;break end
    end
    local n=0
    -- A pinned offline recipe is not authority over a live datapack.
    if okToRun and provisional and type(c.core.matches)=="function" then
        local matches=probe(c.core.matches)
        okToRun=type(matches)=="table" and type(matches.craft)=="table" and matches.craft.id==id
        if not okToRun then pinBlockedUntil[c.name..":"..id]=os.clock()+60 end
    end
    if okToRun then
        local ok,resultObject=pcall(c.core.craft,id,batch)
        if ok and type(resultObject)=="table" then n=resultObject.items or 0 end
    end
    return n,finishSupra(c.core,c.name,c.lookup)
end

local function smeltDebris(c,src,batch,buffer)
    if batch<1 then return 0,true end
    supraJob={name=c.name,result=SCRAP,targets={buffer},barrels=c.barrels,inputs={}}
    local count=0
    if stage(src,DEBRIS,batch,10)==batch then
        for _,id in ipairs({"minecraft:coal","minecraft:charcoal","minecraft:blaze_rod","minecraft:coal_block"}) do
            local available=amountIn(src,id)
            if available>0 and stage(src,id,math.min(available,math.max(1,math.ceil(batch/6))),11)>0 then break end
        end
        local ok,r=pcall(c.core.smelt,"minecraft:netherite_scrap",batch)
        if ok and type(r)=="table" then count=r.items or 0 end
    end
    return count,finishSupra(c.core,c.name,c.lookup)
end

local blockAliases={
    ["minecraft:wheat"]="minecraft:hay_block",
    ["minecraft:slime_ball"]="minecraft:slime_block",
    ["minecraft:brick"]="minecraft:bricks",
    ["minecraft:nether_brick"]="minecraft:nether_bricks",
    ["minecraft:melon_slice"]="minecraft:melon",
    ["minecraft:glowstone_dust"]="minecraft:glowstone",
    ["minecraft:snowball"]="minecraft:snow_block",
    ["minecraft:clay_ball"]="minecraft:clay"
}
local function isPackaging(input,output,tagMatch)
    if blockAliases[input]==output then return true end
    local ins,a=input:match("^([^:]+):(.+)$")
    local outs,b=output:match("^([^:]+):(.+)$")
    if not ins or not outs or (ins~=outs and not tagMatch) then return false end
    if a:find("_block$",1)==nil and (b==a.."_block" or b=="block_of_"..a or b=="block_"..a) then return true end
    local material=a:gsub("_ingot$",""):gsub("_gem$","")
    return material~=a and (b==material.."_block" or b=="block_of_"..material or b=="block_"..material)
        or a:match("_alloy$")~=nil and b==a:gsub("_alloy$","").."_block"
end
local function selectCore()
    if CONFIG.supra_core_name~="" then
        local name=CONFIG.supra_core_name
        if isSupraCore(name) then return peripheral.wrap(name),name end
        return nil,"configured core is offline"
    end
    local found={peripheral.find("ccuc_supra_core")}
    if #found~=1 then return nil,#found==0 and "no Supra Core on the modem network" or "configure one Supra Core" end
    return found[1],peripheral.getName(found[1])
end

-- Only deterministic 4/9-to-one recipes from the pinned Vanilla/Create pack.
-- The live Core checks the recipe against staged inputs before it can consume them.
local pins={
    {"minecraft:amethyst_shard","minecraft:amethyst_block","minecraft:amethyst_block",4},
    {"minecraft:bamboo","minecraft:bamboo_block","minecraft:bamboo_block",9},
    {"minecraft:bone_meal","minecraft:bone_block","minecraft:bone_block",9},
    {"minecraft:brick","minecraft:bricks","minecraft:bricks",4},
    {"minecraft:clay_ball","minecraft:clay","minecraft:clay",4},
    {"minecraft:coal","minecraft:coal_block","minecraft:coal_block",9},
    {"minecraft:copper_ingot","minecraft:copper_block","minecraft:copper_block",9},
    {"minecraft:diamond","minecraft:diamond_block","minecraft:diamond_block",9},
    {"minecraft:dried_kelp","minecraft:dried_kelp_block","minecraft:dried_kelp_block",9},
    {"minecraft:pointed_dripstone","minecraft:dripstone_block","minecraft:dripstone_block",4},
    {"minecraft:emerald","minecraft:emerald_block","minecraft:emerald_block",9},
    {"minecraft:glowstone_dust","minecraft:glowstone","minecraft:glowstone",4},
    {"minecraft:gold_ingot","minecraft:gold_block","minecraft:gold_block",9},
    {"minecraft:wheat","minecraft:hay_block","minecraft:hay_block",9},
    {"minecraft:honeycomb","minecraft:honeycomb_block","minecraft:honeycomb_block",4},
    {"minecraft:iron_ingot","minecraft:iron_block","minecraft:iron_block",9},
    {"minecraft:lapis_lazuli","minecraft:lapis_block","minecraft:lapis_block",9},
    {"minecraft:magma_cream","minecraft:magma_block","minecraft:magma_block",4},
    {"minecraft:melon_slice","minecraft:melon","minecraft:melon",9},
    {"minecraft:nether_brick","minecraft:nether_bricks","minecraft:nether_bricks",4},
    {"minecraft:nether_wart","minecraft:nether_wart_block","minecraft:nether_wart_block",9},
    {"minecraft:netherite_ingot","minecraft:netherite_block","minecraft:netherite_block",9},
    {"minecraft:quartz","minecraft:quartz_block","minecraft:quartz_block",4},
    {"minecraft:raw_copper","minecraft:raw_copper_block","minecraft:raw_copper_block",9},
    {"minecraft:raw_gold","minecraft:raw_gold_block","minecraft:raw_gold_block",9},
    {"minecraft:raw_iron","minecraft:raw_iron_block","minecraft:raw_iron_block",9},
    {"minecraft:redstone","minecraft:redstone_block","minecraft:redstone_block",9},
    {"minecraft:slime_ball","minecraft:slime_block","minecraft:slime_block",9},
    {"minecraft:snowball","minecraft:snow_block","minecraft:snow_block",4},
    {"create:brass_ingot","create:crafting/materials/brass_block_from_compacting","create:brass_block",9},
    {"create:cardboard","create:crafting/materials/cardboard_block","create:cardboard_block",4},
    {"create:andesite_alloy","create:crafting/materials/andesite_alloy_block","create:andesite_alloy_block",9},
    {"create:zinc_ingot","create:crafting/materials/zinc_block_from_compacting","create:zinc_block",9},
    {"create:raw_zinc","create:crafting/materials/raw_zinc_block","create:raw_zinc_block",9},
}
local function packRule(item,id,result,size,provisional)
    local grid=size==4 and {[1]=item,[2]=item,[4]=item,[5]=item} or
        {item,item,item,item,item,item,item,item,item}
    return {item=item,id=id,result=result,size=size,grid=grid,provisional=provisional}
end
local allowedPins, pinById = {},{}
for _,row in ipairs(pins) do
    local rule=packRule(row[1],row[2],row[3],row[4],true)
    allowedPins[row[1]],pinById[row[2]]=rule,rule
end
local pinnedSpecial={
    {id="create:crafting/materials/experience_block", result={name=XP_BLOCK,count=1},mode="craft", localOnly=true},
    {id="minecraft:netherite_scrap", result={name=SCRAP,count=1},mode="smelt", localOnly=true},
    {id="minecraft:netherite_ingot", result={name=NETHERITE,count=1},mode="craft", localOnly=true},
}
local function fallbackRows(query,offset)
    local rows={}
    for _,rule in pairs(allowedPins) do
        if rule.id:find(query,1,true) or rule.result:find(query,1,true) or rule.item:find(query,1,true) then
            rows[#rows+1]={id=rule.id,mode="craft",result={name=rule.result,count=1},localOnly=true}
        end
    end
    for _,row in ipairs(pinnedSpecial) do
        if row.id:find(query,1,true) or row.result.name:find(query,1,true) then rows[#rows+1]=row end
    end
    table.sort(rows,function(a,b)return a.id<b.id end)
    local count=#rows
    local page={}
    for i=offset+1,math.min(offset+64,count) do page[#page+1]=rows[i] end
    return {rows=page,total=count,nextOffset=offset+64<count and offset+64 or -1},nil,"local"
end

-- Peripheral calls yield on real CC main-thread methods. Time-box read-only calls
-- in a separate coroutine; never cancel or retry an inventory mutation this way.
probe=function(fn,...)
    if type(fn)~="function" then return nil,"method unavailable" end
    local args=table.pack(...)
    local finished,ok,value=false,nil,nil
    parallel.waitForAny(function()
        ok,value=pcall(fn,table.unpack(args,1,args.n))
        finished=true
    end,function() sleep(CONFIG.recipe_timeout) end)
    if not finished then return nil,"API timed out" end
    if not ok then return nil,tostring(value) end
    return value
end
local function readPage(core,query,offset,kind,provider)
    local page,err
    if provider=="catalog" then page,err=probe(core.recipeCatalog,query,offset,kind)
    else page,err=probe(core.recipes,kind=="blocks" and "block" or query,offset) end
    if not page then return nil,err end
    if type(page)~="table" or type(page.rows)~="table" or type(page.nextOffset)~="number"
        or (page.nextOffset~=-1 and (page.nextOffset<=offset or page.nextOffset%1~=0)) then
        return nil,"invalid recipe page at offset "..offset
    end
    local valid={}
    for _,row in ipairs(page.rows) do
        if type(row)~="table" or type(row.id)~="string" or type(row.mode)~="string" then
            return nil,"invalid recipe row at offset "..offset
        end
        valid[#valid+1]=row
    end
    page.rows=valid
    return page
end
local function recipePage(core,query,offset,kind,stay)
    query=query:lower()
    local err1,err2
    if not stay or stay=="catalog" then
        local page
        page,err1=readPage(core,query,offset,kind,"catalog")
        if page then return page,nil,"catalog" end
    end
    if not stay or stay=="legacy" then
        local page
        page,err2=readPage(core,query,offset,kind,"legacy")
        if page then return page,nil,"legacy" end
    end
    if not stay or stay=="local" then return fallbackRows(query,offset) end
    return nil,err1 or err2 or "recipe source unavailable"
end

local function isID(id)
    return type(id)=="string" and id:match("^[a-z0-9_.-]+:[a-z0-9_./-]+$")~=nil
end
local function outputNames(input)
    local path=input:match("^[^:]+:(.+)$")
    if not path then return {} end
    local names={}
    local function alias(p)
        if p~=path or not p:match("_block$") then
            names[p.."_block"]=true;names["block_of_"..p]=true;names["block_"..p]=true
        end
    end
    alias(path)
    alias((path:gsub("_ingot$",""):gsub("_gem$",""):gsub("_alloy$","")))
    local special=blockAliases[input]
    if special then names[special:match(":(.+)$")]=true end
    local pin=allowedPins[input]
    if pin then names[pin.result:match(":(.+)$")]=true end
    return names
end

local recipeRequest, liveRules, nonCompactable = nil,{},{}
local recipeStage, recipeDetail = "Fallback ready", "Local Vanilla/Create recipes available"
local function rememberStock(name,src,eligible)
    local ids={}
    if eligible then
        for _,inv in ipairs(src) do
            for _,item in pairs(inv.slots) do
                local id=item.name
                if isID(id) and id~="minecraft:honey_bottle" and not allowedPins[id] and not isIgnored(id)
                    and id~=XP_BLOCK and id~=DEBRIS and id~=SCRAP and id~=NETHERITE then ids[id]=true end
            end
        end
    end
    local ordered={}
    for id in pairs(ids) do ordered[#ordered+1]=id end
    table.sort(ordered)
    local key=name..":"..table.concat(ordered,",")
    if not recipeRequest or recipeRequest.key~=key then
        if not recipeRequest or recipeRequest.name~=name then liveRules,nonCompactable={},{} end
        -- Preserve positive rules only for the same Core until the next scan;
        -- never reuse a negative result for a changed inventory set.
        nonCompactable={}
        recipeRequest={name=name,key=key,ids=ordered}
    end
end
local function decodeRule(detail,id,item)
    if type(detail)~="table" or detail.mode~="craft" or type(detail.result)~="table"
        or detail.result.count~=1 or not isID(detail.result.name) or detail.result.name==XP_BLOCK
        or type(detail.ingredients)~="table" or detail.ingredientsUnavailable or detail.ingredientsTruncated then return end
    local size=#detail.ingredients
    if (size~=4 and size~=9) or (detail.width and (detail.width~=detail.height or detail.width*detail.height~=size)) then return end
    if not isPackaging(item,detail.result.name,#(detail.ingredients[1] or {})>1) then return end
    for _,group in ipairs(detail.ingredients) do
        local found=false
        if type(group)=="table" then
            for _,option in ipairs(group) do if option.name==item then found=true;break end end
        end
        if not found then return end
    end
    return packRule(item,id,detail.result.name,size,false)
end
local function scanRecipes(core,req)
    local candidateByName, unknown, results, unresolved, checked = {},{},{},{},{}
    for _,item in ipairs(req.ids) do
        unknown[item]=true
        for output in pairs(outputNames(item)) do
            local bucket=candidateByName[output] or {};candidateByName[output]=bucket
            bucket[#bucket+1]=item
        end
    end
    local deadline=os.clock()+CONFIG.recipe_scan_budget
    local calls=0
    local function inspect(id,items)
        if not isID(id) then return end
        local value=checked[id]
        if value==nil then
            if calls>=CONFIG.recipe_detail_limit or os.clock()>deadline then
                for _,item in ipairs(items) do unresolved[item]=true end
                return
            end
            calls=calls+1
            local result,err=probe(core.recipe,id)
            value=result or false;checked[id]=value
            if not result and err and err:find("timed out",1,true) then
                for _,item in ipairs(items) do unresolved[item]=true end
            end
        end
        for _,item in ipairs(items) do
            if unknown[item] and not results[item] then
                local rule=decodeRule(value,id,item)
                if rule then results[item]=rule
                elseif type(value)~="table" or value.ingredientsTruncated or value.ingredientsUnavailable
                    or value.resultUnavailable then unresolved[item]=true end
            end
        end
        if recipeRequest==req then
            for item,rule in pairs(results) do liveRules[item]=rule end
        end
    end

    local provider=type(core.recipeCatalog)=="function" and "catalog" or "legacy"
    local offset,revision,pages,complete=0,nil,0,false
    while recipeRequest==req and os.clock()<=deadline and pages<CONFIG.recipe_page_limit do
        local page,err=readPage(core,"",offset,"blocks",provider)
        if not page then
            recipeDetail=tostring(err)
            if provider=="catalog" and type(core.recipes)=="function" then
                provider="legacy";offset,revision,pages=0,nil,0
            else break end
        else
            if revision and page.revision~=revision then recipeDetail="recipe revision changed";break end
            revision=page.revision
            pages=pages+1
            recipeStage=provider.." p"..pages
            for _,row in ipairs(page.rows) do
                if row.mode=="craft" then
                    local name=type(row.result)=="table" and row.result.name or nil
                    local path=(type(name)=="string" and name or row.id):match("([^:/]+)$")
                    local candidates=candidateByName[path]
                    if candidates then inspect(row.id,candidates) end
                end
            end
            if page.nextOffset<0 then complete=true;break end
            offset=page.nextOffset
            sleep(0) -- Leave time for the factory, monitor and modem.
        end
    end

    -- Direct lookup is independent of page enumeration. When the page APIs are
    -- unavailable, try likely stable recipe IDs for the inputs actually in stock.
    if not complete or provider=="legacy" then
        local candidates={}
        for output,items in pairs(candidateByName) do candidates[#candidates+1]={output,items} end
        table.sort(candidates,function(a,b)return a[1]<b[1] end)
        for _,entry in ipairs(candidates) do
            if os.clock()>deadline or recipeRequest~=req or calls>=CONFIG.recipe_detail_limit then break end
            local output,items=entry[1],entry[2]
            for _,item in ipairs(items) do
                if not results[item] then
                    local namespace=item:match("^([^:]+):")
                    inspect(namespace..":"..output,{item})
                    if not results[item] and namespace~="minecraft" then
                        inspect(namespace..":crafting/materials/"..output,{item})
                        if not results[item] then inspect(namespace..":crafting/materials/"..output.."_from_compacting",{item}) end
                    end
                end
            end
            sleep(0)
        end
    end
    if recipeRequest~=req then return end
    liveRules=results
    nonCompactable={}
    if complete and provider=="catalog" then
        for item in pairs(unknown) do
            if not results[item] and not unresolved[item] then nonCompactable[item]=true end
        end
        recipeStage,recipeDetail="Catalog ready",pages.." pages; "..calls.." relevant detail lookups"
    else
        recipeStage="Safe fallback"
        if recipeDetail=="" then recipeDetail="catalog unavailable or scan budget reached" end
    end
    return complete and provider=="catalog"
end

local function recipeWorker()
    local last, nextTry=nil,0
    while true do
        local req=recipeRequest
        if req and #req.ids>0 and (req~=last or os.clock()>=nextTry) then
            local core,name=selectCore()
            if core and name==req.name then
                recipeDetail=""
                local ok,complete=pcall(scanRecipes,core,req)
                if not ok and recipeRequest==req then
                    recipeStage,recipeDetail="Safe fallback",tostring(complete)
                end
                last,nextTry=req,os.clock()+((ok and complete) and 180 or 35)
            end
        elseif req and #req.ids==0 then
            recipeStage,recipeDetail="Fallback ready","All relevant stocked materials use local recipes"
        end
        sleep(1)
    end
end

local function activeRecipes()
    local rules={}
    for _,rule in pairs(allowedPins) do rules[#rules+1]=rule end
    for _,rule in pairs(liveRules) do rules[#rules+1]=rule end
    table.sort(rules,function(a,b)return a.item<b.item end)
    return rules
end

local function sortStorage(sources, targets, accepts, budget)
    if #targets==0 then return 0 end
    local movedTotal,attempts=0,0
    for _,v in ipairs(sources) do
        for slot,item in pairs(readSlots(v.peri) or {}) do
            if accepts(item.name) and item.count>0 then
                local remaining=item.count
                for _,dest in ipairs(targets) do
                    if remaining<=0 then break end
                    if dest.name~=v.name then
                        local n=movedBy(v.peri.pushItems,dest.name,slot,remaining)
                        movedTotal,remaining=movedTotal+n,remaining-n
                        attempts=attempts+1
                        if attempts>=budget then
                            return movedTotal
                        end
                    end
                end
            end
        end
    end
    return movedTotal
end

local function runSupraCore()
    local vaults,silos,barrels,ordinary,lookup,buffer=getStorage()
    local sources=join(vaults,silos,ordinary)
    -- Only already-formed XP blocks go into barrels; loose nuggets are never routed there.
    sortStorage(sources,barrels,function(id)return id==XP_BLOCK end,CONFIG.startup_store_budget)
    if #vaults==0 and #barrels==0 then supraMessage="Core: no output storage";return end
    local core,name=selectCore()
    if not core then supraMessage="Core: "..name;return end
    if supraJob and (supraJob.name~=name or not finishSupra(core,name,lookup)) then
        supraMessage="Core: output blocked; clear space in storage";return
    end
    local current=readSlots(core)
    if not current or next(current) then supraMessage="Core: empty all slots first";return end
    local c={core=core,name=name,barrels=barrels,lookup=lookup}
    local src=snapshot(sources)
    rememberStock(name,src,#vaults>0)
    local blocks,xpBlocks=0,0
    local ready=true
    if #barrels>0 then
        local xp=join(src,snapshot(barrels))
        local grid={XP_NUGGET,XP_NUGGET,XP_NUGGET,XP_NUGGET,XP_NUGGET,XP_NUGGET,XP_NUGGET,XP_NUGGET,XP_NUGGET}
        xpBlocks,ready=craftBatch(c,xp,"create:crafting/materials/experience_block",grid,
            math.min(CONFIG.supra_batch,math.floor(amountIn(xp,XP_NUGGET)/9)),XP_BLOCK,barrels)
        if not ready then supraMessage="Core: XP barrel full or unavailable";return end
    end
    if buffer and #vaults>0 then
        local debris=math.min(CONFIG.supra_batch,amountIn(src,DEBRIS))
        local _
        _,ready=smeltDebris(c,src,debris,buffer)
        if not ready then supraMessage="Core: processing buffer full";return end
        if debris>0 then src=snapshot(sources) end
        local n=math.min(CONFIG.supra_batch,math.floor(amountIn(src,SCRAP)/4))
        local gold=amountIn(src,GOLD)
        if n*4>gold then
            local unpack=math.min(7,amountIn(src,GOLD_BLOCK),math.ceil((n*4-gold)/9))
            if unpack>0 then
                _,ready=craftBatch(c,src,"minecraft:gold_ingot_from_gold_block",{GOLD_BLOCK},unpack,GOLD,{buffer})
                if not ready then supraMessage="Core: processing buffer full";return end
                src=snapshot(sources);gold=amountIn(src,GOLD)
            end
        end
        local netherite=math.min(n,math.floor(gold/4))
        if netherite>0 then
            local grid={SCRAP,SCRAP,SCRAP,SCRAP,GOLD,GOLD,GOLD,GOLD}
            _,ready=craftBatch(c,src,"minecraft:netherite_ingot",grid,netherite,NETHERITE,{buffer})
            if not ready then supraMessage="Core: processing buffer full";return end
            src=snapshot(sources)
        end
    end
    local recipes=activeRecipes()
    if #vaults>0 and #recipes>0 then
        local done=0
        for i=1,#recipes do
            if cursor>#recipes then cursor=1 end
            local r=recipes[cursor];cursor=cursor+1
            local total=amountIn(src,r.item)
            if r.item==GOLD then total=total-math.floor((amountIn(src,SCRAP)+amountIn(src,DEBRIS))/4)*4 end
            local n=math.min(CONFIG.supra_batch,math.floor(total/r.size))
            local paused=r.provisional and (pinBlockedUntil[name..":"..r.id] or 0)>os.clock()
            if n>0 and not paused then
                local made
                made,ready=craftBatch(c,src,r.id,r.grid,n,r.result,vaults,r.provisional)
                if not ready then supraMessage="Core: Smart Vault full or unavailable";return end
                blocks=blocks+made;done=done+1
                if done>=8 then break end
            end
        end
    end
    -- Inbound stock without a compression recipe is stored as-is.
    -- Compactable leftovers and the full netherite chain never enter Smart Vaults as loose output.
    local ordinaryCount=sortStorage(join(silos,ordinary),vaults,function(id)
        return id and nonCompactable[id]==true and id~=XP_BLOCK and not isIgnored(id)
            and id~=DEBRIS and id~=SCRAP and id~=NETHERITE
    end,CONFIG.startup_store_budget)
    if ordinaryCount>0 then lastStoreMessage="Stored "..ordinaryCount.." ordinary items" end
    if blocks+xpBlocks>0 then supraMessage=("Core: %d blocks, %d XP blocks"):format(blocks,xpBlocks)
    elseif #barrels==0 and amountIn(src,XP_NUGGET)>0 then supraMessage="Core: connect a normal XP barrel"
    elseif not buffer and (amountIn(src,DEBRIS)>0 or amountIn(src,SCRAP)>0) then supraMessage="Core: connect a processing chest or silo"
    else supraMessage="Core: ready | "..recipeStage end
end

-- ===================== THREADS =====================
local message, messageTimer = "", 0

-- Read-only recipe tools: no inventory changes.
local browser, previous = nil, {}
local function openRecipes(query,offset,subpage)
    local core,why=selectCore()
    if not core then print(why);return false end
    local preferred=offset>0 and browser and browser.provider or nil
    local page,err,provider=recipePage(core,query,offset,"all",preferred)
    if not page then
        print("Recipe source stopped responding; returning to page one.")
        offset,subpage,previous=0,1,{}
        page,err,provider=recipePage(core,query,0,"all")
    end
    if not page then print("Recipe API: "..tostring(err));return false end
    browser={query=query,offset=offset,page=page,subpage=subpage or 1,provider=provider}
    print("Recipes ["..provider.."]: "..tostring(page.total or "legacy catalog").." | next / prev / inventory")
    for i=1,math.min(#page.rows,8) do print(page.rows[i].id) end
    return true
end
local function showRecipe(id)
    local core,why=selectCore()
    if not core then print(why);return end
    local r,err=probe(core.recipe,id)
    if type(r)~="table" then
        local pin=pinById[id]
        if pin then
            print(id.." [local fallback]")
            print(pin.size.."x "..pin.item.." -> 1x "..pin.result)
            return
        end
        for _,entry in ipairs(pinnedSpecial) do
            if entry.id==id then
                print(id.." [local fallback] -> "..entry.result.name)
                return
            end
        end
        print("Recipe API: "..tostring(err));return
    end
    print(r.id.." ["..r.mode.."]")
    for i,group in ipairs(r.ingredients or {}) do
        local alternatives={}
        for _,option in ipairs(group) do alternatives[#alternatives+1]=option.name end
        if #alternatives>0 then print(i..": "..table.concat(alternatives," or ")) end
    end
    if r.ingredientsTruncated then print("Some alternatives were truncated by the server.") end
    print(r.result and ("Output: "..r.result.count.."x "..r.result.name) or "No fixed output")
end

local function inputThread()
    while true do
        write("> Item request or recipes [search]: ")
        local line = read()
        if line and #line > 0 then
            local name, amt = line:match("^(%S+)%s+(%d+)$")
            local query=line:match("^recipes%s+(.+)$")
            local id=line:match("^recipe%s+(%S+)$")
            if line=="recipes" or query then
                if openRecipes(query or "",0) then previous={} end
            elseif line=="recipe-status" then
                print(recipeStage..": "..recipeDetail)
                print("Local fallback: "..#pins.." recipes. Unknown inputs wait safely.")
            elseif line=="inventory" then browser,previous=nil,{}
            elseif line=="next" and browser then
                local old=browser
                local limit=old.visibleRows or 1
                if old.subpage+limit<=#old.page.rows then old.subpage=old.subpage+limit
                elseif old.page.nextOffset>=0 and openRecipes(old.query,old.page.nextOffset) then
                    if browser.provider==old.provider then
                        previous[#previous+1]={offset=old.offset,subpage=old.subpage}
                    end
                end
            elseif line=="prev" and browser then
                local old=browser
                if old.subpage>1 then old.subpage=math.max(1,old.subpage-(old.visibleRows or 1))
                elseif #previous>0 then
                    local back=previous[#previous]
                    if openRecipes(old.query,back.offset,back.subpage) then previous[#previous]=nil end
                end
            elseif id then showRecipe(id)
            elseif name and amt then
                local ok, moved = requestItem(name, tonumber(amt), getAllInventories(), brassDepot)
                message = ok and ("OK " .. moved .. "x " .. name) or "FAIL"
                messageTimer = 5
            else
                message = "Syntax: minecraft:iron_ingot 64"
                messageTimer = 4
            end
        end
    end
end

local function autoStoreThread()
    sleep(1)
    while true do
        local ok, err=pcall(runSupraCore)
        if not ok then
            supraMessage="Core: transfer error"
            print("Supra Core: "..tostring(err))
        end
        sleep(CONFIG.supra_interval)
    end
end

local frameStarted = false
local function drawFrame()
    if not display() then return end
    local w,h = gpu.getSize()
    if type(w)=="number" and type(h)=="number" and w>0 and h>0 then screenW,screenH=w,h end
    if not frameStarted then
        fill(0x0B0B14)
        text(12,12,"CREATE FACTORY - STARTING",0xFFFFFF)
        sync()
        frameStarted=true
        return
    end
        local sources = getAllInventories()
        local items = collectItems(sources)
        local vaults = getSmartVaults()

        local stress, capacity = 0, 0
        if stressometer then
            pcall(function()
                stress = stressometer.getStress() or 0
                capacity = stressometer.getStressCapacity() or 0
            end)
        end
        local percent = capacity > 0 and (stress / capacity * 100) or 0

        fill(BG)

        -- Use every pixel on the monitor; keep spacing inside the panels.
        local m = 0
        local cw = screenW

        -- Header
        rect(m, m, cw, 16, PANEL)
        text(m + 8, m + 4, "CREATE FACTORY", ACCENT)
        text(m + cw - 50, m + 4, "GPU", GRAY)

        -- Stress
        local sy = m + 22
        rect(m, sy, cw, 29, PANEL)
        text(m + 8, sy + 3, "STRESS", GRAY)

        local barX, barY, barW, barH = m + 8, sy + 13, cw - 16, 5
        rect(barX, barY, barW, barH, DARK)
        local fillW = math.floor(barW * math.min(percent / 100, 1))
        local barCol = percent > 90 and RED or (percent > 70 and YELLOW or GREEN)
        if fillW > 0 then rect(barX, barY, fillW, barH, barCol) end
        text(m + 8, sy + 19, string.format("%.0f / %.0f SU  %.0f%%", stress, capacity, percent), WHITE)

        -- Inventory
        local iy = sy + 32
        local ih = math.max(0,screenH - iy - 28)
        rect(m, iy, cw, ih, PANEL)
        local title="INVENTORY  "..#items.." types  |  "..#sources.." sources"
        if browser then
            title="RECIPES ["..browser.provider.."] "..tostring(browser.page.total or "").." | "..browser.query
        end
        text(m + 8, iy + 3, title:sub(1,math.floor(cw/5)), GRAY)

        local lineH = 9
        local startY = iy + 14
        local maxL = math.max(0,math.floor((ih - 14) / lineH))
        if browser then
            browser.visibleRows=math.max(1,maxL)
            for i=0,maxL-1 do
                local row=browser.page.rows[browser.subpage+i]
                if not row then break end
                local y=startY+i*lineH
                if i%2==1 then rect(0,y-1,cw,lineH,PANEL2) end
                local label="["..row.mode.."] "..row.id
                text(8,y,label:sub(1,math.max(1,math.floor((cw-16)/5))),WHITE)
            end
        elseif #items == 0 then
            text(m + 10, startY, "No items found", GRAY)
        else
            for i = 1, math.min(#items, maxL) do
                local it = items[i]
                local rowY = startY + (i-1)*lineH
                if i % 2 == 0 then rect(m+4, rowY-1, cw-8, lineH, PANEL2) end
                text(m + 8, rowY, string.format("%6d", it.count), GREEN)
                local nameStr = it.display
                local available=math.max(1,math.floor((cw-58)/5))
                if #nameStr>available then nameStr=nameStr:sub(1,math.max(0,available-3)).."..." end
                text(m + 50, rowY, nameStr, WHITE)
            end
        end

        -- Status
        local sty = screenH - 28
        rect(m, sty, cw, 28, PANEL)
        if browser then
            local first=browser.offset+browser.subpage
            if #browser.page.rows==0 then first=0 end
            local last=browser.offset+math.min(#browser.page.rows,browser.subpage+browser.visibleRows-1)
            text(8,sty+3,first.."-"..last.."  |  next / prev / inventory",ACCENT)
        elseif messageTimer > 0 then
            text(m + 8, sty + 3, message, GREEN)
            messageTimer = messageTimer - CONFIG.refresh_rate
        else
            text(m + 8, sty + 3, supraMessage:sub(1, math.max(1,math.floor((cw-16)/5))), GRAY)
        end
        text(m + 8, sty + 12, "Smart Vaults: " .. #vaults .. "  " .. lastStoreMessage, YELLOW)
        text(m + cw - 80, sty + 12, brassDepot and "Brass OK" or "No Brass", brassDepot and GREEN or RED)

        sync()
end

local function renderLoop()
    local lastError, nextHint = "",0
    while true do
        local ok, err = pcall(drawFrame)
        if not ok then
            gpu, gpuName, frameStarted = nil,nil,false
            if tostring(err) ~= lastError and os.clock() >= nextHint then
                print("Display unavailable: " .. tostring(err))
                lastError, nextHint = tostring(err),os.clock()+10
            end
        elseif not gpu and os.clock() >= nextHint then
            print("No GPU display yet; factory runs without it. Check monitor link or CONFIG.directgpu_monitor.")
            nextHint = os.clock()+30
        end
        sleep(CONFIG.refresh_rate)
    end
end

-- Start control immediately. Display initialization and vault scans can recover independently.
print("=== Create Factory Control ===")
print("Vault and Supra workers starting in background.")
parallel.waitForAny(inputThread, renderLoop, autoStoreThread, recipeWorker)
