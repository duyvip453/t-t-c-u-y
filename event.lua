-- DUY_DUY_EVENT_MODULE_V1
-- Local event 1.lua -> duyvip453/t-t-c-u-y/event.lua.
-- Stats chung và Christmas RNG; worker chỉ chạy khi bật toggle.
local features = {}
local input = ...
if type(input)~="table" then input={} end
local clock=input.clock or os.clock
local startedAt=input.startedAt or clock()
local stopped=false
local statsApi,base=nil,{}
local petCache,petCacheAt
local stats={}
features.Statistics=stats

-- ============================================================================
-- [ST-CORE] Dữ liệu dùng chung; dependencies có thể cung cấp riêng cho mock test.
local function statsDependencies()
    if statsApi then return statsApi end
    if type(input.dependencies)=="table" then statsApi=input.dependencies;return statsApi end
    local lib=assert(game:GetService("ReplicatedStorage"):WaitForChild("Library",10),"Game Library unavailable")
    statsApi={
        save=require(lib.Client.Save),currency=require(lib.Client.CurrencyCmds),
        pets=require(lib.Client.PetCmds),eggs=require(lib.Client.EggCmds),
        directory=require(lib.Directory.Pets),items=require(lib.Items),
        calc=require(lib.Balancing.CalcPetPower),constants=require(lib.Balancing.Constants),
    }
    return statsApi
end
local function validNumber(value)
    return type(value)=="number" and value==value and value>-math.huge and value<math.huge
end
local function rate(value,key,now)
    if not validNumber(value) then return nil end
    if base[key]==nil then base[key]=value end
    local elapsed=math.max(0,now-startedAt)
    if elapsed<3600 then return nil end
    return (value-base[key])*3600/elapsed
end

-- ============================================================================
-- [ST-PETS] Pet hiếm, pet damage cao nhất và cache5s.
function stats.ReadInventory()
    if stopped then return nil end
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

-- ============================================================================
-- [ST-INFO1] Diamonds, slot pet/trứng và thời gian chạy.
function stats.ReadInfo1()
    if stopped then return nil end
    local api=statsDependencies()
    local data=api.save.Get()
    if not data then return nil end
    local now=clock()
    local diamonds=api.currency.Get("Diamonds")
    local equipped=api.pets.GetEquipped()
    local petCount=0
    if type(equipped)=="table" then for _ in pairs(equipped) do petCount+=1 end end
    return {diamonds=diamonds,diamondRate=rate(diamonds,"Diamonds",now),
        petSlots=api.pets.GetMaxEquipped(),equipped=petCount,eggSlots=api.eggs.GetMaxHatch(),
        elapsed=math.max(0,now-startedAt)}
end

-- ============================================================================
-- [ST-INFO2] Tổng pet hiếm và tốc độ trứng từ dữ liệu game.
local eggBase,eggBaseAt,lastEggCount
function stats.ReadInfo2()
    if stopped then return nil end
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
    local out={}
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

-- ============================================================================
-- [EVENT-NEW] Thêm từng feature ở đây khi đã xác minh cơ chế sự kiện mới.
-- Giao diện toggle giữ contract features.Flag.duy(on, shared).
local jobs={}
local enabled:{[string]:boolean}={}
local eventApi,rollConnection
local nextRoll=0
local ownRollEvent=false
local rollStartedAt
local pendingRoll
local releaseRollOwner
local releaseManualRollGuard
local ownGuardThread
local rollRuntime={attempts=0,accepted=0,rejected=0,completed=0}
local rollFailureStreak=0
local priorityReader
function features.SetPriorityReader(reader)
    assert(type(reader)=="function","Priority reader must be a function")
    priorityReader=reader
end
local function peppermintPriority()
    return priorityReader and priorityReader()==true
end
local function eventDependencies()
    if eventApi then return eventApi end
    if input.eventApi then eventApi=input.eventApi;return eventApi end
    local lib=assert(game:GetService("ReplicatedStorage"):WaitForChild("Library",10),"Game Library unavailable")
    local function use(module:any):any return require(module) end
    eventApi={
        roll=use(lib.Client.RngEggCmds),front=use(lib.Client.RngEggFrontend),
        eggs=use(lib.Directory.RngEggs),tree=use(lib.Util.ChristmasRngTree),
        upgrades=use(lib.Client.ChristmasRngTreeCmds),instance=use(lib.Client.InstancingCmds),
        network=use(lib.Client.Network),save=use(lib.Client.Save),
        player=game:GetService("Players").LocalPlayer,
    }
    -- The native UI owns its Auto/Hide workers. Resolve its real entry points
    -- once so the script can take ownership without stacking two roll loops.
    local scripts=eventApi.player.PlayerScripts:FindFirstChild("Scripts")
    local gameScripts=scripts and scripts:FindFirstChild("Game")
    local rng=gameScripts and gameScripts:FindFirstChild("Rng")
    local native=rng and rng:FindFirstChild("RngEgg Opening (UI & Interact)")
    if native and type(getsenv)=="function" then eventApi.nativeRollUI=getsenv(native)end
    return eventApi
end
local function observeRolls(api)
    if rollConnection then return end
    rollConnection=api.roll.Rolled:Connect(function(definition)
        if definition and definition._id=="ChristmasRng" then
            if ownRollEvent then ownRollEvent=false;return end
            rollStartedAt=nil
            nextRoll=clock()+api.roll.ComputeCooldown(definition)
        end
    end)
end
-- [RNG-ENTRY] Startup barrier: native entry must finish before UI applies toggles.
function features.EnterEvent(cancelled)
    local instance=input.entryApi or eventDependencies().instance
    local function ready()
        local current=instance.Get()
        return instance.GetInstanceID()=="ChristmasRng" and current and current.model
            and current.model.Parent~=nil
    end
    if ready() then return true end
    if stopped or cancelled and cancelled() then return false,"Startup cancelled" end
    instance.Enter("ChristmasRng")
    local deadline=clock()+30
    while not stopped and not (cancelled and cancelled()) and clock()<deadline do
        if ready() then return true end
        (input.wait or task.wait)(0.2)
    end
    return false,stopped and "Startup cancelled" or "Christmas RNG entry was not confirmed within 30 seconds"
end
-- [RNG-ROLL] Native Roll owns rewards/locks; finish only the native reveal
-- bookkeeping, without constructing the visual animation or changing speed.
local function prepareFastRoll(api)
    if not api.finishRoll then
        local env=getfenv(api.front.PlayAnimation)
        local items,clear=env.pressItems,env.clearHidden
        assert(type(items)=="function" and type(clear)=="function","Native RNG reward cleanup unavailable")
        api.finishRoll=function(result)clear(items(result))end
    end
    if not releaseRollOwner then
        local native=api.nativeRollUI
        local hidden=api.roll.IsRollingHidden()
        local auto=hidden
        local armed=api.network and api.save and type(api.roll.GetPower)=="function"
            and api.roll.GetPower(api.eggs.ChristmasRng,"AutoRoll")>0
        if armed and not api.autoCommands then
            local function command(fn)
                assert(type(fn)=="function" and debug and type(debug.getconstants)=="function","Native Auto Roll protocol unavailable")
                local constants=debug.getconstants(fn)
                local name
                for i,value in ipairs(constants)do
                    if value=="Fire" and type(constants[i+1])=="string"then
                        assert(not name,"Native Auto Roll protocol is ambiguous")
                        name=constants[i+1]
                    end
                end
                return assert(name,"Native Auto Roll command not found")
            end
            api.autoCommands={arm=command(native and native.enableAuto),disarm=command(native and native.disableAuto)}
        end
        if native and type(native.enableAuto)=="function" and debug and debug.getupvalues then
            for _,value in ipairs(debug.getupvalues(native.enableAuto))do
                if value==api.eggs.ChristmasRng then auto=true;break end
            end
        end
        if auto then
            assert(native and type(native.disableAuto)=="function","Stop native Auto Roll before enabling script Auto Roll")
            native.disableAuto()
        end
        if type(api.roll.GuardPress)=="function"then
            releaseManualRollGuard=api.roll.GuardPress(function()
                return enabled.EventAutoRoll==true and not stopped and coroutine.running()~=ownGuardThread
            end)
        end
        -- Same one-time Auto Roll protocol as native enableAuto, without its
        -- second loop. The server-owned RngAutoRolling flag grants AutoRollSpeed.
        if armed then api.network.Fire(api.autoCommands.arm)end
        rollRuntime.autoMode=armed==true
        rollRuntime.modeRequestedAt=clock()
        releaseRollOwner=function()
            releaseRollOwner=nil
            if releaseManualRollGuard then releaseManualRollGuard();releaseManualRollGuard=nil end
            local owner=getgenv().DuyDuyEventAutoRollOwner
            local mayRestore=not owner or owner==features
            if armed and mayRestore then api.network.Fire(api.autoCommands.disarm)end
            rollRuntime.autoMode=false
            if auto and mayRestore and input.resumeNativeRoll==true then
                native.enableAuto(api.eggs.ChristmasRng)
                if hidden then native.enableHiddenRolls()end
            end
        end
    end
    if rollRuntime.autoMode and not api.save.Get().RngAutoRolling then
        assert(clock()-rollRuntime.modeRequestedAt<10,"Auto Roll mode was not confirmed; native protocol may have changed")
        return false
    end
    return true
end
local function finishPendingRoll(api)
    local result=pendingRoll
    if not result then return end
    if not result.cleaned then
        api.finishRoll(result.summary)
        result.cleaned=true
    end
    if not result.landed then
        api.roll.Landed:FireAsync(result.definition)
        result.landed=true
    end
    if not result.pressed then
        api.roll.Pressed:FireAsync(result.definition,result.summary)
        result.pressed=true
    end
    pendingRoll=nil
    rollRuntime.completed+=1
end
local function scriptPressGuarded(roll)
    ownGuardThread=coroutine.running()
    local ok,guarded=pcall(roll.PressGuarded)
    ownGuardThread=nil
    if not ok then error(guarded,0)end
    return guarded
end
local function rollStep(api)
    finishPendingRoll(api)
    if api.instance.GetInstanceID()~="ChristmasRng" then
        if releaseRollOwner then releaseRollOwner()end
        return 1
    end
    if not prepareFastRoll(api)then return 0.05 end
    local roll=api.roll
    local definition=api.eggs.ChristmasRng
    -- Recompute while waiting: potion/weather speed can change mid-cycle.
    local cooldown=roll.ComputeCooldown(definition)
    rollRuntime.cooldown=cooldown
    if rollStartedAt then nextRoll=rollStartedAt+cooldown end
    if clock()<nextRoll then return math.min(0.1,math.max(0.01,nextRoll-clock()))end
    if roll.IsRollingHidden() or roll.IsStoppingHiddenRoll()or roll.IsRevealing()
        or roll.UpgradesOpen()or scriptPressGuarded(roll)then return 0.05 end
    rollStartedAt=clock()
    nextRoll=rollStartedAt+cooldown
    ownRollEvent=true
    rollRuntime.attempts+=1
    local call=table.pack(pcall(roll.Roll,"ChristmasRng"))
    if not call[1]then ownRollEvent=false;rollStartedAt=nil;nextRoll=clock()+1;error(call[2],0)end
    local ok,message,result=call[2],call[3],call[4]
    rollRuntime.lastLatency=clock()-rollStartedAt
    if ok and result then
        rollFailureStreak=0
        rollRuntime.accepted+=1
        rollRuntime.lastError=nil
        pendingRoll={definition=definition,summary=result}
        finishPendingRoll(api)
    else
        ownRollEvent=false
        rollRuntime.rejected+=1
        rollRuntime.lastError=message or "Roll was not accepted"
        -- A refusal is not a completed roll; back off instead of hammering.
        rollFailureStreak=math.min(rollFailureStreak+1,6)
        rollStartedAt=nil
        nextRoll=clock()+math.min(5,math.max(0.1,cooldown*0.25)*2^(rollFailureStreak-1))
    end
    return math.min(0.1,math.max(0.01,nextRoll-clock()))
end
-- [RNG-UPGRADE] Chỉ nút có prerequisite, chưa sở hữu và đủ tiền; rẻ trước, mỗi lần một nút.
local progressZones
local function progression(api,zones)
    if not zones then
        progressZones=progressZones or (input.automationApi and input.automationApi.zoneCmds)
        if not progressZones then
            local lib:any=assert(game:GetService("ReplicatedStorage"):WaitForChild("Library",10))
            local function use(module:any):any return require(module) end
            progressZones=use(lib.Client.InstanceZoneCmds)
        end
        zones=progressZones
    end
    local opened=1 -- Hub is zone 1, as on the event information panel.
    for zone=2,5 do if zones.IsUnlocked(zone) then opened+=1 end end
    local upgrades=0
    for id,node in pairs(api.tree.All()) do
        if not node.Root and api.upgrades.IsUnlocked(id) then upgrades+=1 end
    end
    return opened,upgrades
end
local function upgradeStep(api)
    if peppermintPriority() then return 1 end
    if api.instance.GetInstanceID()~="ChristmasRng" or not api.upgrades.IsLoaded() then return 2 end
    if enabled.EventAutoOpenZone then
        local zones,upgrades=progression(api)
        if zones<3 and upgrades>=10 then return 1 end
    end
    local best,price
    for id,node in pairs(api.tree.All()) do
        if not node.Root and not api.upgrades.IsUnlocked(id) and api.tree.CanBuy(api.player,id)
            and api.upgrades.CanAfford(id) then
            local cost=api.upgrades.Price(id)
            if type(cost)=="number" and cost>=0 and (not price or cost<price or(cost==price and id<best)) then
                best,price=id,cost
            end
        end
    end
    if not best then return 2 end
    -- Unlock gọi native purchase và đồng bộ Save sau khi server chấp nhận, không mở frontend.
    local accepted=api.upgrades.Unlock(best)
    return accepted and 0.5 or 3
end
local function setEventToggle(flag,on,step)
    enabled[flag]=on==true
    if not on or stopped or jobs[flag] then return end
    jobs[flag]=task.defer(function()
        local ownedApi
        while enabled[flag] and not stopped or flag=="EventAutoRoll" and pendingRoll do
            local ok,delay=pcall(function()
                local api=ownedApi or eventDependencies()
                ownedApi=api
                if flag=="EventAutoRoll" and (stopped or not enabled[flag])then finishPendingRoll(api);return 0.05 end
                if flag=="EventAutoRoll" then observeRolls(api) end
                return step(api)
            end)
            if not ok then
                if features[flag].lastError~=tostring(delay) then warn("[Christmas RNG] "..tostring(delay)) end
                features[flag].lastError=tostring(delay)
            else features[flag].lastError=nil end
            task.wait(ok and delay or 5)
        end
        jobs[flag]=nil
        if flag=="EventAutoRoll" then
            if rollConnection then rollConnection:Disconnect();rollConnection=nil end
            if releaseRollOwner then releaseRollOwner()end
        end
    end)
end
features.EventAutoRoll={default=false,duy=function(on)
    local env=getgenv()
    if on and not stopped then
        local previous=env.DuyDuyEventAutoRollOwner
        if previous and previous~=features and previous.EventAutoRoll then previous.EventAutoRoll.duy(false)end
        env.DuyDuyEventAutoRollOwner=features
    elseif env.DuyDuyEventAutoRollOwner==features then env.DuyDuyEventAutoRollOwner=nil end
    if not on and releaseManualRollGuard then releaseManualRollGuard();releaseManualRollGuard=nil end
    setEventToggle("EventAutoRoll",on,rollStep)
end}
features.EventAutoRoll.metrics=rollRuntime
features.EventAutoUpgrade={default=false,duy=function(on)setEventToggle("EventAutoUpgrade",on,upgradeStep)end}

-- [RNG-AUTOMATION] Configuration is applied before toggles through the UI registry.
local automation={craftPotions={},usePotions={},useDice={},diceTable={}}
local automationApi
local function diceId(name)
    local normalized=name:gsub(string.char(194,160)," "):gsub("%s+"," "):match("^%s*(.-)%s*$"):lower()
    local aliases={
        ["lucky dice"]="Lucky Dice V3",["lucky dice i"]="Lucky Dice V3",
        ["lucky dice 1"]="Lucky Dice V3",["lucky dice v3"]="Lucky Dice V3",
        ["lucky dice ii"]="Lucky Dice II V3",["lucky dice 2"]="Lucky Dice II V3",
        ["lucky dice ii v3"]="Lucky Dice II V3",
        ["mega dice"]="Mega Lucky Dice V3",["mega dice i"]="Mega Lucky Dice V3",
        ["mega dice 1"]="Mega Lucky Dice V3",["mega lucky dice"]="Mega Lucky Dice V3",
        ["mega lucky dice i"]="Mega Lucky Dice V3",["mega lucky dice 1"]="Mega Lucky Dice V3",
        ["mega lucky dice v3"]="Mega Lucky Dice V3",
        ["mega dice ii"]="Mega Lucky Dice II V3",["mega dice 2"]="Mega Lucky Dice II V3",
        ["mega lucky dice ii"]="Mega Lucky Dice II V3",["mega lucky dice 2"]="Mega Lucky Dice II V3",
        ["mega lucky dice ii v3"]="Mega Lucky Dice II V3",
    }
    return aliases[normalized]
end
function features.ConfigureAutomation(value)
    assert(type(value)=="table","Automation config must be a table")
    for _,key in ipairs({"craftPotions","usePotions","useDice","diceTable"}) do
        assert(type(value[key] or {})=="table",key.." must be a table")
    end
    local clean={}
    for _,key in ipairs({"craftPotions","usePotions","useDice","diceTable"}) do
        clean[key]={}
        for index in pairs(value[key] or {}) do
            assert(type(index)=="number" and index>=1 and index%1==0 and index<=#value[key],
                key.." must be a contiguous array")
        end
        for index,rule in ipairs(value[key] or {}) do
            if type(rule)=="string" then rule={id=rule} end
            assert(type(rule)=="table" and type(rule.id)=="string","Each rule needs an id")
            local copy=table.clone(rule)
            if copy.amount==nil then copy.amount=copy.amout end
            copy.amout=nil
            if key=="craftPotions" or key=="usePotions" then
                local name,roman=copy.id:match("^(.-)%s+(I+)$")
                if name then
                    copy.id=name
                    copy.tier=({I=1,II=2,III=3})[roman]
                end
                copy.id=copy.id:gsub("^RNG%s+","")
                copy.id=({["Roll Potion"]="RollFaster",["Coins Potion"]="MoreCoins",
                    ["Rarity Potion"]="GoldRainbow",["Shiny Potion"]="Shiny"})[copy.id] or copy.id
                if key=="craftPotions" then copy.amount=1 end
            else
                copy.id=assert(diceId(copy.id),
                    ("%s[%d]: unknown dice %q. Use Lucky Dice / Lucky Dice II / Mega Lucky Dice / Mega Lucky Dice II")
                        :format(key,index,rule.id))
            end
            assert(copy.enabled==nil or type(copy.enabled)=="boolean","enabled must be true/false")
            for _,field in ipairs({"tier","amount","keep"}) do
                local n=copy[field]
                if n~=nil then
                    assert(type(n)=="number" and n==n and n<math.huge and n>=0 and n%1==0,
                        field.." must be a nonnegative integer")
                end
            end
            if key=="craftPotions" or key=="usePotions" then
                assert(table.find({"RollFaster","MoreCoins","GoldRainbow","Shiny"},copy.id),"Unknown potion")
                assert(copy.tier and copy.tier>=1 and copy.tier<=3,"Potion tier must be 1..3")
            else
                assert(table.find({"Lucky Dice V3","Lucky Dice II V3","Mega Lucky Dice V3","Mega Lucky Dice II V3"},copy.id),"Unknown dice")
            end
            clean[key][#clean[key]+1]=copy
        end
    end
    automation=clean
end
local function automationDependencies()
    if automationApi then return automationApi end
    local api=eventDependencies()
    if input.automationApi then automationApi=input.automationApi;return automationApi end
    local lib:any=game:GetService("ReplicatedStorage"):WaitForChild("Library",10)
    assert(lib,"Game Library unavailable")
    local function use(m:any):any return require(m) end
    automationApi={base=api,network=use(lib.Client.Network),save=use(lib.Client.Save),
        currency=use(lib.Client.CurrencyCmds),zones=use(lib.Util.ChristmasRngZones),
        zoneCmds=use(lib.Client.InstanceZoneCmds),machines=use(lib.Client.MachineCmds),
        directory=use(lib.Directory),items=use(lib.Items),inventory=use(lib.Client.InventoryCmds),
        consumables=use(lib.Client.ConsumableCmds),effects=use(lib.Client.EffectCmds),
        dice=use(lib.Client.LuckyDiceCmds),diceTypes=use(lib.Types.LuckyDice),
        front=use(lib.Client.BreakableFrontend),merchantUtil=use(lib.Util.MerchantUtil),
        http=game:GetService("HttpService"),flags=use(lib.Client.FFlags),
        chestTypes=use(lib.Types.ChristmasRng),chestWorld=use(lib.Types.ChristmasRng.World),
        breakableTypes=use(lib.Types.Breakables)}
    return automationApi
end
local function inEvent(a) return not stopped and a.base.instance.GetInstanceID()=="ChristmasRng" end
local function container(a) return a.inventory.Container() end
local function amount(a,item)
    local bag=container(a)
    return bag and bag:CountAny(item) or 0
end
local function potion(a,rule)
    return a.items.Consumable("ChristmasRng "..rule.id.." Potion"):SetTier(rule.tier)
end
local function openZoneStep()
    local a=automationDependencies()
    if not inEvent(a) then return 2 end
    if not a.base.upgrades.IsLoaded() then return 2 end
    local zones,upgrades=progression(a.base,a.zoneCmds)
    if zones<3 and upgrades<10 then return 1 end
    local zone=a.zones.NextZone(function(id)return a.zoneCmds.IsUnlocked(id)end)
    if not zone then return 3 end
    local price=a.zones.PriceForZone(zone)
    if price and a.currency.CanAfford("ChristmasRngCoins",price) then
        a.network.Invoke("InstanceZones_RequestPurchase","ChristmasRng",zone,price)
    end
    return 2
end
local function usePotionStep()
    local a=automationDependencies()
    if not inEvent(a) then return 2 end
    for _,rule in ipairs(automation.usePotions) do
        if rule.enabled~=false then
            local item=potion(a,rule)
            local effect="ChristmasRng "..rule.id.." Potion"
            local tier,remaining=a.effects.GetBest(effect)
            if (tier==0 or tier<=rule.tier and remaining<=1) and amount(a,item)>(rule.keep or 0) then
                -- Resolve the actual inventory UID, never the descriptor's generated UID.
                local data=a.save.Get()
                for uid,entry in pairs(data and data.Inventory and data.Inventory.Consumable or {}) do
                    local owned=a.items.From("Consumable",table.clone(entry)):SetUID(uid)
                    if owned:GetId()==item:GetId() and owned:GetTier()==rule.tier then
                        a.consumables.Consume(owned,1)
                        return 2
                    end
                end
            end
        end
    end
    return 1
end
local function useDiceStep()
    local a=automationDependencies()
    if not inEvent(a) then return 2 end
    for _,rule in ipairs(automation.useDice) do
        if rule.enabled~=false then
            local standard=a.diceTypes.ItemInfo.Standard[rule.id]
            local mega=a.diceTypes.ItemInfo.Mega[rule.id]
            local remaining=standard and a.dice.GetTimerForStandardIndex(standard.Order)
                or mega and a.dice.GetAmountForMegaIndex(mega.Order)
            local ready=remaining and remaining<=(standard and 1 or 0)
            if ready and amount(a,a.items.Misc(rule.id))>(rule.keep or 0) then
                a.network.Invoke("LuckyDice_Consume_V3",rule.id,1)
                return 2
            end
        end
    end
    return 0.5
end
local function diceTableStep()
    local a=automationDependencies()
    if not inEvent(a) then return 2 end
    for _,rule in ipairs(automation.diceTable) do
        if rule.enabled~=false and a.diceTypes.RecipeReady(rule.id) then
            local limit=rule.amount==0 and a.diceTypes.MAX_AMOUNT or (rule.amount or 1)
            local n=math.min(limit,a.dice.ComputeMaxCraftable(rule.id),a.diceTypes.MAX_AMOUNT)
            for _,ingredient in ipairs(a.diceTypes.Recipes[rule.id]) do
                local reserve=0
                if ingredient.Class.Name=="Misc" then
                    for _,other in ipairs(automation.diceTable) do
                        if other.id==ingredient:GetId() then reserve=math.max(reserve,other.keep or 0) end
                    end
                    for _,other in ipairs(automation.useDice) do
                        if other.id==ingredient:GetId() then reserve=math.max(reserve,other.keep or 0) end
                    end
                end
                n=math.min(n,math.floor(math.max(0,amount(a,ingredient)-reserve)/ingredient:GetAmount()))
            end
            if n>=1 then a.dice.Craft(rule.id,n);return 2 end
        end
    end
    return 2
end
local function craftPotionStep()
    local a=automationDependencies()
    if not inEvent(a) then return 2 end
    local definition=a.directory.HalloweenCraftingMachines.ChristmasRngPotions
    local usable,reason=a.machines.CanUse(definition.MachineName)
    if not usable then
        local feature=(features :: any).EventAutoCraftPotion
        feature.status=reason or "Waiting for machine access"
        return 3
    end
    local queue=a.network.Invoke("HalloweenCraftingMachine_GetQueue")
    if not enabled.EventAutoCraftPotion or not inEvent(a) or peppermintPriority() then return 2 end
    if type(queue)~="table" then return 3 end
    for _,entry in ipairs(queue) do
        if entry.MachineId==definition._id then
            local recipe=definition.Recipes[entry.RecipeIndex]
            local seconds=recipe and definition.CraftSeconds(nil,recipe.Duration or 0)
            if seconds and type(entry.CreationTime)=="number"
                and workspace:GetServerTimeNow()>=entry.CreationTime+seconds then
                a.network.Invoke("HalloweenCraftingMachine_Claim",entry.UID)
                return 2
            end
        end
    end
    for _,rule in ipairs(automation.craftPotions) do
        if rule.enabled~=false then
            for index,recipe in ipairs(definition.Recipes) do
                if recipe.Result:GetId()==potion(a,rule):GetId() and recipe.Result:GetTier()==rule.tier
                    and definition.HasUpgrade(nil,recipe.RequiredUpgradeId) then
                    local queued=false
                    for _,entry in ipairs(queue) do
                        if entry.MachineId==definition._id and entry.RecipeIndex==index then queued=true end
                    end
                    if not queued then
                        local n=1
                        for _,ingredient in ipairs(recipe.Ingredients) do
                            local cost=ingredient.Amount or 1
                            if ingredient.AmountFFlag then
                                local raw=a.flags.Get(a.flags.Keys[ingredient.AmountFFlag])
                                if type(raw)=="string" then raw=a.http:JSONDecode(raw)[ingredient.AmountIndex] end
                                if type(raw)=="number" then cost=raw end
                            end
                            n=math.min(n,math.floor(amount(a,ingredient.Item)/math.max(1,cost)))
                        end
                        if n>=1 then
                            a.network.Invoke("HalloweenCraftingMachine_StartCraft",definition._id,index,n)
                            return 2
                        end
                    end
                end
            end
        end
    end
    return 2
end
local movementOwner,movementUntil
local function approach(a,position,owner,radius)
    if peppermintPriority() then return false end
    if movementOwner and movementOwner~=owner and clock()<movementUntil then return false end
    movementOwner,movementUntil=owner,clock()+5
    local character=a.base.player.Character
    local root=character and character:FindFirstChild("HumanoidRootPart")
    if not root or root.Anchored then return false end
    if (root.Position-position).Magnitude>(radius or 18) then
        root.CFrame=CFrame.new(position+Vector3.new(0,3,radius and 5 or 10),position)
        return false
    end
    return true
end
local function buyDiceStep()
    local a=automationDependencies()
    if not inEvent(a) then return 3 end
    local id="ChristmasRngDiceMerchant"
    local offers=a.network.Invoke("Merchant_GetOffers")
    if not enabled.EventAutoBuyDice or not inEvent(a) then return 3 end
    local shop=type(offers)=="table" and offers[id]
    if not shop or type(shop.Offers)~="table" then return 5 end
    local data=a.save.Get()
    if not data then return 3 end
    local respect=a.merchantUtil.RespectLevelFromExperience((data.MerchantExperience or {})[id] or 0)
    for slot,offer in pairs(shop.Offers) do
        if offer.Stock>0 and respect>=offer.Respect then
            local item=a.items.From(offer.ItemData.class,offer.ItemData.data)
            local price=a.items.From(offer.PriceData.class,offer.PriceData.data)
            local isDice=a.diceTypes.ItemInfo.Standard[item:GetId()] or a.diceTypes.ItemInfo.Mega[item:GetId()]
            if isDice and amount(a,price)>=price:GetAmount() then
                local machine=a.machines.GetAll(a.directory.Merchants[id].MachineName)[1]
                if not machine then return 3 end
                if not approach(a,machine.Position,"merchant") then return 0.5 end
                if not a.machines.CanUse(machine.MachineName) then return 2 end
                a.network.Invoke("Merchant_RequestPurchase",id,tonumber(slot),false,shop.Seed)
                return 2
            end
        end
    end
    return 5
end
local chestTargetUid,chestTargetModel,chestInstance
local function clearChestTarget()
    chestTargetUid,chestTargetModel,chestInstance=nil,nil,nil
end
-- Names/UIDs are not identities: use the current definition, then class + event ownership.
local function isEventChest(target,a)
    local model=target and target.model
    if not model or not model:IsDescendantOf(workspace) then return false end
    if type(target.health)=="number" and target.health<=0 then return false end
    local types=a.chestTypes
    if types and (types.IsLuckChest(target.id) or target.id==types.MEGA_CHEST) then return true end
    local class=target.class or model:GetAttribute("BreakableClass")
    if class~="Chest" then return false end
    local parentType=model:GetAttribute("ParentType") or target.parentType
    local parentID=model:GetAttribute("ParentID") or target.parentID
    if parentType~=nil or parentID~=nil then
        return parentType==a.breakableTypes.ParentType.Instance and parentID=="ChristmasRng"
    end
    -- Some event records omit parent attributes. Require the live event's zone bounds.
    local current=a.base.instance.Get()
    if not current or not current.model or not a.chestWorld or not types then return false end
    local position=target.position or model:GetPivot().Position
    for zone=1,#types.ZONES do
        if a.chestWorld.Inside(current.model,zone,position) then return true end
    end
    return false
end
function features.HasActiveChest()
    if stopped or not enabled.EventAutoBreakChest or not chestTargetUid or not automationApi then return false end
    local a=automationApi
    if not inEvent(a) or a.base.instance.Get()~=chestInstance then return false end
    if chestTargetModel and chestTargetModel.Parent then
        chestTargetUid=chestTargetModel:GetAttribute("BreakableUID") or chestTargetUid
    end
    local target=a.front.Get(chestTargetUid)
    return isEventChest(target,a)==true and target.model==chestTargetModel
end
local function chestStep()
    local a=automationDependencies()
    if not inEvent(a) then clearChestTarget();return 2 end
    local currentInstance=a.base.instance.Get()
    if chestInstance and chestInstance~=currentInstance then clearChestTarget() end
    local things=workspace:FindFirstChild("__THINGS")
    local folder=things and things:FindFirstChild("Breakables")
    if not folder then return 2 end
    local tapChest=getfenv(a.front.Get).forceClickBreakable
    assert(type(tapChest)=="function","Native chest tap unavailable")
    -- A surviving model may receive a replacement UID. Read its current attribute first.
    if chestTargetModel and chestTargetModel.Parent then
        chestTargetUid=chestTargetModel:GetAttribute("BreakableUID") or chestTargetUid
    end
    local target=chestTargetUid and a.front.Get(chestTargetUid)
    if chestTargetUid and (not isEventChest(target,a) or target.model~=chestTargetModel) then
        clearChestTarget()
        target=nil
    end
    if not target then
    for _,model in ipairs(folder:GetChildren()) do
        local uid=model:GetAttribute("BreakableUID")
        local candidate=uid and a.front.Get(uid)
        if isEventChest(candidate,a) then
            chestTargetUid,chestTargetModel,chestInstance=uid,candidate.model,currentInstance
            target=candidate
            break
        end
    end
    end
    if target then
        local position=target.position or target.model:GetPivot().Position
        if approach(a,position,"chest") then tapChest(chestTargetUid,false) end
        return 0.5
    end
    return 2
end
local mutating=false
local stationApi
local function stationDependencies()
    if stationApi then return stationApi end
    if input.stationApi then stationApi=input.stationApi;return stationApi end
    local a=automationDependencies()
    local lib:any=game:GetService("ReplicatedStorage"):WaitForChild("Library",10)
    local function use(m:any):any return require(m) end
    stationApi={a=a,stations=use(lib.Util.ChristmasRngStations),world=use(lib.Types.ChristmasRng.World),
        elf=use(lib.Util.ChristmasRngElf),damage=use(lib.Modules.RngInstanceDamage),
        terms=use(lib.Util.ChristmasRngTerms),boards=use(lib.Client.LeaderboardCmds),
        contests=use(lib.Directory.LeaderboardContests)}
    return stationApi
end
local function opened(a,zone) return zone==1 or a.zoneCmds.IsUnlocked(zone)==true end
local function piecePosition(piece)
    if not piece then return nil end
    if piece:IsA("BasePart") then return piece.Position end
    if piece:IsA("Model") then return piece:GetPivot().Position end
    return nil
end
local stationPetCache={}
local function sameScalarEntry(a,b)
    if not a then return false end
    for key,value in pairs(b)do
        if type(value)=="table" or a[key]~=value then return false end
    end
    for key in pairs(a)do if b[key]==nil then return false end end
    return true
end
local function stationInventoryPet(a,uid,entry)
    local cached=stationPetCache[uid]
    if cached and sameScalarEntry(cached.raw,entry)then return cached.pet end
    local pet=a.items.From("Pet",table.clone(entry)):SetUID(uid)
    stationPetCache[uid]={raw=table.clone(entry),pet=pet}
    return pet
end
local function stationStep()
    local s=stationDependencies()
    local a=s.a
    if not inEvent(a) then return 2 end
    local instance=a.base.instance.Get()
    local data=a.save.Get()
    if not instance or not data then return 2 end
    local records=data.ChristmasRng and data.ChristmasRng.Stations or {}
    local best
    local powers={}
    local function powerOf(pet)
        -- Native Compute uses StackKey + live damage multiplier (verified v27564).
        -- Cache only within this pass so changing FFlags never leaves stale power.
        local key=pet:StackKey()
        if powers[key]==nil then powers[key]=s.damage.Compute(pet,0)end
        return powers[key]
    end
    for uid,entry in pairs(data.Inventory.Pet or {}) do
        local pet=stationInventoryPet(a,uid,entry)
        if not pet:Directory().ugc and pet:GetExclusiveLevel()<=0 then
            local power=powerOf(pet)
            if type(power)=="number" and (not best or power>best.power) then best={uid=uid,power=power} end
        end
    end
    local inventory=data.Inventory.Pet or {}
    for uid in pairs(stationPetCache)do if not inventory[uid]then stationPetCache[uid]=nil end end
    if not best then return 3 end
    for zone=2,5 do
        if opened(a,zone) then
            local record=records[tostring(zone)]
            local slots=s.stations.Slots(a.base.player,zone)
            local free=s.stations.Used(record)<slots
            local weakest
            if not free then
                for uid,entry in pairs(record and record.Entries or {}) do
                    if entry.State=="held" and type(entry.Pet)=="table" then
                        local pet=a.items.From("Pet",table.clone(entry.Pet))
                        local power=powerOf(pet)
                        if type(power)=="number" and (not weakest or power<weakest.power) then
                            weakest={uid=uid,power=power}
                        end
                    end
                end
            end
            if free or weakest and best.power>weakest.power then
                local position=piecePosition(s.world.ManagePiece(instance.model,zone))
                if not position or not approach(a,position,"station",8) then return 1 end
                if free then
                    instance:InvokeCustom("ChristmasRng_StationPut",zone,{best.uid})
                else
                    -- One pull per tick. Re-read the replicated inventory before the next put.
                    instance:InvokeCustom("ChristmasRng_StationPull",zone,weakest.uid)
                end
                return 2
            end
        end
    end
    return 5
end
local nextStationLoot=clock()+300
local lootZone=2
local function collectStationStep()
    if clock()<nextStationLoot then return 1 end
    local s=stationDependencies()
    local a=s.a
    if not inEvent(a) then return 2 end
    local instance=a.base.instance.Get()
    if not instance then return 2 end
    while lootZone<=5 do
        local zone=lootZone
        if opened(a,zone) then
            local piece=s.world.CollectPad(instance.model,zone) or s.world.ManagePiece(instance.model,zone)
            local position=piecePosition(piece)
            if position then
                if not approach(a,position,"stationLoot",8) then return 1 end
                instance:InvokeCustom("ChristmasRng_StationClaim",zone)
            end
        end
        lootZone+=1
        return 1
    end
    lootZone=2
    nextStationLoot=clock()+300
    return 1
end
local function elfStep()
    local s=stationDependencies()
    local a=s.a
    if not inEvent(a) then return 3 end
    if s.elf.FoundToday(a.base.player) then return 30 end
    local instance=a.base.instance.Get()
    if not instance then return 3 end
    local zone=instance:GetAttribute("ChristmasRngElfZone")
    local spot=instance:GetAttribute("ChristmasRngElfSpot")
    if type(zone)~="number" or not opened(a,zone) or type(spot)~="number" then return 5 end
    local position=piecePosition(s.world.ElfSpot(instance.model,spot))
    if position and approach(a,position,"elf",8) then instance:InvokeCustom("ChristmasRng_ElfFind") end
    return 3
end
local nextBoardRefresh=0
local boardRefreshing=false
function stats.ReadEvent()
    if stopped then return nil end
    local s=stationDependencies()
    local a=s.a
    if not inEvent(a) then return {outside=true} end
    local data=a.save.Get()
    if not data then return nil end
    local out={zones=0,totalZones=5,coin=a.currency.Get("ChristmasRngCoins"),
        upgrades=0,totalUpgrades=0,stationUsed=0,stationSlots=0}
    local records=data.ChristmasRng and data.ChristmasRng.Stations or {}
    for zone=1,5 do
        if opened(a,zone) then
            out.zones+=1
            if zone>1 then
                out.stationUsed+=s.stations.Used(records[tostring(zone)])
                out.stationSlots+=s.stations.Slots(a.base.player,zone)
            end
        end
    end
    for id,node in pairs(a.base.tree.All()) do
        if not node.Root then
            out.totalUpgrades+=1
            if a.base.upgrades.IsUnlocked(id) then out.upgrades+=1 end
        end
    end
    out.rolls=data.ChristmasRng and data.ChristmasRng.Rolls
    out.points=data.ChristmasRng and data.ChristmasRng.Points
    local terms=s.terms.Terms(a.base.player)
    out.luck=terms and terms.Luck
    local rollBoard=s.contests.ChristmasRNGRolls.Leaderboard
    local luckBoard=s.contests.ChristmasRngPoints.Leaderboard
    local function rank(id)
        local data=s.boards.Get(id)
        local playerData=data and data.LocalPlayer
        local value=playerData and tonumber(playerData.GlobalRank)
        return value and value>0 and value or nil
    end
    out.rollRank=rank(rollBoard)
    out.luckRank=rank(luckBoard)
    if not boardRefreshing and clock()>=nextBoardRefresh then
        nextBoardRefresh=clock()+60
        boardRefreshing=true
        task.defer(function()
            pcall(function()
                if stopped then return end
                s.boards.RequestChunk(rollBoard,1)
                if stopped then return end
                s.boards.RequestChunk(luckBoard,1)
            end)
            boardRefreshing=false
        end)
    end
    return out
end
for flag,step in pairs({EventAutoOpenZone=openZoneStep,EventAutoCraftPotion=craftPotionStep,
    EventAutoUsePotion=usePotionStep,EventAutoUseDice=useDiceStep,EventAutoDiceTable=diceTableStep,
    EventAutoBuyDice=buyDiceStep,EventAutoBreakChest=chestStep,EventAutoStation=stationStep,
    EventAutoCollectStationLoot=collectStationStep,EventAutoElfToday=elfStep}) do
    features[flag]={default=false,duy=function(on)
        if flag=="EventAutoStation" and not on then table.clear(stationPetCache)end
        if flag=="EventAutoBreakChest" and not on then clearChestTarget() end
        if flag=="EventAutoCollectStationLoot" and on and not enabled[flag] then
            nextStationLoot=clock()+300
            lootZone=2
        end
        setEventToggle(flag,on,function()
            if flag~="EventAutoUsePotion" and flag~="EventAutoUseDice" and peppermintPriority() then return 0.5 end
            if mutating then return 0.2 end
            mutating=true
            local ok,result=pcall(step)
            mutating=false
            if not ok then error(result,0) end
            return result
        end)
    end}
end
function features.Stop()
    stopped=true
    if releaseManualRollGuard then releaseManualRollGuard();releaseManualRollGuard=nil end
    local env=getgenv()
    if env.DuyDuyEventAutoRollOwner==features then env.DuyDuyEventAutoRollOwner=nil end
    clearChestTarget()
    -- Để request native đang chờ hoàn tất và nhả khóa của game; không cancel giữa Invoke.
    for flag in pairs(jobs) do enabled[flag]=false end
    table.clear(jobs)
    if rollConnection then rollConnection:Disconnect();rollConnection=nil end
    eventApi=nil
    petCache=nil
    table.clear(stationPetCache)
    statsApi=nil
    table.clear(base)
end
return features
