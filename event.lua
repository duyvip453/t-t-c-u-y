-- DUY_DUY_EVENT_MODULE_V1
-- duyvip453: file local event 1.lua -> GitHub event.lua.
-- Chỉ chứa logic tính năng, không dựng GUI/đọc config hoặc bật worker khi load.
-- ST-CORE / ST-INFO1 / ST-INFO2 / ST-PETS: dữ liệu bảng thống kê.
-- MS-*: logic Mystery Store; UI/config nằm riêng trong UI1.lua.
local features = {}
-- ============================================================================
-- [ST-CORE] BEGIN — chỉ đọc dữ liệu/tính toán, không tạo GUI hoặc worker.
do
local input = ...
if type(input)~="table" then input={} end
local clock = input.clock or os.clock
local startedAt = input.startedAt or clock()
local statsApi, base = nil, {}
local petCache, petCacheAt
local function statsDependencies()
    if statsApi then return statsApi end
    local lib=assert(game:GetService("ReplicatedStorage"):WaitForChild("Library",10),"Game Library unavailable")
    statsApi={
        save=require(lib.Client.Save), currency=require(lib.Client.CurrencyCmds),
        pets=require(lib.Client.PetCmds), eggs=require(lib.Client.EggCmds),
        directory=require(lib.Directory.Pets), items=require(lib.Items),
        calc=require(lib.Balancing.CalcPetPower), constants=require(lib.Balancing.Constants),
        store=require(lib.Client.MysteryStoreCmds),
        upgradeDefs=require(lib.Types.MysteryStore.Upgrades),
        upgrades=require(lib.Client.EventUpgradeCmds),
        storeButtons=require(lib.Util.MysteryStoreButtons),
        leaderboard=require(lib.Client.LeaderboardCmds),
        storeBoard2=lib.Util:FindFirstChild("MysteryStoreBoard2") and require(lib.Util.MysteryStoreBoard2),
        storeDecor=require(lib.Util.MysteryStoreDecor),
    }
    return statsApi
end
local function validNumber(value)
    return type(value)=="number" and value==value and value>-math.huge and value<math.huge
end
local function rate(value, key, now)
    if not validNumber(value) then return nil end
    if base[key]==nil then base[key]=value end
    local elapsed=math.max(0,now-startedAt)
    if elapsed<3600 then return nil end
    return (value-base[key])*3600/elapsed
end
local stats={}
features.Statistics=stats
-- [ST-CORE] END

-- ============================================================================
-- [ST-PETS] BEGIN — phân loại, gộp biến thể, chọn pet damage và cache mỗi5s.
function stats.ReadInventory()
    local now=clock()
    if petCache and now-petCacheAt<5 then return petCache end
    local api=statsDependencies()
    local data=api.save.Get()
    if not data or type(data.Inventory)~="table" then return nil end
    local rawPets=data.Inventory.Pet or {}
    if type(rawPets)~="table" then return nil end
    local rows,groups,powerGroups={}, {}, {}
    local counts={Huge=0,Titanic=0,Gargantuan=0}
    local best,bestPower
    local scanned=0
    for _,entry in pairs(table.clone(rawPets)) do
        scanned+=1
        if scanned%128==0 then task.wait() end
        local definition=api.directory[entry.id]
        if not definition then continue end
        local amount=validNumber(entry._am) and math.max(0,math.floor(entry._am)) or 1
        if amount==0 then continue end
        local kind=definition.gargantuan and "Gargantuan" or definition.titanic and "Titanic"
            or definition.huge and "Huge" or nil
        local key=tostring(entry.id)..":"..tostring(entry.pt or 0)..":"..tostring(entry.sh==true)
        if kind then
            counts[kind]+=amount
            local record=groups[key]
            if not record then
                local item=api.items.From("Pet",table.clone(entry))
                record={key=key,name=item:GetName(),icon=item:GetIcon(),kind=kind,amount=0}
                groups[key]=record
                rows[#rows+1]=record
            end
            record.amount+=amount
        elseif (definition.exclusiveLevel or 0)==0 then
            local record=powerGroups[key]
            if not record then
                local multiplier=api.constants.DamageMultipliers[entry.pt or 0] or 1
                if entry.sh==true then multiplier*=api.constants.ShinyDamageMultiplier end
                record={entry=entry,amount=0,power=api.calc(definition,multiplier),key=key}
                powerGroups[key]=record
            end
            record.amount+=amount
            if validNumber(record.power) and (not bestPower or record.power>bestPower
                or (record.power==bestPower and record.key<best.key)) then
                best,bestPower=record,record.power
            end
        end
    end
    local order={Gargantuan=1,Titanic=2,Huge=3}
    table.sort(rows,function(a,b)
        if order[a.kind]~=order[b.kind] then return order[a.kind]<order[b.kind] end
        if a.name~=b.name then return a.name<b.name end
        return a.key<b.key
    end)
    if best then
        local item=api.items.From("Pet",table.clone(best.entry))
        rows[#rows+1]={key="best:"..best.key,name=item:GetName(),icon=item:GetIcon(),
            kind="Best damage",amount=best.amount,power=bestPower}
    end
    local signature={}
    for _,row in ipairs(rows) do
        signature[#signature+1]=row.key.."|"..row.amount.."|"..row.name.."|"..tostring(row.icon)
    end
    petCache={rows=rows,counts=counts,signature=table.concat(signature,"\n")}
    petCacheAt=now
    for kind,value in pairs(counts) do if base[kind]==nil then base[kind]=value end end
    return petCache
end
-- [ST-PETS] END

-- ============================================================================
-- [ST-INFO1] BEGIN — coin/diamond, cấp nhà, cấp nâng cấp, slot và uptime.
local function readStoreProgress(api)
    local plot=api.store.Feature("Base").Plot()
    if not plot or plot:IsDestroyed() then return "X","X" end
    local level=api.storeButtons.Level(plot:Save("Level"))
    local tiers={}
    for _,track in ipairs(api.upgradeDefs.TRACKS) do
        local current=api.upgrades.GetTier(api.upgradeDefs.Id(track)) or 0
        local maximum=api.upgradeDefs.MaxTier(track)
        local label=api.upgradeDefs.ROWS[track].Name
        local value=maximum>0 and current>=maximum and "Max" or tostring(current)
        tiers[#tiers+1]=label..": "..value
    end
    return level,table.concat(tiers," | ")
end
function stats.ReadInfo1()
    local api=statsDependencies()
    local data=api.save.Get()
    if not data then return nil end
    local now=clock()
    local coins,diamonds=api.currency.Get("MysteryStoreCoins"),api.currency.Get("Diamonds")
    local level,upgradeText=readStoreProgress(api)
    local equipped=api.pets.GetEquipped()
    local petCount=0
    if type(equipped)=="table" then for _ in pairs(equipped) do petCount+=1 end end
    return {coins=coins,diamonds=diamonds,coinRate=rate(coins,"MysteryStoreCoins",now),
        diamondRate=rate(diamonds,"Diamonds",now),level=level,upgradeText=upgradeText,
        petSlots=api.pets.GetMaxEquipped(),equipped=petCount,eggSlots=api.eggs.GetMaxHatch(),
        elapsed=math.max(0,now-startedAt)}
end
-- [ST-INFO1] END

-- ============================================================================
-- [ST-INFO2] BEGIN — tổng pet hiếm và tốc độ trứng thực tế, không đếm lượt animation.
local eggBase,eggBaseAt,lastEggCount
-- Chỉ đọc cache leaderboard/save/plot; không request mạng từ bảng stats.
local eventBaselines={}
local function eventRate(key,value,now,scope)
    if not validNumber(value) then return nil end
    local baseline=eventBaselines[key]
    local reset=baseline and key~="rank" and value<baseline.last
    if not baseline or baseline.scope~=scope or reset or now-baseline.seen>=3600 then
        if key=="points" then eventBaselines.rank=nil end
        eventBaselines[key]={value=value,last=value,seen=now,deadline=now+3600,scope=scope}
        return nil
    end
    if now>=baseline.deadline then
        baseline.completed=value-baseline.value
        baseline.value=value
        baseline.deadline+=3600
    end
    baseline.last=value
    baseline.seen=now
    return baseline.completed
end
-- [ST-BOOSTS] ID hiệu lực đã xác minh; không dùng số lượng consumable làm timer.
local function readBoostTimers(api,data)
    local snapshot=data and data.Boosts
    local result={}
    for _,family in ipairs({"CustomerRarity","BoxDrops"}) do
        local tiers={}
        -- Bậc cao chạy trước; chỉ đọc bậc thấp khi bậc cao đã hết.
        for tier=2,1,-1 do
            local id="MysteryStore"..family..tier
            local seconds
            if api.boostTimeLeft then
                local ok,value=pcall(api.boostTimeLeft,id)
                if ok and validNumber(value) then seconds=math.max(0,value) end
            end
            local entry=type(snapshot)=="table" and snapshot[id]
            -- Dự phòng đọc đúng schema native; lấy remaining lớn nhất như GetTimer.
            if seconds==nil and type(snapshot)=="table" then
                if entry==nil then
                    seconds=0
                elseif type(entry)=="table" then
                    local maximum,known=0,next(entry)==nil
                    for _,stack in pairs(entry) do
                        if type(stack)=="table" and validNumber(stack.remaining) then
                            maximum=math.max(maximum,stack.remaining)
                            known=true
                        end
                    end
                    if known then seconds=math.max(0,maximum) end
                end
            end
            tiers[tier]=seconds
            if seconds==nil or seconds>0 then break end
        end
        result[family]=tiers
    end
    return result
end
-- Timer chạy độc lập với scan pet/leaderboard; thiếu module lúc đầu vẫn thử lại.
local boostApi,boostRetryAt
function stats.ReadBoostInfo()
    local lib=game:GetService("ReplicatedStorage"):FindFirstChild("Library")
    local client=lib and lib:FindFirstChild("Client")
    boostApi=boostApi or {}
    if client and (not boostApi.save or not boostApi.boostTimeLeft)
        and (not boostRetryAt or clock()>=boostRetryAt) then
        boostRetryAt=clock()+10
        for _,name in ipairs({"Save","BoostCmds"}) do
            local module=client:FindFirstChild(name)
            if module and module:IsA("ModuleScript") then
                local ok,commands=pcall(require,module)
                if ok and type(commands)=="table" then
                    if name=="Save" and type(commands.Get)=="function" then boostApi.save=commands end
                    if name=="BoostCmds" and type(commands.GetTimer)=="function" then
                        boostApi.boostTimeLeft=commands.GetTimer
                    end
                end
            end
        end
    end
    local ok,data=false,nil
    if boostApi.save then ok,data=pcall(boostApi.save.Get) end
    if not ok then data=nil end
    local timers=readBoostTimers(boostApi,data)
    local diagnostics={version="boost-timer-3",getter=boostApi.boostTimeLeft~=nil,
        saveReady=type(data)=="table",snapshotReady=type(data)=="table" and type(data.Boosts)=="table",
        unknown=timers.CustomerRarity[2]==nil or timers.BoxDrops[2]==nil}
    return {boostTimers=timers,diagnostics=diagnostics}
end
local function readEventInfo(api,data,now)
    local out={}
    -- Giữ contract cho UI cũ; UI mới đọc timer riêng trước các phần stats khác.
    out.boostTimers=readBoostTimers(boostApi or {},data)
    local plot=api.store.Feature("Base").Plot()
    if plot and not plot:IsDestroyed() then
        local defs=api.upgradeDefs
        local power=api.upgrades.GetPower(defs.Id("BoothSlots")) or 0
        out.boothCapacity=math.clamp(math.floor(defs.BOOTH_BASE+power),defs.BOOTH_BASE,defs.BOOTH_MAX)
        out.boothCount=0
        for _,entry in pairs(plot:Save("Booth") or {}) do
            if type(entry)=="table" and entry.Id then out.boothCount+=1 end
        end
        out.decorPercent=0
        for _,id in pairs(plot:Save("Plinths") or {}) do
            if type(id)=="string" then out.decorPercent+=api.storeDecor.Value(id) or 0 end
        end
    end
    -- U105 chuyển sang Top Tier Sellers; điểm và hạng phải cùng một board.
    -- Không dùng điểm U104 khi board mới chưa tải, kể cả điểm mới bằng 0.
    local boardDefs=api.storeBoard2
    local boardId=boardDefs and boardDefs.BOARD_ID or "MysteryStoreSales"
    local saveKey=boardDefs and boardDefs.SAVE_KEY or "SalePoints"
    local board=api.leaderboard.Get(boardId)
    local personal=board and board.LocalPlayer
    local own=data and data.InstanceVars and data.InstanceVars.MysteryStore
    local score=personal and personal.Score
    local savedPoints=own and own[saveKey]
    local useSave=validNumber(savedPoints)
    out.points=useSave and savedPoints or score
    out.pointRate=eventRate("points",out.points,now,boardId..(useSave and ":save" or ":board"))
    local rank=personal and personal.GlobalRank
    if validNumber(rank) and rank>=0 and rank==math.floor(rank) then
        out.rank=rank
        if rank>0 then out.rankRate=eventRate("rank",rank,now,boardId) end
    end
    local clan=own and own.ClanBoxPoints
    if type(clan)=="table" and type(clan.Earned)=="table" then
        local total=0
        for _,value in pairs(clan.Earned) do if validNumber(value) then total+=value end end
        out.clanPoints=total
        out.clanRate=eventRate("clan",total,now,clan.Battle)
    end
    return out
end
function stats.ReadInfo2()
    local inventory=stats.ReadInventory()
    if not inventory then return nil end
    local api=statsDependencies()
    local data=api.save.Get()
    local now=clock()
    local hatched=data and data.EggsHatched
    if validNumber(hatched) then
        if eggBase==nil then
            eggBase,eggBaseAt=hatched,now
        elseif lastEggCount and hatched<lastEggCount then
            -- Counter reset: đợi đủ một giờ dữ liệu mới, không hiện tốc độ âm.
            eggBase,eggBaseAt=hatched,now
        end
        lastEggCount=hatched
    end
    local eggRate
    if validNumber(hatched) and eggBaseAt and now-eggBaseAt>=3600 then
        eggRate=(hatched-eggBase)*3600/(now-eggBaseAt)
    end
    local out=readEventInfo(api,data,now)
    out.counts=inventory.counts;out.eggRate=eggRate;out.rates={}
    for kind,value in pairs(inventory.counts) do
        local growth=rate(value,kind,now)
        if growth and growth>0 then out.rates[kind]=growth end
    end
    return out
end
function stats.Start()
    stats.ReadInfo1()
    stats.ReadInventory()
    stats.ReadInfo2()
end
-- [ST-INFO2] END
end
-- [STATISTICS] END

-- CHỨC NĂNG MỚI: thêm khối riêng tại đây, trước return features.
-- ==================== EVENT STORE ====================
local eventStore=(function()
-- Mystery Store / duyvip453. UI và cấu hình nằm trong UI.lua.
-- MS-CORE | MS-MOVE | MS-ACTION | MS-REGISTER | MS-LEVEL | MS-DECOR
-- MS-COMBINE | MS-STOCK | MS-MERCHANT | MS-GIFT | MS-BOOST | MS-FARM | MS-OPTIMIZE | MS-WORKERS.
local features = {}
local environment = type(getgenv)=="function" and getgenv() or _G
local previous = environment.DuyDuy209MysteryStore
if previous and type(previous.Stop)=="function" then previous.Stop() end
local session = previous and previous.jobId==game.JobId and previous.session or {pending={},nextAt={}}
local controller: any = {active=true,jobId=game.JobId,session=session,flags={},jobs={},errors={},near={}}
environment.DuyDuy209MysteryStore = controller
local dependencies
local lease
local rainbow={busy=false,nextSend=0}
local gumball={nextAt=0,pending=nil,scope=nil}
local selectedBoxLocks,managedBoxLocks={},{}
local vipOnly=false
local refillTarget
local refillScope
local assigned = {}
local nativeFarm={owned=false,nextAttempt=0}
local workMetrics={targetScans=0,targetReads=0,bulkSends=0,taps=0,requests=0,rejected=0}
local kindNextAt={}
local nextCooldownSweep=0
local function trimCooldowns()
    local now=os.clock()
    if now<nextCooldownSweep then return end
    nextCooldownSweep=now+30
    -- UID đã dùng không cần giữ sau hạn; giữ nguyên pending và cooldown còn hiệu lực.
    for key,expires in pairs(session.nextAt) do
        if type(expires)~="number" or expires<=now then session.nextAt[key]=nil end
    end
end
local padContext
local movement={mode="teleport",timeout=45,version=0}
local boostSelection={CustomerRarity=true,BoxDrops=true}
local boxKeep: {[string]:number} = {["MysteryStore Box 3"]=0,["MysteryStore Box 4"]=0}
-- [MS-KEEP] Nhận ID thật từ game, không giới hạn cứng Epic/Legendary.
local function normalizeBoxKeep(values,current,boxes)
    assert(type(values)=="table","eventStore.keepBoxes cần là bảng số lượng giữ")
    local keep={}
    for rung=1,boxes.Count()do
        local box=boxes.Box(rung)
        keep[box.Id]=current[box.Id]or 0
    end
    for id,value in pairs(values)do
        assert(keep[id]~=nil,"keepBoxes không có box ID: "..tostring(id))
        local count=tonumber(value)
        assert(count and count>=0 and count<math.huge and count==math.floor(count),"Số hộp giữ cần là số nguyên >=0")
        keep[id]=count
    end
    return keep
end

-- ============================================================================
-- [MS-CORE] API chỉ nạp khi bật tính năng; load module không khởi tạo worker.
local function api()
    if dependencies then return dependencies end
    local library=game:GetService("ReplicatedStorage"):WaitForChild("Library",10)
    assert(library,"Mystery Store: Library unavailable")
    local client=library.Client
    local store=require(client.MysteryStoreCmds)
    dependencies={
        player=game:GetService("Players").LocalPlayer,
        store=store,base=store.Feature("Base"),pad=store.Feature("Pad"),
        save=require(client.Save),instancing=require(client.InstancingCmds),
        currency=require(client.CurrencyCmds),network=require(client.Network),
        upgrades=require(client.EventUpgradeCmds),
        upgradeDefs=require(library.Types.MysteryStore.Upgrades),
        definitions=require(library.Types.MysteryStore),
        buttons=require(library.Util.MysteryStoreButtons),
        boxes=require(library.Types.MysteryStore.Boxes),
        combine=require(library.Util.MysteryStoreCombine),
        decorDefs=require(library.Types.MysteryStore.Decor),
        decor=require(library.Util.MysteryStoreDecor),
        merchant=require(library.Util.MysteryStoreMerchant),
        items=require(library.Items),lootbox=require(client.LootboxCmds),
        consumables=require(client.ConsumableCmds),
        boostDefs=require(library.Util.MysteryStoreBoosts),
        playerPet=require(client.PlayerPet),pets=require(client.PetCmds),
        autoFarm=require(client.AutoFarmCmds),
        breaks=require(client.BreakableFrontend),
        instanceParent=require(library.Types.Breakables).ParentType.Instance,
    }
    return dependencies
end
local function report(key,message)
    message=message and tostring(message)
    if message and controller.errors[key]~=message then warn("[Mystery Store / "..key.."] "..message) end
    controller.errors[key]=message
end
local function enabled(flag)
    return controller.active and controller.flags[flag]==true
end
local function inventory(data,class)
    return data and ((data.Inventory and data.Inventory[class]) or data[class]) or {}
end
local function amount(data,class,id,uid)
    local total=0
    for key,item in pairs(inventory(data,class)) do
        if (not uid or uid==key) and item.id==id then total+=item._am or 1 end
    end
    return total
end
local function ownPlot(a)
    local p=a.base.Plot()
    if p and not p:IsDestroyed() and p:GetOwner()==a.player then return p end
    -- The single-player lookup can lag behind plot replication/streaming.
    for _,candidate in pairs(a.base.All()) do
        if not candidate:IsDestroyed() and candidate:GetOwner()==a.player then return candidate end
    end
end
local function context()
    local a=api()
    if a.instancing.GetInstanceID()~="MysteryStore" then return end
    local p=ownPlot(a)
    if not p or p:IsDestroyed() or p:GetOwner()~=a.player then return end
    local model=p:GetModel()
    local character=a.player.Character
    local root=character and character:FindFirstChild("HumanoidRootPart")
    local humanoid=character and character:FindFirstChildOfClass("Humanoid")
    local data=a.save.Get()
    if not model or not model.Parent or not root or not humanoid or humanoid.Health<=0 or not data then return end
    return {api=a,plot=p,model=model,character=character,root=root,data=data,
        scope=tostring(p.Id),level=a.buttons.Level(p:Save("Level")),
        coins=a.currency.Get("MysteryStoreCoins") or 0,
        own=(data.InstanceVars and data.InstanceVars.MysteryStore) or {}}
end
local function valid(c,flag)
    if not enabled(flag) then return false end
    local a=c.api
    local humanoid=c.character:FindFirstChildOfClass("Humanoid")
    return a.instancing.GetInstanceID()=="MysteryStore" and a.player.Character==c.character
        and humanoid and humanoid.Health>0 and c.root.Parent==c.character
        and c.plot==ownPlot(a) and not c.plot:IsDestroyed()
        and c.plot:GetModel()==c.model and c.model.Parent~=nil
end
local function tier(c,track)
    return c.api.upgrades.GetTier(c.api.upgradeDefs.Id(track)) or 0
end
local function partSpot(part)
    if part and part:IsA("BasePart") then return part.CFrame*CFrame.new(0,part.Size.Y/2+3,0) end
    if part and part:IsA("Model") then return part:GetPivot()*CFrame.new(0,3,0) end
    return nil
end
local function machineSpot(c,name)
    local machines=c.model:FindFirstChild("Interactable")
    machines=machines and machines:FindFirstChild("Machines")
    local machine=machines and machines:FindFirstChild(name)
    if not machine then return end
    return partSpot(machine:FindFirstChild("Pad",true)) or machine:GetPivot()*CFrame.new(0,3,0)
end

-- ============================================================================
-- [MS-MOVE] Một chủ vị trí; không trả nhân vật đã chết/đổi plot hoặc tự đi nơi khác.
-- [MS-STOCK-GATE] Chỉ chờ box 9 khi các box 2–8 thực sự đã khóa.
-- Kiểm tra kho hiện tại; hết box 9 thì rời pad, chờ đợt tiếp theo.
local function topSellerLocks(c)
    for rung=2,8 do
        if not c.api.definitions.BoxLocked(c.own.BoxLocks,rung) then return false end
    end
    return true
end
-- [MS-BOOTH-REFILL] Giữ ít nhất một box 7, 8, 9 trên booth, bổ sung từng loại.
local function boothRefillPlan(c)
    local counts={[7]=0,[8]=0,[9]=0}
    local booth=c.plot:Save("Booth") or {}
    for _,entry in pairs(booth) do
        if type(entry)=="table" then
            local rung=c.api.boxes.Index(entry.Id)
            if counts[rung]~=nil then counts[rung]+=1 end
        end
    end
    local available={[7]=0,[8]=0,[9]=0}
    for _,item in pairs(inventory(c.data,"Lootbox")) do
        local rung=c.api.boxes.Index(item.id)
        if available[rung]~=nil and not item._lk then available[rung]+=item._am or 1 end
    end
    if refillScope~=c.scope then refillScope=c.scope;refillTarget=nil end
    if refillTarget and (counts[refillTarget]>0 or available[refillTarget]<=0) then refillTarget=nil end
    if not refillTarget then
        for rung=9,7,-1 do
            if counts[rung]==0 and available[rung]>0 then refillTarget=rung;break end
        end
    end
    return {counts=counts,target=refillTarget,booth=booth}
end
local function refillLocksReady(c,target)
    for rung=c.api.definitions.LOCKABLE_FROM,c.api.boxes.Count() do
        if c.api.definitions.BoxLocked(c.own.BoxLocks,rung)~=(rung~=target) then return false end
    end
    return true
end
local function combineReserve(id)
    local keep=boxKeep[id] or 0
    if vipOnly and (id=="MysteryStore Box 7" or id=="MysteryStore Box 8") then keep=math.max(keep,1) end
    return keep
end
local function stockReady(c)
    if vipOnly then
        local target=boothRefillPlan(c).target
        return target~=nil and refillLocksReady(c,target) and not c.api.pad.BoothFull()
    end
    if not topSellerLocks(c) then return true end
    if c.api.definitions.BoxLocked(c.own.BoxLocks,9) then return false end
    local id=c.api.boxes.Box(9).Id
    for _,item in pairs(inventory(c.data,"Lootbox")) do
        if item.id==id and not item._lk and (item._am or 1)>0 then return true end
    end
    return false
end
local function wantsPad(c)
    if rainbow.busy then return false end
    return enabled("EventStoreFastFarm") and enabled("EventStoreAutoStock") and stockReady(c)
end
local function nativeMatches(c)
    local a=c.api.autoFarm
    if not a.IsEnabled() or a.GetTargetParentId()~="MysteryStore" then return false end
    local start=a.GetStartingPosition()
    local landing=c.api.base.ZoneLanding(c.plot)
    return start~=nil and landing~=nil and (start-landing.Position).Magnitude<=80
end
local function padHome(c)
    if wantsPad(c) and nativeMatches(c) then return partSpot(c.model:FindFirstChild("StockPad")) end
end
local function releaseNativeFarm()
    local a=nativeFarm.commands
    if nativeFarm.owned and a and a.IsEnabled() then
        local start=a.GetStartingPosition()
        -- Không tắt auto farm mà người dùng đã đổi sang khu khác sau đó.
        if a.GetTargetParentId()=="MysteryStore" and start and nativeFarm.start
            and (start-nativeFarm.start).Magnitude<1 then a.Disable() end
    end
    nativeFarm={owned=false,nextAttempt=0}
end
local function leaveOwnedPad()
    local c=padContext
    padContext=nil
    if not c or c.api.instancing.GetInstanceID()~="MysteryStore" or c.api.player.Character~=c.character
        or c.plot:IsDestroyed() or ownPlot(c.api)~=c.plot or not c.root.Parent then return end
    local landing=c.api.base.ZoneLanding(c.plot)
    if not landing then return end
    if lease and lease.context.scope==c.scope then lease.back=landing end
    if c.api.pad.OnPad() then
        if movement.mode=="walk" then
            local h=c.character:FindFirstChildOfClass("Humanoid")
            if h then h:MoveTo(landing.Position) end
        else c.character:PivotTo(landing) end
    end
end
local travel
local function releaseLease(owned)
    if owned and lease~=owned then return end
    local old=lease
    if not old then return end
    local c=old.context
    local humanoid=c.character:FindFirstChildOfClass("Humanoid")
    if c.api.instancing.GetInstanceID()=="MysteryStore" and c.api.player.Character==c.character
        and humanoid and humanoid.Health>0
        and not c.plot:IsDestroyed() and ownPlot(c.api)==c.plot and c.plot:GetModel()==c.model
        and c.root.Parent==c.character and (c.root.Position-old.destination.Position).Magnitude<9
        and old.version==movement.version then
        local back=padHome(c) or old.back
        if old.mode=="walk" then
            if valid(c,old.flag) then travel(c,old.flag,back,old) end
        elseif (c.root.Position-back.Position).Magnitude>2 then c.character:PivotTo(back) end
    end
    if old.mode=="walk" and humanoid and c.root.Parent==c.character then humanoid:MoveTo(c.root.Position) end
    if lease==old then lease=nil end
end
travel=function(c,flag,spot,owned)
    if not valid(c,flag) or lease~=owned or owned.version~=movement.version then return false end
    if owned.mode=="teleport" then
        if (c.root.Position-spot.Position).Magnitude>2 then
            c.root.AssemblyLinearVelocity=Vector3.zero
            c.character:PivotTo(spot)
            task.wait(0.2)
        end
        return valid(c,flag) and lease==owned and owned.version==movement.version
    end
    local humanoid=c.character:FindFirstChildOfClass("Humanoid")
    if not humanoid then return false end
    local service=c.api.pathfinding or game:GetService("PathfindingService")
    local path=service:CreatePath({AgentCanJump=true,WaypointSpacing=5})
    local ok=pcall(path.ComputeAsync,path,c.root.Position,spot.Position)
    if not valid(c,flag) or lease~=owned or owned.version~=movement.version then return false end
    if not ok or path.Status~=Enum.PathStatus.Success then
        report("movement","Không tìm được đường chạy bộ; chưa gửi thao tác.")
        return false
    end
    local deadline=os.clock()+movement.timeout
    for _,waypoint in ipairs(path:GetWaypoints()) do
        if not valid(c,flag) or lease~=owned or owned.version~=movement.version then return false end
        if waypoint.Action==Enum.PathWaypointAction.Jump then humanoid.Jump=true end
        humanoid:MoveTo(waypoint.Position)
        local segmentDeadline=math.min(deadline,os.clock()+8)
        while (c.root.Position-waypoint.Position).Magnitude>3 do
            if not valid(c,flag) or lease~=owned or owned.version~=movement.version then return false end
            if os.clock()>=segmentDeadline then
                humanoid:MoveTo(c.root.Position)
                report("movement","Chạy bộ bị kẹt hoặc hết thời gian; chưa gửi thao tác.")
                return false
            end
            task.wait(0.1)
        end
    end
    report("movement",nil)
    return valid(c,flag) and lease==owned and owned.version==movement.version
        and (c.root.Position-spot.Position).Magnitude<=5
end
local function approach(c,flag,spot)
    if not spot or lease or not valid(c,flag) then return false end
    local back=c.character:GetPivot()
    if enabled("EventStoreAutoCombine") and c.api.pad.OnPad() and not padHome(c) then back=c.api.base.ZoneLanding(c.plot) or back end
    lease={context=c,flag=flag,back=back,destination=spot,mode=movement.mode,version=movement.version}
    return travel(c,flag,spot,lease)
end

-- ============================================================================
-- [MS-ACTION] Khóa request trước Invoke; xác nhận bằng dữ liệu server, không UI giả.
local function confirmed(p,c)
    if p.scope~=c.scope then return true end
    if p.kind=="level" then return c.level>=p.want end
    if p.kind=="register" then return tier(c,p.track)>=p.want end
    if p.kind=="decor" then
        local placed=c.plot:Save("Plinths") or {}
        return (placed[tostring(p.slot)] or placed[p.slot])==p.id
    end
    if p.kind=="unlock" then
        return c.api.definitions.BoxLocked(c.own.BoxLocks,p.rung)==(p.locked==true)
    end
    if p.kind=="unstock" then
        local entry=(c.plot:Save("Booth") or {})[p.slot]
        return not entry or entry.Uid~=p.uid
    end
    if p.kind=="combine" or p.kind=="gift" then return amount(c.data,"Lootbox",p.id,p.uid)<p.before end
    if p.kind=="boost" then return amount(c.data,"Consumable",p.id,p.uid)<p.before end
    if p.kind=="merchant" then
        if amount(c.data,"Misc",p.id)>p.before then return true end
        local shelf=controller.offers and controller.offers.MysteryStoreDecorMerchant
        local offer=shelf and shelf.Seed==p.seed and shelf.Offers and shelf.Offers[tostring(p.slot)]
        return offer and offer.Stock<p.stock or false
    end
    return false
end
local function waiting(channel,c)
    local p=session.pending[channel]
    if not p then return false end
    if confirmed(p,c) then session.pending[channel]=nil;return false end
    if os.clock()-p.at<12 then return true end
    session.pending[channel]=nil
    session.nextAt[p.key]=os.clock()+5
    report(p.kind,"Chưa thấy dữ liệu xác nhận; giãn nhịp trước khi thử lại.")
    return false
end
local function distanceError(message)
    local s=tostring(message or ""):lower()
    return s:find("distance",1,true) or s:find("too far",1,true) or s:find("closer",1,true)
        or s:find("near the",1,true) or s:find("stand on",1,true) or s:find("nearby",1,true)
        or s:find("not enough space",1,true)
        or s:find("near ",1,true) or s:find("inside your",1,true)
        or s:find("your own store",1,true) or s:find("step on",1,true)
end
local function dispatch(c,flag,p,send,check,spot,forceNear,channel)
    channel=channel or "main"
    if (lease and channel~="boost") or not valid(c,flag) or waiting(channel,c)
        or os.clock()<(session.nextAt[p.key] or 0) or os.clock()<(kindNextAt[p.kind] or 0) then return false end
    local owned
    -- FastFarm + Stock owns the pad. Background operations may try remotely,
    -- but a remembered proximity error must not drag the player off the pad.
    if (forceNear or controller.near[p.kind]) and not wantsPad(c) then
        local ok=approach(c,flag,spot)
        owned=lease
        if not ok then releaseLease(owned);return false end
    end
    local fresh=context()
    if not fresh or fresh.plot~=c.plot or not valid(c,flag) or (check and not check(fresh)) then
        if owned then releaseLease(owned) end
        return false
    end
    p.scope=c.scope;p.at=os.clock()
    session.pending[channel]=p
    workMetrics.requests+=1
    local ok,accepted,message=pcall(send,fresh)
    if not controller.active then return true end
    session.nextAt[p.key]=os.clock()+0.5
    if ok and accepted==true then report(p.kind,nil)
    elseif ok then
        workMetrics.rejected+=1
        session.pending[channel]=nil
        local seconds=tonumber(tostring(message):match("([%d.]+)%s*second")) or 0
        session.nextAt[p.key]=os.clock()+math.max(3,math.min(30,seconds))
        -- A rejected stack must not be replaced by a new UID every tick.
        kindNextAt[p.kind]=os.clock()+math.max(2,math.min(30,seconds))
        if distanceError(message) and spot then controller.near[p.kind]=true end
        report(p.kind,message or "Game chưa chấp nhận thao tác.")
    else report(p.kind,accepted) end
    if owned then releaseLease(owned) end
    return true
end

-- ============================================================================
-- [MS-REGISTER] Tier2 là tổng cấp đã mua, không mua thêm 2 lần mỗi khi exec lại.
local otherTracks={"BoothSlots","PadSpeed","BoxDrops","CustomerFlow"}
local function foundationDone(c)
    for _,track in ipairs(otherTracks) do
        if tier(c,track)<math.min(2,c.api.upgradeDefs.MaxTier(track)) then return false end
    end
    return true
end
local function registerTrack(c)
    local defs=c.api.upgradeDefs
    if c.level<3 then
        if tier(c,"CoinYield")<defs.MaxTier("CoinYield") then return "CoinYield" end
    elseif c.level<5 then
        for _,track in ipairs(otherTracks) do
            local current=tier(c,track)
            local cost=defs.Price(track,current+1)
            if current<math.min(2,defs.MaxTier(track)) and cost and cost<=c.coins then return track end
        end
    else
        local order={"CoinYield","BoothSlots","PadSpeed","BoxDrops","CustomerFlow"}
        for offset=0,#order-1 do
            local index=((controller.upgradeIndex or 1)+offset-1)%#order+1
            local track=order[index]
            local current=tier(c,track)
            local cost=defs.Price(track,current+1)
            if current<defs.MaxTier(track) and cost and cost<=c.coins then return track,index end
        end
    end
end
local function registerStep(c)
    local flag="EventStoreAutoRegister"
    if not enabled(flag) then return false end
    local track,index=registerTrack(c)
    if not track then return false end
    local want=tier(c,track)+1
    local cost=c.api.upgradeDefs.Price(track,want)
    if not cost or cost>c.coins then return false end
    local sent=dispatch(c,flag,{kind="register",key="register:"..track,track=track,want=want},
        function(f)return f.api.upgrades.Purchase(f.api.upgradeDefs.Id(track))end,
        function(f)return tier(f,track)==want-1 and f.coins>=(f.api.upgradeDefs.Price(track,want) or math.huge)
            and registerTrack(f)==track end,machineSpot(c,"MysteryStoreUpgradeMachine"))
    if sent and index then controller.upgradeIndex=index%5+1 end
    return sent
end

-- ============================================================================
-- [MS-LEVEL] Đủ tiền mua tầng tiếp; nếu bật Register thì hoàn thành nền tier2 trước.
local function levelStep(c)
    local flag="EventStoreAutoLevel"
    if not enabled(flag) or c.level>=#c.api.definitions.LEVELS then return false end
    if c.level>=3 and enabled("EventStoreAutoRegister") and not foundationDone(c) then return false end
    local want=c.level+1
    local can,_,_,cost=c.api.buttons.CanBuy(c.level,want)
    if not can or not cost or c.coins<cost then return false end
    local spot=c.api.buttons.ResolvedSpot(c.model,want)
    if spot then spot=spot*CFrame.new(0,3,0) end
    return dispatch(c,flag,{kind="level",key="level:"..want,want=want},
        function(f)return f.plot:Invoke(f.api.definitions.NET.BuyLevel,want)end,
        function(f)return f.level==want-1 and f.coins>=(f.api.buttons.Price(want) or math.huge)
            and (f.level<3 or not enabled("EventStoreAutoRegister") or foundationDone(f))end,spot)
end

-- ============================================================================
-- [MS-DECOR] Lấp chỗ trống rồi thay món có % thấp nhất; cùng % không thay qua lại.
local function decorChoice(c)
    local best,bestValue
    for _,id in ipairs(c.api.decorDefs.IDS) do
        local available=0
        for _,item in pairs(inventory(c.data,"Misc")) do
            if item.id==id and not item._lk then available+=item._am or 1 end
        end
        local value=c.api.decor.Value(id) or 0
        if available>0 and (not best or value>bestValue) then best,bestValue=id,value end
    end
    if not best then return end
    local placed=c.plot:Save("Plinths") or {}
    local worstSlot,worstValue
    for slot=1,c.api.decorDefs.PlinthCount(c.level) do
        local id=placed[tostring(slot)] or placed[slot]
        if not id then return slot,best,bestValue end
        local value=c.api.decor.Value(id) or 0
        if not worstSlot or value<worstValue then worstSlot,worstValue=slot,value end
    end
    if worstSlot and bestValue>worstValue then return worstSlot,best,bestValue end
end
local function decorStep(c)
    local flag="EventStoreAutoDecor"
    if not enabled(flag) then return false end
    if os.clock()<(controller.nextDecorCheck or 0) then return false end
    controller.nextDecorCheck=os.clock()+1
    local slot,id=decorChoice(c)
    if not slot then return false end
    local plinths=c.model:FindFirstChild("Plinths")
    local marker=plinths and plinths:FindFirstChild(c.api.decorDefs.Marker(slot))
    local placed=c.plot:Save("Plinths") or {}
    local old=placed[tostring(slot)] or placed[slot]
    if old then
        -- Tháo món thấp nhất, chờ server xác nhận rồi mới đặt món tốt hơn.
        return dispatch(c,flag,{kind="decor",key="decor:"..slot,slot=slot},
            function(f)return f.plot:Invoke(f.api.definitions.NET.PlaceDecor,slot,nil)end,
            function(f)local s,i=decorChoice(f);return s==slot and i==id end,partSpot(marker))
    end
    return dispatch(c,flag,{kind="decor",key="decor:"..slot,slot=slot,id=id},
        function(f)return f.plot:Invoke(f.api.definitions.NET.PlaceDecor,slot,id)end,
        function(f)local s,i=decorChoice(f);return s==slot and i==id end,partSpot(marker))
end

-- ============================================================================
-- [MS-COMBINE] Cấp cao trước, dùng số bộ theo Ratio game; không ghép vật phẩm khóa.
local function combineChoice(c)
    for rung=c.api.boxes.Count()-1,1,-1 do
        local box=c.api.boxes.Box(rung)
        local ratio=c.api.combine.Ratio(rung)
        local available=0
        for _,item in pairs(inventory(c.data,"Lootbox")) do
            if item.id==box.Id and not item._lk then available+=item._am or 1 end
        end
        local surplus=available-combineReserve(box.Id)
        if ratio>0 and surplus>=ratio then
            for uid,item in pairs(inventory(c.data,"Lootbox")) do
                local count=item._am or 1
                if item.id==box.Id and not item._lk and count>=ratio then
                    return {uid=uid,id=item.id,before=count,rung=rung,
                        sets=math.min(math.floor(math.min(count,surplus)/ratio),c.api.combine.MAX_SETS)}
                end
            end
        end
    end
end
local function combineStep(c)
    local flag="EventStoreAutoCombine"
    if not enabled(flag) then return false end
    if os.clock()<(controller.nextCombineCheck or 0) then return false end
    controller.nextCombineCheck=os.clock()+0.5
    local choice=combineChoice(c)
    if not choice then return false end
    choice.kind="combine";choice.key="combine:"..choice.uid
    local spot=machineSpot(c,"MysteryStoreCombineMachine")
    return dispatch(c,flag,choice,
        function(f)return f.plot:Invoke(f.api.definitions.NET.CombineBoxes,choice.uid,choice.sets)end,
        function(f)
            local item=inventory(f.data,"Lootbox")[choice.uid]
            local available=0
            for _,entry in pairs(inventory(f.data,"Lootbox")) do
                if entry.id==choice.id and not entry._lk then available+=entry._am or 1 end
            end
            local required=choice.sets*f.api.combine.Ratio(choice.rung)
            return item and item.id==choice.id and not item._lk
                and (item._am or 1)>=required and available-combineReserve(choice.id)>=required
        end,spot,false)
end

-- ============================================================================
-- [MS-STOCK] Lock được chọn ưu tiên hơn Auto Stock; keepBoxes chỉ giới hạn ghép.
local function unlockStockStep(c)
    if vipOnly and enabled("EventStoreAutoStock") then
        local target=boothRefillPlan(c).target
        -- Khóa các loại khác trước, chỉ mở loại cần bổ sung ở lượt cuối.
        for _,lockOthers in ipairs({true,false}) do
            for rung=c.api.definitions.LOCKABLE_FROM,c.api.boxes.Count() do
                local locked=rung~=target
                if locked~=lockOthers then continue end
                if c.api.definitions.BoxLocked(c.own.BoxLocks,rung)~=locked then
                    dispatch(c,"EventStoreAutoStock",{kind="unlock",key="refill-lock:"..rung..":"..tostring(locked),rung=rung,locked=locked},
                        function(f)return f.plot:Invoke(f.api.definitions.NET.LockBox,rung,locked)end,
                        function(f)return vipOnly and c.scope==f.scope and boothRefillPlan(f).target==target end)
                    return true -- Dù đang cooldown vẫn chờ khóa xác nhận trước khi lên pad.
                end
            end
        end
        return false
    end
    local autoLock=enabled("EventStoreAutoLockBoxes")
    local autoStock=enabled("EventStoreAutoStock")
    if not autoStock and not autoLock then return false end
    local flag=autoLock and "EventStoreAutoLockBoxes"or "EventStoreAutoStock"
    -- Khóa tay 2–8 là chế độ chờ box 9; Auto Stock không được tự mở lại.
    -- Auto Lock bật vẫn đồng bộ theo danh sách người dùng chọn.
    local preserveTop=not autoLock and topSellerLocks(c)
    for rung=c.api.definitions.LOCKABLE_FROM,c.api.boxes.Count() do
        local id=c.api.boxes.Box(rung).Id
        if preserveTop and rung>=2 and rung<=8 then continue end
        local locked=autoLock and selectedBoxLocks[id]==true or false
        if not locked and not autoStock and not managedBoxLocks[id]then continue end
        if c.api.definitions.BoxLocked(c.own.BoxLocks,rung)~=locked then
            return dispatch(c,flag,{kind="unlock",key="boxlock:"..rung..":"..tostring(locked),rung=rung,locked=locked},
                function(f)return f.plot:Invoke(f.api.definitions.NET.LockBox,rung,locked)end,
                function(f)return f.api.definitions.BoxLocked(f.own.BoxLocks,rung)~=locked end)
        end
        if not locked then managedBoxLocks[id]=nil end
    end
    return false
end
-- [MS-PAD-FARM] Ghi nhớ farm ở khu đánh, sau đó ở pad để stock liên tục.
local function parkFarmOnPad(c)
    if not wantsPad(c) then return nil end
    if nativeFarm.owned and nativeFarm.scope~=c.scope then releaseNativeFarm() end
    local a=c.api.autoFarm
    if not nativeMatches(c) then
        if os.clock()<nativeFarm.nextAttempt then return nil end
        nativeFarm.nextAttempt=os.clock()+10
        if a.IsEnabled() then
            -- FastFarm + Stock explicitly requests this plot's pad. A stale
            -- native target from another shop must not block setup forever.
            local disabled=pcall(a.Disable)
            if not disabled or a.IsEnabled() then
                report("autofarm","Chưa tắt được vị trí auto farm cũ; chờ thử lại.")
                return nil
            end
        end
        local landing=c.api.base.ZoneLanding(c.plot)
        local ok=approach(c,"EventStoreFastFarm",landing)
        local owned=lease
        if ok and valid(c,"EventStoreAutoStock") then
            local called=pcall(a.Enable)
            if called and nativeMatches(c) then
                nativeFarm.owned=true;nativeFarm.commands=a
                nativeFarm.scope=c.scope;nativeFarm.start=a.GetStartingPosition()
            else report("autofarm","Game chưa bật được auto farm tại shop; chờ thử lại.") end
        end
        if owned then releaseLease(owned) end
        if not wantsPad(c) then releaseNativeFarm();return true end
        if not nativeMatches(c) then return nil end
    end
    report("autofarm",nil)
    if not valid(c,"EventStoreAutoStock") then return true end
    if c.api.pad.OnPad() then padContext=c;return true end
    local spot=partSpot(c.model:FindFirstChild("StockPad"))
    local arrived=approach(c,"EventStoreAutoStock",spot)
    local owned=lease
    -- Đích trả về vẫn là pad, kể cả booth đang đầy hoặc chưa có hộp trong kho.
    if arrived then padContext=c end
    if owned then
        if arrived then owned.back=spot end
        releaseLease(owned)
    end
    return true
end
-- Booth đầy hộp trùng/loại khác: thu hồi một ô để bổ sung loại đang thiếu.
local function refillSpaceStep(c)
    if not vipOnly or not c.api.pad.BoothFull() then return false end
    local plan=boothRefillPlan(c)
    if not plan.target then return false end
    for slot,entry in pairs(plan.booth) do
        local rung=c.api.boxes.Index(entry.Id)
        if plan.counts[rung]==nil or plan.counts[rung]>1 then
            return dispatch(c,"EventStoreAutoStock",{kind="unstock",key="refill-space:"..slot,slot=slot,uid=entry.Uid},
                function(f)return f.plot:Invoke(f.api.definitions.NET.UnstockBox,slot)end,
                function(f)
                    local current=(f.plot:Save("Booth") or {})[slot]
                    return vipOnly and boothRefillPlan(f).target~=nil and current and current.Uid==entry.Uid
                end)
        end
    end
    return false
end
local function stockStep(c)
    local flag="EventStoreAutoStock"
    if not enabled(flag) then return false end
    if unlockStockStep(c) then return true end
    if refillSpaceStep(c) then return true end
    if not stockReady(c) then return false end
    local parked=parkFarmOnPad(c)
    if parked~=nil then return parked end
    if wantsPad(c) then return true end
    if not vipOnly and not topSellerLocks(c) and enabled("EventStoreAutoCombine") and combineChoice(c) then return false end
    if c.api.pad.BoothFull() or os.clock()<(controller.nextStock or 0) then return false end
    local count=0
    for _,item in pairs(inventory(c.data,"Lootbox")) do
        if not item._lk and c.api.boxes.Index(item.id) then count+=item._am or 1 end
    end
    if count==0 then return false end
    local pad=c.model:FindFirstChild("StockPad")
    local ok=approach(c,flag,partSpot(pad))
    local owned=lease
    if not ok then if owned and owned.flag==flag then releaseLease(owned)end;return false end
    local deadline=os.clock()+3
    while valid(c,flag) and os.clock()<deadline and not c.api.pad.BoothFull() do
        local fresh=context()
        if not fresh or fresh.plot~=c.plot or not stockReady(fresh) then break end
        if not vipOnly and not topSellerLocks(fresh) and enabled("EventStoreAutoCombine") and combineChoice(fresh) then break end
        task.wait(0.2)
    end
    if vipOnly and owned then owned.back=c.api.base.ZoneLanding(c.plot) or owned.back end
    releaseLease(owned)
    controller.nextStock=os.clock()+2
    return true
end

-- ============================================================================
-- [MS-MERCHANT] Mua đủ đồ lấp ô trống/thay món yếu, không mua dư để tích kho.
local function merchantNeeded(c,id)
    local value=c.api.decor.Value(id) or 0
    local placed=c.plot:Save("Plinths") or {}
    local need=0
    for slot=1,c.api.decorDefs.PlinthCount(c.level) do
        local current=placed[tostring(slot)] or placed[slot]
        if not current or (c.api.decor.Value(current) or 0)<value then need+=1 end
    end
    -- Kể cả đồ khóa cũng được tính đã sở hữu để không mua dư vì khóa kho.
    for _,item in pairs(inventory(c.data,"Misc")) do
        if c.api.decorDefs.Piece(item.id) and (c.api.decor.Value(item.id) or 0)>=value then
            need-=item._am or 1
        end
    end
    return need>0
end
local function merchantChoice(c,shelf)
    if type(shelf)~="table" or type(shelf.Offers)~="table" or type(shelf.Seed)~="number" then return end
    local reserve=0
    if enabled("EventStoreAutoLevel") and c.level<#c.api.definitions.LEVELS then
        reserve=c.api.buttons.Price(c.level+1) or 0
    end
    local best
    local missing,inStock,affordable,reserved=0,0,0,0
    for slot,offer in pairs(shelf.Offers) do
        local item,price=offer.ItemData,offer.PriceData
        local id=item and item.data and item.data.id
        local money=price and price.data
        if tonumber(slot) and offer.Stock and offer.Stock>0 and item and item.class=="Misc"
            and c.api.decorDefs.Piece(id) and merchantNeeded(c,id)
            and price and price.class=="Currency" and money and money.id=="MysteryStoreCoins" then
            local cost=money._am or 1
            local value=c.api.decor.Value(id) or 0
            missing+=1
            inStock+=offer.Stock
            if cost>0 and cost<=c.coins then
                affordable+=1
                if cost>math.max(0,c.coins-reserve) then reserved+=1 end
            end
            if cost>0 and cost<=math.max(0,c.coins-reserve) and (not best or value>best.value) then
                best={kind="merchant",key="merchant:"..shelf.Seed..":"..slot,slot=tonumber(slot),
                    seed=shelf.Seed,id=id,stock=offer.Stock,before=amount(c.data,"Misc",id),cost=cost,value=value}
            end
        end
    end
    if best then return best end
    if reserved>0 then
        return nil,("Đang dành %s xu cho nhà cấp %d. Tắt Auto Upgrade House nếu muốn dùng số xu này mua decor.")
            :format(tostring(reserve),c.level+1)
    end
    if missing==0 or inStock==0 then return nil,"Không có decor còn thiếu và còn hàng để mua." end
    if affordable==0 then return nil,"Chưa đủ xu mua decor còn thiếu." end
    return nil,"Chưa có decor phù hợp để mua."
end
local function merchantStep(c)
    local flag="EventStoreAutoMerchant"
    if not enabled(flag) or lease or os.clock()<(controller.nextOffers or 0) then return false end
    local bestId,bestValue
    for _,id in ipairs(c.api.decorDefs.IDS) do
        local value=c.api.decor.Value(id)
        if type(value)=="number" and value==value and value>0 and value<math.huge
            and (not bestValue or value>bestValue) then
            bestId,bestValue=id,value
        end
    end
    -- Đủ decor tốt nhất cho các ô hiện mở thì không cần ghé quầy/lấy offers.
    -- Tính lại mỗi lượt để tự mua tiếp khi nhà mở thêm ô hoặc người dùng tháo đồ.
    if bestId and not merchantNeeded(c,bestId) then
        report("merchant",nil)
        return false
    end
    if not controller.merchantConnection then
        controller.merchantConnection=c.api.network.Fired("Merchant_Updated"):Connect(function(offers)
            if controller.active and type(offers)=="table" then controller.offers=offers;controller.nextOffers=0 end
        end)
    end
    if os.clock()>=(controller.fetchOffersAt or 0) then
        controller.fetchOffersAt=os.clock()+15
        local ok,result=pcall(c.api.network.Invoke,"Merchant_GetOffers")
        if not valid(c,flag) then return false end
        if ok and type(result)=="table" then controller.offers=result end
    end
    local shelf=controller.offers and controller.offers.MysteryStoreDecorMerchant
    if not shelf then
        if wantsPad(c) then
            controller.nextOffers=os.clock()+15
            report("merchant","Chưa có danh sách hàng; giữ nguyên vị trí pad booth, không đi tới quầy.")
            return false
        end
        -- Một số server chỉ gửi offers sau khi quầy ở gần được đăng ký.
        -- Quầy đổi hàng mỗi 10 phút, tránh cứ 15 giây lại rời khu farm.
        if controller.merchantVisitScope==c.scope and os.clock()<(controller.nextMerchantVisitAt or 0) then return false end
        controller.merchantVisitScope=c.scope
        controller.nextMerchantVisitAt=os.clock()+600
        local moved=approach(c,flag,machineSpot(c,"MysteryStoreDecorMerchant"))
        local owned=lease
        if moved then task.wait(0.5) end
        if owned and owned.flag==flag then releaseLease(owned) end
        controller.nextOffers=os.clock()+15
        report("merchant","Đang chờ danh sách hàng và seed do game gửi.")
        return moved
    end
    local choice,reason=merchantChoice(c,shelf)
    if not choice then controller.nextOffers=os.clock()+3;report("merchant",reason);return false end
    report("merchant",nil)
    return dispatch(c,flag,choice,function(f)
        return f.api.network.Invoke("Merchant_RequestPurchase","MysteryStoreDecorMerchant",choice.slot,false,choice.seed)
    end,function(f)
        local current=controller.offers and controller.offers.MysteryStoreDecorMerchant
        local offer=current and current.Offers and current.Offers[tostring(choice.slot)]
        local reserve=enabled("EventStoreAutoLevel") and f.level<#f.api.definitions.LEVELS
            and (f.api.buttons.Price(f.level+1) or 0) or 0
        local item=offer and offer.ItemData
        return current and current.Seed==choice.seed and offer and offer.Stock>0
            and item and item.class=="Misc" and item.data and item.data.id==choice.id
            and merchantNeeded(f,choice.id) and f.coins-reserve>=choice.cost
    end,machineSpot(c,"MysteryStoreDecorMerchant"))
end

-- ============================================================================
-- [MS-GIFT] Worker riêng; giữ animation gốc, chỉ mở Squishy Gift trong Lootbox.
local function giftStep(c)
    local flag="EventStoreAutoGift"
    if not enabled(flag) or waiting("gift",c) then return end
    for uid,item in pairs(inventory(c.data,"Lootbox")) do
        if item.id=="Squishy Gift" and not item._lk then
            local p={kind="gift",key="gift:"..uid,uid=uid,id=item.id,before=item._am or 1}
            local count=math.min(8,p.before)
            return dispatch(c,flag,p,function(f)
                for _,candidate in pairs(f.api.items.Lootbox("Squishy Gift"):FindAny() or {}) do
                    if candidate:GetUID()==uid and not candidate:IsLocked() then return f.api.lootbox.Open(candidate,count) end
                end
                return false,"Stack quà chưa sẵn sàng."
            end,function(f)
                local current=inventory(f.data,"Lootbox")[uid]
                return current and current.id==p.id and not current._lk and (current._am or 1)>=count
            end,c.api.base.ZoneLanding(c.plot),false,"gift")
        end
    end
end

-- ============================================================================
-- [MS-BOOST] Dùng hết mọi cấp boost event, không đọc thời gian hiệu ứng đang có.
local function boostStep(c)
    local flag="EventStoreAutoBoost"
    if not enabled(flag) or waiting("boost",c) then return end
    local allowed={}
    for family,id in pairs(c.api.boostDefs.ITEMS) do
        if boostSelection[family] then allowed[id]=true end
    end
    local candidates={}
    for uid,item in pairs(inventory(c.data,"Consumable")) do
        if allowed[item.id] and not item._lk and (item._am or 1)>0 then
            candidates[#candidates+1]={uid=uid,id=item.id,before=item._am or 1,tier=item.tn or 1}
        end
    end
    table.sort(candidates,function(a,b)
        if a.tier~=b.tier then return a.tier>b.tier end
        return tostring(a.uid)<tostring(b.uid)
    end)
    session.boostBatch=session.boostBatch or {}
    for _,p in ipairs(candidates) do
        if not valid(c,flag) then return end
        p.kind="boost";p.key="boost:"..p.uid
        if os.clock()<(session.nextAt[p.key] or 0) then continue end
        local count=math.min(p.before,session.boostBatch[p.uid] or p.before)
        local sent=dispatch(c,flag,p,function(f)
            for _,item in pairs(f.api.items.Consumable(p.id):SetTier(p.tier):FindAny() or {}) do
                if item:GetUID()==p.uid and item:GetTier()==p.tier and not item:IsLocked() then
                    local accepted,message=f.api.consumables.Consume(item,count)
                    if accepted==false then
                        -- Server từ chối lô lớn: thử lô nhỏ hơn sau cooldown, vẫn dùng tới hết.
                        session.boostBatch[p.uid]=math.max(1,math.floor(count/2))
                    end
                    return accepted,message
                end
            end
            return false,"Stack boost chưa sẵn sàng."
        end,function(f)
            local item=inventory(f.data,"Consumable")[p.uid]
            local selected=false
            for family,id in pairs(f.api.boostDefs.ITEMS) do
                if id==p.id and boostSelection[family] then selected=true;break end
            end
            return selected and item and item.id==p.id and (item.tn or 1)==p.tier and not item._lk and (item._am or 1)>=count
        end,nil,false,"boost")
        if sent then return end
    end
end

-- ============================================================================
-- [MS-FARM] Giữ mục tiêu sống, chia pet/bulk; chỉ AreaID thuộc plot của mình.
local targetCache:any={models={},pending={},connections={},nextScan=0}
local lastSentAssignments={}
local function resetTargetCache()
    for _,connection in ipairs(targetCache.connections) do connection:Disconnect() end
    targetCache={models={},pending={},connections={},nextScan=0}
end
local function clearFarm()
    if dependencies and next(assigned)~=nil then
        for _,pet in pairs(dependencies.playerPet.GetByPlayer(dependencies.player) or {}) do
            local uid=pet.euid and assigned[pet.euid]
            if uid and pet:GetTargetType()=="Breakable" and pet:GetTargetValue()==uid then pet:ClearTarget() end
        end
    end
    table.clear(assigned)
    table.clear(lastSentAssignments)
end
local function farmTargets(c)
    local things=workspace:FindFirstChild("__THINGS")
    local folder=things and things:FindFirstChild("Breakables")
    local result={}
    if not folder then return result end
    if targetCache.folder~=folder or targetCache.scope~=c.scope then
        resetTargetCache()
        targetCache.folder=folder;targetCache.scope=c.scope
        local function include(model)
            local area=model:GetAttribute("AreaID")
            if area==nil then targetCache.pending[model]=true
            elseif area=="MysteryStoreZone_"..c.scope then targetCache.models[model]=true end
            controller.nextTargets=0
        end
        targetCache.connections={folder.ChildAdded:Connect(include),folder.ChildRemoved:Connect(function(model)
            targetCache.models[model]=nil;targetCache.pending[model]=nil
        end)}
    end
    if os.clock()>=targetCache.nextScan then
        targetCache.nextScan=os.clock()+2
        table.clear(targetCache.models)
        table.clear(targetCache.pending)
        workMetrics.targetScans+=1
        for _,model in ipairs(folder:GetChildren()) do
            if model:GetAttribute("ParentType")==c.api.instanceParent and model:GetAttribute("ParentID")=="MysteryStore"
                and model:GetAttribute("AreaID")=="MysteryStoreZone_"..c.scope then
                targetCache.models[model]=true
            elseif model:GetAttribute("AreaID")==nil then
                targetCache.pending[model]=true
            end
        end
    end
    for model in pairs(targetCache.pending) do
        local area=model:GetAttribute("AreaID")
        if model.Parent~=folder or area~=nil then
            targetCache.pending[model]=nil
            if model.Parent==folder and area=="MysteryStoreZone_"..c.scope then targetCache.models[model]=true end
        end
    end
    for model in pairs(targetCache.models) do
        if model.Parent==folder and model:GetAttribute("ParentType")==c.api.instanceParent
            and model:GetAttribute("ParentID")=="MysteryStore"
            and model:GetAttribute("AreaID")=="MysteryStoreZone_"..c.scope then
            local uid=model:GetAttribute("BreakableUID")
            local data=uid and c.api.breaks.Get(uid)
            workMetrics.targetReads+=1
            if data and data.health>0 and not data.disableDamage then result[#result+1]={uid=uid,health=data.health} end
        end
    end
    table.sort(result,function(a,b)
        if a.health~=b.health then return a.health<b.health end
        return tostring(a.uid)<tostring(b.uid)
    end)
    return result
end
local function farmStep(c)
    if rainbow.busy then return end
    if not enabled("EventStoreFastFarm") then return end
    if controller.farmScope~=c.scope then clearFarm();controller.farmScope=c.scope end
    local now=os.clock()
    if now<(controller.nextTargets or 0) then return end
    controller.nextTargets=now+0.12
    if now>=(controller.nextEquip or 0) then c.api.pets.EquipBest();controller.nextEquip=now+15 end
    if not valid(c,"EventStoreFastFarm") then return end
    local targets=farmTargets(c)
    if #targets==0 then clearFarm();controller.nextTargets=now+0.25;return end
    local counts,eligible,new={},{},{}
    for _,target in ipairs(targets)do eligible[target.uid]=true end
    local idle={}
    local mismatched=false
    for _,pet in pairs(c.api.playerPet.GetByPlayer(c.api.player) or {})do
        local id=pet.euid
        if id then
            local uid=assigned[id]
            if uid and eligible[uid] then new[id]=uid;counts[uid]=(counts[uid] or 0)+1 else idle[#idle+1]=id end
            if uid and (pet:GetTargetType()~="Breakable" or pet:GetTargetValue()~=uid) then mismatched=true end
        end
    end
    for _,id in ipairs(idle)do
        local best=targets[1].uid
        for _,target in ipairs(targets)do if (counts[target.uid] or 0)<(counts[best] or 0)then best=target.uid end end
        new[id]=best;counts[best]=(counts[best] or 0)+1
    end
    local changed=false
    for id,uid in pairs(new)do if lastSentAssignments[id]~=uid then changed=true;break end end
    if not changed then for id in pairs(lastSentAssignments)do if new[id]==nil then changed=true;break end end end
    assigned=new
    if not valid(c,"EventStoreFastFarm") then return end
    if next(new) and now>=(controller.nextBulk or 0) and (changed or mismatched)then
        c.api.network.Fire("Breakables_JoinPetBulk",new);controller.nextBulk=now+0.25
        lastSentAssignments=table.clone(new)
        workMetrics.bulkSends+=1
    end
    c.api.network.UnreliableFire("Breakables_PlayerDealDamage",targets[1].uid)
    workMetrics.taps+=1
end

-- ============================================================================
-- [MS-RAINBOW] Chỉ đánh chest đang mở, UID lấy mới từ frontend mỗi lượt.
local function gumballTokens(c)
    return amount(c.data,"Currency","GumballTokens")
end
local function finishRainbow(c)
    if not rainbow.busy then return end
    rainbow.busy=false;rainbow.nextSend=0
    gumball.pending=nil;gumball.nextAt=0;gumball.scope=nil
    clearFarm()
    if c and controller.active then
        local home=c.api.base.ZoneLanding(c.plot)
        if home and c.character.Parent and c.root.Parent then
            c.character:PivotTo(home*CFrame.new(0,3,0))
            c.root.AssemblyLinearVelocity=Vector3.zero
        end
    end
end
local function rainbowStep(c)
    local flag="EventStoreAutoRainbowChest"
    if not enabled(flag) and not enabled("EventStoreAutoGumball") then finishRainbow(c);return false end
    local util=require(game.ReplicatedStorage.Library.Util.MysteryStoreRainbow)
    local part=util.Part()
    if part<1 or part>util.CHESTS then
        -- Giữ quyền vị trí từ chest cuối sang máy, tránh tele về nhà giữa chừng.
        if part>util.CHESTS and enabled("EventStoreAutoGumball") and gumballTokens(c)>0 then return false end
        finishRainbow(c)
        return false
    end
    if not rainbow.busy then
        if lease or waiting("main",c)then return true end
        clearFarm();releaseNativeFarm();padContext=nil
        rainbow.busy=true
    end
    local things=workspace:FindFirstChild("__THINGS")
    local instances=things and things:FindFirstChild("__INSTANCE_CONTAINER")
    local active=instances and instances:FindFirstChild("Active")
    local model=active and active:FindFirstChild("MysteryStore")
    local models=model and(model:FindFirstChild("Models")or model)
    local world=require(game.ReplicatedStorage.Library.Types.MysteryStore.World)
    local root=models and world.Rainbow(models)
    local markers=root and root:FindFirstChild("Chests")
    local entrance=root and root:FindFirstChild("Entrance")
    local marker=markers and markers:FindFirstChild(tostring(part))
    if not marker or not entrance then report("rainbow","Waiting for Rainbow map to load.");return true end
    local position=marker.Position
    local delta=entrance.Position-position
    local direction=Vector3.new(delta.X,0,delta.Z)
    if direction.Magnitude<0.01 then return true end
    local point=position+direction.Unit*28.5
    local params=RaycastParams.new();params.FilterType=Enum.RaycastFilterType.Include
    params.FilterDescendantsInstances={root:FindFirstChild("Sections")or root}
    local hit=workspace:Raycast(point+Vector3.new(0,20,0),Vector3.new(0,-60,0),params)
    if not hit or hit.Normal.Y<0.7 then return true end
    local humanoid=c.character:FindFirstChildOfClass("Humanoid")
    local destination=hit.Position+Vector3.new(0,humanoid.HipHeight+c.root.Size.Y/2,0)
    if (c.root.Position-destination).Magnitude>4 then
        c.api.network.Fire("RequestStreaming",destination)
        c.character:PivotTo(CFrame.new(destination,Vector3.new(position.X,destination.Y,position.Z)))
        c.root.AssemblyLinearVelocity=Vector3.zero
        return true
    end
    local folder=things:FindFirstChild("Breakables")
    local target
    if folder then for _,m in ipairs(folder:GetChildren())do
        if m:GetAttribute("BreakableID")=="Rainbow Chest "..part.." (Mystery Store)"
            and m:GetAttribute("ParentID")=="MysteryStore"then
            local uid=m:GetAttribute("BreakableUID")
            local data=uid and c.api.breaks.Get(uid)
            if data and data.health>0 and not data.disableDamage then target=uid;break end
        end
    end end
    if not target or os.clock()<rainbow.nextSend then return true end
    local payload={}
    for _,pet in pairs(c.api.playerPet.GetByPlayer(c.api.player)or {})do if pet.euid then payload[pet.euid]=target end end
    if next(payload)then
        c.api.network.Fire("Breakables_JoinPetBulk",payload)
        assigned=table.clone(payload)
        rainbow.nextSend=os.clock()+0.5
    end
    report("rainbow",nil)
    return true
end

-- [MS-GUMBALL] Dùng token sau khi thông Rainbow, xác nhận số dư trước lượt tiếp.
local function gumballStep(c)
    local flag="EventStoreAutoGumball"
    if not enabled(flag) then return false end
    local lib=game.ReplicatedStorage.Library
    local util=require(lib.Util.MysteryStoreRainbow)
    if util.Part()<=util.CHESTS then return false end
    local tokens=gumballTokens(c)
    if tokens<=0 then finishRainbow(c);return false end
    if not rainbow.busy then
        clearFarm();releaseNativeFarm();padContext=nil
        rainbow.busy=true
    end
    if lease or waiting("main",c) then return true end
    if gumball.scope~=c.scope then
        gumball.scope=c.scope;gumball.pending=nil;gumball.nextAt=0
    end
    local now=os.clock()
    if gumball.pending then
        if tokens<gumball.pending.before then
            gumball.pending=nil
        elseif now-gumball.pending.at<12 then
            return true
        else
            gumball.pending=nil;gumball.nextAt=now+5
            report("gumball","Chưa thấy token giảm; chờ trước khi thử lại.")
        end
    end
    if now<gumball.nextAt then return true end
    if lease then return true end
    local things=workspace:FindFirstChild("__THINGS")
    local instances=things and things:FindFirstChild("__INSTANCE_CONTAINER")
    local active=instances and instances:FindFirstChild("Active")
    local model=active and active:FindFirstChild("MysteryStore")
    local models=model and(model:FindFirstChild("Models")or model)
    local world=require(lib.Types.MysteryStore.World)
    local machine=models and world.Machine(models)
    local pad=machine and machine:FindFirstChild(world.GUMBALL_PAD)
    local spot=partSpot(pad)
    if not spot then report("gumball","Waiting for the Gumball Machine to load.");return true end
    if (c.root.Position-spot.Position).Magnitude>5 then
        c.api.network.Fire("RequestStreaming",spot.Position)
        local arrived=approach(c,flag,spot)
        local owned=lease
        if owned then
            if arrived then owned.back=spot end
            releaseLease(owned)
        end
        return true
    end
    if not valid(c,flag) then return true end
    local feature=c.api.store.Feature("Gumball")
    local maximum=feature.MAX_CRANK or 10
    local ok,cap=pcall(function()
        local flags=require(lib.Client.FFlags)
        local key=flags.Keys.MysteryStore_GumballMaxCrank
        return key and flags.Get(key)
    end)
    if ok and type(cap)=="number" and cap==cap then maximum=math.min(maximum,cap) end
    local count=math.min(tokens,math.clamp(math.floor(maximum),1,10))
    gumball.pending={before=tokens,at=now}
    gumball.nextAt=now+math.max(1,(feature.DROP_SECONDS or 2)+(count-1)*(feature.DROP_SPACING or 0.35))
    local called,accepted,message=pcall(feature.Crank,count)
    if called and accepted==true then
        report("gumball",nil)
    elseif called then
        gumball.pending=nil;gumball.nextAt=os.clock()+5
        report("gumball",message or "Game chưa chấp nhận quay Gumball.")
    else
        -- Lỗi trả lời có thể xảy ra sau khi server đã xử lý, giữ pending để đọc số dư.
        report("gumball",accepted)
    end
    return true
end

-- [MS-OPTIMIZE] Giảm công tạo/animate model và FX, phần Super Optimize chưa chặn.
-- Không sửa save, mạng, customers metadata, máy/pad, collision hoặc cách tính reward.
local visualEdits={}
local visualInstalled=false
local sceneryQueue:any={}
local sceneryIndex=1
local scenerySeen=setmetatable({},{__mode="k"})
local sceneryScanAt=0
local customerPump
local function restoreCustomerPump()
    local old=customerPump
    customerPump=nil
    if old then
        old.driver:Disconnect()
        if old.connection.Connected~=false then pcall(function()old.connection:Enable()end) end
    end
    controller.customerRenderHz=nil
end
local function reduceCustomerRendering(a)
    if not enabled("EventStoreOptimize") or a.instancing.GetInstanceID()~="MysteryStore" then
        restoreCustomerPump();return
    end
    if customerPump and customerPump.connection.Connected~=false then return end
    restoreCustomerPump()
    if type(getconnections)~="function" or not debug or not debug.info then return end
    -- Only throttle the Customers render callback, never its Networking table.
    -- Server-time-based customer metadata and sale pushes keep running normally.
    for _,connection in ipairs(getconnections(game:GetService("RunService").RenderStepped)) do
        local fn=connection.Function
        if type(fn)=="function" and connection.Enabled==true
            and debug.info(fn,"s")=="ReplicatedStorage.Library.Client.MysteryStoreCmds.Customers" then
            local elapsed=0
            local driver=game:GetService("RunService").Heartbeat:Connect(function(dt)
                if not enabled("EventStoreOptimize") or a.instancing.GetInstanceID()~="MysteryStore" then return end
                elapsed+=dt
                if elapsed+0.000001<0.2 then return end
                local accumulated=elapsed;elapsed=0
                local ok,problem=pcall(fn,accumulated)
                if not ok then report("customerRender",problem) end
            end)
            local ok=pcall(function()connection:Disable()end)
            if not ok then driver:Disconnect();return end
            customerPump={connection=connection,driver=driver}
            controller.customerRenderHz=5
            break
        end
    end
end
-- Xóa hình khối nhà khác phía client; giữ cây plot, sàn và máy game tham chiếu.
local function pruneOtherHouses(a)
    if not enabled("EventStoreOptimize") or a.instancing.GetInstanceID()~="MysteryStore" then return end
    local own=a.base.Plot()
    if not own or own:IsDestroyed() or own:GetOwner()~=a.player then return end
    local now=os.clock()
    if sceneryIndex>#sceneryQueue and now>=sceneryScanAt then
      table.clear(sceneryQueue);sceneryIndex=1;sceneryScanAt=now+15
      for _,plot in ipairs(a.base.All()) do
        if plot~=own and not plot:IsDestroyed() then
            local model=plot:GetModel()
            local sections=model and model:FindFirstChild("Sections")
            if sections then
                for _,level in ipairs(sections:GetChildren()) do
                    local number=level.Name:match("^Level(%d+)$")
                    if number then
                        for _,name in ipairs({"Level"..number,"Base"..number}) do
                            local scenery=level:FindFirstChild(name)
                            if scenery and now-(scenerySeen[scenery] or -math.huge)>=30 then
                                scenerySeen[scenery]=now
                                for _,part in ipairs(scenery:GetDescendants()) do
                                    if part:IsA("BasePart") and part.Anchored then
                                        sceneryQueue[#sceneryQueue+1]={part=part,plot=plot,scenery=scenery}
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end
      end
    end
    local deadline=os.clock()+0.002
    local count=0
    while sceneryIndex<=#sceneryQueue and count<80 and os.clock()<deadline do
        local entry=sceneryQueue[sceneryIndex];sceneryQueue[sceneryIndex]=false;sceneryIndex+=1;count+=1
        if not enabled("EventStoreOptimize") or ownPlot(a)~=own or a.instancing.GetInstanceID()~="MysteryStore" then return end
        if entry.plot:GetOwner()~=a.player and not entry.plot:IsDestroyed() and entry.part.Parent
            and entry.part:IsDescendantOf(entry.scenery) and entry.part.Anchored then
            entry.part:Destroy()
            controller.removedHouseParts=(controller.removedHouseParts or 0)+1
        end
    end
    if sceneryIndex>#sceneryQueue then table.clear(sceneryQueue);sceneryIndex=1 end
end
local function restoreVisuals()
    restoreCustomerPump()
    table.clear(sceneryQueue);sceneryIndex=1;sceneryScanAt=0;table.clear(scenerySeen)
    if controller.sceneryJob then
        pcall(task.cancel,controller.sceneryJob)
        controller.sceneryJob=nil
    end
    for index=#visualEdits,1,-1 do
        local edit=visualEdits[index]
        -- Không ghi đè patch mới của script khác khi người dùng tắt/reload.
        if edit.object[edit.key]==edit.applied then
            local ok,problem=pcall(function()edit.object[edit.key]=edit.original end)
            if not ok then report("optimize",problem) end
        end
    end
    table.clear(visualEdits)
    visualInstalled=false
    controller.optimizeCount=0
end
local function installVisuals()
    if visualInstalled then return end
    local a=api()
    local function patch(object,key,value)
        if type(object)~="table" or object[key]==nil then return end
        local original=object[key]
        local ok,problem=pcall(function()object[key]=value end)
        if ok then visualEdits[#visualEdits+1]={object=object,key=key,original=original,applied=value}
        else report("optimize",problem) end
    end
    local function cosmetic(object,key,zero)
        local original=object and object[key]
        if type(original)~="function" then return end
        patch(object,key,function(...)
            if enabled("EventStoreOptimize") and a.instancing.GetInstanceID()=="MysteryStore" then
                if zero then return 0 end
                return
            end
            return original(...)
        end)
    end
    local function feature(name)
        local ok,value=pcall(a.store.Feature,name)
        if ok then return value end
        report("optimize:"..name,value)
        return nil
    end
    local rigs=feature("Rigs")
    cosmetic(rigs,"OnScreen",true)
    cosmetic(rigs,"DrawDistance",true)
    cosmetic(rigs,"AnimDistance",true)
    patch(rigs,"MAX_PINS",0)
    local customers=feature("Customers")
    patch(customers,"PINNED",{})
    patch(customers,"SELECT_EVERY",1)
    patch(customers,"SELECT_BACKLOG",1)
    -- Giữ callback mạng gốc; chỉ bỏ phần tạo mô hình/hoạt ảnh phía client.
    local swap=feature("Swap")
    cosmetic(swap,"Play")
    cosmetic(swap,"PlayChase")
    patch(feature("BoxDropFx"),"MAX_ALIVE",0)
    local decor=feature("DecorFx")
    cosmetic(decor,"Placed")
    cosmetic(decor,"ChipChanged")
    cosmetic(feature("LevelFx"),"LevelUp")
    local boost=feature("BoostFx")
    for _,key in ipairs({"Pulse","Flash","TierThree","Expired"})do cosmetic(boost,key)end
    cosmetic(feature("Upgrades"),"FXScale",true)
    controller.optimizeCount=#visualEdits
    visualInstalled=true
    controller.sceneryJob=task.defer(function()
        while enabled("EventStoreOptimize") do
            local ok,problem=pcall(pruneOtherHouses,a)
            if not ok then report("scenery",problem) end
            local renderOK,renderProblem=pcall(reduceCustomerRendering,a)
            if not renderOK then report("customerRender",renderProblem) end
            task.wait(sceneryIndex<=#sceneryQueue and 0.25 or 2)
        end
        controller.sceneryJob=nil
    end)
end

-- ============================================================================
-- [MS-WORKERS] Main tuần tự; farm/gift/boost riêng, không bị animation giữ vòng chính.
local function mainStep(c)
    if rainbowStep(c)then return end
    if gumballStep(c)then return end
    trimCooldowns()
    -- Rời pad khi đã bổ sung đủ hoặc chưa có hộp cần lên booth, không chờ tác vụ nền.
    if not lease and enabled("EventStoreAutoStock") and not stockReady(c) and c.api.pad.OnPad() then
        padContext=c
        leaveOwnedPad()
    end
    -- Bổ sung bộ 7/8/9 hoặc bán box9 được ưu tiên trước tác vụ nền.
    -- Lease đang di chuyển vẫn phải hoàn tất để không có hai chủ vị trí.
    if not lease and enabled("EventStoreAutoStock") and (vipOnly or (topSellerLocks(c) and stockReady(c))) and stockStep(c) then return end
    if waiting("main",c) or lease then return end
    -- Áp khóa trước khi quyết định vào pad, tránh bán trong lúc khóa chưa xác nhận.
    if unlockStockStep(c) then return end
    -- Establish native farming once, then park before independent operations.
    -- Only plot changes / disabled native farming require another setup visit.
    if wantsPad(c) and (not nativeMatches(c) or not c.api.pad.OnPad()) then
        parkFarmOnPad(c)
        return
    end
    if levelStep(c) or registerStep(c) or decorStep(c) or combineStep(c) or merchantStep(c) or stockStep(c) then return end
    if enabled("EventStoreFastFarm") and not lease and not c.api.pad.OnPad() then
        local landing=c.api.base.ZoneLanding(c.plot)
        if landing and (c.root.Position-landing.Position).Magnitude>12 then
            local ok=approach(c,"EventStoreFastFarm",landing)
            local owned=lease
            if ok and owned then owned.back=landing end
            if owned then releaseLease(owned) end
        end
    end
end
local function anyEnabled()
    -- Optimize đơn lẻ không tạo 4 worker auto hoặc đọc Save liên tục.
    for flag,on in pairs(controller.flags)do if flag~="EventStoreOptimize" and on then return true end end
    return false
end
local function stopJobs()
    finishRainbow()
    resetTargetCache()
    for _,job in pairs(controller.jobs)do pcall(task.cancel,job)end
    table.clear(controller.jobs)
    if controller.merchantConnection then controller.merchantConnection:Disconnect();controller.merchantConnection=nil end
    pcall(leaveOwnedPad)
    pcall(releaseLease)
    pcall(releaseNativeFarm)
    pcall(clearFarm)
end
controller.Stop=function()
    controller.active=false
    if controller.entryJob then pcall(task.cancel,controller.entryJob);controller.entryJob=nil end
    stopJobs();restoreVisuals()
end
-- [MS-ENTRY-SEARCH] Resolve own plot, stream the center / opposite ends, then
-- land inside its break area once. Never use another player's house as home.
local function recoverEntry()
    if controller.entryReadyCharacter==api().player.Character then
        local p=ownPlot(api())
        if p and controller.entryReadyScope==tostring(p.Id) then return end
    end
    if lease then return end
    local a=api()
    local character=a.player.Character
    local root=character and character:FindFirstChild("HumanoidRootPart")
    local humanoid=character and character:FindFirstChildOfClass("Humanoid")
    if not root or not humanoid or humanoid.Health<=0 then return end
    local c=context()
    local landing=c and a.base.ZoneLanding(c.plot)
    if c and landing then
        local flag
        for name,on in pairs(controller.flags) do if on then flag=name;break end end
        if not flag then return end
        controller.entryMoving=true
        local arrived=approach(c,flag,landing)
        local owned=lease
        if arrived and owned then
            owned.back=landing
            controller.entryReadyScope=c.scope
            controller.entryReadyCharacter=character
            controller.entrySearchIndex=0
            report("entry",nil)
        end
        if owned then releaseLease(owned) end
        controller.entryMoving=false
        return
    end
    if os.clock()<(controller.nextEntrySearch or 0) then return end
    controller.nextEntrySearch=os.clock()+4
    local model=a.instancing.GetModel()
    local ground=model and model:FindFirstChild("ZONE_GROUND")
    local floor
    for _,part in ipairs(ground and ground:GetDescendants() or {}) do
        if part:IsA("BasePart") and part.CanCollide and (not floor or part.Size.X*part.Size.Z>floor.Size.X*floor.Size.Z) then floor=part end
    end
    if not floor then report("entry","Đang chờ sàn event tải để tìm nhà.");return end
    local index=(controller.entrySearchIndex or 0)+1
    if index>3 then
        controller.entrySearchIndex=0
        controller.nextEntrySearch=os.clock()+20
        report("entry","Chưa tải được nhà sau khi tìm giữa và hai đầu map; chờ rồi tìm lại.")
        return
    end
    controller.entrySearchIndex=index
    local offset=index==1 and 0 or index==2 and 0.38 or -0.38
    local point=floor.CFrame:PointToWorldSpace(floor.Size.Z>=floor.Size.X
        and Vector3.new(0,floor.Size.Y/2+4,floor.Size.Z*offset)
        or Vector3.new(floor.Size.X*offset,floor.Size.Y/2+4,0))
    if not controller.active or a.instancing.GetInstanceID()~="MysteryStore" or a.player.Character~=character then return end
    controller.entryMoving=true
    root.AssemblyLinearVelocity=Vector3.zero
    character:PivotTo(CFrame.new(point))
    -- The map geometry determines search positions; no fixed plot ID/coords.
    pcall(a.player.RequestStreamAroundAsync,a.player,point,2)
    controller.entryMoving=false
    report("entry","Đang tải khu vực "..index.."/3 để tìm nhà của bạn.")
end
-- Một luồng vào event dùng chung, kể cả khi chỉ bật Optimize từ launcher.
local function ensureEntry()
    if controller.entryJob then return end
    controller.entryJob=task.defer(function()
        local nextAttempt=0
        while controller.active do
            local wanted=false
            for _,on in pairs(controller.flags)do if on then wanted=true;break end end
            if not wanted then break end
            local ok,problem=pcall(function()
                local library=game:GetService("ReplicatedStorage"):FindFirstChild("Library")
                local client=library and library:FindFirstChild("Client")
                local module=client and client:FindFirstChild("InstancingCmds")
                if not module then return end
                local instancing=require(module)
                if not controller.active then return end
                local stillWanted=false
                for _,on in pairs(controller.flags)do if on then stillWanted=true;break end end
                if not stillWanted then return end
                if instancing.GetInstanceID()=="MysteryStore" then recoverEntry();return end
                controller.entryReadyCharacter=nil;controller.entryReadyScope=nil
                controller.entrySearchIndex=0
                if os.clock()<nextAttempt then return end
                nextAttempt=os.clock()+10
                if instancing.DoesMeetRequirement("MysteryStore") then
                    instancing.Enter("MysteryStore")
                end
            end)
            if not ok then controller.entryMoving=false;report("entry",problem) end
            task.wait(1)
        end
        controller.entryJob=nil
    end)
end
local function worker(name,delay,step)
    controller.jobs[name]=task.defer(function()
        while controller.active and anyEnabled() do
            local ok,problem=pcall(function()
                if controller.entryMoving then return end
                if rainbow.busy and name~="main"then return end
                local c=context()
                if c then step(c) elseif name=="farm" then
                    clearFarm()
                    if targetCache.folder then resetTargetCache() end
                    releaseNativeFarm();padContext=nil
                end
            end)
            if not ok then
                if lease and lease.flag~="EventStoreAutoGift" and name=="main"
                    or lease and lease.flag=="EventStoreAutoGift" and name=="gift" then pcall(releaseLease) end
                report(name,problem)
            else report(name,nil) end
            task.wait(ok and delay or 2)
        end
    end)
end
local function setToggle(flag,on)
    if not controller.active then return end
    controller.flags[flag]=on==true
    if on then ensureEntry() end
    if flag=="EventStoreOptimize" then
        if on then
            local ok,problem=pcall(installVisuals)
            if not ok then restoreVisuals();report("optimize",problem) end
        else restoreVisuals() end
        return
    end
    if not on then
        if flag=="EventStoreAutoRainbowChest" and not enabled("EventStoreAutoGumball") then finishRainbow()end
        if flag=="EventStoreAutoGumball" then
            gumball.pending=nil;gumball.nextAt=0;gumball.scope=nil
            if not enabled("EventStoreAutoRainbowChest") then finishRainbow()end
        end
        if flag=="EventStoreFastFarm" or flag=="EventStoreAutoStock" then
            pcall(leaveOwnedPad)
            pcall(releaseNativeFarm)
        end
        if flag=="EventStoreFastFarm" then pcall(clearFarm);resetTargetCache() end
        if lease and lease.flag==flag then pcall(releaseLease) end
        if flag=="EventStoreAutoMerchant" and controller.merchantConnection then
            controller.merchantConnection:Disconnect();controller.merchantConnection=nil
        end
    end
    if not anyEnabled() then stopJobs();return end
    if not next(controller.jobs) then
        worker("main",0.5,mainStep)
        worker("farm",0.12,farmStep)
        worker("gift",1.5,giftStep)
        worker("boost",0.75,boostStep)
    end
end
controller.Status=function()
    local flags={}
    for flag,on in pairs(controller.flags)do flags[flag]=on end
    local keep={}
    for id,count in pairs(boxKeep) do keep[id]=count end
    return {active=controller.active,flags=flags,movement=movement.mode,keepBoxes=keep,moving=lease and lease.flag,
        optimizePatches=controller.optimizeCount or 0,removedHouseParts=controller.removedHouseParts or 0,
        pending=session.pending,gumballPending=gumball.pending,rainbowBusy=rainbow.busy,errors=controller.errors,workMetrics=table.clone(workMetrics),customerRenderHz=controller.customerRenderHz,nativeFarmOwned=nativeFarm.owned,
        parkedOnPad=padContext~=nil and dependencies~=nil and dependencies.pad.OnPad() or false}
end
local function configure(settings)
    if not controller.active then return end
    settings=settings or {}
    assert(type(settings)=="table","eventStore cần là bảng cấu hình")
    local mode=settings.movement or movement.mode
    assert(mode=="teleport" or mode=="walk","eventStore.movement cần là teleport hoặc walk")
    local timeout=tonumber(settings.walkTimeout) or movement.timeout
    assert(timeout>=5 and timeout<=180,"eventStore.walkTimeout cần từ5 tới180giây")
    local boosts=table.clone(boostSelection)
    if settings.boosts~=nil then
        assert(type(settings.boosts)=="table","eventStore.boosts cần là bảng")
        for family,on in pairs(settings.boosts) do
            assert(boosts[family]~=nil,"eventStore.boosts chỉ nhận CustomerRarity và BoxDrops")
            assert(type(on)=="boolean","eventStore.boosts cần true/false")
            boosts[family]=on
        end
    end
    local keep={}
    for id,count in pairs(boxKeep) do keep[id]=count end
    if settings.keepBoxes~=nil then
        local library=game:GetService("ReplicatedStorage").Library
        keep=normalizeBoxKeep(settings.keepBoxes,boxKeep,require(library.Types.MysteryStore.Boxes))
    end
    movement.version+=1
    movement.mode, movement.timeout=mode,timeout
    boxKeep=keep
    boostSelection=boosts
    if lease then releaseLease() end
end
controller.Configure=configure
features.EventStoreSettings={configure=configure}
features.EventStoreVipOnly={default=false,duy=function(on)
    assert(type(on)=="boolean","Box 7/8/9 refill requires true/false")
    vipOnly=on
    refillTarget=nil
    refillScope=nil
end}
features.EventStoreLockedBoxes={default={},getOptions=function()
    local library=game.ReplicatedStorage.Library
    local boxes=require(library.Types.MysteryStore.Boxes)
    local defs=require(library.Types.MysteryStore)
    local result={}
    for rung=defs.LOCKABLE_FROM,boxes.Count()do result[#result+1]=boxes.Box(rung).Id end
    return result
end,duy=function(values)
    assert(type(values)=="table","EventStoreLockedBoxes must be a list of box IDs")
    local allowed=features.EventStoreLockedBoxes.getOptions()
    local selected={}
    for _,id in ipairs(values)do
        assert(table.find(allowed,id),"Box cannot be locked: "..tostring(id))
        selected[id]=true
    end
    for id in pairs(selectedBoxLocks)do managedBoxLocks[id]=true end
    for id in pairs(selected)do managedBoxLocks[id]=true end
    selectedBoxLocks=selected
end}

-- ============================================================================
-- [MS-EXPORT] Callback chung cho UI và launcher; không tự bật khi load.
for _,flag in ipairs({"EventStoreFastFarm","EventStoreAutoRegister","EventStoreAutoLevel","EventStoreAutoDecor",
    "EventStoreAutoStock","EventStoreAutoGift","EventStoreAutoMerchant","EventStoreAutoCombine","EventStoreAutoBoost","EventStoreOptimize","EventStoreAutoRainbowChest","EventStoreAutoGumball","EventStoreAutoLockBoxes"}) do
    features[flag]={duy=function(on)setToggle(flag,on)end}
end
return features

end)()
features.Stop=function()
 local runtime=getgenv().DuyDuy209MysteryStore
 if runtime and runtime.Stop then runtime.Stop() end
end
for flag,feature in pairs(eventStore) do features[flag]=feature end
return features
