---@diagnostic disable: undefined-global, lowercase-global, undefined-field, need-check-nil
-- ============================================================
--  startup.lua  –  Create Factory Control
--  DirectGPU and Tom's GPU; non-blocking startup
-- ============================================================

local CONFIG = {
    resolution         = 64, -- Tom's bitmap pixels per monitor block
    display_backend    = "toms", -- Tom's GPU + bitmap monitor; native only if unavailable
    gpu_display_id     = nil, -- optional exact display ID if more than one exists
    native_text_scale  = 0.5,
    refresh_rate       = 1.2,
    reserve_interval   = 5, -- independent polling of normal and trapped reserve chests
    reserve_size       = 64, -- per chest
    expected_zinc_chests=2, expected_copper_chests=2, expected_brass_basins=2, -- diagnostic only
    zinc_chest_names   = {}, -- auto: every wired vanilla normal chest
    copper_chest_names = {}, -- auto: every wired vanilla trapped chest
    mixer_feed_chests = {"minecraft:chest_1","minecraft:chest_2"}, -- never general storage
    brass_feed_basins  = {"create:basin_4"}, -- only confirmed brass Basins; add exact names here or use brass-basin
    brass_feed_target  = 8,  -- at most eight of each metal waiting per Basin
    max_item_lines     = 22,
    gpu_name           = "", -- optional explicit DirectGPU name
    toms_name          = "", -- optional explicit Tom's GPU peripheral name
    startup_store_budget = 32, -- bounded attempts per route and logistics pass
    item_silo_names     = {}, -- exact names only needed if auto-detection misses a silo
    xp_barrel_names     = {}, -- blank: all connected normal Minecraft barrels
    inbound_names       = {}, -- blank: connected chests and Shulker Boxes
    process_buffer_name = "", -- optional dedicated storage chest, never a mixer feed
    order_output_name  = "petrolsparts:brass_depot_0", -- factory pickup depot
    xp_depot_names      = {}, -- blank: detect wired Create depots automatically
    native_monitor      = "", -- optional exact CC monitor name for fallback
    supra_interval     = 2.0, -- idle / cooling down
    supra_busy_interval = 0.25, -- bounded delay after a productive round
    basin_interval     = 5.0, -- independent polling of wired Basins
    basin_budget       = 96,  -- maximum transfer attempts per Basin pass
    logistics_interval = 2.5, -- don't scan and sort all vaults on every craft round
    watchdog_timeout   = 25, -- ready recipe without verified output
    watchdog_ticks     = 2400, -- 120 seconds at 20 TPS
    watchdog_feed      = 5, -- seconds between hardware heartbeats
    worker_timeout     = 40, -- report a late worker; never start a second writer
    recipe_timeout     = 2.5, -- seconds for each read-only peripheral lookup
    recipe_scan_budget = 20,  -- maximum time per background sweep
    recipe_detail_limit = 32, -- never inspect the whole pack recipe-by-recipe
    recipe_page_limit  = 64,
    supra_batch        = 64, -- older Cores automatically stay at 32
    supra_turbo        = true, -- use 1.0.7 turbo smelting when available
    supra_core_name    = "", -- legacy single Core override, leave blank for automatic discovery
    supra_core_names   = {}, -- optional list of exact wired Core names
    gold_reserve       = 64, -- keep this many ingots out of gold block compression
    supra_vault_names  = {}, -- optional exact Smart Vault peripheral names; normal Item Vaults are never destinations
}

-- A pcall also catches Ctrl+T ("Terminated"). Pass it on so the program can still be stopped.
local function isTerminated(err)
    return tostring(err):find("Terminated",1,true)~=nil
end
local function rethrowTerminated(err)
    if isTerminated(err) then error(err,0) end
end

-- ===================== GPU BACKENDS =====================
-- DirectGPU needs a display id plus RGB components. Tom's GPU does not.
local gpu, gpuName
local screenW, screenH = 360, 216
local nextGpuTry, displayStats = 0,{gpuSelection="kinetra.factory.gpu_output",page=1}
if settings and settings.get then
    local saved=settings.get(displayStats.gpuSelection)
    local tomName=settings.get("kinetra.factory.toms_gpu")
    if type(tomName)=="string" then CONFIG.toms_name=tomName end
    if type(saved)=="table" and type(saved.name)=="string" then
        CONFIG.gpu_name,CONFIG.gpu_display_id=saved.name,saved.id
    end
end
function displayStats.nativeRow(m,w,width,count,gap,columns,y,rowIndex)
local join=gap>0 and " | " or ""
    local labels,fg,bg={},{},{}
    local remaining=w
    for c=1,count do
        if c>1 then
            labels[#labels+1]=join
            fg[#fg+1]=string.rep("8",gap)
            bg[#bg+1]=string.rep("f",gap)
            remaining=remaining-gap
        end
        local line=columns[c] and columns[c][rowIndex]
        local label=line and line.label or ""
        local span=math.min(width,remaining)
        labels[#labels+1]=label:sub(1,span)..string.rep(" ",math.max(0,span-#label))
        fg[#fg+1]=string.rep(line and line.stat and "5" or "0",span)
        bg[#bg+1]=string.rep(line and line.stripe and "7" or "f",span)
        remaining=remaining-span
    end
    if remaining>0 then
        labels[#labels+1]=string.rep(" ",remaining)
        fg[#fg+1]=string.rep("0",remaining)
        bg[#bg+1]=string.rep("f",remaining)
    end
    m.setCursorPos(1,y)
    if m.blit then m.blit(table.concat(labels),table.concat(fg),table.concat(bg))
    else m.write(table.concat(labels)) end
end

do
    -- Fixed 3x5 bitmap glyphs leave the monitor's pixels available for data.
    -- The GPU API consumes unsigned ARGB pixels; no CC text scaling involved.
    local atlas={}
    for c,pattern in ([[
A 25755 B 65656 C 34443 D 65556 E 74647 F 74644 G 34553 H 55755 I 11111 J 11152 K 55655 L 44447 M 57555 N 57575 O 25552 P 65644 Q 25573 R 65655 S 34216 T 72222 U 55557 V 55552 W 55575 X 55255 Y 55222 Z 71247
0 75557 1 11111 2 71247 3 71217 4 55711 5 74617 6 74657 7 71111 8 75757 9 75717 : 01010 . 00001 , 00011 | 11111 - 00700 / 11244 + 02720 ( 12421 ) 42124 ! 11101 ? 61202 _ 00007 [ 32223 ] 64446 = 07070 % 51245 & 25253 # 57575 ' 11000 * 05250 @ 25747
    ]]):gmatch("(%S)%s+([0-7]+)") do
        local rows={}
        for i=1,5 do rows[i]=tonumber(pattern:sub(i,i)) end
        atlas[c]=rows
    end
    local letters={["ä"]="AE",["ö"]="OE",["ü"]="UE",["Ä"]="AE",["Ö"]="OE",["Ü"]="UE",["ß"]="SS"}
    local function standard(value)
        local str=tostring(value or "")
        for from,to in pairs(letters) do str=str:gsub(from,to) end
        return str:upper():gsub("[^ -~]","?")
    end
    local function charWidth(c,spacing)
        return (c==" " and 2 or (c=="I" or c==":" or c=="." or c=="," or c=="|" or c=="!" or c=="'" or c=="1") and 1 or 3)+spacing
    end
    local function txtWidth(str,spacing)
        if str=="" then return 0 end
        local n=-spacing
        for i=1,#str do n=n+charWidth(str:sub(i,i),spacing) end
        return n
    end
    local function num(value,short)
        local n=tonumber(value) or 0
        if not short or n<10000 then return tostring(n) end
        local d,unit=n>=1000000 and 1000000 or 1000,n>=1000000 and "M" or "K"
        return (string.format("%.1f",n/d):gsub("%.0$",""))..unit
    end
    local function fragments(label,width,spacing)
        local parts={}
        local rest=label
        while #rest>0 and txtWidth(rest,spacing)>width do
            local at,last=1
            while at<#rest and txtWidth(rest:sub(1,at+1),spacing)<=width do
                at=at+1
                if rest:sub(at,at)==" " then last=at end
            end
            if last then at=last end
            parts[#parts+1]=rest:sub(1,at):gsub("%s+$","")
            rest=rest:sub(at+1):gsub("^%s+","")
        end
        if rest~="" then parts[#parts+1]=rest end
        if #parts==0 then parts[1]="?" end
        return parts
    end
    local function argb(rgb) return 0xFF000000+rgb end
    local function pixels(p,x,y,text,fg,bg,spacing,height)
        if text=="" then return end
        local width=txtWidth(text,spacing)
        local buffer={}
        for i=1,width*height do buffer[i]=argb(bg) end
        local offset=0
        for i=1,#text do
            local c=text:sub(i,i)
            local g=c==" " and nil or atlas[c] or atlas["?"]
            local cw=charWidth(c,spacing)-spacing
            if g and c~=" " then
                for yy=1,height do
                    local row=g[height==4 and (yy>=3 and yy+1 or yy) or yy]
                    for xx=1,cw do
                        if math.floor(row/2^(cw-xx))%2==1 then
                            buffer[(yy-1)*width+offset+xx]=argb(fg)
                        end
                    end
                end
            end
            offset=offset+cw+spacing
        end
        p.drawBuffer(x+1,y+1,width,1,table.unpack(buffer))
    end
    local faces={
        {0.5,-0.5,-0.5, 0.5,0.5,-0.5, -0.5,0.5,-0.5, -0.5,-0.5,-0.5, 0x43D9B6},
        {-0.5,-0.5,0.5, -0.5,0.5,0.5, 0.5,0.5,0.5, 0.5,-0.5,0.5, 0x2BB28D},
        {-0.5,-0.5,-0.5, -0.5,0.5,-0.5, -0.5,0.5,0.5, -0.5,-0.5,0.5, 0x235E80},
        {0.5,-0.5,0.5, 0.5,0.5,0.5, 0.5,0.5,-0.5, 0.5,-0.5,-0.5, 0x3D87B3},
        {0.5,0.5,-0.5, 0.5,0.5,0.5, -0.5,0.5,0.5, -0.5,0.5,-0.5, 0xC2F0C0},
        {-0.5,-0.5,-0.5, -0.5,-0.5,0.5, 0.5,-0.5,0.5, 0.5,-0.5,-0.5, 0x1C5971},
    }
    local function badge(out,w)
        if out.noBadge or not out.tomDevice.createWindow3D then return false end
        local p=out.tomDevice
        if not out.scene or out.badgeWidth~=w then
            out.scene=p.createWindow3D(w-24,1,24,13)
            out.scene.glFrustum(70,0.1,50)
            out.scene.glDirLight(0,0,-1)
            out.badgeWidth=w
        end
        local gl=out.scene
        gl.clear()
        gl.glLoadIdentity()
        gl.glDisable(0xDE1)
        gl.glTranslate(0,0,1.9)
        gl.glRotate(26,1,0,0)
        gl.glRotate((os.clock()*22)%360,0,1,0)
        gl.glBegin()
        for _,face in ipairs(faces) do
            local c=face[13]
            gl.glColor(math.floor(c/65536)%256,math.floor(c/256)%256,c%256)
            for _,i in ipairs({1,4,7,1,7,10}) do gl.glVertex(face[i],face[i+1],face[i+2]) end
        end
        gl.glEnd()
        gl.render()
        gl.sync()
        return true
    end
    local function pack(rows,nameWidth,spacing,capacity)
        local groups, total={},0
        for i,row in ipairs(rows) do
            local line=fragments(standard(row.label),nameWidth,spacing)
            groups[i]=line
            total=total+#line
        end
        local best,used,balance=0,0,math.huge
        for i=0,#groups do
            if i>=1 then used=used+#groups[i] end
            local m=math.max(used,total-used)
            if m<balance then balance,best=m,i end
        end
        return groups,best,balance<=capacity
    end
    local function make(rows,w,h,top)
        local col=math.floor((w-3)/2)
        for _,mode in ipairs({{1,5,6,false},{1,5,5,false},{1,5,5,true},{1,4,4,true},{0,5,5,true},{0,4,4,true}}) do
            local sp,gh,rh,short=table.unpack(mode)
            local stock,made=txtWidth("STK",sp),txtWidth("NEW",sp)
            local values={}
            for i,row in ipairs(rows) do
                local st,mk=num(row.stock,short),num(row.made,short)
                values[i]={st,mk}
                stock=math.max(stock,txtWidth(st,sp));made=math.max(made,txtWidth(mk,sp))
            end
            local cap=math.floor((h-top)/rh)
            local nameWidth=col-stock-made-10
            if nameWidth>=12 and cap>0 then
                local groups,split,fit=pack(rows,nameWidth,sp,cap)
                local layout={col=col,sp=sp,gh=gh,rh=rh,short=short,cap=cap,values=values,
                    stock=stock,made=made,groups=groups,split=split,fit=fit,top=top}
                if fit then return layout end
                if mode[1]==0 and mode[2]==4 then return layout end
            end
        end
    end
    function displayStats.tomOverview(out,w,h,status,cores,blocks,rows)
        local p=out.tomDevice
        local bg,panel,alt,fg,muted,teal=0x101821,0x1B2C3B,0x182632,0xEFF5FA,0xAEC2CD,0x72EAC9
        local top=h>=54 and 20 or 13
        local lay=make(rows,w,h,top)
        if not lay then return false end
        out.fill(bg)
        out.filledRectangle(0,0,w,top-6,panel)
        local pageTitle=("FACTORY  |  %d ITEMS"):format(#rows)
        if txtWidth(pageTitle,1)>w-27 then pageTitle="FACTORY" end
        pixels(p,2,1,pageTitle,teal,panel,1,5)
        local detail=standard(status)
        if h>=54 then
            local info=("CORES %d  BLOCKS %d  %d X %d"):format(cores,blocks,w,h)
            local infoW,detailW=txtWidth(info,1),txtWidth(detail,1)
            if infoW<=w-30 then pixels(p,2,7,info,muted,panel,1,5) end
            if detailW<=w-30 and txtWidth(pageTitle,1)+detailW+32<=w then
                pixels(p,w-27-detailW,1,detail,0xF5DF86,panel,1,5)
            end
        end
        local tileOK,tile=true,false
        if top>=20 and w>=110 then tileOK,tile=pcall(badge,out,w) end
        if not tileOK then
            rethrowTerminated(tile)
            out.noBadge=true
            print("Tom's 3D badge unavailable: "..tostring(tile))
        end
        if not lay.fit then
            -- Never hide the geometry limit or silently flicker between pages.
            local note="DISPLAY FULL - ADD MONITOR BLOCKS"
            if txtWidth(note,1)>w-4 then note="DISPLAY FULL" end
            if txtWidth(note,1)<=w-4 then pixels(p,2,top-5,note,0xF5DF86,bg,1,5) end
        else
            for col=0,1 do
                local x=col*(lay.col+3)
                local stockX=x+lay.col-lay.stock-lay.made-5
                local madeX=x+lay.col-lay.made-2
                pixels(p,x+2,top-5,"ITEM",muted,bg,lay.sp,lay.gh)
                pixels(p,stockX,top-5,"STK",muted,bg,lay.sp,lay.gh)
                pixels(p,madeX,top-5,"NEW",muted,bg,lay.sp,lay.gh)
            end
        end
        out.filledRectangle(lay.col+1,top-5,1,h-top+5,panel)
        local shown=0
        for col=0,1 do
            local x=col*(lay.col+3)
            local stockRight=x+lay.col-lay.made-5
            local madeRight=x+lay.col-2
            local y=top
            for i=(col==0 and 1 or lay.split+1),(col==0 and lay.split or #rows) do
                local lines=lay.groups[i]
                if y+#lines*lay.rh>h then break end
                local base=i%2==0 and alt or bg
                if base~=bg then out.filledRectangle(x,y,lay.col,#lines*lay.rh,base) end
                for j,name in ipairs(lines) do pixels(p,x+2,y+(j-1)*lay.rh,name,fg,base,lay.sp,lay.gh) end
                local values=lay.values[i]
                pixels(p,stockRight-txtWidth(values[1],lay.sp),y,values[1],muted,base,lay.sp,lay.gh)
                pixels(p,madeRight-txtWidth(values[2],lay.sp),y,values[2],teal,base,lay.sp,lay.gh)
                shown=shown+1
                y=y+#lines*lay.rh
            end
        end
        out.overviewShown,out.overviewTotal=shown,#rows
        out.sync()
        displayStats.page,displayStats.pageCount,displayStats.pageClock=1,1,nil
        return true
    end
end
function displayStats.gpuOptions()
    local routes={}
    for _,n in ipairs(peripheral.getNames()) do
        local p=peripheral.wrap(n)
        if p and p.listDisplays and p.getDisplayInfo and p.fillRect and p.drawText and p.updateDisplay then
            local ok,ids=pcall(p.listDisplays)
            if not ok then rethrowTerminated(ids) end
            if ok and type(ids)=="table" then
                if next(ids)==nil then routes[#routes+1]={name=n,p=p} end
                for _,id in pairs(ids) do
                    if type(id)=="number" then routes[#routes+1]={name=n,p=p,id=id} end
                end
            end
        end
    end
    table.sort(routes,function(a,b)
        return a.name==b.name and (a.id or -1)<(b.id or -1) or a.name<b.name
    end)
    return routes
end
function displayStats.choose(name,id)
    CONFIG.gpu_name,CONFIG.gpu_display_id=name,id
    if settings and settings.set and settings.save then
        settings.set(displayStats.gpuSelection,{name=name,id=id});settings.save()
    end
    gpu,gpuName,nextGpuTry=nil,nil,0
end
function displayStats.gpuCommand(line)
    local mode=line:match("^gpu%s+(%S+)")
    if CONFIG.display_backend=="toms" then
        local name=line:match("^gpu toms (%S+)$")
        if name then
            if peripheral.hasType(name,"tm_gpu") then
                CONFIG.toms_name=name
                if settings and settings.set and settings.save then
                    settings.set("kinetra.factory.toms_gpu",name);settings.save()
                end
                gpu,gpuName,nextGpuTry=nil,nil,0
                print("Tom's GPU selected: "..name)
            else print("Not a Tom's GPU: "..name) end
        elseif line=="gpu auto" then
            CONFIG.toms_name=""
            if settings and settings.set and settings.save then
                settings.set("kinetra.factory.toms_gpu","");settings.save()
            end
            gpu,gpuName,nextGpuTry=nil,nil,0
            print("Tom's GPU: automatic selection")
        else
            print("Tom's GPU: "..(gpuName or "not connected"))
            if gpu and gpu.tomDevice then
                local w,h,bw,bh,px=gpu.getSize()
                print(("%d x %d pixels | %d x %d blocks at %d px"):format(w,h,bw,bh,px))
            end
            for _,n in ipairs(peripheral.getNames()) do
                if peripheral.hasType(n,"tm_gpu") then print(n) end
            end
            print("gpu toms <name> | gpu auto")
        end
        return
    end
    if mode=="auto" and line=="gpu auto" then
        displayStats.choose("",nil);print("GPU: automatically use the only active DirectGPU display.");return
    end
    local options=displayStats.gpuOptions()
    if not mode then
        print("GPU: "..(gpuName or "not connected"))
        for _,r in ipairs(options) do
            print(r.name..(r.id and (" display "..r.id) or " has no display yet"))
        end
        print("gpu select <GPU> <ID> | gpu auto")
        print("gpu create <GPU> <x> <y> <z> <face> <width> <height>")
        return
    end
    local name,num=line:match("^gpu select (%S+) (%d+)$")
    if name then
        for _,r in ipairs(options) do
            if r.name==name and r.id==tonumber(num) then displayStats.choose(name,r.id);print("GPU selected: "..name.." / "..num);return end
        end
        print("That DirectGPU display is not visible; run gpu.");return
    end
    local n,x,y,z,face,w,h=line:match("^gpu create (%S+) (-?%d+) (-?%d+) (-?%d+) (%a+) (%d+) (%d+)$")
    local faces={north=true,south=true,east=true,west=true,up=true,down=true}
    if n and faces[face:lower()] and tonumber(w)>0 and tonumber(h)>0 and tonumber(w)<=16 and tonumber(h)<=16 then
        for _,r in ipairs(options) do
            if r.name==n and r.p.createDisplayAt then
                local ok,id=pcall(r.p.createDisplayAt,tonumber(x),tonumber(y),tonumber(z),face:lower(),tonumber(w),tonumber(h))
                if not ok then rethrowTerminated(id) end
                if ok and type(id)=="number" then displayStats.choose(n,id);print("GPU display created: "..id)
                else print("GPU create failed: "..tostring(id)) end
                return
            end
        end
    end
    print("Use gpu to list displays and commands.")
end

local function rgb(c)
    return math.floor(c / 65536) % 256, math.floor(c / 256) % 256, c % 256
end

local function bindGPU()
    if CONFIG.display_backend=="direct-existing" then
        local chosen,name,id
        for _,r in ipairs(displayStats.gpuOptions()) do
            if r.id~=nil and (CONFIG.gpu_name=="" or CONFIG.gpu_name==r.name)
                and (CONFIG.gpu_display_id==nil or CONFIG.gpu_display_id==r.id) then
                if chosen then
                    displayStats.gpuHint="Multiple GPU displays; run gpu, then gpu select <GPU> <ID>."
                    return false
                end
                chosen,name,id=r.p,r.name,r.id
            end
        end
        if not chosen then
            displayStats.gpuHint="No selected DirectGPU display; run gpu to list or create a display."
            return false
        end
        local info=chosen.getDisplayInfo(id)
        if type(info)~="table" then return false end
        local pw,ph=tonumber(info.pixelWidth),tonumber(info.pixelHeight)
        if not pw then pw=(tonumber(info.width) or 0)*164 end
        if not ph then ph=(tonumber(info.height) or 0)*164 end
        if pw<100 or ph<60 then return false end
        local w=math.min(480,pw)
        local h=math.floor(w*ph/pw)
        local sx,sy=pw/w,ph/h
        local fontSize=math.max(4,math.floor(7*math.min(sx,sy)))
        local function corner(v,s) return math.floor(v*s) end
        local function box(x,y,dx,dy,color)
            local r,g,b=rgb(color)
            chosen.fillRect(id,corner(x,sx),corner(y,sy),math.max(1,corner(x+dx,sx)-corner(x,sx)),
                math.max(1,corner(y+dy,sy)-corner(y,sy)),r,g,b)
        end
        gpu,gpuName={
            getSize=function() return w,h end, filledRectangle=box,
            drawText=function(x,y,value,color)
                local r,g,b=rgb(color)
                chosen.drawText(id,value,corner(x,sx),corner(y,sy),r,g,b,"minecraft",
                    fontSize,"normal")
            end,
            sync=function() chosen.updateDisplay(id) end,
            alive=function()
                local ids=chosen.listDisplays()
                for _,active in pairs(type(ids)=="table" and ids or {}) do if active==id then return true end end
                return false
            end,
        },name
        displayStats.gpuHint=nil
        screenW,screenH=w,h
        return true
    end
    -- Do not call DirectGPU's world/monitor auto-detection from this computer.
    -- In DirectGPU 1.0.25 it can wait on chunk loading inside the Lua worker,
    -- blocking crafting, timers and even the watchdog on every coroutine.
    if CONFIG.display_backend~="toms" then return false end
    local names=CONFIG.toms_name~="" and {CONFIG.toms_name} or peripheral.getNames()
    local selected,selectedName
    for _,name in ipairs(names) do
        if peripheral.hasType(name,"tm_gpu") then
            local p=peripheral.wrap(name)
            if p and p.getSize and p.fill and p.filledRectangle and p.drawText and p.sync then
                if p.refreshSize then
                    local ok,err=pcall(p.refreshSize)
                    if not ok then rethrowTerminated(err) end
                end
                -- refreshSize is asynchronous; on a fresh peripheral the
                -- dimensions may be zero until the next render bind attempt.
                local ok,w,h,bw,bh=pcall(p.getSize)
                if not ok then rethrowTerminated(w) end
                if ok and type(bw)=="number" and type(bh)=="number" and bw>0 and bh>0
                    and type(w)=="number" and type(h)=="number" and w>0 and h>0 then
                    if selected then
                        displayStats.gpuHint="Multiple Tom's GPUs with monitors; run gpu toms <name>."
                        return false
                    end
                    selected,selectedName=p,name
                end
            end
        end
    end
    if not selected then
        displayStats.gpuHint="Tom's GPU/bitmap monitor not detected; run gpu."
        return false
    end
    local p=selected
    local w,h,bw,bh,res=p.getSize()
    if res~=CONFIG.resolution and p.setSize then
        local ok,err=pcall(p.setSize,CONFIG.resolution)
        if not ok then rethrowTerminated(err) end
        w,h=p.getSize()
    end
    if w<48 or h<25 then
        displayStats.gpuHint="Tom's bitmap monitor is too small for the factory console."
        return false
    end
    if p.setFont then p.setFont("ascii") end
    local function argb(color)
        -- Tom's integer inputs are signed Java ints.
        return color==0xFFFFFF and -2 or color-0x1000000
    end
    gpu,gpuName={
        label="TOM GPU", fontWidth=9, lineHeight=10, headerHeight=12,
        tomDevice=p,
        getSize=p.getSize,
        alive=function() local x,y,mx,my=p.getSize();return x>=48 and y>=25 and mx>0 and my>0 end,
        fill=function(color) p.fill(argb(color)) end,
        filledRectangle=function(x,y,w2,h2,color)
            p.filledRectangle(x+1,y+1,w2,h2,argb(color))
        end,
        drawText=function(x,y,value,color)
            if value~="" then p.drawText(x+1,y+1,value,argb(color),-1,1,1) end
        end,
        sync=p.sync,
    },selectedName
    displayStats.gpuHint=nil
    screenW,screenH=w,h
    return true
end

local function display()
    if gpu and peripheral.isPresent(gpuName) then
        if not gpu.alive or gpu.alive() then return true end
    end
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
        local px=math.max(0,math.floor(x))
        local count=math.floor((screenW-px)/(gpu.fontWidth or 6))
        if count>0 then gpu.drawText(px,math.max(0,math.floor(y)),tostring(str):sub(1,count),c or 0xFFFFFF) end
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
    return peripheral.hasType(name, "ccuc_supra_core") or peripheral.hasType(name, "cc_ultimate_compat:supra_core")
end

local function isInventory(p)
    return p and (type(p.list)=="function" or type(p.getItemDetail)=="function" or type(p.pushItems)=="function" or type(p.pullItems)=="function")
end

local function wiredSiloName(name)
    if type(name)~="string" then return false end
    local id=name:lower()
    return id:match("^create_connected[:_]item_silo_%d+$")~=nil
        or id:match("^item_silo_%d+$")~=nil
end

local inventoryIdentity={signature=nil,keys={},untilAt=0}
local function getAllInventories(includeSilos)
    local invs, names, seen, found = {}, {}, {}, false
    for _,name in ipairs(peripheral.getNames()) do
        names[#names+1]=name; seen[name]=true
        if wiredSiloName(name) then found=true end
    end
    -- Look directly at each locally attached wired modem if the ordinary
    -- inventory listing does not expose a silo name. Never scan wireless.
    if includeSilos and not found then
        for _,side in ipairs({"left","right","front","back","top","bottom"}) do
            if peripheral.hasType(side,"modem") then
                local modem=peripheral.wrap(side)
                if modem and type(modem.isWireless)=="function" and type(modem.getNamesRemote)=="function" then
                    local connected,wireless=pcall(modem.isWireless)
                    if connected and wireless==false then
                        local ok,remote=pcall(modem.getNamesRemote)
                        if ok and type(remote)=="table" then
                            for _,name in ipairs(remote) do
                                if wiredSiloName(name) and not seen[name] then
                                    seen[name]=true; names[#names+1]=name
                                end
                            end
                        end
                    end
                end
            end
        end
    end
    for _, name in ipairs(names) do
        local p = peripheral.wrap(name)
        local kinetic=name:lower():find("simple[_%- ]*kinetic") or peripheral.hasType(name,"create:simple_kinetic")
        local inventory=isInventory(p)
        if not kinetic and (inventory or (includeSilos and wiredSiloName(name))) and not isSupraCore(name) then
            -- A verified silo name can still be a destination for
            -- source.pushItems even if its own wrapper lacks inventory methods.
            invs[#invs+1]={name=name,peri=p or {},siloPushOnly=not inventory}
        end
    end
    table.sort(invs,function(a,b)return a.name<b.name end)
    local inventoryNames={}
    for i,v in ipairs(invs) do inventoryNames[i]=v.name end
    local signature=table.concat(inventoryNames,";")
    if inventoryIdentity.signature~=signature or os.clock()>=inventoryIdentity.untilAt then
        local keys={}
        for _,n in ipairs(names) do
            if isSupraCore(n) then
                local c=peripheral.wrap(n)
                if c and type(c.factoryInventoryKeys)=="function" then
                    for i=1,#inventoryNames,128 do
                        local request={}
                        for j=i,math.min(i+127,#inventoryNames) do request[#request+1]=inventoryNames[j] end
                        local ok,result=pcall(c.factoryInventoryKeys,request)
                        if not ok then rethrowTerminated(result) end
                        if ok and type(result)=="table" then
                            for name,key in pairs(result) do
                                if type(name)=="string" and type(key)=="string" then keys[name]=key end
                            end
                        end
                    end
                    break
                end
            end
        end
        inventoryIdentity={signature=signature,keys=keys,untilAt=os.clock()+8}
    end
    local result,seenIdentity={},{}
    for _,v in ipairs(invs) do
        local id=inventoryIdentity.keys[v.name]
        if not id or not seenIdentity[id] then
            result[#result+1]=v
            if id then seenIdentity[id]=true end
        end
    end
    return result
end

local niceNames={
    ["minecraft:wither_skeleton_skull"]="Wither Skeleton Skull",
    ["minecraft:nether_star"]="Nether Star",
}
local function prettyName(id,supplied)
    if type(supplied)=="string" and supplied~="" and not supplied:find(":",1,true) then
        return (supplied:gsub("[%c]"," "))
    end
    if type(id)~="string" or id=="" then return "Unknown" end
    if niceNames[id] then return niceNames[id] end
    local path=(id:match(":(.+)$") or id):gsub("^flowing_",""):gsub("[/_%-]+"," ")
    return (path:gsub("(%a)([%w']*)",function(a,b) return a:upper()..b:lower() end))
end
local itemNames={}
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
                        if not itemNames[key] and type(inv.peri.getItemDetail)=="function" then
                            local read,d=pcall(inv.peri.getItemDetail,slot)
                            if read and type(d)=="table" and (d.name==nil or d.name==key) and type(d.displayName)=="string" then
                                itemNames[key]=prettyName(key,d.displayName)
                            end
                        end
                        totals[key] = {count = 0, display = itemNames[key] or prettyName(key,item.displayName), name = item.name}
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
local orderSetting="kinetra.factory.brass_output_override"
local orderOutput=CONFIG.order_output_name
local bufferSetting="kinetra.factory.safe_output_buffer"
if CONFIG.process_buffer_name=="" and settings and settings.get then
    local ok,v=pcall(settings.get,bufferSetting,"")
    if ok and type(v)=="string" then CONFIG.process_buffer_name=v end
end
if settings and settings.get then
    local ok,v=pcall(settings.get,orderSetting,"")
    if ok and type(v)=="string" and v~="" then orderOutput=v end
end
local orders={}
local orderSerial=0
local lastOrder="No orders yet"
-- Petrol's Parts uses petrolsparts:brass_depot; check all available
-- peripheral types, since the connection name can be a generic wired alias.
local function validOrderOutput(name)
    if type(name)~="string" or name=="" or name==CONFIG.process_buffer_name then return nil end
    local p=peripheral.wrap(name)
    if not p or isSupraCore(name) then return nil end
    -- The known wired target is allowed even if its wrapper only advertises
    -- metadata: the source can expose pushItems and do the actual transfer.
    for _,value in ipairs({name,peripheral.getType(name)}) do
        if type(value)=="string" then
            local kind=value:lower():gsub("_%d+$",""):gsub("^.-:",""):gsub("[^%a]","")
            if kind=="brassdepot" or kind=="petrolspartsbrassdepot" or kind=="createbrassdepot" then return p end
        end
    end
end
local function activeOrderOutput()
    -- Preserve an explicit or saved target. Only auto-select when exactly
    -- one brass depot is visible; never send an order to an arbitrary depot.
    if validOrderOutput(orderOutput) then return orderOutput end
    if orderOutput~=CONFIG.order_output_name then return orderOutput end
    -- Prefer the depot's wired name: remote inventories may not be able
    -- to address the same depot through the computer's local 'bottom' alias.
    local unique
    for _,n in ipairs(peripheral.getNames()) do
        if n~="bottom" and (n:find("depot",1,true) or tostring(peripheral.getType(n)):find("depot",1,true))
            and validOrderOutput(n) then
            if unique then return orderOutput end
            unique=n
        end
    end
    return unique or (validOrderOutput("bottom") and "bottom") or orderOutput
end
local function setOrderOutput(name)
    if not validOrderOutput(name) then return false,"Choose a wired Petrol's Parts Brass Depot." end
    if name==CONFIG.process_buffer_name then return false,"Choose a different inventory than the process buffer." end
    orderOutput=name
    if settings and settings.set and settings.save then
        local ok=pcall(settings.set,orderSetting,name)
        if ok then
            local saved,result=pcall(settings.save)
            if saved and result then return true,"Output saved: "..name end
        end
    end
    return true,"Output set for this session: "..name
end
-- ================ STORAGE ROUTING AND SUPRA CORE ================
local supraMessage, lastStoreMessage = "Core: waiting", "Storage: waiting"
local supraJobs={}
local coreReport={}
local probe -- read-only time-boxed call; defined below
local pinBlockedUntil={}
local cursor = 1
local XP_NUGGET, XP_BLOCK = "create:experience_nugget", "create:experience_block"
local DEBRIS,SCRAP,GOLD,GOLD_BLOCK,NETHERITE =
    "minecraft:ancient_debris","minecraft:netherite_scrap","minecraft:gold_ingot",
    "minecraft:gold_block","minecraft:netherite_ingot"

-- Counters distinguish actual craft output from items successfully extracted.
-- Neither counter counts existing inventory, and both reset only on reboot.
local madeTotals,routedTotals={},{}
local Perf={epoch=0, sweep=0, plans={}, started=os.clock(), heartbeat=os.clock(),
    ready=0, cores=0, stock={}, blocks=0, nextSort=0}
function Perf.pulse()
    Perf.heartbeat=os.clock()
end
function Perf.recipe(id,result)
    local r=Perf.plans[id]
    if not r then r={id=id,result=result}; Perf.plans[id]=r end
    return r
end
function Perf.need(id,result,blocked)
    local r=Perf.recipe(id,result)
    if r.wanted~=Perf.sweep then
        if r.wanted~=Perf.sweep-1 or not r.since then r.since=os.clock() end
        r.wanted=Perf.sweep
        r.blocked=blocked
    end
end
function Perf.verified(job,total)
    local delta=math.max(0,total-(job.verified or 0))
    if delta<=0 then return end
    job.verified=total
    Perf.epoch=Perf.epoch+delta
    madeTotals[job.result]=(madeTotals[job.result] or 0)+delta
    if job.result~=NETHERITE and job.result~=SCRAP and job.result~=GOLD and job.result~=XP_BLOCK and job.outputCount~=9 then
        Perf.blocks=Perf.blocks+delta
    end
    local r=Perf.recipe(job.id,job.result)
    r.last=os.clock()
    r.since=r.last
    r.fault=nil
end
function Perf.diagnostic()
    local t=os.clock()
    if t-Perf.heartbeat>CONFIG.worker_timeout then return "WORKER LATE - waiting on peripheral", RED,{} end
    if Perf.error then return "WORKER ERROR - see watchdog",RED,{} end
    local failures={}
    for _,issue in ipairs(Perf.storageIssues or {}) do failures[#failures+1]=issue end
    for _,issue in ipairs(Perf.basinIssues or {}) do failures[#failures+1]=issue end
    for _,issue in ipairs(Perf.reserveIssues or {}) do failures[#failures+1]=issue end
    for id,r in pairs(Perf.plans) do
        if r.wanted==Perf.sweep then
            local elapsed=t-math.max(r.since or t,r.last or 0)
            -- Every Core serves one recipe per pass. With many recipes a recipe
            -- legitimately waits for its turn, so scale the limit with the queue.
            local turnWait=(Perf.jobCount or 0)*(CONFIG.supra_interval+0.5)/math.max(1,Perf.cores)
            if r.blocked or r.fault or elapsed>=CONFIG.watchdog_timeout+turnWait then
                failures[#failures+1]={id=id,result=r.result,why=r.blocked or r.fault or "no verified output",age=elapsed}
            end
        end
    end
    table.sort(failures,function(a,b)
        local ra,rb=tostring(a.result or ""),tostring(b.result or "")
        if ra~=rb then
            if ra==NETHERITE then return true elseif rb==NETHERITE then return false end
            return ra<rb
        end
        return tostring(a.id or "")<tostring(b.id or "")
    end)
    if #failures>0 then
        return ("CHECK %d - %s"):format(#failures,prettyName(failures[1].result or failures[1].id)),YELLOW,failures
    end
    if Perf.cores==0 then return "WAIT - no Supra Core",YELLOW,failures end
    if Perf.ready==0 then return "WAIT - no output storage",YELLOW,failures end
    if (Perf.free or 0)==0 then return "WAIT - Cores blocked/offline",YELLOW,failures end
    return "WATCHDOG OK",GREEN,failures
end
-- Only verified block items belong in Smart Vaults.
local blockTypes,registryChecked={},{}
for _,id in ipairs({
    "minecraft:stone","minecraft:cobblestone","minecraft:deepslate","minecraft:cobbled_deepslate",
    "minecraft:dirt","minecraft:grass_block","minecraft:gravel","minecraft:sand","minecraft:red_sand",
    "minecraft:obsidian","minecraft:blackstone","minecraft:andesite","minecraft:diorite","minecraft:granite",
    "minecraft:netherrack","minecraft:end_stone","minecraft:tuff","minecraft:calcite",
    "minecraft:oak_planks","minecraft:spruce_planks","minecraft:birch_planks","minecraft:crimson_planks",
    "minecraft:oak_log","minecraft:spruce_log","minecraft:birch_log",
    "minecraft:glass","minecraft:ice","minecraft:packed_ice","minecraft:blue_ice",
    "minecraft:wither_skeleton_skull","minecraft:skeleton_skull","minecraft:player_head","minecraft:soul_sand"
}) do blockTypes[id]=true end
for _,id in ipairs({"minecraft:nether_star","minecraft:coal","minecraft:charcoal",
    "minecraft:blaze_rod","minecraft:flint","minecraft:quartz","minecraft:amethyst_shard",
    NETHERITE,SCRAP,GOLD,DEBRIS,XP_BLOCK,XP_NUGGET}) do blockTypes[id]=false end
local function vaultBlock(id)
    -- Processing inputs and XP are explicit routing exceptions, even when
    -- technically placeable blocks (Ancient Debris and XP blocks).
    if id==DEBRIS or id==XP_BLOCK or isIgnored(id)
        or (type(id)=="string" and (id:match("_ingot$") or id:match("_shard$") or id:match("_nugget$"))) then return false end
    return blockTypes[id]
end
-- These two factory drops are stored even when the registry says non-block.
local function isVaultTrophy(id)
    return id=="minecraft:nether_star" or id=="minecraft:wither_skeleton_skull"
end
local function vaultEligible(id)
    if isVaultTrophy(id) then return true end
    return vaultBlock(id)
end
local pinnedDisplay={
    {NETHERITE,"Netherite Ingots"},
    {"minecraft:netherite_block","Netherite Blocks"},
    {"minecraft:diamond_block","Diamond Blocks"},
    {"minecraft:amethyst_block","Amethyst Blocks"},
    {"create:andesite_alloy_block","Andesite Alloy Blocks"},
    {"minecraft:lapis_block","Lapis Blocks"},
    {"minecraft:emerald_block","Emerald Blocks"},
    {"minecraft:wither_skeleton_skull","Wither Skeleton Skulls"},
    {"minecraft:nether_star","Nether Stars"},
    {GOLD,"Gold Ingots"},
    {SCRAP,"Netherite Scraps"},
}

local function readSlots(p)
    if not p then return nil end
    local ok, slots
    if type(p.list)=="function" then
        ok,slots=pcall(p.list)
        if not ok then rethrowTerminated(slots) end
        if ok and type(slots)=="table" then return slots end
    end
    -- Some Depot interfaces expose the one transfer slot only.
    -- Do not guess indexes for arbitrary storage.
    if not p._factoryDepot then return nil end
    if type(p.getItemDetail)=="function" then
        local read,item=pcall(p.getItemDetail,1)
        if read then
            if type(item)=="table" and type(item.name)=="string" and type(item.count)=="number" then
                return {[1]=item}
            elseif item==nil then return {} end
        end
    end
end
local function namedSet(list)
    local result={}
    for _, name in ipairs(list) do result[name]=true end
    return result
end
local function hasWord(types,word)
    for _,v in ipairs(types) do
        if type(v)=="string" and v:lower():find(word,1,true) then return true end
    end
    return false
end
local Reserve={
    zinc="create:zinc_ingot", copper="minecraft:copper_ingot", brass="create:brass_ingot",
    zincBlock="create:zinc_block", copperBlock="minecraft:copper_block",
    nextFill=0, status="Reserve: waiting"
}
local function normalizedKind(value)
    if type(value)~="string" then return "" end
    return value:lower():gsub("^.-:",""):gsub("^%s*",""):gsub("%s*$","")
        :gsub("[_%-# %s%(]*%d+%)?$",""):gsub("[^%a]","")
end
function Reserve.kind(name,id)
    local want=normalizedKind(id)
    local tag=id:match("^([^:]+):") or ""
    local kinds={name,peripheral.getType(name)}
    for _,v in ipairs(kinds) do
        local k=normalizedKind(v)
        if k==want or (tag~="" and k==normalizedKind(tag)..want) then return true end
    end
    return false
end
local function basinForeign(id)
    return type(id)=="string" and id~=Reserve.zinc and id~=Reserve.copper and id~=Reserve.brass
end
local function deviceKinds(types)
    local result={}
    for _,v in ipairs(types) do
        if type(v)=="string" then
            local kind=normalizedKind(v)
            if kind~="" then result[kind]=true end
        end
    end
    return result
end
local function getStorage()
    local selectors = {
        vault=namedSet(CONFIG.supra_vault_names), silo=namedSet(CONFIG.item_silo_names),
        barrel=namedSet(CONFIG.xp_barrel_names), inbound=namedSet(CONFIG.inbound_names),
        depot=namedSet(CONFIG.xp_depot_names)
    }
    local vaults,silos,barrels,ordinary,byName,buffer,depots={},{},{},{},{},nil,{}
    local orderDest=activeOrderOutput()
    local output={zinc={},copper={},basins={},normalVaults={},quarantined={}}
    local zinc,copper=namedSet(CONFIG.zinc_chest_names),namedSet(CONFIG.copper_chest_names)
    local feeds=namedSet(CONFIG.mixer_feed_chests)
    for _,entry in ipairs(getAllInventories(true)) do
        local n,p=entry.name,entry.peri
        local types={n,peripheral.getType(n)}
        -- getType returns the primary type and additional types as separate values.
        -- Do not infer inventory support just from the wired name.
        local inventoryUsable=type(p.list)=="function" and
            (type(p.pushItems)=="function" or type(p.pullItems)=="function")
        local k=n:lower()
        local kinds=deviceKinds(types)
        local trapped=kinds.trappedchest or kinds.minecrafttrappedchest or hasWord(types,"trapped_chest")
            or hasWord(types,"trappedchest")
        local normal=not trapped and (kinds.chest or kinds.minecraftchest or kinds.doublechest or kinds.minecraftdoublechest)
        local isBasin=hasWord(types,"basin")
        local dedicatedBuffer=normal and n==CONFIG.process_buffer_name and not feeds[n] and not zinc[n]
        local zincTarget=normal and not dedicatedBuffer and (#CONFIG.zinc_chest_names==0 or zinc[n])
        local copperTarget=trapped and (#CONFIG.copper_chest_names==0 or copper[n])
        local barrel=kinds.barrel or kinds.minecraftbarrel
        local silo=(wiredSiloName(n) or kinds.itemsilo or kinds.silo or kinds.createconnecteditemsilo
            or hasWord(types,"silo"))
            and (#CONFIG.item_silo_names==0 or selectors.silo[n])
        local depot=selectors.depot[n] or (#CONFIG.xp_depot_names==0 and hasWord(types,"depot"))
        local creative=hasWord(types,"creative")
        local knownSmart,knownNormal=false,false
        for kind in pairs(kinds) do
            if kind=="smartvault" or kind=="smartitemvault" or kind:match("^smart%a+vault$")
                or kind:match("smartvault$") or kind:match("smartitemvault$") then knownSmart=true end
            if kind=="vault" or kind=="itemvault" or kind:match("itemvault$") and not kind:find("smart",1,true) then
                knownNormal=true
            end
        end
        -- A type advertised by the device outranks a friendly/configured alias.
        local vanillaVault=k=="create:item_vault" or k:match("^create:item_vault_%d+$") or types[2]=="create:item_vault"
        -- Some addon peripherals advertise a generic vault/inventory type
        -- as well. A genuine Smart Vault's own ID is more specific.
        local smart=not creative and not vanillaVault and (knownSmart or (selectors.vault[n] and not knownNormal))
        local vault=hasWord(types,"vault") or smart
        local shulker=false
        for kind in pairs(kinds) do
            if kind=="shulker" or kind:match("shulkerbox$") then shulker=true end
        end
        local inbound=normal or trapped or (shulker and (#CONFIG.inbound_names==0 or selectors.inbound[n]))
        if depot then
            -- Wrap the peripheral locally, do not modify the global API.
            p=setmetatable({_factoryDepot=true},{__index=p})
            entry.peri=p
        end
        if n==orderDest or validOrderOutput(n) then
            -- Pickup/overflow depots are not input stock, even during reconnect.
        elseif isBasin then
            entry.noInsert=true
            output.basins[#output.basins+1]=entry
        elseif vault then
            if smart and (#CONFIG.supra_vault_names==0 or selectors.vault[n]) then
                entry.writeRole="smart"
                vaults[#vaults+1]=entry
            else
                entry.noInsert=true
                if not creative and (not knownSmart or vanillaVault) then output.normalVaults[#output.normalVaults+1]=entry end
            end
        elseif barrel then
            if #CONFIG.xp_barrel_names==0 or selectors.barrel[n] then
                entry.writeRole="barrel";barrels[#barrels+1]=entry
            end
        elseif silo then
            if inventoryUsable then entry.writeRole="silo";silos[#silos+1]=entry
            else
                output.maskedSilos=output.maskedSilos or {}
                output.maskedSilos[#output.maskedSilos+1]=n
            end
        elseif depot then depots[#depots+1]=entry
        elseif inbound then
            entry.writeRole=trapped and "trapped" or (feeds[n] and "feed" or
                (dedicatedBuffer and "buffer" or "chest"))
            entry.bufferCandidate=normal and not feeds[n] and not zinc[n] and type(p.list)=="function"
            entry.reserveItem=zincTarget and Reserve.zinc or (copperTarget and Reserve.copper or nil)
            ordinary[#ordinary+1]=entry
            if type(p.list)=="function" then
                if zincTarget then output.zinc[#output.zinc+1]=entry
                elseif copperTarget then output.copper[#output.copper+1]=entry end
            end
        end
        if not entry.writeRole and not entry.noInsert and not depot and n~=orderDest then
            output.quarantined[#output.quarantined+1]=entry
        end
        if n==CONFIG.process_buffer_name and n~=orderDest and not barrel and not isBasin and not depot and not vault
            and (entry.writeRole=="silo" or entry.writeRole=="buffer") then buffer=entry end
        if entry.writeRole then byName[n]=entry end
    end
    local function sort(list) table.sort(list,function(a,b)return a.name<b.name end) end
    sort(vaults);sort(barrels);sort(ordinary);sort(depots)
    table.sort(silos,function(a,b)
        if a.siloPushOnly~=b.siloPushOnly then return not a.siloPushOnly end
        return a.name<b.name
    end)
    if not buffer then buffer=silos[1] end
    sort(output.zinc);sort(output.copper);sort(output.basins);sort(output.normalVaults)
    return vaults,silos,barrels,ordinary,byName,buffer,depots,output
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
    if type(fn)~="function" then return 0 end
    local ok,n=pcall(fn,...)
    if not ok then rethrowTerminated(n);return 0,tostring(n) end
    return type(n)=="number" and n>0 and n or 0
end
local function transferUnlocked(src,dst,slot,count,toSlot,reserveItem,expected)
    if src.name==dst.name or count<=0 then return 0 end
    -- Fail closed at the sole push/pull point, not just during sorting.
    local role=dst.writeRole
    local brassInput=role=="brass-input" and
        (expected==Reserve.zinc or expected==Reserve.copper) and
        hasWord({dst.name,peripheral.getType(dst.name)},"basin")
    local allowed=(brassInput or not dst.noInsert) and (brassInput or role=="buffer" or role=="silo" or role=="smart" or role=="barrel"
        or ((role=="trapped" or role=="feed" or role=="chest") and reserveItem~=nil and reserveItem==dst.reserveItem)
        or (role=="core" and isSupraCore(dst.name))
        or (role=="orders" and dst.name==activeOrderOutput() and validOrderOutput(dst.name)~=nil))
    if not allowed then
        Perf.lastDenied="Blocked write to "..tostring(dst.name)
        return 0
    end
    local sourceAvailable
    if role=="smart" or role=="barrel" or reserveItem or (expected and (role=="silo" or role=="buffer" or role=="orders" or role=="core" or brassInput)) then
        local id=reserveItem or expected
        if not id or (role=="smart" and not vaultEligible(id))
            or (role=="barrel" and not (id==XP_BLOCK or isIgnored(id))) then
            return 0,"destination filter rejected transfer"
        end
        local item
        if type(src.peri.getItemDetail)=="function" then
            local ok,value=pcall(src.peri.getItemDetail,slot)
            if not ok then rethrowTerminated(value) end
            if ok then item=value end
        end
        if not item then item=(readSlots(src.peri) or {})[slot] end
        if not item or item.name~=id or type(item.count)~="number" or item.count<=0 then return 0,"source slot changed",0 end
        sourceAvailable=item.count
        count=math.min(count,sourceAvailable)
    end
    local n,pushFault=movedBy(src.peri.pushItems,dst.name,slot,count,toSlot)
    local pullFault
    if n==0 then n,pullFault=movedBy(dst.peri.pullItems,src.name,slot,count,toSlot) end
    n=math.min(count,n)
    if n>0 and role~="core" then
        local history=Perf.transferHistory or {}
        if #history>=20 then table.remove(history,1) end
        history[#history+1]=("%s -> %s (%d; %s)"):format(src.name,dst.name,n,reserveItem or role)
        Perf.transferHistory=history
    end
    return n,(pullFault or pushFault),sourceAvailable
end

-- Reserve chests share locks across the independent refill worker, crafting
-- and recovery. No crate can cross its 64-ingot target through our own writes.
local reserveWrites={}
local function transfer(src,dst,slot,count,toSlot,reserveItem,expected)
    local id=reserveItem or expected
    local protectSource=id and src.reserveItem==id and dst.writeRole~="brass-input"
    local protectTarget=reserveItem and dst.reserveItem==reserveItem
    if not protectSource and not protectTarget then
        return transferUnlocked(src,dst,slot,count,toSlot,reserveItem,expected)
    end
    local keys={}
    if protectSource then keys[#keys+1]=src.name end
    if protectTarget and (not protectSource or dst.name~=src.name) then keys[#keys+1]=dst.name end
    table.sort(keys)
    local function held(entry,itemId)
        local slots=readSlots(entry.peri)
        if not slots then return nil end
        local n=0
        for _,it in pairs(slots) do if it.name==itemId then n=n+it.count end end
        return n
    end
    while true do
        local blocked=false
        for _,name in ipairs(keys) do if reserveWrites[name] then blocked=true;break end end
        if not blocked then break end
        os.pullEvent("factory_reserve_unlocked")
    end
    for _,name in ipairs(keys) do reserveWrites[name]=true end
    local ok,moved,fault,observed=pcall(function()
        local limit=count
        if protectSource then
            local tally=held(src,id)
            if not tally then return 0,"reserve source unavailable" end
            limit=math.min(limit,tally-CONFIG.reserve_size)
        end
        if protectTarget then
            local tally=held(dst,id)
            if not tally then return 0,"reserve destination unavailable" end
            limit=math.min(limit,CONFIG.reserve_size-tally)
        end
        if limit<1 then return 0,"reserve protected" end
        return transferUnlocked(src,dst,slot,limit,toSlot,reserveItem,expected)
    end)
    for _,name in ipairs(keys) do reserveWrites[name]=nil end
    os.queueEvent("factory_reserve_unlocked")
    if not ok then error(moved,0) end
    return moved,fault,observed
end
local function snapshot(list)
    local src={}
    for _, v in ipairs(list) do
        src[#src+1]={name=v.name,peri=v.peri,reserveItem=v.reserveItem,slots=readSlots(v.peri) or {}}
    end
    return src
end
local function currentSlot(entry,slot)
    local p=entry.peri
    if type(p.getItemDetail)=="function" and not p._factoryDepot then
        local ok,item=pcall(p.getItemDetail,slot)
        if ok and type(item)=="table" then return item end
    end
    return (readSlots(p) or {})[slot]
end
-- Build once for this read-only planning snapshot. A successful stage debits
-- the same index and its backing slots, so a second Core cannot reuse it.
function Perf.index(src)
    if not src._items then
        local items={}
        for _,v in ipairs(src) do
            for slot,item in pairs(v.slots) do
                local id=item.name
                if type(id)=="string" and type(item.count)=="number" and item.count>0 then
                    local row=items[id]
                    if not row then row={total=0,slots={},head=1}; items[id]=row end
                    row.total=row.total+item.count
                    row.slots[#row.slots+1]={entry=v,slot=slot,item=item}
                end
            end
        end
        src._items=items
    end
    return src._items
end
local function amountIn(src,id)
    local row=Perf.index(src)[id]
    return row and row.total or 0
end
function Reserve.held(entry,id)
    local n=0
    for _,item in pairs(entry.slots or {}) do
        if item.name==id then n=n+item.count end
    end
    return n
end
-- Inputs and orders see only the surplus from each protected destination.
-- The omitted amounts are tracked separately for refill planning.
function Reserve.hide(stock,output)
    local deficit={[Reserve.zinc]=#output.zinc*CONFIG.reserve_size,[Reserve.copper]=#output.copper*CONFIG.reserve_size}
    local perChest={}
    for _,dst in ipairs(output.zinc) do perChest[dst.name]=Reserve.zinc end
    for _,dst in ipairs(output.copper) do
        perChest[dst.name]=Reserve.copper
    end
    for _,entry in ipairs(stock) do
        local id=perChest[entry.name]
        if id then
            local slots={}
            for slot,item in pairs(entry.slots) do
                if item.name==id then slots[#slots+1]=slot end
            end
            table.sort(slots)
            local left=CONFIG.reserve_size
            for _,slot in ipairs(slots) do
                local item=entry.slots[slot]
                local keep=math.min(left,item.count)
                if keep>0 then
                    local copy={}
                    for k,v in pairs(item) do copy[k]=v end
                    copy.count=item.count-keep
                    entry.slots[slot]=copy
                    left=left-keep
                end
            end
            deficit[id]=math.max(0,deficit[id]-(CONFIG.reserve_size-left))
        end
    end
    return deficit
end
function Reserve.refill(sources,output)
    local index
    local function fill(destinations,id)
        local short=0
        for _,dst in ipairs(destinations) do
            Perf.pulse()
            local current=readSlots(dst.peri)
            if current then
                local left=CONFIG.reserve_size-Reserve.held({slots=current},id)
                if left>0 and not index then
                    local stock=snapshot(sources)
                    Reserve.hide(stock,output)
                    index=Perf.index(stock)
                end
                local source=index and index[id]
                if source and left>0 then
                    for i=source.head,#source.slots do
                        if left<=0 then break end
                        local leg=source.slots[i]
                        if leg.item.count>0 and leg.entry.name~=dst.name then
                            local item=currentSlot(leg.entry,leg.slot)
                            if item and item.name==id and item.count>0 then
                                local sent=transfer(leg.entry,dst,leg.slot,math.min(left,item.count,leg.item.count),nil,id)
                                leg.item.count=leg.item.count-sent
                                left=left-sent
                            end
                        end
                    end
                    while source.slots[source.head] and source.slots[source.head].item.count<=0 do source.head=source.head+1 end
                end
                short=short+math.max(0,left)
            else short=short+CONFIG.reserve_size end
        end
        return short
    end
    local zn,cu=fill(output.zinc,Reserve.zinc),fill(output.copper,Reserve.copper)
    Perf.reserveIssues={}
    local function missing(actual,expected,key)
        if actual<expected then Perf.reserveIssues[#Perf.reserveIssues+1]={
            id=key,result="factory:reserve_chests",
            why=("%s: %d/%d visible; check the wired modem and cable path"):format(key,actual,expected),age=0}
        end
    end
    missing(#output.zinc,CONFIG.expected_zinc_chests,"Normal chests")
    missing(#output.copper,CONFIG.expected_copper_chests,"Trapped chests")
    missing(#output.basins,CONFIG.expected_brass_basins,"Basins")
    local function report(n,targets,kind)
        if n>0 then Perf.reserveIssues[#Perf.reserveIssues+1]={
            id=kind,result="factory:reserve_chests",
            why=("%s: %d missing across %d chests (stock, space or transfer)"):format(kind,n,#targets),age=0}
        end
    end
    report(zn,output.zinc,"Zinc / normal"); report(cu,output.copper,"Copper / trapped")
    Reserve.status=("Zn normal: %d missing in %d | Cu trapped: %d missing in %d"):format(zn,#output.zinc,cu,#output.copper)
end
-- Compact fuzzy matching for spoken names/typos: exact ID or name wins;
-- otherwise combine edit distance, a simple sound key, and item form.
local function orderKey(name)
    return (name:lower():gsub("[^%w]+"," "):gsub("^%s+",""):gsub("%s+$","")
        :gsub("blocks$","block"):gsub("ingots$","ingot"):gsub("shards$","shard")
        :gsub("nuggets$","nugget"):gsub("diamonds$","diamond"):gsub("ores$","ore"))
end
local function orderSound(key)
    local k=key:gsub("ph","f"):gsub("ck","k"):gsub("qu","k"):gsub("z","s"):gsub("[aeiouy ]","")
    local last
    return (k:gsub(".",function(c)
        if c==last then return "" end
        last=c
        return c
    end))
end
local function editDistance(a,b)
    local prev,prior={},nil
    for j=0,#b do prev[j]=j end
    for i=1,#a do
        local row={[0]=i};local c=a:byte(i)
        for j=1,#b do
            local d=b:byte(j)
            local n=math.min(row[j-1]+1,prev[j]+1,prev[j-1]+(c==d and 0 or 1))
            if prior and j>1 and c==b:byte(j-1) and a:byte(i-1)==d then
                n=math.min(n,prior[j-2]+1)
            end
            row[j]=n
        end
        prior,prev=prev,row
    end
    return prev[#b]
end
local function chooseOrderItem(stock,raw)
    local wanted=raw:lower()
    local namespace,path=wanted:match("^([%w_]+):([%w_/.-]+)$")
    local query=orderKey(path or wanted)
    if #query==0 then return end
    local items={}
    for _,src in ipairs(stock) do
        for _,item in pairs(src.slots) do
            local id=item.name
            if type(id)=="string" and item.count>0 and not isIgnored(id) and id~=XP_BLOCK then
                items[id]=(items[id] or 0)+item.count
            end
        end
    end
    if items[wanted] then return wanted,false end
    local form=query:match("(%w+)$")
    if form~="block" and form~="ingot" and form~="shard" and form~="ore" and form~="nugget" then form=nil end
    local sound=orderSound(query)
    local best,bestScore,bestCount,bestExact
    local checked=0
    for id,n in pairs(items) do
        local idSpace,pure=id:match("^([^:]+):(.+)$")
        local key=orderKey(pure or id)
        local label=orderKey(itemNames[id] or prettyName(id))
        local exact=query==key or query==label
        local score
        if exact then
            score=2
        else
            local function similarity(other)
                if #other==0 then return -1 end
                local dist=editDistance(query,other)
                local sim=1-dist/math.max(#query,#other)
                if #query>=4 and (other:find(query,1,true)==1 or query:find(other,1,true)==1) then
                    sim=math.max(sim,0.84)
                end
                if #sound>=3 and sound==orderSound(other) then sim=math.max(sim,0.88) end
                return sim
            end
            score=math.max(similarity(key),key~=label and similarity(label) or -1)
            if form then
                local same=key:find(" "..form,1,true) or label:find(" "..form,1,true)
                    or (form=="block" and vaultBlock(id)==true)
                score=score+(same and 0.06 or -0.22)
            end
        end
        if (not namespace or namespace==idSpace) and
            (not best or score>bestScore or (score==bestScore and (n>bestCount or (n==bestCount and id<best)))) then
            best,bestScore,bestCount,bestExact=id,score,n,exact
        end
        checked=checked+1
        if checked%48==0 then sleep(0) end
    end
    -- Do not dispatch an unrelated item for an empty/very short or wholly
    -- unrelated request. A substitute never opens a confirmation dialog.
    if best and (bestExact or (#query>=3 and bestScore>=0.58)) then
        return best,(namespace~=nil or not bestExact)
    end
end
local function orderWorker()
    local order=table.remove(orders,1)
    if not order then return end
    local dst=order.destination and validOrderOutput(order.destination)
    if not dst or order.destination~=activeOrderOutput() then
        lastOrder=("Order #%d: output changed or disconnected; nothing moved"):format(order.number)
        print(lastOrder);return
    end
    local v,s,_,o,_,_,_,output=getStorage()
    local stock=snapshot(join(v,s,o))
    local deficits=Reserve.hide(stock,output)
    local requested=order.query:lower()
    if requested==XP_BLOCK or isIgnored(requested) or requested=="xp" then
        lastOrder=("Order #%d: XP is reserved for its own barrels"):format(order.number)
        print(lastOrder);return
    end
    local id,substitution=chooseOrderItem(stock,order.query)
    if not id then
        lastOrder=("Order #%d: no similar item in stock; nothing moved"):format(order.number)
        print(lastOrder);return
    end
    if substitution then
        print(("Order #%d: %s -> %s (%s)"):format(order.number,order.query,prettyName(id),id))
    end
    local had=math.max(0,amountIn(stock,id)-(deficits[id] or 0))
    local allowed=math.min(had,order.amount)
    local remaining=allowed
    for _,src in ipairs(stock) do
        for slot,item in pairs(src.slots) do
            if remaining<=0 then break end
            if item.name==id and item.count>0 then
                local live=currentSlot(src,slot)
                if live and live.name==id then
                    local n=transfer(src,{name=order.destination,peri=dst,writeRole="orders"},slot,math.min(remaining,live.count,item.count),nil,nil,id)
                    remaining=remaining-n
                end
            end
        end
        if remaining<=0 then break end
    end
    local moved=allowed-remaining
    remaining=order.amount-moved
    local issue=remaining==0 and "" or ((had<moved+remaining and moved>=had)
        and " | not enough stock" or " | output full, filtered, or disconnected")
    lastOrder=("Order #%d: %d/%d %s%s delivered to Brass Depot%s"):format(
        order.number,moved,order.amount,prettyName(id),substitution and " (substitute)" or "",issue)
    print(lastOrder)
end
local function outputTargets(job,id)
    if id==XP_BLOCK then return job.barrels end
    if id==XP_NUGGET or isIgnored(id) then return {} end
    if job.result==id then return job.targets end
    -- Do not silently route unexpected output.
    return {}
end
local function pullCore(coreName, core, slot, count, targets, itemId)
    local left=count
    for _,v in ipairs(targets) do
        if left<=0 then break end
        local limit,reserve=left,nil
        if v.reserveItem==itemId then
            local slots=readSlots(v.peri)
            limit=slots and math.min(left,CONFIG.reserve_size-Reserve.held({slots=slots},itemId)) or 0
            reserve=itemId
        end
        if limit>0 then left=left-transfer({name=coreName,peri=core},v,slot,limit,nil,reserve,itemId) end
    end
    return left
end
-- Write a small ownership record before any ingredient enters a Core.
-- A reboot may leave real items in the Core, but never makes a manually
-- occupied, unrecorded Core eligible for automatic extraction.
local journal={root=".factory-core-jobs"}
function journal.path(name)
    return journal.root.."/"..name:gsub(".",function(c) return string.format("%02x",c:byte()) end)
end
function journal.begin(name,p)
    local file=journal.path(name)
    local tmp=file..".tmp"
    local ok,err=pcall(function()
        if not fs.exists(journal.root) then fs.makeDir(journal.root) end
        assert(not fs.exists(file),"previous job still recorded")
        if fs.exists(tmp) then fs.delete(tmp) end
        local h=assert(fs.open(tmp,"w"))
        local written,fault=pcall(h.write,textutils.serialize({
            version=1,id=p.id,result=p.result,grid=p.grid,smelt=p.smelt==true
        },{compact=true}))
        h.close()
        assert(written,fault)
        fs.move(tmp,file)
        assert(fs.exists(file),"could not publish job record")
    end)
    return ok,err
end
function journal.finish(name)
    local ok,err=pcall(function()
        local file=journal.path(name)
        if fs.exists(file) then fs.delete(file) end
        assert(not fs.exists(file),"could not clear job record")
    end)
    return ok,err
end
function journal.recover(c)
    local file=journal.path(c.name)
    if not fs.exists(file) then return nil end
    local ok,job=pcall(function()
        local h=assert(fs.open(file,"r"))
        local raw=h.readAll()
        h.close()
        local data=raw and #raw<=4096 and textutils.unserialize(raw)
        assert(type(data)=="table" and data.version==1 and type(data.grid)=="table","invalid job record")
        local function itemId(id)
            return type(id)=="string" and id:match("^[%w_.-]+:[%w_./-]+$")
        end
        assert(itemId(data.id) and itemId(data.result),"invalid job identifiers")
        local slots=assert(readSlots(c.core),"cannot read recorded Core")
        local fuel={["minecraft:coal"]=true,["minecraft:charcoal"]=true,
            ["minecraft:blaze_rod"]=true,["minecraft:coal_block"]=true}
        local inputs={}
        for slot,item in pairs(slots) do
            assert(type(slot)=="number" and type(item)=="table" and type(item.count)=="number"
                and item.count>0,"invalid Core slot")
            if slot>=1 and slot<=11 then
                local allowed=data.grid[slot]==item.name or (slot==11 and data.smelt and fuel[item.name])
                assert(allowed,"unrecognized ingredient in slot "..slot)
                inputs[slot]={{name="",id=item.name,slot=slot,count=item.count}}
            else
                assert(slot>=12 and slot<=29 and item.name==data.result,"unrecognized output in slot "..slot)
            end
        end
        return {name=c.name,core=c.core,id=data.id,result=data.result,inputs=inputs,journaled=true}
    end)
    if not ok then return nil,tostring(job) end
    return job
end
local function finishSupra(core,name,lookup)
    local job=supraJobs[name]
    if not job then return false end
    local list=readSlots(core)
    if not list then return false end
    local remainingOutput=0
    for slot=12,29 do
        local item=list[slot]
        if item and item.name==job.result then remainingOutput=remainingOutput+item.count end
    end
    -- Only count expected items actually visible in this Core's output buffer.
    -- Already-routed units stay in the cumulative count; retries cannot count twice.
    Perf.verified(job,(job.drained or 0)+remainingOutput)
    for slot=12,29 do
        local item=list[slot]
        if item then
            local currentTargets={}
            for _,v in ipairs(outputTargets(job,item.name)) do
                if lookup[v.name] then currentTargets[#currentTargets+1]=lookup[v.name] end
            end
            local left=pullCore(name,core,slot,item.count,currentTargets,item.name)
            if item.name==job.result and left<item.count then
                local n=item.count-left
                job.drained=(job.drained or 0)+n
                routedTotals[item.name]=(routedTotals[item.name] or 0)+n
            end
            if left>0 then
                local reason=item.name==job.result and "destination full/offline" or "unexpected Core output"
                Perf.need(job.id,job.result,reason)
                Perf.recipe(job.id,job.result).blocked=reason
                return false
            end
        end
    end
    local blockedReturn
    for slot=1,11 do
        local item=list[slot]
        local remaining=item and item.count or 0
        if remaining>0 then
            for _,e in ipairs(job.inputs[slot] or {}) do
                local source=lookup[e.name]
                if item.name==e.id and remaining>0 then
                    local n=math.min(remaining,e.count)
                    local origin={name=name,peri=core}
                    -- Do not undo the block-only policy when returning rejected ingredients.
                    local back=source and source.writeRole~="feed" and source.writeRole~="trapped"
                        and source.writeRole~="chest"
                        and (not job.vaultNames[e.name] or vaultEligible(item.name)==true) and source
                    local moved=back and transfer(origin,back,slot,n,e.slot,nil,item.name) or 0
                    if back and moved<n then moved=moved+transfer(origin,back,slot,n-moved,nil,nil,item.name) end
                    if moved<n then
                        -- Output-only depots cannot accept a rejected batch.
                        local targets=job.returnsByItem and job.returnsByItem[item.name] or job.returns or {}
                        for _,dest in ipairs(targets) do
                            local current=lookup[dest.name]
                            if dest.name~=e.name and current
                                and (not job.vaultNames[dest.name] or vaultEligible(item.name)==true) then
                                local limit,reserve=n-moved,nil
                                if current.reserveItem==item.name then
                                    local slots=readSlots(current.peri)
                                    limit=slots and math.min(limit,CONFIG.reserve_size-Reserve.held({slots=slots},item.name)) or 0
                                    reserve=item.name
                                end
                                if limit>0 then moved=moved+transfer(origin,current,slot,limit,nil,reserve,item.name) end
                            end
                            if moved>=n then break end
                        end
                    end
                    remaining=remaining-moved
                    e.count=e.count-moved
                end
            end
            if remaining>0 and not blockedReturn then
                blockedReturn=("return blocked: %d %s in %s slot %d"):format(remaining,prettyName(item.name),name,slot)
            end
        end
    end
    if blockedReturn then
        Perf.need(job.id,job.result,blockedReturn)
        Perf.recipe(job.id,job.result).blocked=blockedReturn
        return false
    end
    local fresh=readSlots(core)
    if not fresh or next(fresh) then return false end
    if job.journaled then
        local saved,err=journal.finish(name)
        if not saved then
            Perf.need(job.id,job.result,"job record could not clear: "..tostring(err))
            return false
        end
    end
    supraJobs[name]=nil
    return true
end
local function stage(job,src,id,amount,slot)
    local total,trail,reason=0,{},nil
    job.inputs[slot]=trail
    local row=Perf.index(src)[id]
    if not row then return 0 end
    for j=row.head,#row.slots do
        local r=row.slots[j]
        local v,from,item=r.entry,r.slot,r.item
        while item.count>0 and total<amount do
            -- transfer performs the same live identity/count check just before IO.
            -- Reuse that observation, rather than issuing a duplicate modem read per slot.
            local moved,fault,available=transfer(v,{name=job.name,peri=job.core,writeRole="core"},from,
                math.min(amount-total,item.count),slot,nil,id)
            if type(available)=="number" and available<item.count then
                row.total=row.total-(item.count-math.max(0,available))
                item.count=math.max(0,available)
            end
            if moved==0 then
                reason=v.name..":"..tostring(from).." -> "..job.name..":"..slot..": "..(fault or "transfer returned 0")
                break
            end
            item.count=item.count-moved
            row.total=row.total-moved
            total=total+moved
            trail[#trail+1]={name=v.name,id=id,slot=from,count=moved}
        end
        if total>=amount then
            while row.slots[row.head] and row.slots[row.head].item.count<=0 do row.head=row.head+1 end
            return total
        end
    end
    return total,reason
end

local coreMaintenance={}
local function prepareJob(c,p)
    -- The initial worker scan may be stale (another modem alias or controller).
    -- Never write to a Core that has become occupied since that scan.
    local before=readSlots(c.core)
    if coreMaintenance[c.name] or not before or next(before) then return nil,"Core not empty, not readable, or in maintenance" end
    local saved,err=journal.begin(c.name,p)
    if not saved then return nil,"cannot record Core job: "..tostring(err) end
    local job={name=c.name,core=c.core,id=p.id,result=p.result,targets=p.targets,barrels=c.barrels,inputs={},
        returns=p.result==XP_BLOCK and c.barrels or c.returns,returnsByItem=c.returnsByItem,
        vaultNames=c.vaultNames,outputCount=p.outputCount,journaled=true}
    supraJobs[c.name]=job
    for slot=1,11 do
        if p.grid[slot] then
            local moved,why=stage(job,p.src,p.grid[slot],p.batch,slot)
            if moved~=p.batch then
                return nil,("cannot move %s to slot %d (%d/%d): %s"):format(
                    p.grid[slot],slot,moved,p.batch,why or "source stock unavailable")
            end
        end
    end
    if p.smelt then
        for _,id in ipairs({"minecraft:coal","minecraft:charcoal","minecraft:blaze_rod","minecraft:coal_block"}) do
            local available=amountIn(p.src,id)
            if available>0 and stage(job,p.src,id,math.min(available,math.max(1,math.ceil(p.batch/6))),11)>0 then break end
        end
    end
    return function()
        local slots=readSlots(c.core)
        if not slots then return 0,"Core went offline after staging" end
        for i=1,p.smelt and 10 or 9 do
            local wanted,actual=p.grid[i],slots[i]
            if wanted then
                if not actual or actual.name~=wanted or (actual.count or 0)<p.batch then
                    return 0,("staged slot %d missing %s"):format(i,wanted)
                end
            elseif i<=9 and not p.smelt and actual then
                return 0,("unexpected ingredient in slot %d"):format(i)
            end
        end
        local recipeId=p.id
        if p.provisional and type(c.core.matches)=="function" then
            local matches=probe(c.core.matches)
            local matched=type(matches)=="table" and matches.craft
            if type(matched)~="table" or matched.id~=p.id then
                local function createsExpected(id)
                    local detail=id and probe(c.core.recipe,id)
                    return type(detail)=="table" and detail.mode=="craft" and type(detail.result)=="table"
                        and detail.result.name==p.result and detail.result.count==(p.outputCount or (p.result==GOLD and 9 or 1))
                end
                local alternate=type(matched)=="table" and matched.id
                if alternate and alternate~=p.id and createsExpected(alternate) then
                    recipeId=alternate
                elseif createsExpected(p.id) then
                    -- The explicit recipe revalidates the live grid in Java.
                    recipeId=p.id
                else
                    pinBlockedUntil[c.name..":"..p.id]=os.clock()+15
                    return 0,"no verified recipe for "..p.id
                end
            end
        end
        local method=c.core.craft
        if p.smelt then
            method=(CONFIG.supra_turbo and c.core.turboSmelt) or c.core.smelt
        end
        local ok,r=pcall(method,recipeId,p.batch)
        if ok and type(r)=="table" then
            local n=tonumber(r.items) or 0
            return n,n==0 and (tostring(r.status or "no output").." ("..recipeId..")") or nil
        end
        return 0,"failed: "..recipeId.." ("..tostring(r)..")"
    end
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
local coreIdentity={signature=nil,keys={},refresh=0}
local function getCores()
    local names,seen,out={},{},{}
    if #CONFIG.supra_core_names>0 then names=CONFIG.supra_core_names
    elseif CONFIG.supra_core_name~="" then names={CONFIG.supra_core_name}
    else names=peripheral.getNames() end
    for _,name in ipairs(names) do
        if not seen[name] and isSupraCore(name) then
            local p=peripheral.wrap(name)
            if p and p.craft and p.smelt and p.list then
                seen[name]=true;out[#out+1]={core=p,name=name}
            end
        end
    end
    table.sort(out,function(a,b)return a.name<b.name end)
    local names={}
    for i,c in ipairs(out) do names[i]=c.name end
    local signature=table.concat(names,";")
    if signature~=coreIdentity.signature or os.clock()>=coreIdentity.refresh then
        local keys={}
        for _,c in ipairs(out) do
            if type(c.core.factoryInventoryKeys)=="function" then
                for i=1,#names,128 do
                    local batch={}
                    for j=i,math.min(i+127,#names) do batch[#batch+1]=names[j] end
                    local ok,k=pcall(c.core.factoryInventoryKeys,batch)
                    if not ok then rethrowTerminated(k) end
                    if ok and type(k)=="table" then
                        for n,v in pairs(k) do if type(v)=="string" then keys[n]=v end end
                    end
                end
                if next(keys) then break end
            end
        end
        coreIdentity={signature=signature,keys=keys,refresh=os.clock()+8}
    end
    local unique,idx={},{}
    for _,c in ipairs(out) do
        local key=coreIdentity.keys[c.name] or c.name
        c.identity=key
        if not idx[key] then unique[#unique+1]=c;idx[key]=#unique
        else
            local prior=unique[idx[key]]
            local function owned(x) return supraJobs[x.name]~=nil or fs.exists(journal.path(x.name)) end
            if owned(c) and not owned(prior) then unique[idx[key]]=c end
        end
    end
    return unique
end
local function reclaimCore(name,apply)
    local found
    for _,c in ipairs(getCores()) do if c.name==name then found=c;break end end
    if not found then return "Core not found by its exact wired name." end
    if supraJobs[name] or fs.exists(journal.path(name)) then
        return "Core has a tracked job; automatic recovery keeps ownership."
    end
    if coreMaintenance[name] then return "Core already being inspected." end
    coreMaintenance[name]=true
    local ok,message=pcall(function()
        local src={name=name,peri=found.core}
        local slots=readSlots(src.peri)
        if not slots then return "Cannot read Core inventory." end
        local vaults,silos,barrels,_,_,buffer=getStorage()
        local loose={}
        for _,v in ipairs(join(buffer and {buffer} or {},silos)) do
            if type(v.peri.list)=="function" then loose[#loose+1]=v end
        end
        local moved,remain=0,0
        local route={}
        for slot,it in pairs(slots) do
            local destinations
            if it.name==XP_BLOCK or isIgnored(it.name) then destinations=barrels
            elseif vaultEligible(it.name)==true then destinations=vaults
            elseif vaultEligible(it.name)==false then destinations=loose end
            local left=it.count
            if destinations and #destinations>0 then
                route[it.name]=(route[it.name] or 0)+it.count
                if apply then
                    for _,v in ipairs(destinations) do
                        if left<=0 then break end
                        left=left-transfer(src,v,slot,left,nil,nil,it.name)
                    end
                end
            end
            moved=moved+it.count-left;remain=remain+left
        end
        if apply then return ("%s: %d moved; %d left safe in Core."):format(name,moved,remain) end
        local n=0 for _,qty in pairs(route) do n=n+qty end
        local lines={}
        for id,qty in pairs(route) do lines[#lines+1]=qty.." "..prettyName(id) end
        table.sort(lines)
        return ("%s: %d routable, %d without a verified route.\n%s\nRun: core-recover %s apply")
            :format(name,n,remain-n,table.concat(lines,", "),name)
    end)
    coreMaintenance[name]=nil
    if not ok then rethrowTerminated(message);return "Recovery stopped: "..tostring(message) end
    return message
end
local function selectCore()
    local first=getCores()[1]
    if first then return first.core,first.name end
    return nil,"no Supra Core on the modem network"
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
    blockTypes[row[1]]=false
    blockTypes[row[3]]=true
end
blockTypes["minecraft:bamboo"]=true
local function stalePack(slots)
    if not slots or not next(slots) then return nil end
    local rule
    for slot,item in pairs(slots) do
        if type(slot)~="number" or type(item)~="table" or type(item.count)~="number" or item.count<1 then return nil end
        if slot>=1 and slot<=9 then
            local r=allowedPins[item.name]
            if not r or not r.grid[slot] or (rule and r~=rule) then return nil end
            rule=r
        end
    end
    if not rule then return nil end
    local batch=64
    for i=1,9 do
        if rule.grid[i] then batch=math.min(batch,slots[i] and slots[i].count or 0) end
    end
    for slot,item in pairs(slots) do
        if slot>9 and (slot<12 or slot>29 or item.name~=rule.result) then return nil end
    end
    return rule,batch
end
local function recoverPack(c,apply)
    if supraJobs[c.name] or coreMaintenance[c.name] or fs.exists(journal.path(c.name)) then return nil end
    coreMaintenance[c.name]=true
    local ok,eligible,changed=pcall(function()
        local slots=readSlots(c.core)
        if not slots or supraJobs[c.name] or fs.exists(journal.path(c.name)) then return nil end
        local r,n=stalePack(slots)
        if not r then return nil end
        if not apply then return true,false end
        local vaults,silos,barrels,_,lookup,buffer=getStorage()
        local safe,vaultNames={},{}
        for _,v in ipairs(vaults) do vaultNames[v.name]=true end
        for _,v in ipairs(join(buffer and {buffer} or {},silos)) do
            if type(v.peri.list)=="function" then safe[#safe+1]=v end
        end
        local hadOutput=false
        for slot in pairs(slots) do if slot>=12 then hadOutput=true end end
        if n>0 and #vaults>0 and type(c.core.matches)=="function" then
            local good,match=pcall(c.core.matches)
            if not good then rethrowTerminated(match) end
            if not (good and type(match)=="table" and type(match.craft)=="table" and match.craft.id==r.id) then n=0 end
        else n=0 end
        if #safe==0 and (n==0 and (not hadOutput or #vaults==0)) then return true,false end
        if not journal.begin(c.name,r) then return true,false end
        local inputs={}
        for slot,it in pairs(slots) do if slot<=9 then inputs[slot]={{name="",id=it.name,slot=slot,count=it.count}} end end
        supraJobs[c.name]={id=r.id,result=r.result,inputs=inputs,journaled=true,
            targets=vaults,returns=safe,barrels=barrels,vaultNames=vaultNames}
        if n>0 then
            local crafted,fault=pcall(c.core.craft,r.id,n)
            if not crafted then rethrowTerminated(fault) end
        end
        if finishSupra(c.core,c.name,lookup) then return true,true end
        return true,false
    end)
    coreMaintenance[c.name]=nil
    if not ok then rethrowTerminated(eligible);return nil end
    return eligible,changed
end
local function recoverAllPacks(apply)
    local candidates,cleared=0,0
    for _,c in ipairs(getCores()) do
        local found,done=recoverPack(c,apply)
        if found then candidates=candidates+1 end
        if done then cleared=cleared+1 end
    end
    if not apply then
        return ("%d untracked Cores with recognized packaging patterns. Run: core-recover all apply"):format(candidates)
    end
    return ("Released %d/%d recognized Cores. Blocked outputs stay in the Core; unknown loads were not touched."):format(cleared,candidates)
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
        -- Stock changes do not change the active datapack recipe set.
        -- Do not invalidate already classified materials when a new item arrives.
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
                    -- The Core's blocks catalog checks the actual Minecraft BlockItem class.
                    -- The legacy keyword search is not proof of a block result.
                    if provider=="catalog" and type(name)=="string" and isID(name) then
                        blockTypes[name]=true;registryChecked[name]=true
                    end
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

local function recipeWorkerBody()
    local last, nextTry=nil,0
    while true do
        local req=recipeRequest
        if req and #req.ids>0 and (req~=last or os.clock()>=nextTry) then
            local core,name=selectCore()
            if core and name==req.name then
                recipeDetail=""
                local ok,complete=pcall(scanRecipes,core,req)
                if not ok then rethrowTerminated(complete) end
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

local function recipeWorker()
    while true do
        local ok,err=pcall(recipeWorkerBody)
        if ok then return end
        rethrowTerminated(err)
        recipeStage,recipeDetail="Safe fallback","recipe worker: "..tostring(err)
        sleep(5)
    end
end

local function activeRecipes()
    local rules={}
    for _,rule in pairs(allowedPins) do rules[#rules+1]=rule end
    for _,rule in pairs(liveRules) do rules[#rules+1]=rule end
    table.sort(rules,function(a,b)return a.item<b.item end)
    return rules
end

-- Continue where we left off even if the transfer budget is smaller
-- than the number of vaults. A wall of filtered vaults cannot starve the rest.
local storageCursor={}
local function sortStorage(sources,targets,accepts,budget,routing,onMove)
    if type(targets)~="function" and #targets==0 then return 0 end
    local candidates={}
    for _,v in ipairs(sources) do
        for slot,item in pairs(readSlots(v.peri) or {}) do
            if accepts(item.name) and item.count>0 then
                candidates[#candidates+1]={v=v,slot=slot,item=item,key=v.name..":"..tostring(slot)}
            end
        end
    end
    if #candidates==0 then storageCursor[routing]=nil;return 0 end
    table.sort(candidates,function(a,b)return a.key<b.key end)
    local prior=storageCursor[routing] or {}
    local i,start=1,1
    if prior.key then
        for j,c in ipairs(candidates) do
            if c.key>=prior.key then i=j;break end
        end
    end
    local movedTotal,attempts=0,0
    for _=1,#candidates do
        local c=candidates[i]
        local ordered=type(targets)=="function" and targets(c.item.name,c.v) or targets
        if prior.key==c.key and prior.destination then
            start=1
            for j,d in ipairs(ordered) do if d.name==prior.destination then start=j;break end end
        end
        for j=start,#ordered do
            local dest=ordered[j]
            if c.item.count<=0 then break end
            if dest.name~=c.v.name then
                local live=currentSlot(c.v,c.slot)
                if not live or live.name~=c.item.name or live.count<=0 then break end
                local moved=transfer(c.v,dest,c.slot,math.min(64,c.item.count,live.count),nil,nil,live.name)
                movedTotal=movedTotal+moved
                if moved>0 and onMove then onMove(c.v,dest,c.item.name,moved) end
                c.item.count=c.item.count-moved
                attempts=attempts+1
                if attempts>=budget then
                    if j<#ordered and c.item.count>0 then
                        storageCursor[routing]={key=c.key,destination=ordered[j+1].name}
                    else storageCursor[routing]={key=candidates[i%#candidates+1].key} end
                    return movedTotal
                end
            end
        end
        start=1;i=i%#candidates+1
    end
    storageCursor[routing]=nil
    return movedTotal
end

local vaultSummary="Vaults: waiting"
local lastRegistryProbe=0
local function learnBlockTypes(visible)
    local missing,endpoint={},nil
    for _,v in ipairs(visible) do
        if not endpoint and type(v.peri.kinetraBlockItems)=="function" then endpoint=v.peri end
        for _,item in pairs(v.slots) do
            if type(item.name)=="string" and not registryChecked[item.name] then missing[item.name]=true end
        end
    end
    for _,r in pairs(liveRules) do if not registryChecked[r.result] then missing[r.result]=true end end
    if not endpoint or not next(missing) or os.clock()<lastRegistryProbe then return end
    local ids={} for id in pairs(missing) do ids[#ids+1]=id end;table.sort(ids)
    -- Bound work per tick and do not send mutable inventory data.
    for i=1,math.min(#ids,256),128 do
        local query={}
        for j=i,math.min(i+127,#ids) do query[ids[j]]=true end
        local result=probe(endpoint.kinetraBlockItems,query)
        if type(result)~="table" then lastRegistryProbe=os.clock()+15;return end
        for name in pairs(query) do
            if type(result[name])=="boolean" then blockTypes[name]=result[name] end
            registryChecked[name]=true
        end
    end
end
local function vaultAffinity(vaults)
    local stock={}
    for _,v in ipairs(vaults) do
        local slots=readSlots(v.peri)
        local entry={ids={},empty=slots and next(slots)==nil,kinds=0}
        for _,it in pairs(slots or {}) do
            if not entry.ids[it.name] then entry.kinds=entry.kinds+1 end
            entry.ids[it.name]=(entry.ids[it.name] or 0)+it.count
        end
        stock[v.name]=entry
    end
    local function destinations(id,source)
        if vaultEligible(id)~=true then return {} end
        local grouped,empty,mixed,spill={},{},{},{}
        local existing=source and stock[source.name]
        if existing and existing.kinds<=1 then return {} end
        for _,v in ipairs(vaults) do
            local row=stock[v.name]
            if v.name~=(source and source.name) then
                if row.ids[id] and row.kinds==1 then grouped[#grouped+1]=v
                elseif row.empty then empty[#empty+1]=v
                elseif row.ids[id] and (not existing or v.name<source.name) then mixed[#mixed+1]=v
                elseif not existing then spill[#spill+1]=v end
            end
        end
        return join(grouped,empty,mixed,spill)
    end
    local function moved(source,dst,id,n)
        local a,b=stock[source.name],stock[dst.name]
        if a and a.ids[id] then
            a.ids[id]=a.ids[id]-n
            if a.ids[id]<=0 then a.ids[id]=nil;a.kinds=a.kinds-1 end
            a.empty=a.kinds==0
        end
        if b then
            if not b.ids[id] then b.kinds=b.kinds+1 end
            b.ids[id]=(b.ids[id] or 0)+n;b.empty=false
        end
    end
    return destinations,moved
end
local coreCursor=1
local recipeFaults={}
local function cleanupBasins(basins,chain,barrels,brassCanStore)
    local now=os.clock()
    local contexts,issues,total,brassPending= {},{},0,0
    local previous=Perf.basinProgress or {}
    local function issue(name,key,why,age)
        issues[#issues+1]={id=name..":"..key,result="factory:basin_cleanup",why=name..": "..why,age=age or 0}
    end
    -- One list() call per Basin per pass. Use per-slot live detail when
    -- available; the next list() independently checks what's really left.
    for _,b in ipairs(basins) do
        Perf.basinHeartbeat=os.clock()
        local slots=readSlots(b.peri)
        if not slots then issue(b.name,"read","not readable over the modem")
        else
            local c={basin=b,items={},totals={foreign=0,xp=0,brass=0},moved={},tries={},faults={}}
            for slot,item in pairs(slots) do
                local id=item.name
                -- Collect even one finished Brass Ingot; block processing runs separately.
                if id==Reserve.brass and type(item.count)=="number" then brassPending=brassPending+item.count end
                local group=(id==Reserve.brass and "brass") or
                    ((id==XP_BLOCK or isIgnored(id)) and "xp") or (basinForeign(id) and "foreign")
                if group and type(slot)=="number" and type(item.count)=="number" and item.count>0 then
                    c.items[#c.items+1]={slot=slot,id=id,count=item.count,group=group}
                    c.totals[group]=c.totals[group]+item.count
                end
            end
            if #c.items>0 then
                table.sort(c.items,function(a,b)return a.slot<b.slot end)
                contexts[#contexts+1]=c
            end
        end
    end
    local tries,moved=0,0
    local start=#contexts>0 and ((Perf.basinCursor or 0)%#contexts+1) or 1
    local round=((Perf.basinRound or 0)+1)
    Perf.basinRound=round
    local layers=0
    -- Round-robin: one slot per Basin in each layer, independent of how
    -- many slots any particular mixer contains.
    while tries<CONFIG.basin_budget do
        layers=layers+1
        local any=false
        for offset=0,#contexts-1 do
            local index=(start+offset-1)%#contexts+1
            local c=contexts[index]
            local item=c.items[layers]
            if item then
                any=true
                local targets=item.group=="xp" and barrels or chain
                if #targets>0 then
                    local left=item.count
                    local read=c.basin.peri.getItemDetail
                    if type(read)=="function" then
                        local ok,live=pcall(read,item.slot)
                        if not ok or type(live)~="table" then
                            if c.fallback==nil then c.fallback=readSlots(c.basin.peri) or false end
                            live=c.fallback and c.fallback[item.slot]
                        end
                        left=live and live.name==item.id and math.min(left,live.count or 0) or 0
                    end
                    local first=(round-1)%#targets
                    for j=0,math.min(3,#targets)-1 do
                        if left<=0 or tries>=CONFIG.basin_budget then break end
                        local dst=targets[(first+j)%#targets+1]
                        Perf.basinHeartbeat=os.clock()
                        local n,fault=transfer(c.basin,dst,item.slot,math.min(left,64),nil,nil,item.id)
                        if fault and n==0 and not c.faults[item.group] then
                            c.faults[item.group]=dst.name..": "..fault:gsub("[%c]"," "):sub(1,140)
                        end
                        tries=tries+1
                        c.tries[item.group]=true
                        if n>0 then
                            c.moved[item.group]=(c.moved[item.group] or 0)+n
                            left=left-n
                            moved=moved+n
                            if j==0 then break end
                        end
                    end
                    if tries>=CONFIG.basin_budget then Perf.basinCursor=index;break end
                end
            end
        end
        if not any then Perf.basinCursor=start;break end
    end
    local fresh={}
    for _,c in ipairs(contexts) do
        for _,group in ipairs({"brass","foreign","xp"}) do
            local seen=c.totals[group]
            if seen>0 then
                local key=c.basin.name..":"..group
                local older=previous[key]
                local sent=c.moved[group] or 0
                local left=math.max(0,seen-sent)
                total=total+left
                local since=(sent>0 or not older or seen<older.expected) and now or older.since
                local refilled=0
                if group=="foreign" and older and seen>older.expected and older.sent>0 then
                    refilled=(older.refilled or 0)+1
                end
                local targets=group=="xp" and barrels or chain
                if #targets==0 then
                    issue(c.basin.name,group,("%d %s items; %s missing"):format(left,group,
                        group=="xp" and "XP barrel" or (group=="brass" and "Brass staging silo" or "dedicated output silo")))
                elseif refilled>=3 then
                    issue(c.basin.name,group,"foreign items keep coming back; check funnels, pipes or other controllers")
                elseif left>0 and now-since>=CONFIG.watchdog_timeout then
                    issue(c.basin.name,group,("%d %s items; %s"):format(left,group,
                        c.faults[group] or (c.tries[group] and "no transfer progress (blocked or full)" or "still queued")),now-since)
                end
                fresh[key]={expected=left,sent=sent,since=since,refilled=refilled}
            end
        end
    end
    if brassPending>=9 and not brassCanStore then
        issue("Brass","destination",brassPending.." ingots ready; no verified Smart Vault for blocks")
    end
    Perf.basinIssues,Perf.basinProgress=issues,fresh
    Perf.brassCollected=(Perf.brassCollected or 0)
    for _,c in ipairs(contexts) do Perf.brassCollected=Perf.brassCollected+(c.moved.brass or 0) end
    Perf.basinStatus=("Basins %d | %d moved | %d pending"):format(#basins,moved,total)
end


local mixer={}
mixer.setting="kinetra.factory.brass_feed_basins"
if settings and settings.get then
    local saved=settings.get(mixer.setting)
    if type(saved)=="table" then CONFIG.brass_feed_basins=saved end
end
function mixer.feed(basins,input)
    local targets=namedSet(CONFIG.brass_feed_basins)
    local zn,cu=Reserve.zinc,Reserve.copper
    local status={}
    local ceiling=CONFIG.brass_feed_target
    local function collect()
        local available={[zn]={},[cu]={}}
        for _,v in ipairs(input) do
            for slot,item in pairs(readSlots(v.peri) or {}) do
                local list=available[item.name]
                if list and type(slot)=="number" and type(item.count)=="number" and item.count>0 then
                    list[#list+1]={v=v,slot=slot,count=item.count}
                end
            end
        end
        return available
    end
    local function total(list)
        local n=0 for _,r in ipairs(list) do n=n+r.count end return n
    end
    for _,v in ipairs(basins) do
        if targets[v.name] then
            targets[v.name]=nil
            local contents=readSlots(v.peri)
            local n={[zn]=0,[cu]=0}
            local blocked=not contents
            for _,item in pairs(contents or {}) do
                if n[item.name]~=nil then n[item.name]=n[item.name]+item.count
                else blocked=true end -- let existing Brass drain before feeding; never mix into another recipe
            end
            if blocked then status[#status+1]=v.name..": waiting for clear/readable Basin"
            else
                local available=collect()
                local top=math.min(ceiling,n[zn]+total(available[zn]),n[cu]+total(available[cu]))
                local dst={name=v.name,peri=v.peri,writeRole="brass-input",noInsert=true}
                local function send(id,want)
                    local moved,fault=0
                    for _,row in ipairs(available[id]) do
                        if moved>=want then break end
                        local sent,err=transfer(row.v,dst,row.slot,math.min(want-moved,row.count),nil,nil,id)
                        moved=moved+sent
                        if err then fault=err end
                    end
                    return moved,fault
                end
                -- Fill the missing side first. Do not send the other side if the first transfer failed.
                local first,second=zn,cu
                if n[cu]<n[zn] then first,second=cu,zn end
                local one,why=send(first,math.max(0,top-n[first]))
                local two,fault=send(second,math.max(0,math.min(top,n[first]+one)-n[second]))
                local detail=one+two>0 and ("fed %d zinc/copper"):format(one+two)
                    or ((fault or why) and tostring(fault or why) or "waiting for paired ore or Basin to consume")
                status[#status+1]=v.name..": "..detail
            end
        end
    end
    for name in pairs(targets) do status[#status+1]=name..": not visible" end
    Perf.mixerStatus=#status>0 and table.concat(status," | ") or "Brass feed off (brass-basin <name>)"
end
local function basinWorker()
    local timer=os.startTimer(0)
    while true do
        local event,id=os.pullEvent()
        if event=="factory_basin_rescan" or (event=="timer" and id==timer) then
            if event=="factory_basin_rescan" then os.cancelTimer(timer) end
            timer=os.startTimer(CONFIG.basin_interval)
            local ok,err=pcall(function()
                local vaults,silos,barrels,ordinary,_,buffer,_,out=getStorage()
                local routes=join(buffer and {buffer} or {},silos)
                cleanupBasins(out.basins,routes,barrels,#vaults>0)
                -- Prefer non-reserve sources. Consuming reserved ingots is permitted
                -- only for the dedicated Brass Basin, never for a Core/order.
                mixer.feed(out.basins,join(silos,vaults,ordinary,out.normalVaults))
                Perf.basinChecks=(Perf.basinChecks or 0)+1
            end)
            if not ok then
                rethrowTerminated(err)
                Perf.basinStatus="Basin check failed: "..tostring(err)
            end
        end
    end
end

local function netheriteGrid(detail)
    if type(detail)~="table" or detail.mode~="craft" or type(detail.result)~="table"
        or detail.result.name~=NETHERITE or detail.result.count~=1 or type(detail.ingredients)~="table"
        or detail.ingredientsUnavailable or detail.ingredientsTruncated then return nil end
    local width,height=tonumber(detail.width),tonumber(detail.height)
    local size=#detail.ingredients
    if size<1 or size>9 or ((width or height) and
       (not width or not height or width<1 or width>3 or height<1 or height>3 or width*height~=size)) then return nil end
    local grid,cost={},{}
    for i,alternatives in ipairs(detail.ingredients) do
        if type(alternatives)~="table" then return nil end
        if #alternatives>0 then
            local chosen
            for _,entry in ipairs(alternatives) do
                local id=type(entry)=="table" and entry.name
                if id==SCRAP or id==GOLD then chosen=id;break end
            end
            -- Do not substitute rare ingredients from an unrelated modpack recipe.
            if not chosen then return nil end
            local slot=width and ((i-1)%width+3*math.floor((i-1)/width)+1) or i
            grid[slot]=chosen
            cost[chosen]=(cost[chosen] or 0)+1
        end
    end
    if not cost[SCRAP] or not cost[GOLD] then return nil end
    return grid,cost
end
local netheriteRecipe={nextAt=0}
-- Single writer stages inputs; craft tasks overlap the next Core's staging.
-- Returns are serialized separately to preserve exact reserve caps.
local function runCorePipeline(workers,prepare,perform)
    local prefix="factory_core_pipeline_"..tostring({}):gsub("[^%w]","").."_"
    local tasks,mail,done={},{},false
    local outputLock=false
    local function finishSerial(fn)
        while outputLock do os.pullEvent(prefix.."output") end
        outputLock=true
        local ok,a,b=pcall(fn)
        outputLock=false
        os.queueEvent(prefix.."output")
        if not ok then error(a,0) end
        return a,b
    end
    for i,c in ipairs(workers) do
        tasks[#tasks+1]=function()
            while not mail[i] and not done do os.pullEvent(prefix..i) end
            if mail[i] then perform(mail[i],finishSerial) end
        end
    end
    local producerError
    tasks[#tasks+1]=function()
        local ok,err=pcall(function()
            for i,c in ipairs(workers) do
                mail[i]=prepare(c,finishSerial)
                if mail[i] then os.queueEvent(prefix..i) end
            end
        end)
        if not ok then producerError=err end
        done=true
        for i=1,#workers do if not mail[i] then os.queueEvent(prefix..i) end end
    end
    parallel.waitForAll(table.unpack(tasks))
    if producerError then error(producerError,0) end
end
local function reserveWorker()
    local timer=os.startTimer(0)
    while true do
        local event,id=os.pullEvent()
        if event=="factory_reserve_rescan" or (event=="timer" and id==timer) then
            if event=="factory_reserve_rescan" then os.cancelTimer(timer) end
            timer=os.startTimer(CONFIG.reserve_interval)
            local success,fault=pcall(function()
                local vaults,silos,_,ordinary,_,_,_,out=getStorage()
                Reserve.refill(join(ordinary,silos,vaults),out)
                Perf.reserveChecks=(Perf.reserveChecks or 0)+1
            end)
            if not success then
                rethrowTerminated(fault)
                Reserve.status="Reserve check failed: "..tostring(fault)
            end
        end
    end
end
local function runSupraCore()
    local vaults,silos,barrels,ordinary,lookup,buffer,depots,output=getStorage()
    local trappedInputs,otherInputs={},{}
    for _,entry in ipairs(ordinary) do
        local list=entry.writeRole=="trapped" and trappedInputs or otherInputs
        list[#list+1]=entry
    end
    local sources=join(trappedInputs,otherInputs,silos,vaults)
    -- The four mixer feeds are sources and reserve-only endpoints, never
    -- cleanup buffers or Core output. Prefer a separate storage silo.
    local chainTargets=join(buffer and {buffer} or {},silos)
    local reserveHasBuffer=false
    for _,v in ipairs(chainTargets) do
        if type(v.peri.list)=="function" then reserveHasBuffer=true;break end
    end
    local reserveTargets={
        [Reserve.zinc]=join(output.zinc,chainTargets),
        [Reserve.copper]=join(output.copper,chainTargets),
    }
    Perf.chainNames={}
    for _,v in ipairs(chainTargets) do Perf.chainNames[#Perf.chainNames+1]=v.name end
    local vaultNames={}
    for _,v in ipairs(vaults) do vaultNames[v.name]=true end
    local doSort=os.clock()>=Perf.nextSort
    local xpSources=join(depots,sources)
    local function storeBlocks()
        if not doSort then return end
        Perf.pulse()
        Perf.nextSort=os.clock()+CONFIG.logistics_interval
        learnBlockTypes(snapshot(join(sources,output.normalVaults)))
        local cleaned=sortStorage(vaults,chainTargets,function(id)
            return vaultEligible(id)==false and id~=XP_BLOCK and not isIgnored(id)
        end,CONFIG.startup_store_budget,"loose-out")
        local xpMoved=sortStorage(xpSources,barrels,function(id)return id==XP_BLOCK or isIgnored(id) end,
            CONFIG.startup_store_budget,"xp-items")
        local affinity,onMove=vaultAffinity(vaults)
        local recovered=sortStorage(output.normalVaults,affinity,function(id)
            return vaultEligible(id)==true
        end,CONFIG.startup_store_budget,"normal-vault-out",onMove)
        local recoveredXp=sortStorage(output.normalVaults,barrels,function(id) return id==XP_BLOCK or isIgnored(id) end,
            CONFIG.startup_store_budget,"normal-vault-xp")
        local placed=sortStorage(join(silos,ordinary),affinity,function(id)
            return vaultEligible(id)==true
        end,CONFIG.startup_store_budget,"blocks-in",onMove)
        local drops=sortStorage(depots,affinity,isVaultTrophy,
            CONFIG.startup_store_budget,"trophies-in",onMove)
        local reserveMoved,foreign=0,0
        for _, rule in ipairs({{output.zinc,Reserve.zinc},{output.copper,Reserve.copper}}) do
            reserveMoved=reserveMoved+sortStorage(rule[1],function(id,source)
                if id==XP_BLOCK or isIgnored(id) then return barrels end
                if vaultEligible(id)==true then return affinity(id,source) end
                return chainTargets
            end,function(id) return id~=rule[2] end,CONFIG.startup_store_budget,"reserve-clean:"..rule[2],onMove)
            for _,entry in ipairs(rule[1]) do
                for _,item in pairs(readSlots(entry.peri) or {}) do
                    if item.name~=rule[2] then foreign=foreign+item.count end
                end
            end
        end
        local grouped=sortStorage(vaults,affinity,function(id)
            return vaultEligible(id)==true
        end,CONFIG.startup_store_budget,"blocks-group",onMove)
        local loose,unknown=0,0
        for _,v in ipairs(snapshot(vaults)) do
            for _,item in pairs(v.slots) do
                local kind=vaultEligible(item.name)
                if kind==false then loose=loose+item.count
                elseif kind==nil then unknown=unknown+item.count end
            end
        end
        local remaining=0
        for _,v in ipairs(snapshot(output.normalVaults)) do
            for _,item in pairs(v.slots) do
                if vaultBlock(item.name)==true then remaining=remaining+item.count end
            end
        end
        Perf.storageIssues={}
        if foreign>0 and reserveMoved==0 then Perf.storageIssues[#Perf.storageIssues+1]={
            id="reserve-clean",result="factory:reserve_cleanup",age=0,
            why=foreign.." wrong items in reserve chests; approved destination missing, full or blocked"}
        end
        if #vaults==0 and remaining==0 then Perf.storageIssues[#Perf.storageIssues+1]={
            id="smart-vault-offline",result="factory:vault_cleanup",age=0,
            why="No Smart Vault visible; normal Item Vaults are not destinations"}
        end
        if remaining>0 and recovered==0 then Perf.storageIssues[#Perf.storageIssues+1]={
            id="vault-clean",result="factory:vault_cleanup",age=0,
            why=remaining..(#vaults==0 and " blocks; no verified Smart Vault" or " blocks; Smart Vault full, filtered, or offline")} end
        vaultSummary=("Smart Vaults: %d loose, %d unknown | normal vaults: %d blocks to move")
            :format(loose,unknown,remaining)
        if loose>0 and #chainTargets==0 then vaultSummary=vaultSummary.." | need dedicated output silo"
        elseif unknown>0 then vaultSummary=vaultSummary.." | block registry needed" end
        if recovered+recoveredXp>0 then
            lastStoreMessage=("Normal Vaults: %d blocks to Smart Vaults, %d XP blocks to barrels"):format(recovered,recoveredXp)
        elseif placed+grouped+cleaned+drops>0 then
            lastStoreMessage=("Vaults: %d out / %d items sorted"):format(cleaned,placed+grouped+drops)
        elseif loose+unknown>0 then lastStoreMessage=vaultSummary
        elseif xpMoved>0 then lastStoreMessage="Barrels: moved "..xpMoved.." XP items"
        end
    end
    local cores=getCores()
    coreReport={}
    Perf.cores,Perf.ready=#cores,#vaults+#barrels+#chainTargets
    if #cores==0 then
        storeBlocks()
        supraMessage="No wired Supra Core"
        return
    end
    if Perf.ready==0 then
        storeBlocks()
        supraMessage="No usable output storage"..(output.maskedSilos and (": unrecognised inventory "..table.concat(output.maskedSilos,", ")) or "")
        return
    end
    local work,workers,blockedResults={},{},{}
    local key={}
    for _,v in ipairs(vaults) do key[#key+1]=v.name end
    key=table.concat(key,";")
    if not Perf.affinity or Perf.affinityKey~=key or os.clock()>=Perf.affinityUntil then
        Perf.affinity=vaultAffinity(vaults)
        Perf.affinityKey,Perf.affinityUntil=key,os.clock()+CONFIG.logistics_interval
    end
    local routes={}
    local function affinity(id)
        if not routes[id] then routes[id]=Perf.affinity(id) end
        local current={}
        for _,v in ipairs(routes[id]) do
            if lookup[v.name] then current[#current+1]=lookup[v.name] end
        end
        return current
    end
    for i=1,#cores do
        local c=cores[(coreCursor+i-2)%#cores+1]
        Perf.pulse()
        local pending=supraJobs[c.name]
        local recoveryError
        if not pending then
            pending,recoveryError=journal.recover(c)
            if pending then supraJobs[c.name]=pending end
        end
        if pending then
            Perf.need(pending.id,pending.result)
            -- A peripheral may get a new wired name after it rejoins. Rebuild
            -- target lists, but never silently route an unrecognized output.
            local id=pending.result
            pending.barrels=barrels
            pending.targets=(id==XP_BLOCK and barrels)
                or reserveTargets[id] or ((id==NETHERITE or id==SCRAP or id==GOLD) and chainTargets) or affinity(id)
            pending.returns=(id==XP_BLOCK and barrels) or join(chainTargets,vaults)
            pending.returnsByItem=reserveTargets
            pending.vaultNames=vaultNames
        end
        if coreMaintenance[c.name] then
            coreReport[c.name]="maintenance"
        elseif recoveryError then
            coreReport[c.name]="automatic recovery paused: "..recoveryError
        elseif pending and not finishSupra(c.core,c.name,lookup) then
            if Perf.recipe(pending.id,pending.result).blocked=="destination full/offline" then
                blockedResults[pending.result]=true
            end
            coreReport[c.name]="output or input return blocked: "..pending.result
        else
            local current=readSlots(c.core)
            if current and not next(current) then
                c.barrels,c.returns,c.vaultNames=barrels,join(chainTargets,vaults),vaultNames
                c.returnsByItem=reserveTargets
                workers[#workers+1]=c
                coreReport[c.name]="ready"
            elseif not current then coreReport[c.name]="offline/unreadable"
            else
                local occupied={}
                for slot,v in pairs(current) do
                    if type(slot)=="number" and type(v)=="table" then occupied[#occupied+1]=slot..":"..tostring(v.name) end
                end
                table.sort(occupied)
                coreReport[c.name]="occupied (no job): "..table.concat(occupied,", ",1,math.min(3,#occupied))
            end
        end
    end
    Perf.free=#workers
    coreCursor=coreCursor%#cores+1
    local src=snapshot(sources)
    -- Ordinary vaults are never destinations. Their recognised loose material
    -- and zinc/copper blocks are safe input; leave unrelated inventory alone.
    for _,v in ipairs(snapshot(output.normalVaults)) do
        for slot,it in pairs(v.slots) do
            if not (allowedPins[it.name] or it.name==Reserve.zincBlock or it.name==Reserve.copperBlock
                or it.name==SCRAP or it.name==DEBRIS) then v.slots[slot]=nil end
        end
        src[#src+1]=v
    end
    local deficits=Reserve.hide(src,output)
    -- Separate XP index is built just in time by its builder. It shares the
    -- slots, but never overlaps a standard job's item IDs.
    local xp
    Perf.stock={scrap=amountIn(src,SCRAP),gold=amountIn(src,GOLD),debris=amountIn(src,DEBRIS)}
    Perf.netherDestination=#chainTargets>0
    if doSort or not recipeRequest then rememberStock(cores[1].name,src,#vaults>0) end
    -- Reserve output space before taking ingredients. All newly staged
    -- jobs share this budget, so different recipes cannot all claim the
    -- last free slot. Keep reserve feeding on its own exact live routing.
    local roomByName, sourceByName, probeUsed = {}, {}, {}
    for _,v in ipairs(src) do sourceByName[v.name]=v end
    local function roomFor(v)
        local row=roomByName[v.name]
        if row then return row end
        local n=type(v.peri.size)=="function" and probe(v.peri.size)
        local source=sourceByName[v.name]
        local slots=type(n)=="number" and n>0 and
            ((source and next(source.slots) and source.slots) or readSlots(v.peri))
        row={empty=0,partial={},known=type(slots)=="table"}
        if row.known then
            local used=0
            for i,it in pairs(slots) do
                if type(i)=="number" and i>=1 and i<=n and type(it)=="table" and (it.count or 0)>0 then
                    used=used+1
                    if not it.nbt and it.count<64 then
                        row.partial[it.name]=(row.partial[it.name] or 0)+64-it.count
                    end
                end
            end
            row.empty=math.max(0,n-used)
        end
        roomByName[v.name]=row
        return row
    end
    local function planRoom(p)
        if p.result==Reserve.copper or p.result==Reserve.zinc then return true end
        local total,unknown=0,false
        local demand=(p.outputCount or (p.result==GOLD and 9 or 1))
        local rows,targets={},{}
        for _,v in ipairs(p.targets) do
            local row=roomFor(v)
            if row.known then
                local room=(row.partial[p.result] or 0)+64*row.empty
                if room>0 then
                    total=total+room
                    rows[#rows+1]=row; targets[#targets+1]=v
                end
            elseif not unknown then unknown=v end
        end
        if total<demand then
            if unknown and not probeUsed[unknown.name] then
                p.batch=1;p.targets={unknown}
                return true,function() probeUsed[unknown.name]=true end
            end
            Perf.need(p.id,p.result,"output storage full or unreadable")
            return false
        end
        p.batch=math.min(p.batch,math.floor(total/demand))
        p.targets=targets
        return true,function()
            local left=p.batch*demand
            for _,row in ipairs(rows) do
                if left==0 then break end
                local partial=row.partial[p.result] or 0
                local fill=math.min(left,partial)
                row.partial[p.result]=partial-fill;left=left-fill
                local use=math.min(left,row.empty*64)
                local slots=math.ceil(use/64)
                row.empty=row.empty-slots
                row.partial[p.result]=row.partial[p.result]+slots*64-use
                left=left-use
            end
        end
    end
    local jobs={}
    local brassStock,andesiteStock
    local goldUnpackPlanned=false
    local function plan(src,id,grid,n,result,targets,provisional,smelt,outputCount)
        if n<=0 then return end
        if type(targets)=="function" then targets=targets() end
        Perf.need(id,result,#targets==0 and "no accepted output destination" or nil)
        if #targets>0 then return {src=src,id=id,grid=grid,batch=n,result=result,targets=targets,
                           provisional=provisional,smelt=smelt,outputCount=outputCount} end
    end
    local limit=math.max(1,math.min(64,math.floor(CONFIG.supra_batch)))
    local function many(n,...)
        local g={}
        for _,id in ipairs({...}) do for _=1,n do g[#g+1]=id end end
        return g
    end
    if #barrels>0 then
        jobs[#jobs+1]=function()
            if not xp then xp=join(snapshot(depots),src,snapshot(barrels)) end
            return plan(xp,"create:crafting/materials/experience_block",many(9,XP_NUGGET),
                math.min(limit,math.floor(amountIn(xp,XP_NUGGET)/9)),XP_BLOCK,barrels,true)
        end
    end
    local unpackPlanned={}
    do
        local unpack={
            {Reserve.zinc,Reserve.zincBlock,"create:crafting/materials/zinc_ingot_from_decompacting",#output.zinc>0},
            {Reserve.copper,Reserve.copperBlock,"minecraft:copper_ingot",#output.copper>0},
        }
        for _,r in ipairs(unpack) do
            local ingot,block,id,enabled=table.unpack(r)
            if enabled then
                jobs[#jobs+1]=function()
                    local short=deficits[ingot]-amountIn(src,ingot)
                    if short>0 and not unpackPlanned[ingot] and not blockedResults[ingot] then
                        -- Without a buffer use only whole conversions that fit the reserve deficits.
                        -- A remainder stays in storage as a block (loose ingots still refill normally).
                        local batches=(reserveHasBuffer and math.ceil(short/9) or math.floor(short/9))
                        return plan(src,id,{block},math.min(7,amountIn(src,block),batches),
                            ingot,reserveTargets[ingot],true,false,9)
                    end
                end
            end
        end
    end
    local brassJob
    if #vaults>0 then
        local r=allowedPins[Reserve.brass]
        brassJob=function()
            if not brassStock then
                local fromBasins=snapshot(output.basins) -- fallback if all staging Silos reject insertion
                for _,b in ipairs(fromBasins) do
                    for slot,item in pairs(b.slots) do if item.name~=Reserve.brass then b.slots[slot]=nil end end
                end
                brassStock=join(fromBasins,src)
            end
            return plan(brassStock,r.id,r.grid,math.min(limit,math.floor(amountIn(brassStock,Reserve.brass)/r.size)),
                r.result,function() return affinity(r.result) end,r.provisional)
        end
        jobs[#jobs+1]=brassJob
    end
    local netheriteJob
    if #chainTargets>0 then
            if os.clock()>=netheriteRecipe.nextAt and #workers>0 then
                local core=workers[1].core
                local detail=type(core.recipe)=="function" and probe(core.recipe,"minecraft:netherite_ingot")
                local grid,cost=netheriteGrid(detail)
                netheriteRecipe={grid=grid,cost=cost,nextAt=os.clock()+(grid and 60 or 15)}
            end
            netheriteJob=function()
                local grid=netheriteRecipe.grid or many(4,SCRAP,GOLD)
                local cost=netheriteRecipe.cost or {[SCRAP]=4,[GOLD]=4}
                return plan(src,"minecraft:netherite_ingot",grid,
                    math.min(limit,math.floor(amountIn(src,SCRAP)/cost[SCRAP]),math.floor(amountIn(src,GOLD)/cost[GOLD])),NETHERITE,chainTargets,true)
            end
            jobs[#jobs+1]=netheriteJob
            jobs[#jobs+1]=function()
                local gold=amountIn(src,GOLD)
                local demand=math.min(limit,math.floor(amountIn(src,SCRAP)/4))*4
                local need=CONFIG.gold_reserve+(gold<4 and demand or 0)
                if need>gold and not goldUnpackPlanned then
                    return plan(src,"minecraft:gold_ingot_from_gold_block",{GOLD_BLOCK},
                        math.min(7,amountIn(src,GOLD_BLOCK),math.ceil((need-gold)/9)),GOLD,chainTargets,true)
                end
            end
            jobs[#jobs+1]=function()
                return plan(src,"minecraft:netherite_scrap",{[10]=DEBRIS},math.min(limit,amountIn(src,DEBRIS)),SCRAP,chainTargets,false,true)
            end
    end
    -- Alloy can be stranded in a normal Vault. Read only this recipe's
    -- ingredient from there; it does not turn a normal Vault into storage.
    jobs[#jobs+1]=function()
        local alloy="create:andesite_alloy"
        local r=allowedPins[alloy]
        if not andesiteStock then
            local extra={}
            if os.clock()>=(Perf.nextAndesiteVault or 0) then
                Perf.nextAndesiteVault=os.clock()+CONFIG.logistics_interval
                extra=snapshot(output.normalVaults)
            end
            for _,entry in ipairs(extra) do
                for slot,item in pairs(entry.slots) do
                    if item.name~=alloy then entry.slots[slot]=nil end
                end
            end
            andesiteStock=join(src,extra)
        end
        return plan(andesiteStock,r.id,r.grid,math.min(limit,math.floor(amountIn(andesiteStock,alloy)/r.size)),
            r.result,function()return affinity(r.result) end,r.provisional)
    end
    if #vaults>0 then
        -- Continue the chain even when every input came from a Smart Vault.
        jobs[#jobs+1]=function()
            local r=allowedPins[NETHERITE]
            return plan(src,r.id,r.grid,math.min(limit,math.floor(amountIn(src,NETHERITE)/r.size)),r.result,function()return affinity(r.result) end,r.provisional)
        end
        for _,r in ipairs(activeRecipes()) do
            if r.item~=NETHERITE and r.item~=Reserve.brass and r.item~="create:andesite_alloy" then
            jobs[#jobs+1]=function()
                local total=math.max(0,amountIn(src,r.item)-(deficits[r.item] or 0))
                if r.item=="minecraft:coal" then
                    total=math.max(0,total-16) -- always keep fuel ready for incoming Debris
                end
                if r.item==GOLD then
                    local demand=math.min(limit*math.max(1,#workers)*4,
                        math.floor((amountIn(src,SCRAP)+amountIn(src,DEBRIS))/4)*4)
                    total=math.max(0,total-CONFIG.gold_reserve-demand)
                end
                local input=src
                return plan(input,r.id,r.grid,math.min(limit,math.floor(total/r.size)),r.result,function()return affinity(r.result) end,r.provisional)
            end
            end
        end
    end
    -- Sample all viable work before reserving ingredients so starvation is
    -- visible to the watchdog, even when there are fewer Cores than recipes.
    for _,build in ipairs(jobs) do build() end
    Perf.jobCount=#jobs
    local priorityTried=false
    local function dispatch(c,finishSerial)
        Perf.pulse()
        for i=0,#jobs do
            local p
            if i==0 then
                -- Reserve at most one priority turn every other sweep. Other
                -- work keeps its round-robin place even on a single Core.
                if netheriteJob and not priorityTried and Perf.sweep%2==0 then
                    priorityTried=true
                    p=netheriteJob()
                elseif brassJob and not priorityTried and Perf.sweep%2~=0 then
                    priorityTried=true
                    p=brassJob()
                elseif #jobs==0 then break end
            else
                if cursor>#jobs then cursor=1 end
                local build=jobs[cursor]
                cursor=cursor+1
                p=build()
            end
            if p and type(c.core.turboSmelt)~="function" then p.batch=math.min(p.batch,32) end
            local eligible,commit
            if p and not coreMaintenance[c.name] and not blockedResults[p.result]
                and (pinBlockedUntil[c.name..":"..p.id] or 0)<=os.clock() then
                eligible,commit=planRoom(p)
            end
            if eligible then
                local run,err=prepareJob(c,p)
                coreReport[c.name]=err or "processing "..p.id
                if run then
                    if commit then commit() end
                    if p.result==GOLD then goldUnpackPlanned=true end
                    if p.outputCount==9 then unpackPlanned[p.result]=true end
                    local w={core=c,p=p,run=run,job=supraJobs[c.name]}
                    work[#work+1]=w
                    Perf.scheduled=#work
                    return w
                else
                    pinBlockedUntil[c.name..":"..p.id]=os.clock()+5
                    recipeFaults[p.id]=err
                    Perf.recipe(p.id,p.result).fault=err
                    -- A rejected source must not stall unrelated recipes. Use the
                    -- next job only after every staged ingredient was returned.
                    if supraJobs[c.name] and not finishSerial(function() return finishSupra(c.core,c.name,lookup) end) then
                        -- A blocked return is local to this Core, not a reason to idle all other Cores.
                        break
                    end
                end
            end
        end
    end
    Perf.scheduled,Perf.inFlight=0,0
    local function perform(w,finishSerial)
        local c,p=w.core,w.p
        Perf.inFlight=Perf.inFlight+1
        Perf.peakInFlight=math.max(Perf.peakInFlight or 0,Perf.inFlight)
        local ok,n,err=pcall(w.run)
        if not ok then rethrowTerminated(n) end
        local reported=ok and n or 0
        local fault=ok and err or (not ok and tostring(n) or nil)
        Perf.pulse()
        finishSerial(function()
            if not finishSupra(c.core,c.name,lookup) then
                coreReport[c.name]="output or input return blocked: "..p.result
            else
                local actual=w.job.verified or 0
                if not fault and reported~=actual then fault="Core report disagrees with observed output" end
                coreReport[c.name]=fault or (actual.." x "..p.result)
                recipeFaults[p.id]=fault
                Perf.recipe(p.id,p.result).fault=fault
                if fault then pinBlockedUntil[c.name..":"..p.id]=os.clock()+5 end
            end
        end)
        Perf.inFlight=Perf.inFlight-1
    end
    runCorePipeline(workers,dispatch,perform)
    Perf.lastScheduled,Perf.lastAvailable=#work,#workers
    storeBlocks() -- re-read after crafting so no stale XP slot can be moved
    if doSort then Perf.affinity=nil end
    local nBlocked=#cores-#workers
    for _,w in ipairs(work) do if supraJobs[w.core.name] then nBlocked=nBlocked+1 end end
    supraMessage=("Cores %d used / %d ready / %d seen | %d Netherite Ingots"):format(
        #work,#cores-nBlocked,#cores,madeTotals[NETHERITE] or 0)
    if #barrels==0 then supraMessage=supraMessage.." | no XP barrel" end
    if #chainTargets==0 and (amountIn(src,DEBRIS)>0 or amountIn(src,SCRAP)>0) then
        supraMessage=supraMessage.." | need dedicated output silo for scrap"
    end
end

-- ===================== THREADS =====================
local message, messageTimer = "", 0

-- Read-only recipe tools: no inventory changes.
local browser, previous = nil, {}
local activeView,viewPage,viewPages="production",1,1
local function itemRows(items,production)
    local rows,seen,byName={},{},{}
    for _,item in ipairs(items) do byName[item.name]=item end
    local function add(id,label)
        if seen[id] or id==XP_BLOCK then return end
        seen[id]=true
        local stock=byName[id]
        rows[#rows+1]={id=id,label=(stock and stock.display) or label or prettyName(id),
            stock=stock and stock.count or 0,made=madeTotals[id] or 0,moved=routedTotals[id] or 0}
    end
    if production then for _,entry in ipairs(pinnedDisplay) do add(entry[1],entry[2]) end end
    local other={}
    for _,item in ipairs(items) do if not seen[item.name] and item.name~=XP_BLOCK then other[#other+1]=item end end
    table.sort(other,function(a,b)
        if a.display:lower()==b.display:lower() then return a.name<b.name end
        return a.display:lower()<b.display:lower()
    end)
    for _,item in ipairs(other) do add(item.name,item.display) end
    if production then
        local output={}
        for id in pairs(madeTotals) do if not seen[id] and id~=XP_BLOCK then output[#output+1]=id end end
        table.sort(output)
        for _,id in ipairs(output) do add(id) end
    end
    return rows
end
local function printProduction()
    local rows=itemRows(collectItems(getAllInventories()),true)
    print("Stock / Made / Moved from Core (since reboot)")
    for i=1,math.min(10,#rows) do
        local row=rows[i]
        print(("%s: %d / %d / %d"):format(row.label,row.stock,row.made,row.moved))
    end
    if #rows>10 then print("Other rows: inventory <name>; production shows the first ten.") end
end
local function inventorySearch(query)
    query=query:lower()
    local count=0
    for _,row in ipairs(itemRows(collectItems(getAllInventories()),true)) do
        if row.label:lower():find(query,1,true) or row.id:lower():find(query,1,true) then
            print(("%s [%s]: stock %d, made %d, moved %d"):format(row.label,row.id,row.stock,row.made,row.moved))
            count=count+1
        end
    end
    if count==0 then print("No matching item display name.") end
end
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

local function diagnose()
    local vaults,silos,barrels,ordinary,_,buffer,depots,output=getStorage()
    local function typeList(n) return table.concat({peripheral.getType(n)},",") end
    local function total(list,id)
        local n=0
        for _,e in ipairs(snapshot(list)) do
            for _,it in pairs(e.slots) do if it.name==id then n=n+it.count end end
        end
        return n
    end
    local chain=join(buffer and {buffer} or {},silos)
    print("== FACTORY DIAG / Reserve + GPU ==")
    print("Display: "..(gpuName or "native CC monitor"))
    local okSilo={}
    for _,v in ipairs(silos) do
        if type(v.peri.list)=="function" then okSilo[#okSilo+1]=v.name end
    end
    print(("Silo inventory %d/%d | CCUC inventory bridge: %s"):format(#okSilo,#silos,
        (function() for _,c in ipairs(getCores()) do
            if type(c.core.factoryInventoryKeys)=="function" then return "present" end
        end return "not visible" end)()))
    print(("Smart Vaults %d | Silos %d | loose-output targets %d | Cores %d (free %s) | XP barrels %d"):format(
        #vaults,#silos,#chain,#getCores(),Perf.free and tostring(Perf.free) or "n/a yet",#barrels))
    -- 64-reserve in chests
    for _,spec in ipairs({{"Zinc / normal chests",output.zinc,Reserve.zinc},
                          {"Copper / trapped chests",output.copper,Reserve.copper}}) do
        print(spec[1]..": "..#spec[2].." found")
        for _,e in ipairs(spec[2]) do
            local slots=readSlots(e.peri)
            local held,foreign=0,0
            for _,it in pairs(slots or {}) do
                if it.name==spec[3] then held=held+it.count else foreign=foreign+it.count end
            end
            print(("  %s [%s] %s/%d%s"):format(e.name,typeList(e.name),slots and held or "unreadable",
                CONFIG.reserve_size,foreign>0 and (" | "..foreign.." foreign items") or ""))
        end
        local stock=snapshot(join(ordinary,silos,vaults))
        Reserve.hide(stock,output)
        print("  surplus available elsewhere: "..amountIn(stock,spec[3]))
    end
    print("Reserve: "..Reserve.status)
    -- silo detection (loose output / crafting output)
    print("Silo / loose output: "..(buffer and buffer.name or "NONE chosen"))
    local siloSeen=false
    for _,n in ipairs(peripheral.getNames()) do
        local ty=typeList(n)
        if (n.." "..ty):lower():find("silo",1,true) then
            siloSeen=true
            local pw=peripheral.wrap(n)
            local m={}
            for _,k in ipairs({"list","size","pushItems","pullItems","getItemDetail"}) do
                if pw and type(pw[k])=="function" then m[#m+1]=k end
            end
            local role="NOT USED"
            for _,e in ipairs(silos) do
                if e.name==n then role=e.siloPushOnly and "silo (push-only)" or "silo" end
            end
            print(("  %s [%s] methods: %s -> %s"):format(n,ty,#m>0 and table.concat(m,",") or "none",role))
        end
    end
    if not siloSeen then print("  no peripheral with 'silo' in name/type on the wired network")
    elseif #silos>0 then
        local native=0
        for _,entry in ipairs(silos) do
            if type(entry.peri.list)=="function" then native=native+1 end
        end
        if native==0 then print("  All silos lack list(); a mod can be masking the native inventory API.") end
    end
    -- brass out of the Basins
    local brass=total(output.basins,Reserve.brass)
    print(("Brass in %d Basins: %d | block recipe needs 9 and a Smart Vault"):format(#output.basins,brass))
    -- andesite alloy blocks
    local alloy="create:andesite_alloy"
    print(("Andesite Alloy: %d in storage, %d in normal vaults"):format(
        total(join(ordinary,silos,vaults),alloy),total(output.normalVaults,alloy)))
    local reasons={}
    if #vaults==0 then
        reasons[#reasons+1]="NO Smart Vault detected - blocks are neither crafted nor stored"
        for _,v in ipairs(output.normalVaults) do reasons[#reasons+1]="  treated as normal vault: "..v.name.." ["..typeList(v.name).."]" end
        reasons[#reasons+1]="  fix: CONFIG.supra_vault_names = {\"<exact name>\"}"
    end
    if #getCores()==0 then reasons[#reasons+1]="NO Supra Core found" end
    if #getCores()>0 and Perf.free==0 then reasons[#reasons+1]="NO free Core (occupied/blocked)" end
    if #chain==0 then reasons[#reasons+1]="no silo/buffer for loose items (foreign items cannot leave the reserve chests)" end
    for _,c in ipairs(getCores()) do reasons[#reasons+1]="Core "..c.name..": "..(coreReport[c.name] or "waiting") end
    for _,id in ipairs({"create:crafting/materials/brass_block_from_compacting","create:crafting/materials/andesite_alloy_block"}) do
        local r=Perf.plans[id]
        if r and (r.blocked or r.fault) then reasons[#reasons+1]=id..": "..tostring(r.blocked or r.fault) end
    end
    if #reasons==0 then reasons[1]="no blocker found" end
    for _,l in ipairs(reasons) do print("  "..l) end
    print("Unknown inventories (no writes): "..#output.quarantined)
    for _,v in ipairs(output.quarantined) do print("  "..v.name.." ["..typeList(v.name).."]") end
end

-- Only auto-arm a unique physically adjacent Tom's timer. A timer
-- anywhere on a wired network might reboot somebody else's computer.
local hardwareWdt={enabled=true,status="not connected"}
if settings and settings.get then
    hardwareWdt.enabled=settings.get("kinetra.factory.wdt_enabled")~=false
end
function hardwareWdt.find()
    local name,device
    for _,side in ipairs({"left","right","top","bottom","front","back"}) do
        if peripheral.hasType(side,"tm_wdt") then
            local p=peripheral.wrap(side)
            if p and p.reset and p.getTimeout and p.setTimeout and p.isEnabled and p.setEnabled then
                if device then return nil,nil,"multiple directly attached Tom's timers" end
                name,device=side,p
            end
        end
    end
    if device then return name,device end
    return nil,nil,"no directly attached Tom's timer"
end
function hardwareWdt.disarm()
    local p,side=hardwareWdt.device,hardwareWdt.side
    hardwareWdt.device,hardwareWdt.side=nil,nil
    if not p or not side or not peripheral.hasType(side,"tm_wdt") then return end
    local ok,err=pcall(function()
        if p.getTimeout()==CONFIG.watchdog_ticks and p.isEnabled() then p.setEnabled(false) end
    end)
    if not ok then print("Watchdog could not be disabled: "..tostring(err)) end
end
function hardwareWdt.step()
    if not hardwareWdt.enabled then hardwareWdt.status="off";return end
    local side,p,why=hardwareWdt.find()
    if not p or (hardwareWdt.side and side~=hardwareWdt.side) then
        hardwareWdt.disarm()
    end
    if not p then hardwareWdt.status=why;return end
    if os.clock()-Perf.heartbeat>CONFIG.worker_timeout then
        hardwareWdt.status="crafting worker stalled; heartbeat suspended"
        return
    end
    local running,ticks=p.isEnabled(),p.getTimeout()
    if running and ticks~=CONFIG.watchdog_ticks then
        hardwareWdt.status="timer already active with another timeout; left unchanged"
        hardwareWdt.device,hardwareWdt.side=nil,nil
        return
    end
    if not running then
        -- Tom's schedules these changes on the server thread. Confirm the
        -- timeout on the next pass before arming.
        if ticks~=CONFIG.watchdog_ticks then
            p.setTimeout(CONFIG.watchdog_ticks)
            hardwareWdt.status="setting 120-second timeout"
            return
        end
        p.setEnabled(true)
    end
    p.reset()
    hardwareWdt.device,hardwareWdt.side=p,side
    hardwareWdt.status="armed on "..side.." (120s)"
end
function hardwareWdt.loop()
    local last
    while true do
        local ok,err=pcall(hardwareWdt.step)
        if not ok then rethrowTerminated(err);hardwareWdt.status="error: "..tostring(err) end
        if hardwareWdt.status~=last then
            print("[Tom's watchdog] "..hardwareWdt.status);last=hardwareWdt.status
        end
        sleep(CONFIG.watchdog_feed)
    end
end
function hardwareWdt.command(line)
    if line=="watchdog off" or line=="watchdog on" then
        hardwareWdt.enabled=line=="watchdog on"
        if settings and settings.set and settings.save then
            settings.set("kinetra.factory.wdt_enabled",hardwareWdt.enabled);settings.save()
        end
        if not hardwareWdt.enabled then hardwareWdt.disarm();hardwareWdt.status="off" end
    end
    print("Tom's watchdog: "..hardwareWdt.status)
end

local function inputThreadBody()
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
            elseif line=="watchdog" or line=="watchdog off" or line=="watchdog on" then
                hardwareWdt.command(line)
            elseif line=="gpu" or line:match("^gpu%s+") then
                displayStats.gpuCommand(line)
            elseif line=="monitor-reconnect" then
                local previousGpu=gpu
                gpu,gpuName,nextGpuTry=nil,nil,0
                if previousGpu and previousGpu.drop then pcall(previousGpu.drop) end
                print("Display detection will run on the next refresh.")
            elseif line:match("^core%-recover%s+%S+") then
                local name,mode=line:match("^core%-recover%s+(%S+)%s*(%S*)%s*$")
                if name=="all" and (mode=="" or mode=="apply") then print(recoverAllPacks(mode=="apply"))
                elseif name and (mode=="" or mode=="apply") then print(reclaimCore(name,mode=="apply"))
                else print("Usage: core-recover <exact wired name> [apply]") end
            elseif line=="diag-short" then
                local va,si,_,_,_,_,_,out=getStorage()
                local ok=0 for _,v in ipairs(si) do if type(v.peri.list)=="function" then ok=ok+1 end end
                print(("Silos readable %d/%d | Smart Vaults %d | Basins %d"):format(ok,#si,#va,#out.basins))
                print(("Cores %d | used last sweep %d/%d free | in flight %d | peak %d"):format(
                    #getCores(),Perf.lastScheduled or 0,Perf.lastAvailable or 0,Perf.inFlight or 0,Perf.peakInFlight or 0))
                print(("Checks: Basin %d / reserves %d | Brass %d ingots / %d blocks"):format(
                    Perf.basinChecks or 0,Perf.reserveChecks or 0,Perf.brassCollected or 0,madeTotals["create:brass_block"] or 0))
                print(("Scrap %d | gold %d | netherite made %d"):format(Perf.stock.scrap or 0,Perf.stock.gold or 0,madeTotals[NETHERITE] or 0))
                local count=0
                for _,id in ipairs({"minecraft:netherite_ingot","create:crafting/materials/brass_block_from_compacting","create:crafting/materials/andesite_alloy_block"}) do
                    if recipeFaults[id] then print(recipeFaults[id]);count=count+1 end
                end
                if count==0 then
                    for _,c in ipairs(getCores()) do
                        local state=coreReport[c.name]
                        if state and state~="ready" then print(c.name..": "..state);break end
                    end
                end
            elseif line=="diag" then
                diagnose()
            elseif line=="storage-status" then
                local vaults,silos,barrels,inbound,_,_,depots,output=getStorage()
                local function report(label,entries)
                    print(label..": "..#entries)
                    for _,v in ipairs(entries) do
                        local list=readSlots(v.peri)
                        print("  "..v.name..(v.siloPushOnly and " [push from source only]" or (list and "" or " [not readable]")))
                    end
                end
                report("Smart Vaults",vaults);report("Normal Vaults (no insertion)",output.normalVaults)
                report("Basins (no insertion)",output.basins)
                print("Foreign-item cleanup: automatic for all connected Basins")
                report("Silos",silos);report("XP depots",depots)
                report("XP barrels",barrels);report("Inbound",inbound)
                report("Zinc reserve chests",output.zinc);report("Copper reserve chests",output.copper)
                report("Unknown inventories (no writes)",output.quarantined)
                print(lastStoreMessage)
                print(vaultSummary)
            elseif line=="buffer" or line:match("^buffer%s+") then
                local wanted=line:match("^buffer%s+(%S+)%s*$")
                local _,silos,_,chests,_,current,_,storageOutput=getStorage()
                if not wanted then
                    print("Dedicated loose output: "..(current and current.name or "no connected silo or dedicated chest"))
                    for _,v in ipairs(chests) do
                        if v.bufferCandidate then print("  Candidate (only if dedicated, not a feed): "..v.name) end
                    end
                    print("Use buffer <name> only for a chest with no feed into the mixer. buffer auto resets to silos.")
                else
                    local valid=wanted=="auto"
                    for _,v in ipairs(join(silos,chests)) do
                        if v.name==wanted and (v.writeRole=="silo" or (v.bufferCandidate and
                            (not v.reserveItem or #storageOutput.zinc>CONFIG.expected_zinc_chests))) then valid=true end
                    end
                    if valid then
                        CONFIG.process_buffer_name=wanted=="auto" and "" or wanted
                        if settings and settings.set and settings.save then
                            pcall(settings.set,bufferSetting,CONFIG.process_buffer_name)
                            pcall(settings.save)
                        end
                        os.queueEvent("factory_basin_rescan")
                        os.queueEvent("factory_reserve_rescan")
                        Perf.nextSort=0
                        print(wanted=="auto" and "Output: automatic silos" or "Dedicated output: "..wanted)
                    else print("Unsafe or disconnected buffer; mixer feeds and normal Vaults are not allowed.") end
                end
            elseif line=="transfers" then
                print("Loose output: "..(#(Perf.chainNames or {})>0 and table.concat(Perf.chainNames,", ") or "no dedicated silo/buffer"))
                for _,entry in ipairs(Perf.transferHistory or {}) do print(entry) end
                if Perf.lastDenied then print(Perf.lastDenied) end
            elseif line=="brass-basin" then
                print(Perf.mixerStatus or "Waiting for first Basin scan")
                local _,_,_,_,_,_,_,report=getStorage()
                for _,b in ipairs(report.basins) do print("Basin: "..b.name) end
                print("brass-basin <exact wired name> | brass-basin off")
            elseif line:match("^brass%-basin%s+%S+$") then
                local wanted=line:match("^brass%-basin%s+(%S+)$")
                local _,_,_,_,_,_,_,report=getStorage()
                local nextNames={}
                local found=wanted=="off"
                for _,b in ipairs(report.basins) do if b.name==wanted then found=true end end
                if found then
                    if wanted~="off" then
                        for _,n in ipairs(CONFIG.brass_feed_basins) do nextNames[#nextNames+1]=n end
                        if not namedSet(nextNames)[wanted] then nextNames[#nextNames+1]=wanted end
                    end
                    CONFIG.brass_feed_basins=nextNames
                    if settings and settings.set and settings.save then
                        settings.set(mixer.setting,nextNames);settings.save()
                    end
                    os.queueEvent("factory_basin_rescan")
                    print(wanted=="off" and "Direct Brass feed off" or ("Brass feed enabled: "..wanted))
                else print("Not a visible Basin: "..wanted) end
            elseif line=="watchdog" then
                print(Reserve.status)
                print(Perf.mixerStatus or "Brass feed: waiting")
                print(Perf.basinStatus or "Basins: waiting for first scan")
                if Perf.lastDenied then print(Perf.lastDenied) end
                local label,_,issues=Perf.diagnostic()
                print(label)
                print("Verified ingots: "..(madeTotals[NETHERITE] or 0).."; routed: "..(routedTotals[NETHERITE] or 0))
                print(("Available: %d scraps | %d gold ingots"):format(Perf.stock.scrap or 0,Perf.stock.gold or 0))
                for _,v in ipairs(issues) do
                    print(prettyName(v.result or v.id)..": "..tostring(v.why).." ("..math.floor(v.age or 0).."s); "..tostring(v.id))
                end
            elseif line=="core-status" then
                print(supraMessage)
                for _,c in ipairs(getCores()) do print(c.name..": "..(coreReport[c.name] or "waiting")) end
                print("Gold ingot reserve: "..CONFIG.gold_reserve)
                local failures={}
                for id in pairs(recipeFaults) do failures[#failures+1]=id end
                table.sort(failures)
                for i=1,math.min(8,#failures) do print(recipeFaults[failures[i]]) end
            elseif line=="production" then
                browser,previous=nil,{}
                activeView,viewPage="production",1
                displayStats.page,displayStats.pageClock=1,nil
                printProduction()
            elseif line:match("^inventory%s+.+") then inventorySearch(line:match("^inventory%s+(.+)"))
            elseif line=="inventory" then
                browser,previous=nil,{}
                activeView,viewPage="inventory",1
                displayStats.page,displayStats.pageClock=1,nil
            elseif line=="next" and not browser then
                displayStats.page=math.min(displayStats.pageCount or 1,(displayStats.page or 1)+1)
                displayStats.pageClock=os.clock()+25
            elseif line=="prev" and not browser then
                displayStats.page=math.max(1,(displayStats.page or 1)-1)
                displayStats.pageClock=os.clock()+25
            elseif line=="next" and browser then
                local old=browser
                local limit=old.visibleRows or 8
                if old.subpage+limit<=#old.page.rows then
                    old.subpage=old.subpage+limit
                    for i=old.subpage,math.min(#old.page.rows,old.subpage+limit-1) do print(old.page.rows[i].id) end
                elseif old.page.nextOffset>=0 and openRecipes(old.query,old.page.nextOffset) then
                    if browser.provider==old.provider then
                        previous[#previous+1]={offset=old.offset,subpage=old.subpage}
                    end
                end
            elseif line=="prev" and browser then
                local old=browser
                if old.subpage>1 then
                    local limit=old.visibleRows or 8
                    old.subpage=math.max(1,old.subpage-limit)
                    for i=old.subpage,math.min(#old.page.rows,old.subpage+limit-1) do print(old.page.rows[i].id) end
                elseif #previous>0 then
                    local back=previous[#previous]
                    if openRecipes(old.query,back.offset,back.subpage) then previous[#previous]=nil end
                end
            elseif id then showRecipe(id)
            elseif line=="orders" then
                print(lastOrder)
                print("Queued: "..#orders.." | Output: "..tostring(activeOrderOutput() or "not set"))
                print("order 64 Diamond Blocks | order-output <wired name>")
            elseif line=="order-output" then
                local chosen=activeOrderOutput()
                print("Brass Depot: "..chosen..(validOrderOutput(chosen) and " (connected)" or " (not visible from this computer)"))
                for _,n in ipairs(peripheral.getNames()) do
                    if validOrderOutput(n) and n~=CONFIG.process_buffer_name then print("  "..n) end
                end
            elseif line:match("^order%-output%s+%S+$") then
                local target=line:match("^order%-output%s+(%S+)$")
                local _,msg=setOrderOutput(target)
                print(msg)
            elseif (name and amt) or line:match("^order%s+%d+%s+%S") then
                local count,query=amt,name
                if not (count and query) then count,query=line:match("^order%s+(%d+)%s+(.-)%s*$") end
                count=tonumber(count)
                local dest=activeOrderOutput()
                if not validOrderOutput(dest) then
                    print("Brass Depot not visible: "..dest)
                    print("Check both wired modems are enabled and on the same network.")
                elseif not count or count<1 or count>4096 then print("Choose a quantity from 1 to 4096.")
                elseif #query>100 then print("Item name is too long.")
                elseif #orders>=16 then print("Order queue full.")
                else
                    orderSerial=orderSerial+1
                    orders[#orders+1]={number=orderSerial,query=query,amount=count,destination=dest}
                    print(("Queued order #%d: %d x %s"):format(orderSerial,count,query))
                end
            else
                message = "Syntax: order 64 Iron Ingots"
                messageTimer = 4
            end
        end
    end
end

-- One bad command or one failed pass must not end the other threads.
local function guarded(name,body)
    return function()
        while true do
            local ok,err=pcall(body)
            if ok then return end
            rethrowTerminated(err)
            print(name.." error: "..tostring(err))
            sleep(2)
        end
    end
end
local inputThread=guarded("Input",inputThreadBody)

local function autoStoreThread()
    sleep(1)
    while true do
        Perf.pulse()
        local ordered,problem=pcall(orderWorker)
        if not ordered then rethrowTerminated(problem);print("Order stopped: "..tostring(problem)) end
        Perf.sweep=Perf.sweep+1
        local before=Perf.epoch
        local ok,err=pcall(runSupraCore)
        if not ok then
            rethrowTerminated(err)
            supraMessage="Core: transfer error"
            if Perf.error~=tostring(err) then print("Supra Core: "..tostring(err)) end
            Perf.error=tostring(err)
        else Perf.error=nil end
        Perf.pulse()
        sleep(ok and Perf.epoch>before and CONFIG.supra_busy_interval or CONFIG.supra_interval)
    end
end

local function fit(label,width)
    local chars=math.max(1,math.floor(width/6))
    if #label<=chars then return label end
    return chars>=4 and label:sub(1,chars-3).."..." or label:sub(1,chars)
end
local frameStarted = false
function Perf.netherLine()
    if not Perf.netherDestination then return "Netherite: needs a dedicated output silo" end
    local qty=madeTotals[NETHERITE] or 0
    local moved=routedTotals[NETHERITE] or 0
    local state
    if (Perf.stock.scrap or 0)<4 then
        state=(Perf.stock.debris or 0)>0 and "smelting debris" or "need scrap"
    elseif (Perf.stock.gold or 0)<4 then state="need gold"
    else state="ready to craft" end
    return ("Netherite: %d made / %d routed | %s"):format(qty,moved,state)
end
-- Keep full labels even on one-block monitors. A very long word is split
-- without cutting through a UTF-8 byte sequence.
function displayStats.wrap(label,width)
    local rest=tostring(label or ""):gsub("[%c]"," ")
    local out={}
    width=math.max(4,width)
    while #rest>width do
        local at=rest:sub(1,width+1):match("^.*() ")
        if at and at>1 then
            out[#out+1]=rest:sub(1,at-1)
            rest=rest:sub(at+1)
        else
            local cut=width
            while cut>1 and rest:byte(cut+1)>=128 and rest:byte(cut+1)<192 do cut=cut-1 end
            out[#out+1]=rest:sub(1,cut)
            rest=rest:sub(cut+1)
        end
    end
    out[#out+1]=rest
    return out
end
function displayStats.buildPages(rows,width,height,count)
    height,count=math.max(1,height),count or 1
    local pages={{{}}}
    local page,column=pages[1],1
    local function advance()
        if column>=count then
            page={}
            pages[#pages+1]=page
            column=0
        end
        column=column+1
        page[column]={}
    end
    for i,entry in ipairs(rows) do
        local name=displayStats.wrap(entry.label,width)
        local nums=displayStats.wrap(("Stock %d | Made %d"):format(entry.stock,entry.made),width)
        if #page[column]>0 and #page[column]+#name+#nums>height then advance() end
        for _,group in ipairs({name,nums}) do
            for _,label in ipairs(group) do
                if #page[column]>=height then advance() end
                local lines=page[column]
                lines[#lines+1]={label=label,stripe=i%2==0,stat=group==nums}
            end
        end
    end
    return pages
end

function displayStats.currentPage(width,height,count,footer)
    local stock=displayStats.items or {}
    local key=("%s:%d:%d:%d:%d"):format(activeView,width,height,count,footer)
    if displayStats.pageItems~=stock or displayStats.pageKey~=key or not displayStats.pages then
        local rows=itemRows(stock,activeView=="production")
        local pages=displayStats.buildPages(rows,width,height,count)
        if #pages>1 and footer>0 then
            pages=displayStats.buildPages(rows,width,height-footer,count)
        elseif #pages==1 and count>1 and #rows>1 then
            -- Balance a single view instead of leaving a whole half blank.
            local lo,hi=1,height
            while lo<hi do
                local mid=math.floor((lo+hi)/2)
                if #displayStats.buildPages(rows,width,mid,count)==1 then hi=mid
                else lo=mid+1 end
            end
            pages=displayStats.buildPages(rows,width,lo,count)
        end
        if displayStats.pageKey~=key or #pages~=(displayStats.pageCount or 1) then
            displayStats.pageClock=nil
        end
        displayStats.pages=pages
        displayStats.pageItems,displayStats.pageKey=stock,key
    end
    local pages=displayStats.pages
    displayStats.pageCount=#pages
    displayStats.page=math.max(1,math.min(#pages,displayStats.page or 1))
    local now=os.clock()
    if #pages==1 then displayStats.pageClock=nil
    elseif not displayStats.pageClock then displayStats.pageClock=now+10
    elseif now>=displayStats.pageClock then
        displayStats.page=displayStats.page % #pages + 1
        displayStats.pageClock=now+10
    end
    return pages[displayStats.page],displayStats.page,#pages
end
local function drawFrame()
    if not display() then return end
    local w,h=gpu.getSize()
    if gpu.tomDevice and gpu.tomDevice.drawBuffer then
        return displayStats.tomOverview(gpu,w,h,Perf.diagnostic(),Perf.cores,Perf.blocks,
            itemRows(displayStats.items or {},activeView=="production"))
    end
    if type(w)=="number" and type(h)=="number" and w>0 and h>0 then screenW,screenH=w,h end
    frameStarted=true
    local status,color=Perf.diagnostic()
    local charW=gpu.fontWidth or 7
    local count=screenW>=(charW*24+24) and 2 or 1
    local gap=count==2 and 6 or 0
    local columnW=math.floor((screenW-gap)/count)
    local width=math.max(4,math.floor((columnW-10)/charW))
    local header=gpu.headerHeight or 13
    local spacing=gpu.lineHeight or 11
    local top=screenH>=math.max(80,header+4*spacing) and header+2*spacing or header+2
    local height=math.max(1,math.floor((screenH-top+1)/spacing))
    local columns,page,pages=displayStats.currentPage(width,height,count,height>=2 and 1 or 0)
    fill(BG)
    rect(0,0,screenW,header,PANEL)
    local title="FACTORY | "..(gpu.label or "GPU")
    if pages>1 then title=title..(" | %d/%d"):format(page,pages) end
    text(4,2,fit(title,screenW-8),ACCENT)
    if top>header+2 then
        text(4,header+1,fit(status,screenW-8),color)
        text(4,header+spacing,fit(("Cores %d | Blocks %d"):format(Perf.cores,Perf.blocks),screenW-8),GRAY)
    end
    if count==2 then rect(columnW+2,top-1,2,math.max(1,screenH-top),PANEL2) end
    for c,rows in ipairs(columns) do
        local x=(c-1)*(columnW+gap)
        for i,line in ipairs(rows) do
            if line.stripe then rect(x,top+(i-1)*spacing-1,columnW,spacing,PANEL2) end
        end
    end
    for c,rows in ipairs(columns) do
        local x=(c-1)*(columnW+gap)+5
        for i,line in ipairs(rows) do
            gpu.drawText(x,top+(i-1)*spacing,line.label,line.stat and GREEN or WHITE)
        end
    end
    if pages>1 and height>=2 then
        text(4,screenH-spacing+1,fit(("Auto 10s | Next / Prev | %d/%d"):format(page,pages),screenW-8),GRAY)
    end
    sync()
end

local function renderLoop()
    if CONFIG.display_backend=="native" then while true do sleep(30) end end
    local lastError, nextHint = "",0
    while true do
        local ok, err = pcall(drawFrame)
        if not ok then
            rethrowTerminated(err)
            gpu, gpuName, frameStarted = nil,nil,false
            if tostring(err) ~= lastError and os.clock() >= nextHint then
                print("Display unavailable: " .. tostring(err))
                lastError, nextHint = tostring(err),os.clock()+10
            end
        elseif not gpu and os.clock() >= nextHint then
            print((displayStats.gpuHint or "GPU unavailable.").." Using the native CC monitor if present.")
            nextHint = os.clock()+30
        end
        sleep(CONFIG.refresh_rate)
    end
end

local function displaySampler()
    while true do
        -- Slow or missing inventories must not stop redraws or crafting.
        local ok,items=pcall(collectItems,getAllInventories())
        if not ok then rethrowTerminated(items) end
        if ok then displayStats.items=items end
        local device=peripheral.find("Create_Stressometer") or stressometer
        if device then
            local ok,s,c=pcall(function() return device.getStress(),device.getStressCapacity() end)
            if not ok then rethrowTerminated(s) end
            if ok then displayStats.stress=tonumber(s) or 0;displayStats.capacity=tonumber(c) or 0 end
        else displayStats.stress,displayStats.capacity=0,0 end
        sleep(3)
    end
end

local function nativeFallback()
    local boundName
    local function draw()
        local name,m=CONFIG.native_monitor
        if name~="" then
            if peripheral.hasType(name,"monitor") then m=peripheral.wrap(name) end
        else
            local candidates={peripheral.find("monitor")}
            if #candidates==1 then m=candidates[1];name=peripheral.getName(m)
            else
                -- A directly connected monitor is less ambiguous than a room
                -- full of unrelated wired displays.
                for _,side in ipairs({"left","right","top","bottom","front","back"}) do
                    if peripheral.hasType(side,"monitor") then
                        if m then m=nil;break end
                        m=peripheral.wrap(side);name=side
                    end
                end
            end
        end
        if gpu then boundName=nil;return end
        if not m then boundName=nil;return end
        local scale=CONFIG.native_text_scale
        if type(m.setTextScale)=="function" and
            ((type(m.getTextScale)=="function" and m.getTextScale()~=scale) or boundName~=name) then
            m.setTextScale(scale)
        end
        boundName=name
        local w,h=m.getSize()
        local function row(y,line,fg,bg)
            if y>h or y<1 then return end
            m.setCursorPos(1,y)
            local value=tostring(line or ""):sub(1,w)
            value=value..string.rep(" ",w-#value)
            if m.blit then
                m.blit(value,string.rep(fg or "0",w),string.rep(bg or "f",w))
            else m.write(value) end
        end
        local headerRows=h>=8 and 3 or 1
        local count=w>=25 and 2 or 1
        local gap=count==2 and 3 or 0
        local width=math.max(4,math.floor((w-gap)/count))
        local footer=h>=5 and 1 or 0
        local columns,page,pages=displayStats.currentPage(width,math.max(1,h-headerRows),count,footer)
        local title=" FACTORY | CC"
        if pages>1 then title=title..(" | %d/%d"):format(page,pages) end
        row(1,title,"0","b")
        if headerRows>1 then
            local status,_,issues=Perf.diagnostic()
            row(2," "..status,#issues>0 and "4" or "b")
            row(3," "..Perf.netherLine(),"0")
        end
        local lastY=h-(pages>1 and footer or 0)
        for y=headerRows+1,lastY do
            displayStats.nativeRow(m,w,width,count,gap,columns,y,y-headerRows)
        end
        if pages>1 and footer>0 then row(h,(" Auto 10s | Next / Prev | %d/%d"):format(page,pages),"4","7") end
    end
    while true do
        local ok,err=pcall(draw)
        if not ok then rethrowTerminated(err);boundName=nil end
        sleep(2)
    end
end

local function watchdogBody()
    local last,nextNotice="",0
    while true do
        local status,color,issues=Perf.diagnostic()
        if color~=GREEN and #issues>0 and issues[1].why then status=status.." | "..issues[1].why end
        if color~=GREEN and status~=last and os.clock()>=nextNotice and
            (#issues>0 or os.clock()-Perf.started>=CONFIG.worker_timeout) then
            print("[Factory watchdog] "..status)
            last,nextNotice=status,os.clock()+10
        elseif color==GREEN then last="" end
        sleep(2)
    end
end

local function watchdogLoop()
    while true do
        local ok,err=pcall(watchdogBody)
        if ok then return end
        rethrowTerminated(err)
        print("Watchdog error: "..tostring(err))
        sleep(5)
    end
end

-- Start control immediately. Display initialization and vault scans can recover independently.
print("=== Create Factory Control | 2026-12-19 GPU ===")
print("Vault and Supra workers starting in background.")
local ok,why=pcall(parallel.waitForAny,inputThread,renderLoop,autoStoreThread,basinWorker,
    reserveWorker,recipeWorker,displaySampler,nativeFallback,watchdogLoop,hardwareWdt.loop)
hardwareWdt.disarm()
if not ok then error(why,0) end
