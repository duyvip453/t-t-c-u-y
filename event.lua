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
local nativeRollOwned=false
local approach,atMachine,nativeButton,nativeFunction,useInventoryDice,useSpeedDice,readBoostZone
local maintenanceOwner
local priorityReader
local director={enabled=false,movementEnabled=true,useHoverboard=true,movementMode="Teleport",zone=nil,fast=false,status="Idle",recoveries=0}
local eventServices
local stationWork={active=false,retryAt=0,confirmed=0,rejected={}}
features.StationState=stationWork
local upgradeVisit={priority=false,purchased=0,retryAt=0}
features.UpgradeVisit=upgradeVisit
features.ZoneDirector=director
local navigation -- Created lazily, so loading this module never starts a worker.
local miniGame={entering=false,nativePaused=false,retryAt=0,joined=0,completed=0}
features.MiniGame=miniGame
local sledUpgrade={priority=false,retryAt=0,purchased=0}
features.SledUpgrade=sledUpgrade
local miniGamePlaying,dismissSledSummary
local evilSanta={priority=false,entering=false,retryAt=0,joined=0,completed=0,taps=0}
features.EvilSanta=evilSanta
local function miniGamePriority()
    return (enabled.EventAutoPlayMiniGame==true and(miniGame.entering or miniGame.inside)and not sledUpgrade.priority
        or evilSanta.priority)and director.movementEnabled~=false
end
local function speedZoneActive()
    if readBoostZone then return readBoostZone()==2 end
    return director.enabled and director.fast==true
end
local function boostZoneActive()
    if readBoostZone then return readBoostZone()~=nil end
    return director.enabled and director.boosting==true
end
-- [RNG-BOOST-ROLL] UI/launcher and automatic weather changes share the registry.
local rollControl,boostRollActive,boostRollRestore
function features.SetRollControl(setter) rollControl=setter;boostRollActive=nil end
function features.SyncBoostRoll(active)
    if not enabled.EventTopRoll then
        boostRollActive,boostRollRestore=nil,nil
        return
    end
    active=active==true
    if boostRollActive==active then return end
    local previous=boostRollActive
    if active then boostRollRestore=enabled.EventAutoRoll==true end
    if active or previous==true then
        local target=active or boostRollRestore==true
        if rollControl then rollControl(target)
        else features.EventAutoRoll.duy(target)end
    end
    if not active then boostRollRestore=nil end
    boostRollActive=active
end
features.EventTopRoll={default=true,duy=function(on)
    on=on==true
    if enabled.EventTopRoll==on then return end
    enabled.EventTopRoll=on
    -- Disabling this policy never writes Auto Roll, even during a boost.
    boostRollActive,boostRollRestore=nil,nil
    if on then features.SyncBoostRoll(speedZoneActive())end
end}
function features.GetRollPolicyState()
    return {active=boostRollActive,restore=boostRollRestore}
end
function features.RestoreRollPolicyState(state)
    if enabled.EventTopRoll and type(state)=="table"then
        boostRollActive,boostRollRestore=state.active,state.restore
    end
end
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
    if instance.GetInstanceID()=="NightSled"then
        return true,"Night Sled active; RNG actions paused"
    end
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
            if mayRestore and input.resumeNativeRoll~=false and api.instance.GetInstanceID()=="ChristmasRng" then
                native.enableAuto(api.eggs.ChristmasRng)
                native.enableHiddenRolls()
                rollRuntime.mode="Native Auto + Hide"
            end
        end
    end
    -- Instance hooks may restore the native animated worker AFTER fast ownership
    -- was acquired. Reclaim it on later ticks as well, without touching a live
    -- request/reveal lock. Re-arm the same native mode after disableAuto disarms it.
    if releaseRollOwner and api.front.AutoRolling==true then
        api.nativeRollUI.disableAuto()
        if rollRuntime.autoMode then
            api.network.Fire(api.autoCommands.arm)
            rollRuntime.modeRequestedAt=clock()
        end
        rollRuntime.nativeResyncs=(rollRuntime.nativeResyncs or 0)+1
        return false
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
-- Native Roll owns its in-flight flag. Read it without changing locks or upvalues.
local busyRollFunction,busyRollSlot
local function nativeRollBusy(roll)
    if not debug or type(debug.getupvalues)~="function"or type(debug.getupvalue)~="function"then return false end
    if busyRollFunction~=roll.Roll then
        busyRollFunction,busyRollSlot=roll.Roll,nil
        for slot,value in ipairs(debug.getupvalues(roll.Roll))do
            if type(value)=="boolean"then
                if busyRollSlot then busyRollSlot=nil;break end
                busyRollSlot=slot
            end
        end
    end
    return busyRollSlot~=nil and debug.getupvalue(roll.Roll,busyRollSlot)==true
end
local function rollStep(api)
    finishPendingRoll(api)
    if upgradeVisit.priority then return 0.1 end
    -- Let the last native request finish before handing over to SledDeck.
    if miniGame.entering or evilSanta.entering then rollRuntime.mode="Waiting: event entry";return 0.1 end
    if api.instance.GetInstanceID()~="ChristmasRng" then
        if releaseRollOwner then releaseRollOwner()end
        if nativeRollOwned then api.nativeRollUI.disableAuto();nativeRollOwned=false end
        rollRuntime.mode="Paused: outside Christmas RNG"
        return 1
    end
    local native=api.nativeRollUI
    if nativeRollOwned then native.disableAuto();nativeRollOwned=false end
    rollRuntime.mode="Fast roll"
    if not prepareFastRoll(api)then return 0.05 end
    if api.instance.GetInstanceID()~="ChristmasRng"then return 0.1 end
    local roll=api.roll
    local definition=api.eggs.ChristmasRng
    -- Recompute while waiting: potion/weather speed can change mid-cycle.
    local cooldown=roll.ComputeCooldown(definition)
    rollRuntime.cooldown=cooldown
    if rollStartedAt then nextRoll=rollStartedAt+cooldown end
    if clock()<nextRoll then return math.min(0.1,math.max(0.01,nextRoll-clock()))end
    if roll.IsRollingHidden() or roll.IsStoppingHiddenRoll()or roll.IsRevealing()
        or roll.UpgradesOpen()or scriptPressGuarded(roll)then return 0.05 end
    if nativeRollBusy(roll)then
        rollRuntime.busyWaits=(rollRuntime.busyWaits or 0)+1
        return 0.05
    end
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
-- [RNG-MINI-GAME] Enter("ride") owns countdown, launch and the return trip.
-- Do not press Launch/Hold here: during a raid those inputs trigger a boost.
local miniGameApi
local function restoreMiniGameRoll(api)
    if not miniGame.nativePaused then return end
    miniGame.nativePaused=false
    if enabled.EventAutoRoll then return end -- The fast worker resumes itself.
    if releaseRollOwner then releaseRollOwner();return end
    if api.instance.GetInstanceID()=="ChristmasRng"and input.resumeNativeRoll~=false then
        api.nativeRollUI.enableAuto(api.eggs.ChristmasRng)
        api.nativeRollUI.enableHiddenRolls()
    end
end
local function miniGameDependencies()
    if miniGameApi then return miniGameApi end
    if input.miniGameApi then miniGameApi=input.miniGameApi;return miniGameApi end
    local lib:any=game:GetService("ReplicatedStorage"):FindFirstChild("Library")
    local function use(module:any):any return require(module)end
    miniGameApi={deck=use(lib.Client.ChristmasRngCmds.SledDeck),raid=use(lib.Client.NightSledCmds.Raid),
        night=use(lib.Client.ChristmasRngCmds.SledNight),tabs=use(lib.Client.TabController),
        run=use(lib.Client.NightSledCmds.Run),shop=use(lib.Client.ChristmasRngCmds.SledShop)}
    return miniGameApi
end
miniGamePlaying=function()
    return not stopped and eventDependencies().instance.GetInstanceID()=="NightSled"
        and miniGameDependencies().raid.Active()==true
end
dismissSledSummary=function()
    local tabs=miniGameDependencies().tabs
    if tabs and tabs.Get()=="NightSledSummary"then
        -- Same handler as the native Okay button; releases HoldEggReveals too.
        tabs.CloseTab()
        miniGame.summariesClosed=(miniGame.summariesClosed or 0)+1
        return true
    end
    local tab=tabs and tabs.Get()
    local name=type(tab)=="string"and tab:lower()or ""
    local informational=tab=="Message"or name:find("notification",1,true)or name:find("notice",1,true)or name:find("alert",1,true)
    if informational and clock()>=(miniGame.nextDialogAt or 0)then
        miniGame.nextDialogAt=clock()+0.5
        local player=eventDependencies().player
        local root=player and player.PlayerGui:FindFirstChild(tab,true)
        local function caption(button)
            local label=button:IsA("TextButton")and button or button:FindFirstChildWhichIsA("TextLabel",true)
            return tostring(label and label.Text or button.Name):gsub("<[^>]*>",""):lower():gsub("[^%w]","")
        end
        -- Acknowledge information, or cancel a choice. Never approve a purchase/delete prompt.
        local choices={ok=true,okay=true,close=true,continue=true,gotit=true,x=true,cancel=true,no=true}
        local clicked=root and nativeButton and nativeButton(root,function(button)return choices[caption(button)]==true end)
        if not clicked and tabs.Get()==tab then tabs.CloseTab()end
        if tabs.Get()~=tab then miniGame.dialogsClosed=(miniGame.dialogsClosed or 0)+1 end
        return true
    end
    return false
end
local function dismissOwnedMachineTab()
    local tabs=miniGameDependencies().tabs
    if navigation and navigation.machineTab and tabs and tabs.Get()==navigation.machineTab then
        tabs.CloseTab();navigation.machineTab=nil;navigation.machineOwner=nil
        return true
    end
    return false
end
local miniGamePercent=100
features.EventMiniGamePercent={default=100,duy=function(value)
    local n=tonumber(type(value)=="string"and value:gsub("%%","")or value)
    assert(n and n==n and n>=0 and n<=100,"Mini game percent must be 0..100")
    miniGamePercent=n
end}
local function sledStateReady(native)
    if not native.run or native.run.State()then return true end
    if native.shop and clock()>=(miniGame.nextStateAt or 0)then
        miniGame.nextStateAt=clock()+3
        local current=eventDependencies().instance.Get()
        if current and current:Active()then native.shop.Refresh(current)end
    end
    return false
end
local function selectMiniGameNight(native)
    if not native.night then return true end
    if not sledStateReady(native)then return false end
    local best=native.night.BestNight()
    local selected=native.night.Clean(1+(best-1)*miniGamePercent/100,best)
    native.night.SetNight(selected,best)
    miniGame.percent=miniGamePercent;miniGame.selectedNight=selected;miniGame.maxNight=best
    if native.tabs and native.tabs.Get()=="NightSledStart"then native.tabs.CloseTab()end
    return true
end
local function miniGameStep(api)
    local feature=features.EventAutoPlayMiniGame
    if dismissSledSummary()then feature.status="Closed end card; continuing";return 0.2 end
    local id=api.instance.GetInstanceID()
    local rideNative=miniGameDependencies()
    if director.movementEnabled~=false and rideNative.run and rideNative.run.Auto and rideNative.run.SetAuto then
        if miniGame.restoreRideAuto==nil then miniGame.restoreRideAuto=rideNative.run.Auto()==true end
        if rideNative.run.Auto()and clock()>=(miniGame.rideAutoAt or 0)then
            miniGame.rideAutoAt=clock()+2;rideNative.run.SetAuto(false)
        end
    end
    if evilSanta.priority and not(id=="NightSled"and miniGameDependencies().raid.Active())then
        feature.status="Waiting: Evil Santa";return 0.5
    end
    if id=="NightSled"then
        if not miniGame.inside then miniGame.joined+=1 end
        miniGame.inside=true;miniGame.entering=false;miniGame.entryAt=nil
        local native=miniGameDependencies()
        if native.raid.Active()then
            if useSpeedDice then useSpeedDice()end
            local meter,state=native.raid.BoostMeter()
            if state=="Ready"and meter>=1 and clock()>=(miniGame.nextBoostAt or 0)then
                miniGame.nextBoostAt=clock()+0.5
                native.raid.Boost() -- Native pending/cooldown checks remain authoritative.
                miniGame.boostRequests=(miniGame.boostRequests or 0)+1
            end
            feature.status="In round; "..tostring(state)
            return 0.2
        end
        feature.status="Waiting for native launch/return"
        return 0.5
    end
    if miniGame.inside then
        miniGame.inside=false;miniGame.entering=false;miniGame.entryAt=nil;miniGame.completed+=1
        miniGame.retryAt=clock()+3
        if features.TaskCycle then features.TaskCycle.Begin()end
    end
    if id~="ChristmasRng"then feature.status="Waiting: Christmas RNG";return 1 end
    if features.TaskCycle then
        features.TaskCycle.Tick()
        if features.TaskCycle.phase=="work"then
            restoreMiniGameRoll(api)
            feature.status="Finishing tasks: "..tostring(features.TaskCycle.flag or "pass")
            return .5
        end
    end
    if sledUpgrade.priority then feature.status="Waiting: Sled Upgrades";return 0.5 end
    if not miniGame.entering then restoreMiniGameRoll(api)end
    if director.movementEnabled==false then
        restoreMiniGameRoll(api)
        miniGame.entering=false;miniGame.entryAt=nil;feature.status="Waiting: Auto Move off";return 0.5
    end
    if miniGame.entering and miniGame.entryAt then
        if clock()-miniGame.entryAt<30 then feature.status="Entering Night Sled";return 0.5 end
        miniGame.entering=false;miniGame.retryAt=clock()+10
        feature.status="Entry timed out; retrying later";return 1
    end
    if clock()<miniGame.retryAt then feature.status="Waiting for next entry";return 0.5 end
    if not miniGame.entering and navigation and navigation.workOwner then
        feature.status="Waiting for machine visit: "..navigation.workOwner;return 0.5
    end
    if not api.instance.DoesMeetRequirement("NightSled")then
        miniGame.retryAt=clock()+10;feature.status="Night Sled locked";return 1
    end
    local native=miniGameDependencies()
    if not miniGame.entering and features.TaskCycle and not features.TaskCycle.ReadyForEntry()then
        feature.status="Returning to hub before Mini Game";return .5
    end
    if dismissOwnedMachineTab()then feature.status="Closed machine before mini game";return 0.2 end
    if not selectMiniGameNight(native)then feature.status="Waiting for sled level data";return 0.5 end
    -- A waiting roll is not a sent entry. Keep checking its native lock.
    if not miniGame.entering then
        if releaseRollOwner then releaseRollOwner()end
        api.nativeRollUI.disableAuto()
        miniGame.nativePaused=true;miniGame.entering=true
    end
    if pendingRoll or ownRollEvent or nativeRollBusy(api.roll)or api.roll.IsRevealing()
        or api.roll.IsRollingHidden()or api.roll.IsStoppingHiddenRoll()then
        feature.status="Waiting for current roll";return 0.1
    end
    if api.instance.IsBusy()or native.deck.Holding()then
        feature.status="Waiting for native travel";return 0.5
    end
    if native.deck.Enter("ride")then
        miniGame.entryAt=clock();feature.status="Entering Night Sled"
    else
        miniGame.entering=false;miniGame.retryAt=clock()+3;feature.status="Entry busy; retrying later"
    end
    return 0.5
end
-- [EVIL-SANTA] Native boss entry, ordinary walking and native pet/tap selection.
local santaApi
local function santaDependencies()
    if santaApi then return santaApi end
    if input.santaApi then santaApi=input.santaApi;return santaApi end
    local lib:any=game:GetService("ReplicatedStorage").Library
    local function use(m:any):any return require(m)end
    local front=use(lib.Client.BreakableFrontend)
    local scripts=eventDependencies().player.PlayerScripts:FindFirstChild("Scripts")
    local gameScripts=scripts and scripts:FindFirstChild("Game")
    local hoverScript=gameScripts and gameScripts:FindFirstChild("Hoverboard Manager")
    santaApi={boss=use(lib.Client.NightSledCmds.Boss),run=use(lib.Client.NightSledCmds.Run),
        raid=use(lib.Client.NightSledCmds.Raid),ride=use(lib.Client.NightSledCmds.Ride),
        deck=use(lib.Client.ChristmasRngCmds.SledDeck),gate=use(lib.Client.ChristmasRngCmds.BossGate),
        world=use(lib.Types.NightSled.World),front=front,
        hover=use(lib.Client.HoverboardCmds),hoverManager=hoverScript and getsenv(hoverScript),
        pathfinding=game:GetService("PathfindingService"),tap=getfenv(front.Get).forceClickBreakable,
        sendPet=getfenv(front.Get).tryToSendPetToBreakable}
    return santaApi
end
local function stopSantaWalk()
    local walk=evilSanta.walk
    evilSanta.walk=nil
    if walk and walk.hum and walk.hum.Parent then walk.hum:MoveTo(walk.root.Position)end
end
local function restoreSantaAuto()
    if santaApi and evilSanta.restoreAuto~=nil then
        local restore=evilSanta.restoreAuto;evilSanta.restoreAuto=nil
        if restore and not santaApi.run.Auto()then santaApi.run.SetAuto(true)end
    end
end
local function restoreSantaRoll(api)
    if not evilSanta.nativePaused then return end
    evilSanta.nativePaused=false
    if enabled.EventAutoRoll then return end
    if releaseRollOwner then releaseRollOwner();return end
    if api.instance.GetInstanceID()=="ChristmasRng"and input.resumeNativeRoll~=false then
        api.nativeRollUI.enableAuto(api.eggs.ChristmasRng)
        api.nativeRollUI.enableHiddenRolls()
    end
end
local function santaWalk(a,api,position)
    local character=api.player.Character
    local root=character and character:FindFirstChild("HumanoidRootPart")
    local hum=character and character:FindFirstChildOfClass("Humanoid")
    if not root or not hum or hum.Health<=0 then stopSantaWalk();return false end
    if (root.Position-position).Magnitude<=5 then stopSantaWalk();return true end
    if a.hover.IsEquipped(api.player)then
        if a.hoverManager then a.hoverManager.Unequip(api.player)end
        return false
    end
    if input.mode=="kaitun"then
        if root.Anchored or stopped or director.movementEnabled==false then return false end
        if clock()<(evilSanta.directAt or 0)then return false end
        local target=position+Vector3.new(0,hum.HipHeight+root.Size.Y/2,0)
        root.AssemblyLinearVelocity=Vector3.zero;root.AssemblyAngularVelocity=Vector3.zero
        root.CFrame=CFrame.new(target)*root.CFrame.Rotation
        evilSanta.directAt=clock()+0.5
        return true
    end
    local walk=evilSanta.walk
    if not walk or walk.root~=root or (walk.goal-position).Magnitude>4 then
        stopSantaWalk()
        local path=a.pathfinding:CreatePath({AgentRadius=2,AgentHeight=5,AgentCanJump=true,WaypointSpacing=6})
        path:ComputeAsync(root.Position-Vector3.new(0,hum.HipHeight+root.Size.Y/2,0),position)
        if stopped or not enabled.EventAutoEvilSanta or director.movementEnabled==false then return false end
        if path.Status~=Enum.PathStatus.Success then return false end
        walk={root=root,hum=hum,goal=position,points=path:GetWaypoints(),index=2,anchor=root.Position,at=clock()}
        evilSanta.walk=walk
    end
    if (root.Position-walk.anchor).Magnitude>3 then walk.anchor=root.Position;walk.at=clock()end
    if clock()-walk.at>8 then stopSantaWalk();return false end -- Replan; never write character CFrame.
    local point=walk.points[walk.index]
    if point and (root.Position-point.Position).Magnitude<=math.max(4,hum.HipHeight+2)then
        walk.index+=1;point=walk.points[walk.index]
    end
    if point and (walk.issued~=walk.index or clock()-(walk.issuedAt or 0)>2)then
        if point.Action==Enum.PathWaypointAction.Jump then hum.Jump=true end
        hum:MoveTo(point.Position);walk.issued=walk.index;walk.issuedAt=clock()
    elseif not point then stopSantaWalk()end
    return false
end
local function santaStep(api)
    local feature=features.EventAutoEvilSanta
    if dismissSledSummary()then feature.status="Closed end card; continuing";return 0.2 end
    if director.movementEnabled==false then
        evilSanta.priority=false;evilSanta.entering=false;evilSanta.entryAt=nil
        stopSantaWalk();restoreSantaAuto();restoreSantaRoll(api)
        feature.status="Waiting: Auto Move off";return 0.5
    end
    local a=santaDependencies()
    local id=api.instance.GetInstanceID()
    if evilSanta.entering and evilSanta.entryAt then
        if evilSanta.returning and id=="ChristmasRng"then
            evilSanta.entering=false;evilSanta.entryAt=nil;evilSanta.returning=false
        elseif id=="NightSled"and a.deck.Intent()=="boss"then
            evilSanta.entering=false;evilSanta.entryAt=nil;evilSanta.returning=false;evilSanta.joined+=1
        elseif clock()-evilSanta.entryAt<30 then feature.status="Waiting for native travel";return 0.5
        else evilSanta.entering=false;evilSanta.entryAt=nil;evilSanta.returning=false;evilSanta.retryAt=clock()+10 end
    end
    local target
    if id=="NightSled"then
        for _,candidate in pairs(a.front.AllByInstanceAndClass("Chest"))do
            if candidate.clientAttributes and candidate.clientAttributes.NightSledBoss==true
                and not candidate.isDeleted and(candidate.health or 1)>0 and candidate.model and candidate.model.Parent then
                target=candidate;break
            end
        end
    end
    local available=id=="ChristmasRng"and a.gate.IsOpen()
        or id=="NightSled"and(target~=nil or a.boss.Active()or a.boss.Landing()~=nil)
    local inBoss=id=="NightSled"and a.deck.Intent()=="boss"
    evilSanta.priority=available or inBoss or evilSanta.returning==true
    if not evilSanta.priority then
        stopSantaWalk();restoreSantaAuto();restoreSantaRoll(api)
        feature.status="Waiting for Evil Santa";return 0.5
    end
    if navigation then navigation.cancel();table.clear(navigation.requests)end
    if clock()<evilSanta.retryAt then feature.status="Waiting to retry";return 0.5 end
    if id=="NightSled"then
        if evilSanta.restoreAuto==nil then
            evilSanta.restoreAuto=a.run.Auto()==true
            if evilSanta.restoreAuto then a.run.SetAuto(false)end
        end
        if a.raid.Active()or a.ride.Playing()or a.run.Launching()then
            stopSantaWalk();feature.status="Waiting for current sled round";return 0.5
        end
        local current=api.instance.Get()
        local floor=current and a.world.BossFloor(current.model)
        local character=api.player.Character
        local root=character and character:FindFirstChild("HumanoidRootPart")
        if not floor or not root then feature.status="Waiting for arena";return 0.5 end
        local delta=root.Position-floor.Position
        if delta.Magnitude>170 then
            -- The arena is a separate platform: use the game's return + boss gate entry.
            if not evilSanta.returning and not api.instance.IsBusy()then
                stopSantaWalk();evilSanta.returning=true;evilSanta.entering=true;evilSanta.entryAt=clock()
                a.deck.Return();feature.status="Returning to Evil Santa gate"
            end
            return 0.5
        end
        evilSanta.returning=false
        if target then
            evilSanta.target=target.uid
            local flat=Vector3.new(delta.X,0,delta.Z)
            local direction=flat.Magnitude>1 and flat.Unit or Vector3.new(0,0,1)
            if delta.Magnitude>35 then
                santaWalk(a,api,floor.Position+direction*25)
                feature.status="Walking to Evil Santa";return 0.2
            end
            stopSantaWalk()
            assert(type(a.tap)=="function","Native Evil Santa interaction unavailable")
            if not target.disableDamage and not(target.dir and target.dir.NoTapping)then
                a.tap(target.uid,true);evilSanta.taps+=1
            elseif not target.disableDamage and type(a.sendPet)=="function"then
                a.sendPet(target.uid)
            end
            feature.status="Fighting Evil Santa";return 0.15
        end
        stopSantaWalk()
        if evilSanta.target then evilSanta.completed+=1;evilSanta.target=nil end
        feature.status=inBoss and "Waiting for native loot/return"or "Waiting for Evil Santa to land"
        return 0.5
    end
    if id=="ChristmasRng"then
        evilSanta.returning=false
        if not a.gate.IsOpen()then
            evilSanta.priority=false;evilSanta.entering=false;evilSanta.entryAt=nil
            restoreSantaAuto();restoreSantaRoll(api);return 0.5
        end
        if not api.instance.DoesMeetRequirement("NightSled")then feature.status="Night Sled locked";return 2 end
        if dismissOwnedMachineTab()then feature.status="Closed machine before Evil Santa";return 0.2 end
        if not evilSanta.entering then
            if releaseRollOwner then releaseRollOwner()end
            api.nativeRollUI.disableAuto();evilSanta.nativePaused=true;evilSanta.entering=true
        end
        if pendingRoll or ownRollEvent or nativeRollBusy(api.roll)or api.roll.IsRevealing()
            or api.roll.IsRollingHidden()or api.roll.IsStoppingHiddenRoll()then
            feature.status="Waiting for current roll";return 0.1
        end
        if api.instance.IsBusy()or a.deck.Holding()then feature.status="Waiting for native travel";return 0.5 end
        if a.deck.Enter("boss",nil,a.gate.IsDark())then
            evilSanta.entryAt=clock();feature.status="Entering Evil Santa arena"
        else evilSanta.entering=false;evilSanta.retryAt=clock()+3 end
        return 0.5
    end
    feature.status="Waiting: Christmas RNG / Night Sled";return 1
end
-- [EVIL-SANTA-END]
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
local upgradeStep,stopUpgrade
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
                if features.TaskCycle then return features.TaskCycle.Run(flag,step,api)end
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
            if nativeRollOwned then
                local owner=getgenv().DuyDuyEventAutoRollOwner
                if (not owner or owner==features)and ownedApi.instance.GetInstanceID()=="ChristmasRng"then
                    ownedApi.nativeRollUI.enableAuto(ownedApi.eggs.ChristmasRng)
                    ownedApi.nativeRollUI.enableHiddenRolls()
                end
                nativeRollOwned=false
            end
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
    if not on and not stopped and not jobs.EventAutoRoll then
        local api=eventDependencies()
        if api.instance.GetInstanceID()=="ChristmasRng"then
            api.nativeRollUI.enableAuto(api.eggs.ChristmasRng)
            api.nativeRollUI.enableHiddenRolls()
            rollRuntime.mode="Native Auto + Hide"
        end
    end
end}
features.EventAutoRoll.metrics=rollRuntime
features.EventAutoPlayMiniGame={default=false,duy=function(on)
    if not on and miniGame.restoreRideAuto~=nil then
        local native=miniGameDependencies()
        if native.run and native.run.SetAuto then native.run.SetAuto(miniGame.restoreRideAuto)end
        miniGame.restoreRideAuto=nil
    end
    if not on then
        if miniGame.nativePaused then restoreMiniGameRoll(eventDependencies())end
        miniGame.entering=false;miniGame.entryAt=nil;miniGame.inside=false
        features.EventAutoPlayMiniGame.status="Off; current round continues"
    elseif not enabled.EventAutoPlayMiniGame then
        miniGame.retryAt=0
        if navigation then navigation.cancel();table.clear(navigation.requests)end
    end
    setEventToggle("EventAutoPlayMiniGame",on,miniGameStep)
    if features.TaskCycle then features.TaskCycle.Reset()end
end}
features.EventAutoUpgrade={default=false,duy=function(on)
    if not on and stopUpgrade then stopUpgrade()end
    setEventToggle("EventAutoUpgrade",on,upgradeStep)
end}
features.EventAutoEvilSanta={default=false,duy=function(on)
    if not on then
        evilSanta.priority=false;evilSanta.entering=false;evilSanta.entryAt=nil;evilSanta.returning=false
        stopSantaWalk();restoreSantaAuto()
        if eventApi then restoreSantaRoll(eventApi)end
    else evilSanta.retryAt=0 end
    setEventToggle("EventAutoEvilSanta",on,santaStep)
end}

-- [EVENT-VISUALS] Presentation only; currency grants and gameplay instances stay intact.
local eventEffects
local function stopEventEffects()
    local own=eventEffects
    if not own then return end
    own.active=false;eventEffects=nil
    for _,connection in ipairs(own.connections)do connection:Disconnect()end
    for _,binding in ipairs(own.bindings)do
        pcall(function()if binding.object[binding.key]==binding.wrapper then binding.object[binding.key]=binding.original end end)
    end
    for object,properties in pairs(own.records)do
        for key,record in pairs(properties)do
            pcall(function()if object[key]==record.last then object[key]=record.original end end)
        end
    end
    table.clear(own.queue);table.clear(own.pending);table.clear(own.scan);table.clear(own.records)
end
features.EventReduceEffects={default=true,duy=function(on)
    stopEventEffects()
    if not on or stopped then return end
    local lib:any=game:GetService("ReplicatedStorage").Library
    local api=input.effectsApi
    if not api then
        api={burst=require(lib.Client.CurrencyBurst),guiFX=require(lib.Client.GUIFX),
            instance=eventDependencies().instance,player=eventDependencies().player,
            world=workspace,lighting=game:GetService("Lighting"),players=game:GetService("Players")}
    end
    local own={active=true,bindings={},connections={},records=setmetatable({},{__mode="k"}),
        queue={},pending=setmetatable({},{__mode="k"}),scan={},suppressed=0,processed=0,failed=0}
    eventEffects=own;features.EffectsState=own
    local function scope()
        local id=api.instance.GetInstanceID()
        return own.active and(id=="ChristmasRng"or id=="NightSled")
    end
    local function bind(object,key,value)
        if not object or type(object[key])~="function"then return end
        local original=object[key]
        local wrapper=function(...)
            if scope()then own.suppressed+=1;return value end
            return original(...)
        end
        local ok=pcall(function()object[key]=wrapper end)
        if ok then own.bindings[#own.bindings+1]={object=object,key=key,wrapper=wrapper,original=original}
        else own.failed+=1 end
    end
    for _,name in ipairs({"Orbs","Play"})do bind(api.burst,name,0)end
    for _,name in ipairs({"Hold","HeldAmount"})do bind(api.burst,name,nil)end
    bind(api.guiFX and api.guiFX.Confetti,"Play",nil)
    local invisible=NumberSequence.new(1)
    local function kind(object)
        if object:IsA("ParticleEmitter")then return "particle"end
        if object:IsA("Trail")or object:IsA("Beam")or object:IsA("Highlight")or object:IsA("PostEffect")
            or object:IsA("Fire")or object:IsA("Smoke")or object:IsA("Sparkles")then return "enabled"end
        if object.Name=="CurrencyBurstLayer"and object:IsA("ScreenGui")then return "enabled"end
    end
    local function set(object,key,value)
        local ok=pcall(function()
            local props=own.records[object]
            if not props then props={};own.records[object]=props end
            if not props[key]then props[key]={original=object[key]}end
            object[key]=value;props[key].last=value
        end)
        if not ok then own.failed+=1 end
    end
    local function process(object)
        local k=kind(object)
        if k=="particle"then
            -- Portal code can read Enabled as readiness; leave that state untouched.
            set(object,"Rate",0);set(object,"Transparency",invisible)
        elseif k then set(object,"Enabled",false)end
        own.processed+=1
    end
    local function enqueue(object)
        if own.active and scope()and not own.pending[object]and kind(object)and #own.queue<2048 then own.pending[object]=true;own.queue[#own.queue+1]=object end
    end
    for _,root in ipairs({api.world,api.lighting})do
        own.connections[#own.connections+1]=root.DescendantAdded:Connect(enqueue)
    end
    local pg=api.player.PlayerGui
    own.connections[#own.connections+1]=pg.ChildAdded:Connect(enqueue)
    function own.Drain()
        if not own.active then return end
        local active=scope()
        if active and not own.inScope then
            own.scan={api.world,api.lighting}
            if api.players then
                for _,player in ipairs(api.players:GetPlayers())do
                    if player.Character then own.scan[#own.scan+1]=player.Character end
                end
            end
            for _,object in ipairs(pg:GetChildren())do enqueue(object)end
        elseif not active and own.inScope then
            for object,properties in pairs(own.records)do
                for key,record in pairs(properties)do pcall(function()if object[key]==record.last then object[key]=record.original end end)end
            end
            table.clear(own.records);table.clear(own.scan);table.clear(own.queue);table.clear(own.pending)
        end
        own.inScope=active
        if not active then return end
        local deadline=clock()+0.001
        for _=1,64 do
            local object=table.remove(own.queue)
                if object then own.pending[object]=nil end
            if not object then
                object=table.remove(own.scan)
                if object then
                    local ok,children=pcall(object.GetChildren,object)
                    if ok then for _,child in ipairs(children)do own.scan[#own.scan+1]=child end end
                end
            end
            if not object then break end
            pcall(process,object)
            if clock()>=deadline then break end
        end
    end
    task.defer(function()
        while own.active and not stopped do own.Drain();task.wait(.05)end
    end)
end}
-- [RNG-AUTOMATION] Configuration is applied before toggles through the UI registry.
local automation={craftPotions={},usePotions={},useDice={},diceTable={}}
local maintenance={pending={},initial=true,active=false,potionSeen={}}
local craftRuleCursor=1
local diceRuleCursor=1
local diceCraftPending
local dicePassNotes={}
features.Maintenance=maintenance
local automationApi
local function diceId(name)
    local normalized=name:gsub(string.char(194,160)," "):gsub("%s+"," "):match("^%s*(.-)%s*$"):lower()
    local aliases={
        ["lucky dice"]="Lucky Dice V3",["lucky dice i"]="Lucky Dice V3",
        ["lucky dice 1"]="Lucky Dice V3",["lucky dice v3"]="Lucky Dice V3",
        ["lucky dice ii"]="Lucky Dice II V3",["lucky dice 2"]="Lucky Dice II V3",
        ["lucky dice ii v3"]="Lucky Dice II V3",
        ["lucky dice iii"]="Lucky Dice III V3",["lucky dice 3"]="Lucky Dice III V3",
        ["lucky dice iii v3"]="Lucky Dice III V3",
        ["ice dice"]="Fire Dice V3",["icey dice"]="Fire Dice V3",
        ["fire dice"]="Fire Dice V3",["fire dice v3"]="Fire Dice V3",
        ["mega dice"]="Mega Lucky Dice V3",["mega dice i"]="Mega Lucky Dice V3",
        ["mega dice 1"]="Mega Lucky Dice V3",["mega lucky dice"]="Mega Lucky Dice V3",
        ["mega lucky dice i"]="Mega Lucky Dice V3",["mega lucky dice 1"]="Mega Lucky Dice V3",
        ["mega lucky dice v3"]="Mega Lucky Dice V3",
        ["mega dice ii"]="Mega Lucky Dice II V3",["mega dice 2"]="Mega Lucky Dice II V3",
        ["mega lucky dice ii"]="Mega Lucky Dice II V3",["mega lucky dice 2"]="Mega Lucky Dice II V3",
        ["mega lucky dice ii v3"]="Mega Lucky Dice II V3",
        ["giga dice"]="Giga Dice V3",["giga dice v3"]="Giga Dice V3",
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
            if key=="diceTable"and type(copy.amount)=="string"then
                assert(copy.amount:lower():match("^%s*max%s*$"),"amount must be an integer or max")
                copy.amount=0
            end
            if key=="craftPotions" or key=="usePotions" then
                local name,roman=copy.id:match("^(.-)%s+(I+)$")
                if name then
                    copy.id=name
                    copy.tier=({I=1,II=2,III=3})[roman]
                end
                copy.id=copy.id:gsub("^RNG%s+","")
                copy.id=({["Roll Potion"]="RollFaster",["Coins Potion"]="MoreCoins",
                    ["Rarity Potion"]="GoldRainbow",["Shiny Potion"]="Shiny"})[copy.id] or copy.id
                if key=="craftPotions" then copy.amount=0 end -- Native maximum batch, independent of legacy amount.
            else
                copy.id=assert(diceId(copy.id),
                    ("%s[%d]: unknown dice %q. Use Lucky Dice / Lucky Dice II / Lucky Dice III / Mega Lucky Dice / Mega Lucky Dice II / Icey Dice / Giga Dice")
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
                assert(table.find({"Lucky Dice V3","Lucky Dice II V3","Lucky Dice III V3","Fire Dice V3","Mega Lucky Dice V3","Mega Lucky Dice II V3","Giga Dice V3"},copy.id),"Unknown dice")
            end
            clean[key][#clean[key]+1]=copy
        end
    end
    automation=clean
    diceCraftPending=nil;table.clear(dicePassNotes)
    maintenance.pending={};maintenance.initial=true;maintenance.active=false;maintenance.potionSeen={};maintenance.owner=nil;craftRuleCursor=1;diceRuleCursor=1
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
        weather=use(lib.Util.ChristmasRngWeather),
        zoneCmds=use(lib.Client.InstanceZoneCmds),machines=use(lib.Client.MachineCmds),
        teleportMap=use(lib.Client.TeleportMapCmds),instanceTypes=use(lib.Types.Instancing),variables=use(lib.Variables),
        directory=use(lib.Directory),items=use(lib.Items),inventory=use(lib.Client.InventoryCmds),
        consumables=use(lib.Client.ConsumableCmds),effects=use(lib.Client.EffectCmds),buffs=use(lib.Client.BuffCmds),
        dice=use(lib.Client.LuckyDiceCmds),diceTypes=use(lib.Types.LuckyDice),
        diceMerchant=use(lib.Client.ChristmasRngCmds.DiceMerchant),
        front=use(lib.Client.BreakableFrontend),merchantUtil=use(lib.Util.MerchantUtil),
        http=game:GetService("HttpService"),flags=use(lib.Client.FFlags),
        chestTypes=use(lib.Types.ChristmasRng),chestWorld=use(lib.Types.ChristmasRng.World),
        breakableTypes=use(lib.Types.Breakables)}
    return automationApi
end
local function inEvent(a) return not stopped and a.base.instance.GetInstanceID()=="ChristmasRng" end
readBoostZone=function()
    local a=automationDependencies()
    if not inEvent(a)then return nil end
    local zone=a.zones.ZoneAt(a.base.player)
    return zone and zone>=2 and zone<=5 and a.zoneCmds.IsUnlocked(zone)
        and a.weather.Active(zone)~=nil and zone or nil
end
local function container(a) return a.inventory.Container() end
local function amount(a,item)
    local bag=container(a)
    return bag and bag:CountAny(item) or 0
end
local function potion(a,rule)
    return a.items.Consumable("ChristmasRng "..rule.id.." Potion"):SetTier(rule.tier)
end
local function machineBoostZone(a)
    -- Weather transitions may schedule a pass; they never interrupt an owned visit.
    for zone=2,3 do
        if a.zoneCmds.IsUnlocked(zone)and a.weather.Active(zone)then return zone end
    end
end
-- [RNG-MACHINE-PRIORITY] One machine owns movement until its work is drained.
local machineFlags={craftPotion="EventAutoCraftPotion",diceTable="EventAutoDiceTable",elfWorkshop="EventAutoElfWorkshop"}
local workshop={phase="approach",retryAt=0,claimed=0}
features.ElfWorkshopState=workshop
local function workshopParts(a)
    local instance=a.base.instance.Get()
    local yard=instance and instance.model:FindFirstChild("Yard")
    local rooms=yard and yard:FindFirstChild("Rooms")
    local room=rooms and rooms:FindFirstChild("Workshop")
    local facade=room and room:FindFirstChild("Facade")
    local interior=room and room:FindFirstChild("Interior")
    return facade and facade:FindFirstChild("Entry"),interior,
        interior and interior:FindFirstChild("Arrive"),interior and interior:FindFirstChild("Pad")
end
local function insideWorkshop(interior,position)
    local volume=interior and interior:FindFirstChild("Volume")
    if not volume or not volume:IsA("BasePart")then return false end
    local p=volume.CFrame:PointToObjectSpace(position)
    return math.abs(p.X)<=volume.Size.X/2 and math.abs(p.Z)<=volume.Size.Z/2
        and math.abs(p.Y)<=volume.Size.Y/2+3
end
local function workshopCorridor(entry,arrive,position)
    if not entry or not arrive then return false end
    local start=Vector3.new(entry.Position.X,0,entry.Position.Z)
    local finish=Vector3.new(arrive.Position.X,0,arrive.Position.Z)
    local point=Vector3.new(position.X,0,position.Z)
    local delta=finish-start
    local length=delta:Dot(delta)
    local t=length>0 and math.clamp((point-start):Dot(delta)/length,0,1)or 0
    return (point-(start+delta*t)).Magnitude<=8
        and math.abs(position.Y-(entry.Position.Y+(arrive.Position.Y-entry.Position.Y)*t))<=12
end
local function startMachinePass()
    maintenance.pending={};maintenance.owner=nil
    maintenance.potionSeen={};craftRuleCursor=1;diceRuleCursor=1
    diceCraftPending=nil;table.clear(dicePassNotes)
    for _,owner in ipairs({"craftPotion","diceTable"})do
        local rules=owner=="craftPotion"and automation.craftPotions or automation.diceTable
        if enabled[machineFlags[owner]]and #rules>0 then maintenance.pending[owner]=true end
    end
    if enabled.EventAutoElfWorkshop then maintenance.pending.elfWorkshop=true end
    maintenance.active=next(maintenance.pending)~=nil
    maintenance.initial=false
    if not maintenance.active then maintenance.nextPassAt=clock()+60 end
end
maintenanceOwner=function(a)
    if sledUpgrade.priority then return "sledUpgrade"end
    if upgradeVisit.priority and enabled.EventAutoUpgrade then return "upgrade"end
    if eventServices and eventServices.owner then return eventServices.owner end
    if stationWork and stationWork.active then return "station"end
    if features.TaskCycle and enabled.EventAutoPlayMiniGame then return features.TaskCycle.Owner()end
    local high=machineBoostZone(a)~=nil
    local highFinished=maintenance.highActive==true and not high
    maintenance.highActive=high
    -- Initial startup may do one pass. Later passes require a speed/coin
    -- episode to end; ingredients arriving by themselves never restart it.
    if not maintenance.active and(maintenance.initial or highFinished or clock()>=(maintenance.nextPassAt or 0))then startMachinePass()end
    for owner,flag in pairs(machineFlags)do
        if not enabled[flag]then maintenance.pending[owner]=nil end
    end
    local owner=maintenance.owner
    if owner and maintenance.pending[owner]then return owner end
    maintenance.owner=maintenance.pending.craftPotion and "craftPotion"or maintenance.pending.diceTable and "diceTable"
        or maintenance.pending.elfWorkshop and "elfWorkshop"or nil
    if not maintenance.owner then maintenance.active=false end
    return maintenance.owner
end
local function finishMachineWork(a,owner)
    maintenance.pending[owner]=nil
    if maintenance.owner==owner then maintenance.owner=nil end
    if next(maintenance.pending)==nil then maintenance.active=false;maintenance.initial=false;maintenance.nextPassAt=clock()+60 end
end
function features.GetMachinePassState()
    return {pending=table.clone(maintenance.pending),potionSeen=table.clone(maintenance.potionSeen),nextPassAt=maintenance.nextPassAt,
        active=maintenance.active,initial=maintenance.initial,highActive=maintenance.highActive,
        owner=maintenance.owner,craftCursor=craftRuleCursor,diceCursor=diceRuleCursor,
        dicePending=diceCraftPending and table.clone(diceCraftPending),diceNotes=table.clone(dicePassNotes)}
end
function features.RestoreMachinePassState(value)
    assert(type(value)=="table","Machine pass state must be a table")
    maintenance.pending={}
    for owner,flag in pairs(machineFlags)do
        if enabled[flag]and value.pending and value.pending[owner]then maintenance.pending[owner]=true end
    end
    maintenance.potionSeen=table.clone(value.potionSeen or{})
    maintenance.active=value.active==true and next(maintenance.pending)~=nil
    maintenance.initial=value.initial==true
    maintenance.highActive=value.highActive==true
    maintenance.nextPassAt=tonumber(value.nextPassAt)or clock()+60
    maintenance.owner=maintenance.pending[value.owner]and value.owner or nil
    craftRuleCursor=math.clamp(math.floor(tonumber(value.craftCursor)or 1),1,#automation.craftPotions+1)
    diceRuleCursor=math.clamp(math.floor(tonumber(value.diceCursor)or 1),1,#automation.diceTable+1)
    diceCraftPending=nil;dicePassNotes=table.clone(value.diceNotes or{})
    local p=value.dicePending
    if type(p)=="table"and type(p.index)=="number"and automation.diceTable[p.index]
        and automation.diceTable[p.index].id==p.id and type(p.before)=="number"and type(p.at)=="number"then
        diceCraftPending=table.clone(p)
    end
end
-- [RNG-ELF-WORKSHOP] Exact IDs from Types.ChristmasRng.DICE, never substring matching.
local workshopPriority={"Fire","LD1","LD3","Mega2","Mega1","LD2"}
features.EventWorkshopPriority={default={"Icey Dice","Lucky Dice","Lucky Dice III","Mega Lucky Dice II","Mega Lucky Dice","Lucky Dice II"},duy=function(value)
    if type(value)=="string"then value=game:GetService("HttpService"):JSONDecode(value)end
    assert(type(value)=="table","WorkshopPriority must be an ordered array")
    local result,seen={},{}
    for _,name in ipairs(value)do
        local id=assert(diceId(name),"Unknown Workshop dice: "..tostring(name))
        assert(not seen[id],"Duplicate Workshop priority: "..tostring(name));seen[id]=true;result[#result+1]=id
    end
    workshopPriority=result
end}
local function workshopChoice(offers,types,items)
    if type(offers)~="table"then return nil end
    local ranks={}
    for rank,key in ipairs(workshopPriority)do
        local id=types.DICE[key]or key
        if id then ranks[id]=rank end
    end
    local selected,best
    local fallback={}
    for slot,offer in ipairs(offers or{})do
        local packet=type(offer)=="table"and offer.Item
        if type(packet)=="table"and type(packet.class)=="string"and type(packet.data)=="table"then
            local ok,item=pcall(items.From,packet.class,table.clone(packet.data))
            if ok and item then
                fallback[#fallback+1]=slot
                local rank=packet.class=="Misc"and ranks[item:GetId()]
                if rank and (not best or rank<best)then selected,best=slot,rank end
            end
        end
    end
    if selected then return selected end
    return #fallback>0 and fallback[math.random(1,#fallback)]or nil
end
features.WorkshopChoice=workshopChoice
local function workshopStep()
    local a=automationDependencies()
    local feature=(features :: any).EventAutoElfWorkshop
    if not inEvent(a)or director.movementEnabled==false then return 0.5 end
    if clock()<workshop.retryAt then return 0.25 end
    local lib:any=game:GetService("ReplicatedStorage"):FindFirstChild("Library")
    local native=input.workshopApi or require(lib.Client.ChristmasRngCmds.Rooms)
    local rooms=input.workshopRooms or require(lib.Util.ChristmasRngRooms)
    local entry,interior,arrive,pad=workshopParts(a)
    local character=a.base.player.Character
    local root=character and character:FindFirstChild("HumanoidRootPart")
    if not entry or not interior or not arrive or not pad or not root then
        feature.status="Waiting for Workshop room";return 2
    end
    local held=rooms.Held(a.base.player,"Workshop")
    local offers=held and held.Offers
    local function status(text)feature.status=text;workshop.status=text end
    local function move(position,radius)return approach(a,position,"elfWorkshop",radius,0)end
    -- Recover after a reload that happened after claiming but before walking out.
    if not held and insideWorkshop(interior,root.Position)
        and(workshop.phase=="approach"or workshop.phase=="enter")then workshop.phase="exit"end
    if workshop.phase=="claimPending"then
        if type(offers)~="table"then
            workshop.phase="exit";workshop.claimed+=1;workshop.pendingAt=nil
        else
            status("Waiting for Workshop reward confirmation")
            -- Do not spend another key or submit another choice after an ambiguous response.
            return 0.5
        end
    end
    if workshop.phase=="exit"then
        status("Walking out of Workshop")
        if insideWorkshop(interior,root.Position)then
            if not move(arrive.Position,2)then return 0.25 end
        end
        workshop.phase="exitDoor"
    end
    if workshop.phase=="exitDoor"then
        status("Walking to front of Workshop door")
        if not move(entry.Position,2)then return 0.25 end
        workshop.phase="closing";workshop.retryAt=clock()+2
        return 0.25
    end
    if workshop.phase=="closing"then
        status("Waiting for Workshop door to close")
        if held~=nil then return 0.5 end
        workshop.phase="approach";workshop.openPending=nil
        if amount(a,a.items.Misc(a.chestTypes.KEY))<1 then
            status("No Workshop keys; pass complete")
            finishMachineWork(a,"elfWorkshop");return 2
        end
    end
    if type(offers)~="table"then
        if held then
            status("Waiting for Workshop offers")
            return 0.5
        end
        if amount(a,a.items.Misc(a.chestTypes.KEY))<1 then
            status("No Workshop keys; pass complete")
            finishMachineWork(a,"elfWorkshop");return 2
        end
        workshop.phase="approach"
        status("Walking to Elf's Workshop door")
        if not move(entry.Position,3)then return 0.25 end
        if workshop.openPending then
            status("Waiting for Workshop door confirmation")
            return 0.5
        end
        if not enabled.EventAutoElfWorkshop or director.movementEnabled==false then return 0.5 end
        workshop.openPending=true
        local ok,accepted,reason=pcall(native.Enter,"Workshop")
        workshop.retryAt=clock()+1.2
        if ok and accepted==false then
            workshop.openPending=nil;workshop.retryAt=clock()+5
            status(tostring(reason or "Workshop door refused"))
        else status("Opening Workshop door")end
        return 0.25
    end
    workshop.openPending=nil
    workshop.phase="enter"
    status("Walking inside Workshop")
    if not insideWorkshop(interior,root.Position)and not move(arrive.Position,2)then return 0.25 end
    status("Walking to Workshop stall")
    if not move(pad.Position,2)then return 0.25 end
    -- Re-read the actual offered items after walking; an old slot is never reused.
    held=rooms.Held(a.base.player,"Workshop")
    offers=held and held.Offers
    local slot=workshopChoice(offers,a.chestTypes,a.items)
    if not slot then status("Waiting for valid Workshop offers");return 2 end
    if not enabled.EventAutoElfWorkshop or director.movementEnabled==false then return 0.5 end
    local packet=offers[slot].Item
    workshop.selected=a.items.From(packet.class,table.clone(packet.data)):GetId()
    workshop.phase="claimPending";workshop.pendingAt=clock()
    local ok,accepted,reason=pcall(native.Accept,slot)
    if ok and accepted==true then
        workshop.phase="exit";workshop.claimed+=1;workshop.pendingAt=nil
        status("Claimed "..workshop.selected.."; leaving Workshop")
    elseif ok and accepted==false then
        workshop.phase="enter";workshop.retryAt=clock()+5
        status(tostring(reason or "Workshop choice refused"))
    else status("Waiting for Workshop reward confirmation")end
    return 0.25
end
local function openZoneStep()
    local a=automationDependencies()
    if not inEvent(a) then return 2 end
    if not a.base.upgrades.IsLoaded() then return 2 end
    -- Zone opening remains independent of optional tree upgrade visits.
    local zone=a.zones.NextZone(function(id)return a.zoneCmds.IsUnlocked(id)end)
    if not zone then features.EventAutoOpenZone.status="All zones unlocked";return 3 end
    local price=a.zones.PriceForZone(zone)
    if price and a.currency.CanAfford("ChristmasRngCoins",price) then
        local instance=a.base.instance.Get()
        local gate=instance and a.chestWorld.Gate(instance.model,zone)
        if not gate or not approach(a,gate.Position,"openZone",10,1)then return 0.5 end
        nativeButton(gate,function(button)return button.Name=="BuyButton"end)
    end
    return 2
end
local potionRetryAt={}
local function usePotionStep()
    local a=automationDependencies()
    if stopped or not a.save.Get()then return 1 end
    for _,rule in ipairs(automation.usePotions) do
        if rule.enabled~=false then
            local item=potion(a,rule)
            local effect="ChristmasRng "..rule.id.." Potion"
            local key=effect..":"..rule.tier
            if clock()<(potionRetryAt[key]or 0)then continue end
            local definition=item:Directory()
            local required=definition.Tiers[rule.tier].RequiredUpgradeId
            if required~=nil and definition.HasUpgrade and not definition.HasUpgrade(nil,required)then continue end
            local remaining=a.effects.GetTier(effect,rule.tier)
            if remaining<=1 and amount(a,item)>(rule.keep or 0) then
                -- Resolve the actual inventory UID, never the descriptor's generated UID.
                local data=a.save.Get()
                for uid,entry in pairs(data and data.Inventory and data.Inventory.Consumable or {}) do
                    local owned=a.items.From("Consumable",table.clone(entry)):SetUID(uid)
                    if owned:GetId()==item:GetId() and owned:GetTier()==rule.tier then
                        local ok,reason=a.consumables.Consume(owned,1)
                        features.EventAutoUsePotion.status=ok and "Used "..owned:GetName() or tostring(reason)
                        potionRetryAt[key]=clock()+(ok and 2 or 10)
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
    local playing=miniGamePlaying()
    if not inEvent(a)and not playing then return 2 end
    for _,rule in ipairs(automation.useDice) do
        if rule.enabled~=false and(rule.id=="Fire Dice V3"and playing or rule.id~="Fire Dice V3"and inEvent(a))then
            local standard=a.diceTypes.ItemInfo.Standard[rule.id]
            local mega=a.diceTypes.ItemInfo.Mega[rule.id]
            local remaining=standard and a.dice.GetTimerForStandardIndex(standard.Order)
                or mega and a.dice.GetAmountForMegaIndex(mega.Order)
            local ready=rule.id=="Fire Dice V3" and not a.dice.BuffActive(rule.id)
                or remaining and remaining<=(standard and 1 or 0)
            if rawget(a.directory.Buffs,rule.id)then ready=a.buffs.GetTimer(rule.id)<=1 end
            if ready and amount(a,a.items.Misc(rule.id))>(rule.keep or 0) then
                useInventoryDice(a,rule.id)
                return 2
            end
        end
    end
    return 0.5
end
local function diceTableStep()
    local a=automationDependencies()
    if not inEvent(a) then return 2 end
    if director.movementEnabled==false then return 0.5 end
    local feature=features.EventAutoDiceTable
    if diceCraftPending then
        local p=diceCraftPending
        if amount(a,a.items.Misc(p.id))>p.before then
            diceRuleCursor=p.index+1;diceCraftPending=nil
            feature.status="Craft confirmed: "..p.id
            return .2
        end
        if clock()-p.at<10 then feature.status="Confirming dice: "..p.id;return .5 end
        dicePassNotes[#dicePassNotes+1]=p.id..": response unconfirmed"
        diceRuleCursor=p.index+1;diceCraftPending=nil
    end
    feature.status=#automation.diceTable==0 and "No dice recipes configured"or "Checking recipes"
    for ruleIndex=diceRuleCursor,#automation.diceTable do
        local rule=automation.diceTable[ruleIndex]
        local recipe=rule.enabled~=false and a.diceTypes.RecipeReady(rule.id)and a.diceTypes.Recipes[rule.id]
        if recipe and #recipe>0 then
            local limit=rule.amount==0 and a.diceTypes.MAX_AMOUNT or (rule.amount or 1)
            local n=math.min(limit,a.dice.ComputeMaxCraftable(rule.id),a.diceTypes.MAX_AMOUNT)
            for _,ingredient in ipairs(recipe) do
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
            if n>=1 then
                if not atMachine("ChristmasRngDiceTable","diceTable")then return 0.5 end
                if director.movementEnabled==false then return 0.5 end
                diceCraftPending={id=rule.id,index=ruleIndex,before=amount(a,a.items.Misc(rule.id)),at=clock()}
                local ok,problem=pcall(function()
                    require(game:GetService("ReplicatedStorage").Library.Client.ChristmasRngCmds.DiceTable).Craft(rule.id,n)
                end)
                if not ok then
                    diceCraftPending=nil;diceRuleCursor=ruleIndex+1
                    dicePassNotes[#dicePassNotes+1]=rule.id..": "..tostring(problem)
                end
                feature.status=ok and "Confirming dice: "..rule.id or "Dice craft failed: "..tostring(problem)
                return .5
            end
            dicePassNotes[#dicePassNotes+1]=rule.id..": insufficient ingredients after keep"
        elseif rule.enabled~=false then
            dicePassNotes[#dicePassNotes+1]=rule.id..": recipe unavailable"
        end
        diceRuleCursor=ruleIndex+1
    end
    finishMachineWork(a,"diceTable")
    feature.status=#dicePassNotes>0 and "Dice pass complete; "..table.concat(dicePassNotes,"; ")or "Dice pass complete"
    return 2
end
local craftUIHelpers
local function nativeCraftHelpers(gui)
    if craftUIHelpers and craftUIHelpers.gui==gui then return craftUIHelpers end
    local one=gui:FindFirstChild("OkOne",true)
    if one then
        for _,connection in ipairs(getconnections(one.Activated))do
            local callback=connection.Function
            if callback and debug.info(callback,"s"):find("ChristmasRngCmds.Crafting",1,true)then
                local duration=nativeFunction(callback,"duration")
                local ingredientAmount=nativeFunction(callback,"ingredientAmount")
                local batchUnits=nativeFunction(callback,"batchUnits")
                if duration and ingredientAmount and batchUnits then
                    craftUIHelpers={gui=gui,duration=duration,ingredientAmount=ingredientAmount,batchUnits=batchUnits}
                    return craftUIHelpers
                end
            end
        end
    end
    error("Native event potion crafting helpers unavailable")
end
local function craftPotionStep()
    local a=automationDependencies()
    if not inEvent(a) then return 2 end
    if director.movementEnabled==false then return 0.5 end
    features.EventAutoCraftPotion.status=#automation.craftPotions==0 and "No potion recipes configured"or "Checking recipes"
    local definition=a.directory.HalloweenCraftingMachines.ChristmasRngPotions
    if #automation.craftPotions==0 then return 5 end
    if not atMachine(definition.MachineName,"craftPotion")then return 0.5 end
    local gui=a.machines.GetUI(definition.MachineName)
    local native=nativeCraftHelpers(gui)
    local usable,reason=a.machines.CanUse(definition.MachineName)
    if not usable then
        local feature=(features :: any).EventAutoCraftPotion
        feature.status=reason or "Waiting for machine access"
        return 3
    end
    local queue=a.network.Invoke("HalloweenCraftingMachine_GetQueue")
    if not enabled.EventAutoCraftPotion or not inEvent(a)or director.movementEnabled==false then return 2 end
    if type(queue)~="table" then return 3 end
    local queued={}
    for _,entry in ipairs(queue)do
        if entry.MachineId==definition._id and entry.RecipeIndex~=nil then queued[entry.RecipeIndex]=entry end
    end
    for ruleIndex=craftRuleCursor,#automation.craftPotions do
        local rule=automation.craftPotions[ruleIndex]
        if rule.enabled~=false then
            for index,recipe in ipairs(definition.Recipes)do
                if recipe.Result:GetId()==potion(a,rule):GetId()and recipe.Result:GetTier()==rule.tier
                    and not maintenance.potionSeen[index]then
                    local entry=queued[index]
                    local buttonName
                    if entry then
                        local seconds=native.duration(definition,recipe)
                        if seconds and type(entry.CreationTime)=="number"
                            and workspace:GetServerTimeNow()>=entry.CreationTime+seconds then
                            buttonName="OkOne" -- Claim only; do not recraft this recipe in the same pass.
                        else
                            maintenance.potionSeen[index]=true
                            features.EventAutoCraftPotion.status="Skipped potion still crafting"
                        end
                    elseif definition.HasUpgrade(nil,recipe.RequiredUpgradeId)then
                        local n=native.batchUnits(definition,recipe)
                        for _,ingredient in ipairs(recipe.Ingredients)do
                            local cost=native.ingredientAmount(definition,ingredient,recipe.DisableUpgradesEffectPrice)
                            if cost>0 then n=math.min(n,math.floor(amount(a,ingredient.Item)/cost))end
                        end
                        if n>=1 then buttonName=n>1 and "OkMax"or "OkOne"end
                    end
                    if buttonName then
                        local selected=nativeButton(gui,function(button)return button:GetAttribute("RecipeButton")==true and button.Name==tostring(index)end)
                        if not selected then features.EventAutoCraftPotion.status="Waiting for potion recipe button";return 0.5 end
                        task.wait(0.15)
                        if director.movementEnabled==false or not enabled.EventAutoCraftPotion then return 0.5 end
                        if not entry then buttonName=native.batchUnits(definition,recipe)>1 and "OkMax"or "OkOne"end
                        local submitted=nativeButton(gui,function(button)return button.Name==buttonName end)
                        if not submitted then features.EventAutoCraftPotion.status="Waiting for "..buttonName;return 0.5 end
                        maintenance.potionSeen[index]=true
                        craftRuleCursor=ruleIndex+1
                        features.EventAutoCraftPotion.status=entry and "Submitted potion claim; next recipe"or "Submitted maximum craft; next recipe"
                        return 0.5
                    end
                end
            end
        end
        craftRuleCursor=ruleIndex+1
    end
    finishMachineWork(a,"craftPotion")
    features.EventAutoCraftPotion.status="Potion pass complete; cooking continues in background"
    return 2
end
-- [RNG-WALK] One owner for walking, native zone transport, and recovery.
-- Routes are cached per live model. Random offsets never replace the safe route.
-- [RNG-NATIVE-ZONE-TELEPORT] Same API and key used by the game's Teleport Map button.
local function nativeZoneTeleport(a,zone)
    if not a.zoneCmds.IsUnlocked(zone)then return false,"Zone locked"end
    if not a.teleportMap.UnlockedTeleport()then return false,"Unlock native Teleport first"end
    local key=a.instanceTypes.MakeZoneKey(zone)
    local allowed,reason=a.teleportMap.CanTeleportTo(key)
    if not allowed then return false,reason or "Native teleport unavailable",key end
    local accepted=a.teleportMap.TeleportZones(key)
    if accepted==true then return true,nil,key end
    return false,"Native teleport request was not accepted",key
end
local function onStationPad(pad,position,margin)
    local p=pad.CFrame:PointToObjectSpace(position)
    margin=margin or 0
    return math.abs(p.X)<=pad.Size.X/2+2.5-margin
        and math.abs(p.Z)<=pad.Size.Z/2+2.5-margin and math.abs(p.Y)<=7
end
local function createNavigation(a)
    local lib=game:GetService("ReplicatedStorage").Library
    local world=a.chestWorld
    local weather=require(lib.Util.ChristmasRngWeather)
    local pathfinding=game:GetService("PathfindingService")
    local run=game:GetService("RunService")
    local random=Random.new()
    local nav={requests={},routes={},epoch=0,worker=nil,lastTask=clock(),lootVisit={},visitSerial=0,miniPaused=false}
    function nav.observeVisit(model,zone,run)
        if not zone then nav.visit=nil;return nil end
        local visit=nav.visit
        if not visit or visit.model~=model or visit.zone~=zone or visit.run~=run then
            nav.visitSerial+=1
            visit={model=model,zone=zone,run=run,serial=nav.visitSerial,looted=false,attempts=0}
            nav.visit=visit
        end
        return visit
    end
    function nav.needsVisitLoot(zone)
        if not zone then return false end
        return not nav.visit or nav.visit.zone~=zone or not nav.visit.looted
    end
    local controls,clickController,clickModule,previousControlModule
    local walkingControlsDisabled=false
    local hover=require(lib.Client.HoverboardCmds)
    local hoverScript=a.base.player.PlayerScripts:FindFirstChild("Scripts")
    hoverScript=hoverScript and hoverScript:FindFirstChild("Game")
    hoverScript=hoverScript and hoverScript:FindFirstChild("Hoverboard Manager")
    local hoverManager=hoverScript and getsenv(hoverScript)
    local ownedBoard=false
    local nextBoardAttempt=0
    local avoidRegion,avoidModel
    local function body()
        local c=a.base.player.Character
        return c,c and c:FindFirstChild("HumanoidRootPart"),c and c:FindFirstChildOfClass("Humanoid")
    end
    local function flat(v)return Vector3.new(v.X,0,v.Z)end
    local function distance(p,q)return (flat(p-q)).Magnitude end
    function nav.presentGoal(field,present)
        local p=field.CFrame:PointToObjectSpace(present.Position)
        local x=math.max(0,field.Size.X/2-6)
        local z=math.max(0,field.Size.Z/2-6)
        return field.CFrame:PointToWorldSpace(Vector3.new(math.clamp(p.X,-x,x),field.Size.Y/2+3,math.clamp(p.Z,-z,z)))
    end
    function nav.boostSegmentSafe(model,zone,p,q)
        local steps=math.max(1,math.ceil(distance(p,q)/2))
        for i=0,steps do
            local point=p+(q-p)*(i/steps)
            if not world.Inside(model,zone,point)then return false end
        end
        -- Leave room to brake before the weather boundary.
        for _,offset in ipairs({Vector3.new(2,0,0),Vector3.new(-2,0,0),Vector3.new(0,0,2),Vector3.new(0,0,-2)})do
            if not world.Inside(model,zone,q+offset)then return false end
        end
        return true
    end
    local function crossesUpgrade(p,q)
        if upgradeVisit.priority then return false end
        if not avoidRegion or not avoidRegion.Parent then return false end
        local center=avoidRegion.Position
        if math.abs((p.Y+q.Y)/2-center.Y)>24 then return false end
        local start,finish=flat(p-center),flat(q-center)
        if start.Magnitude<18 then return finish.Magnitude<start.Magnitude end
        local delta=finish-start
        local t=delta:Dot(delta)>0 and math.clamp(-start:Dot(delta)/delta:Dot(delta),0,1)or 0
        return (start+delta*t).Magnitude<18
    end
    local function protectUpgrade(model)
        if upgradeVisit.priority then
            if avoidRegion then avoidRegion:Destroy();avoidRegion=nil;avoidModel=nil;nav.routes={}end
            return
        end
        if avoidRegion and avoidRegion.Parent and avoidModel==model then return end
        if avoidRegion then avoidRegion:Destroy()end
        avoidRegion=nil;avoidModel=model;nav.routes={}
        local machine=a.machines.GetAll("ChristmasRngTree")[1]
        if not machine then return end
        local region=Instance.new("Part")
        region.Name="DuyDuyNoUpgradeRoute"
        region.Anchored=true;region.CanCollide=false;region.CanTouch=false;region.CanQuery=false
        region.Transparency=1;region.Size=Vector3.new(36,40,36)
        region.Position=machine.Position+Vector3.new(0,8,0)
        local modifier=Instance.new("PathfindingModifier")
        modifier.Label="DuyDuyNoUpgrade";modifier.Parent=region
        region.Parent=model
        avoidRegion=region
    end
    local function currentZone(model,position)
        local entry,interior,arrive=workshopParts(a)
        if insideWorkshop(interior,position)or workshopCorridor(entry,arrive,position)then return 0 end
        if world.InsideYard(model,position) then return 0 end
        return a.zones.ZoneAt(a.base.player) or 1
    end
    local function zoneFor(model,position)
        if world.InsideYard(model,position) then return 0 end
        for z=2,5 do if world.Inside(model,z,position) then return z end end
        return 1
    end
    local function observeActualVisit(model,zone)
        local name,ends
        if zone and zone>=2 and zone<=5 and a.zoneCmds.IsUnlocked(zone)then name,ends=weather.Active(zone)end
        return nav.observeVisit(model,name and zone or nil,name and tostring(ends or name)or nil)
    end
    local ranks={[2]=3,[3]=2,[4]=1,[5]=1}
    function nav.selectZone()
        if director.movementEnabled==false then return nil end
        if sledUpgrade.priority then return nil end
        local work=maintenanceOwner and maintenanceOwner(a)
        if work then return nil end
        if enabled.EventAutoBreakChest and features.HasActiveChest and features.HasActiveChest()then return nil end
        local selected=director.zone
        local best=selected and a.zoneCmds.IsUnlocked(selected) and weather.Active(selected) and selected or nil
        if best and best>=4 and work then best=nil end
        if director.enabled then
            for z=2,5 do
                if (z<4 or not work)and a.zoneCmds.IsUnlocked(z) and weather.Active(z) and (not best or ranks[z]>ranks[best]) then best=z end
            end
        else best=nil end
        return best
    end
    local function floorAt(p,character)
        local params=RaycastParams.new()
        params.FilterType=Enum.RaycastFilterType.Exclude
        params.FilterDescendantsInstances={character}
        params.RespectCanCollide=true
        local hit=workspace:Raycast(p+Vector3.new(0,4,0),Vector3.new(0,-10,0),params)
        return hit and hit.Normal.Y>=0.75 and hit or nil
    end
    local function clearSegment(p,q,character)
        if crossesUpgrade(p,q)then return false end
        local delta=q-p
        local length=flat(delta).Magnitude
        if length<0.1 then return true end
        local params=RaycastParams.new()
        params.FilterType=Enum.RaycastFilterType.Exclude
        params.FilterDescendantsInstances={character}
        params.RespectCanCollide=true
        local side=Vector3.new(-delta.Z,0,delta.X).Unit*1.4
        for _,offset in ipairs({Vector3.zero,side,-side}) do
            if workspace:Raycast(p+offset+Vector3.new(0,0.5,0),delta,params) then return false end
        end
        local previous
        for i=0,math.ceil(length/2) do
            local point=p:Lerp(q,i/math.max(1,math.ceil(length/2)))
            local hit=floorAt(point,character)
            if not hit or previous and math.abs(hit.Position.Y-previous)>1.4 then return false end
            previous=hit.Position.Y
        end
        return true
    end
    local function valid(epoch)
        return not stopped and director.movementEnabled~=false and nav.epoch==epoch and inEvent(a)
    end
    local function stopWalking()
        local _,root,hum=body()
        if clickController then clickController:CleanupPath()end
        if controls and previousControlModule and controls.activeControlModule==clickModule then
            controls:SwitchToController(previousControlModule)
        end
        previousControlModule=nil
        if walkingControlsDisabled then controls:Enable();walkingControlsDisabled=false end
        if root and hum then hum:MoveTo(root.Position) end
    end
    local function drive(point)
        if not controls then
            local module=a.base.player.PlayerScripts:FindFirstChild("PlayerModule")
            assert(module and module:FindFirstChild("ControlModule"),"Native movement controller unavailable")
            controls=require(module):GetControls()
            clickModule=require(module.ControlModule.ClickToMoveController)
            clickController=controls:GetClickToMoveController()
        end
        if a.base.player:GetAttribute("UsingHoverboard")~=true then
            if previousControlModule and controls.activeControlModule==clickModule then
                clickController:CleanupPath()
                controls:SwitchToController(previousControlModule)
                previousControlModule=nil
            end
            if not walkingControlsDisabled then
                if controls.controlsEnabled==false then return false end
                controls:Disable();walkingControlsDisabled=true
            end
            local _,_,hum=body()
            if not hum then return false end
            hum:MoveTo(point)
            return true
        end
        if walkingControlsDisabled then controls:Enable();walkingControlsDisabled=false end
        if controls.activeControlModule~=clickModule then
            previousControlModule=controls.activeControlModule
            controls:SwitchToController(clickModule)
        end
        -- Native ClickToMove supplies the input vector used by hoverboard physics.
        -- MoveTo on Humanoid alone has a zero input-vector magnitude on this build.
        return clickController:MoveTo(point,false,true)
    end
    local function boardFor(distanceToGoal)
        if not hoverManager then return end
        local equipped=hover.IsEquipped(a.base.player)
        if equipped and (not director.useHoverboard or distanceToGoal<14)then
            local removed=hoverManager.Unequip(a.base.player)
            ownedBoard=false
            if removed then task.wait(0.3)end -- Let the character land before computing a walking path.
        elseif not equipped and director.useHoverboard and distanceToGoal>28 and clock()>=nextBoardAttempt then
            nextBoardAttempt=clock()+15
            if hoverManager.LocalCanUseHoverboard()then
                hoverManager.Equip(a.base.player)
                ownedBoard=true
                task.wait(0.2)
            end
        end
        director.hoverboard=hover.IsEquipped(a.base.player)
    end
    function nav.stop()
        nav.cancel()
        if ownedBoard and hoverManager and hover.IsEquipped(a.base.player)then hoverManager.Unequip(a.base.player)end
        ownedBoard=false
        if avoidRegion then avoidRegion:Destroy();avoidRegion=nil end
    end
    function nav.cancel()
        nav.epoch+=1
        stopWalking()
    end
    local walk
    local function recover(epoch)
        if not valid(epoch) or clock()<(nav.recoveryAt or 0) then return false end
        nav.recoveryAt=clock()+30
        local instance=a.base.instance.Get()
        local _,root=body()
        local keepBoost=instance and root and director.zone and weather.Active(director.zone)
            and world.Inside(instance.model,director.zone,root.Position)
        nav.recoveryNeeded=not keepBoost
        if not keepBoost then director.fast=false end
        stopWalking()
        nav.routes={}
        nav.requests={}
        director.status=keepBoost and "Holding boost; retrying inside zone"or "Replanning safe route to the hub"
        return false
    end
    local function transport(zone,epoch)
        local instance=a.base.instance.Get()
        if not instance or not valid(epoch)then return false end
        local model=instance.model
        local _,root=body()
        if not root then return false end
        local current=currentZone(model,root.Position)
        if current==zone then return true end
        -- Present's Yard has no entry in instanceZones/Teleport Map. Use the
        -- native Hub teleport when necessary, then its real walk-through road.
        if zone==0 or current==0 and zone==1 then
            if current>1 then
                if not transport(1,epoch)then return false end
                _,root=body()
                if not root then return false end
                current=currentZone(model,root.Position)
            end
            local landing=world.YardTeleport(model,zone==0 and world.YARD_ARRIVE or world.YARD_HUB_ARRIVE)
            if not landing then director.transportError="Yard entrance is not present";return false end
            return walk({position=landing.Position,owner="Yard entrance",radius=4,zone=current},epoch,true)
        end
        if director.movementMode=="Walk"then
            local arriving=current>1 and 1 or zone
            local portal=current>1 and(world.Return(model,current)or world.Portal(model,current))or world.Portal(model,zone)
            local part=portal and world.PortalPart(portal)
            if not part then director.transportError="Native walk portal unavailable";return false end
            director.status="Walking through portal to zone "..arriving
            director.lastTransport={from=current,target=arriving,started=clock(),method="WalkPortal"}
            local ground=world.Ground(model,arriving)
            local direction=ground and Vector3.new(ground.Position.X-part.Position.X,0,ground.Position.Z-part.Position.Z)
            if not direction or direction.Magnitude<0.1 then director.transportError="Portal destination ground unavailable";return false end
            -- These are walk-through boundaries, not touch teleporters. Cross
            -- the plane far enough to enter the actual destination zone bounds.
            local through
            for offset=8,128,8 do
                local point=part.Position+direction.Unit*offset
                if world.Inside(model,arriving,point)and(arriving~=1 or not world.Inside(model,current,point))then
                    through=point+direction.Unit*8;break
                end
            end
            if not through then director.transportError="No walk entry inside destination bounds";return false end
            if not walk({position=through,owner="Walk portal",radius=1,zone=current},epoch,true)then return false end
            local deadline=clock()+12
            repeat
                if not valid(epoch)then return false end
                _,root=body()
                if root and currentZone(model,root.Position)==arriving then
                    nav.routes={};director.transportError=nil;director.lastTransport.confirmedAt=clock()
                    return arriving==zone
                end
                task.wait(0.1)
            until clock()>=deadline
            director.transportError="Walk portal did not confirm arrival";return false
        end
        if a.variables.IsUsingCannon or a.base.player:GetAttribute("UsingCannon")then
            director.status="Waiting for native cannon teleport";return false
        end
        if clock()<(nav.transportAt or 0)then return false end
        nav.transportAt=clock()+5
        stopWalking()
        director.status="Using game Teleport to zone "..zone
        local ok,accepted,reason,key=pcall(nativeZoneTeleport,a,zone)
        director.lastTransport={from=current,target=zone,started=clock(),method="TeleportMap",key=key,accepted=ok and accepted==true}
        if not ok or not accepted then
            director.transportError=not ok and tostring(accepted)or reason
            return false
        end
        local deadline=clock()+25
        repeat
            if not valid(epoch)then return false end
            _,root=body()
            local cannon=a.variables.IsUsingCannon or a.base.player:GetAttribute("UsingCannon")==true
            if cannon then director.lastTransport.animationObserved=true end
            if root and currentZone(model,root.Position)==zone and not cannon then
                nav.routes={};director.transportError=nil
                director.lastTransport.confirmedAt=clock()
                return true
            end
            task.wait(0.1)
        until clock()>=deadline
        director.transportError="Native teleport arrival was not confirmed"
        return false
    end
    local function route(model,root,goal,key,character)
        protectUpgrade(model)
        local cached=nav.routes[key]
        if cached and cached.model==model and distance(root.Position,cached.start)<7
            and distance(goal,cached.goal)<3 then return cached.points end
        local agentRadius=director.hoverboard and 2.2 or math.max(1.25,root.Size.X/2)
        local path=pathfinding:CreatePath({AgentRadius=agentRadius,AgentHeight=5,AgentCanJump=false,
            AgentCanClimb=false,WaypointSpacing=7,Costs={DuyDuyNoUpgrade=math.huge,Water=math.huge}})
        path:ComputeAsync(root.Position,goal)
        if path.Status~=Enum.PathStatus.Success then
            -- A short machine-pad approach may be absent from the navmesh.
            -- Only use the direct leg when obstacle, floor and upgrade checks pass.
            if distance(root.Position,goal)<=16 and clearSegment(root.Position,goal,character)then
                return {root.Position,goal}
            end
            return nil
        end
        local points={}
        for _,point in ipairs(path:GetWaypoints()) do
            if point.Action==Enum.PathWaypointAction.Jump then return nil end
            points[#points+1]=point.Position+Vector3.new(0,2.5,0)
        end
        for index=2,#points do if crossesUpgrade(points[index-1],points[index])then return nil end end
        nav.routes[key]={model=model,start=root.Position,goal=goal,points=points}
        return points
    end
    function nav.boostGoal(model,zone,kind,origin)
        local anchor=kind=="loot"and world.CollectPad(model,zone)or world.LuckChest(model,zone)
        if not anchor then return nil end
        local character,root,hum=body()
        if not root or not hum then return nil end
        -- MoveTo brakes about a stud before its goal. Aim well inside the
        -- native collection box so braking cannot leave the player outside it.
        local x=kind=="loot"and anchor.Size.X/2+0.5 or 12
        local z=kind=="loot"and anchor.Size.Z/2+0.5 or 12
        local params=RaycastParams.new()
        params.FilterType=Enum.RaycastFilterType.Exclude
        params.FilterDescendantsInstances={character};params.RespectCanCollide=true
        local best,score
        for _,offset in ipairs({Vector3.new(x,0,0),Vector3.new(-x,0,0),Vector3.new(0,0,z),
            Vector3.new(0,0,-z),Vector3.new(x,0,z),Vector3.new(-x,0,z),
            Vector3.new(x,0,-z),Vector3.new(-x,0,-z)})do
            local point=anchor.CFrame:PointToWorldSpace(offset)
            local hit=workspace:Raycast(point+Vector3.new(0,12,0),Vector3.new(0,-35,0),params)
            if hit and hit.Normal.Y>=0.75 then
                point=hit.Position+Vector3.new(0,hum.HipHeight+root.Size.Y/2,0)
                if world.Inside(model,zone,point)and nav.boostSegmentSafe(model,zone,point,point)
                    and(kind~="loot"or onStationPad(anchor,point,0.35))then
                    local cost=distance(origin,point)+(clearSegment(origin,point,character)and 0 or 1000)
                    if not score or cost<score then best,score=point,cost end
                end
            end
        end
        return best
    end
    -- Kaitun explicitly permits coordinate movement; Normal keeps native travel/walk.
    function nav.moveDirect(request,epoch)
        if not valid(epoch)or director.movementEnabled==false then return false end
        local character,root,hum=body()
        if not character or not root or not hum or root.Anchored then return false end
        if request.zone>1 and not a.zoneCmds.IsUnlocked(request.zone)then
            director.status="Target zone is locked";return false
        end
        if a.variables.IsUsingCannon or a.base.player:GetAttribute("UsingCannon")==true then return false end
        if hoverManager and hover.IsEquipped(a.base.player)then
            if clock()>=(nav.directBoardAt or 0)then nav.directBoardAt=clock()+1;hoverManager.Unequip(a.base.player)end
            return false
        end
        if clock()<(nav.directAt or 0)then return false end
        stopWalking()
        local hit=floorAt(request.position,character)
        local offset=Vector3.new(0,hum.HipHeight+root.Size.Y/2,0)
        local target=hit and hit.Position+offset or request.position+offset
        root.AssemblyLinearVelocity=Vector3.zero;root.AssemblyAngularVelocity=Vector3.zero
        root.CFrame=CFrame.new(target)*root.CFrame.Rotation
        nav.directAt=clock()+0.5
        director.lastTransport={target=request.zone,method="KaitunCoordinate",started=clock(),owner=request.owner}
        director.status="Kaitun: "..request.owner
        return distance(root.Position,request.position)<=request.radius and math.abs(root.Position.Y-request.position.Y)<9
    end
    walk=function(request,epoch,acrossBoundary)
        if input and input.mode=="kaitun"then return nav.moveDirect(request,epoch)end
        local character,root,hum=body()
        local instance=a.base.instance.Get()
        if not root or not hum or not instance or root.Anchored then return false end
        if a.variables.IsUsingCannon or a.base.player:GetAttribute("UsingCannon")==true then
            director.status="Waiting for native cannon teleport";return false
        end
        if not acrossBoundary and currentZone(instance.model,root.Position)~=request.zone then
            if not transport(request.zone,epoch) then return false end
            character,root,hum=body()
            if not root or not hum then return false end
        end
        local goal=request.position
        local collectPad=(request.owner=="boostLoot"or request.owner=="stationLoot")
            and world.CollectPad(instance.model,request.zone)
        if collectPad and onStationPad(collectPad,root.Position,0.15)then return true end
        if distance(root.Position,goal)<=request.radius and math.abs(root.Position.Y-goal.Y)<9 then return true end
        local lockedZone=director.zone==request.zone and weather.Active(request.zone)
            and world.Inside(instance.model,request.zone,root.Position)and request.zone or nil
        if lockedZone and clock()<(nav.boostRetryAt or 0)then return false end
        local precise=lockedZone~=nil or request.owner=="boostLoot"or request.owner=="stationLoot"or request.owner=="chest"
            or request.owner=="elfWorkshop"and workshop.phase~="approach"
        boardFor(precise and 0 or distance(root.Position,goal))
        if request.radius>4 then
            local toward=flat(root.Position-goal)
            if toward.Magnitude>0 then goal+=toward.Unit*(request.radius*0.4)end
        end
        local groundParams=RaycastParams.new()
        groundParams.FilterType=Enum.RaycastFilterType.Exclude
        groundParams.FilterDescendantsInstances={character}
        groundParams.RespectCanCollide=true
        local rayStart=Vector3.new(goal.X,math.max(root.Position.Y+12,goal.Y+12),goal.Z)
        local ground=workspace:Raycast(rayStart,Vector3.new(0,-200,0),groundParams)
        if not ground or ground.Normal.Y<0.75 then director.status="Destination has no safe floor";return false end
        goal=ground.Position+Vector3.new(0,hum.HipHeight+root.Size.Y/2,0)
        local points=route(instance.model,root,goal,request.owner,character)
        if points and lockedZone then
            for i=2,#points do
                if not nav.boostSegmentSafe(instance.model,lockedZone,points[i-1],points[i])then
                    nav.routes[request.owner]=nil;nav.boostRetryAt=clock()+2
                    director.status="Holding boost; route leaves zone"
                    return false
                end
            end
        end
        if not points then
            if lockedZone then
                nav.boostRetryAt=clock()+3
                stopWalking();director.status="Holding boost; no safe in-zone route"
                return false
            end
            director.status="No safe walk route; retrying locally"
            if nav.failedOwner~=request.owner then nav.failedOwner=request.owner;nav.failedAt=clock()end
            -- A rejected navmesh endpoint is not evidence the character is
            -- stuck. Re-entering the same zone cannot make it walkable.
            nav.routes[request.owner]=nil
            task.wait(.5)
            return false
        end
        nav.failedOwner,nav.failedAt=nil,nil
        director.status="Walking: "..request.owner
        local anchor=root.Position
        local progressAt=clock()
        local stuckAfter=random:NextNumber(5,10)
        local amplitude=random:NextNumber(0.35,1.15)
        local sign=random:NextInteger(0,1)==0 and -1 or 1
        for index=2,#points do
            if not valid(epoch) then return false end
            local point=points[index]
            local following=points[math.min(index+1,#points)]
            -- Keep turns intact; move through shallow bends without braking.
            local delta=flat(point-root.Position)
            if not precise and delta.Magnitude>4 and index<#points then
                local side=Vector3.new(-delta.Z,0,delta.X).Unit
                local candidate=point+side*(amplitude*sign)
                if clearSegment(root.Position,candidate,character) and clearSegment(candidate,following,character) then
                    point=candidate;sign=-sign;amplitude=random:NextNumber(0.35,1.15)
                end
            end
            if lockedZone and not nav.boostSegmentSafe(instance.model,lockedZone,root.Position,point)then
                stopWalking();nav.routes[request.owner]=nil;nav.boostRetryAt=clock()+2
                director.status="Holding boost; unsafe next step";return false
            end
            if not drive(point)then director.status="Native movement path refused";stopWalking();return false end
            local issuedAt=clock()
            while valid(epoch) do
                local _,liveRoot,liveHum=body()
                if liveRoot~=root or liveHum~=hum or hum.Health<=0 then return false end
                if director.hoverboard and distance(root.Position,goal)<14 then boardFor(0)end
                if collectPad and onStationPad(collectPad,root.Position,0.15)then return true end
                if distance(root.Position,request.position)<=request.radius and math.abs(root.Position.Y-goal.Y)<9 then return true end
                local speed=math.max(hum.WalkSpeed,flat(root.AssemblyLinearVelocity).Magnitude)
                local threshold=index==#points and math.min(1.8,request.radius*0.7)or math.clamp(speed*0.1,1.8,4)
                if distance(root.Position,point)<=threshold then break end
                if distance(root.Position,anchor)>5.5 then
                    anchor=root.Position;progressAt=clock();stuckAfter=random:NextNumber(5,10)
                end
                if director.hoverboard and clock()-progressAt>=2.5 and hoverManager then
                    -- A board is wider than a walking character. Retry on foot
                    -- before escalating a narrow-path stall to hub recovery.
                    hoverManager.Unequip(a.base.player);ownedBoard=false
                    director.hoverboard=false;nextBoardAttempt=clock()+30
                    nav.routes={};stopWalking()
                    director.status="Retrying on foot"
                    return false
                end
                if clock()-progressAt>=stuckAfter then
                    director.recoveries+=1
                    director.status="Stuck: native hub recovery"
                    nav.routes={}
                    -- Replan toward the hub; only existing game portals transport.
                    recover(epoch)
                    return false
                end
                if clock()-issuedAt>=3 then drive(point);issuedAt=clock() end
                run.Heartbeat:Wait()
            end
        end
        return distance(root.Position,request.position)<=request.radius
    end
    function nav.request(position,owner,radius,zone)
        if miniGamePriority()then return false end
        if director.movementEnabled==false then return false end
        local work=maintenanceOwner and maintenanceOwner(a)
        if work and owner~=work then return false end
        local instance=a.base.instance.Get()
        local _,root=body()
        if not instance or not root then return false end
        zone=zone or zoneFor(instance.model,position)
        if director.zone and (zone~=director.zone or owner~="stationLoot" and owner~="chest") then return false end
        if currentZone(instance.model,root.Position)==zone and distance(root.Position,position)<=(radius or 7)
            and math.abs(root.Position.Y-position.Y)<9 then
            nav.requests[owner]=nil;nav.lastTask=clock()
            nav.leaseOwner,nav.leaseUntil=owner,clock()+1.5
            return true
        end
        local old=nav.requests[owner]
        nav.requests[owner]={position=position,owner=owner,radius=radius or 7,zone=zone,
            created=old and old.created or clock(),seen=clock()}
        return false
    end
    function nav.start()
        if nav.worker then return end
        nav.worker=task.defer(function()
            while not stopped do
                local ok,problem=pcall(function()
                    if miniGamePriority()then director.status="Auto Play Mini Game";return end
                    if director.movementEnabled==false then director.status="Auto Move off";return end
                    if not inEvent(a) then director.fast=false;director.boosting=false;return end
                    local selected=nav.selectZone()
                    local work=maintenanceOwner and maintenanceOwner(a)
                    if nav.workOwner~=work then
                        nav.workOwner=work;nav.requests={};nav.leaseUntil=nil;nav.cancel()
                    end
                    if selected~=director.zone then
                        director.zone=selected;director.fast=false;nav.cancel();nav.requests={};nav.leaseUntil=nil
                    end
                    local instance=a.base.instance.Get()
                    local _,root=body()
                    if not instance or not root then return end
                    local zone=currentZone(instance.model,root.Position)
                    observeActualVisit(instance.model,zone)
                    director.fast=selected==2 and zone==2 and weather.Active(2)~=nil
                    director.boosting=selected~=nil and zone==selected and weather.Active(selected)~=nil
                    if director.boosting then nav.recoveryNeeded=false end
                    local request
                    for owner,item in pairs(nav.requests) do
                        if clock()-item.seen>12 or work and owner~=work or selected and (item.zone~=selected or owner~="stationLoot" and owner~="chest") then
                            nav.requests[owner]=nil
                        elseif not request or item.created<request.created then request=item end
                    end
                    local leased=nav.leaseUntil and clock()<nav.leaseUntil
                    if leased and request and request.owner~=nav.leaseOwner then request=nil end
                    if nav.recoveryNeeded and work and request and request.owner==work
                        and distance(root.Position,request.position)<=16 then nav.recoveryNeeded=false end
                    if nav.recoveryNeeded then
                        local center=world.ZoneTeleport(instance.model,1)
                        if center then request={owner="Hub recovery",position=center.Position,radius=5,zone=1}end
                    elseif selected then
                        -- Every physical boost visit gets a station stop, even
                        -- when the optional five-minute loot toggle is off.
                        local mandatory=nav.needsVisitLoot(selected)
                        if mandatory then
                            local piece=world.CollectPad(instance.model,selected)
                            if zone~=selected then
                                local landing=world.ZoneTeleport(instance.model,selected)
                                if landing then request={owner="boostArrival",position=landing.Position,radius=5,zone=selected}end
                            elseif piece then
                                local goal=nav.boostGoal(instance.model,selected,"loot",root.Position)
                                if goal then request={owner="boostLoot",position=goal,radius=0.9,zone=selected}
                                else director.status="Waiting for safe station approach";return end
                            else director.status="Waiting for station pad";return end
                        end
                        if not request then
                            -- Hold one fixed spot beside this zone's chest for the
                            -- rest of the visit, independent of chest respawns.
                            local visit=nav.visit
                            if visit and visit.zone==selected and visit.looted then
                                if not visit.chestPosition then
                                    visit.chestPosition=nav.boostGoal(instance.model,selected,"chest",root.Position)
                                end
                                if visit.chestPosition then
                                    request={owner="boostChest",position=visit.chestPosition,radius=2,zone=selected}
                                else director.status="Waiting for safe chest stand";return end
                            end
                        end
                    elseif director.enabled and not work and not leased and not request and clock()-nav.lastTask>2 then
                        local field=world.YardField(instance.model)
                        local present=world.PresentAnchor(instance.model)
                        if field and present then
                            -- The present anchor is outside the actual farming
                            -- field. Stand safely inside the field, near its side.
                            local position=nav.presentGoal(field,present)
                            request={owner="Mega Present idle",position=position,radius=6,zone=0}
                        end
                    end
                    if request then
                        if nav.machineTab and request.owner~=nav.machineOwner then
                            local tabs=require(lib.Client.TabController)
                            if tabs.Get()==nav.machineTab then tabs.CloseTab()end
                            nav.machineTab=nil
                        end
                        local epoch=nav.epoch
                        nav.activeOwner=request.owner
                        local arrived=walk(request,epoch,request.acrossBoundary)
                        stopWalking()
                        nav.activeOwner=nil
                        if arrived and request.owner=="Hub recovery"then nav.recoveryNeeded=false end
                        if arrived and request.owner=="boostLoot" then
                            local _,liveRoot=body()
                            local visit=liveRoot and observeActualVisit(instance.model,currentZone(instance.model,liveRoot.Position))
                            if visit and visit.zone==selected then visit.attempts+=1 end
                            task.wait(0.35) -- Native collect-pad watcher ticks every 0.15s.
                            local pad=world.CollectPad(instance.model,selected)
                            if valid(epoch)and nav.visit==visit and visit and visit.zone==selected
                                and liveRoot and pad and onStationPad(pad,liveRoot.Position)then
                                visit.looted=true;visit.completedAt=clock()
                                nav.lootVisit[selected]=clock()
                            end
                        end
                        if arrived and request.owner=="boostChest"and nav.visit then
                            nav.visit.chestArrivedAt=nav.visit.chestArrivedAt or clock()
                        end
                        if arrived then
                            if request.owner=="Mega Present idle"then director.status="Idle at Mega Present"
                            elseif selected then director.status=request.owner=="boostChest"
                                and "Holding at chest in zone "..selected or "Station visited; moving to chest"
                            else director.status="Arrived: "..request.owner end
                        end
                    end
                end)
                director.lastError=not ok and tostring(problem) or nil
                if not ok then stopWalking()end
                task.wait(ok and 0.2 or 2)
            end
            stopWalking();nav.worker=nil
        end)
        -- Monitor independently so an active route can be preempted at once.
        nav.monitor=task.defer(function()
            while not stopped do
                if miniGamePriority()then
                    if not nav.miniPaused then nav.cancel();nav.requests={};nav.leaseUntil=nil end
                    nav.miniPaused=true;director.zone=nil;director.fast=false;director.boosting=false
                    features.SyncBoostRoll(false)
                    task.wait(0.2);continue
                end
                nav.miniPaused=false
                local ok,selected=pcall(nav.selectZone)
                local work=maintenanceOwner and maintenanceOwner(a)
                if nav.workOwner~=work then
                    nav.workOwner=work;nav.requests={};nav.leaseUntil=nil;nav.cancel()
                end
                if nav.recovering then director.fast=false;task.wait(0.2);continue end
                if ok and selected~=director.zone then
                    director.zone=selected;director.fast=false;nav.requests={};nav.leaseUntil=nil;nav.cancel()
                end
                local instance=a.base.instance.Get()
                local _,root=body()
                if instance and root then observeActualVisit(instance.model,currentZone(instance.model,root.Position))
                else nav.observeVisit(nil,nil,nil)end
                director.fast=ok and selected==2 and instance~=nil and root~=nil
                    and currentZone(instance.model,root.Position)==2 and weather.Active(2)~=nil
                director.boosting=ok and selected~=nil and instance~=nil and root~=nil
                    and currentZone(instance.model,root.Position)==selected and weather.Active(selected)~=nil
                features.SyncBoostRoll(speedZoneActive())
                task.wait(0.2)
            end
        end)
    end
    director.navigation=nav
    director.SetHoverboard=function(on)
        director.useHoverboard=on==true
        if not on and ownedBoard and hoverManager then hoverManager.Unequip(a.base.player);ownedBoard=false end
    end
    director.SetEnabled=function(on)
        director.enabled=false -- Automatic boost-zone travel is retired.
        if not director.enabled then
            nav.recoveryNeeded=false
            director.zone=nil;director.fast=false;director.boosting=false
            nav.requests={};nav.leaseUntil=nil
            director.status="Auto Boost Zones off"
        end
        nav.cancel();nav.start()
    end
    director.IsPriority=function()return director.zone~=nil end
    return nav
end
local function getNavigation(a)
    if not navigation then navigation=createNavigation(a) end
    navigation.start()
    return navigation
end
features.EventAutoMove={default=true,duy=function(on)
    director.movementEnabled=on==true
    local nav=getNavigation(automationDependencies())
    nav.requests={};nav.leaseUntil=nil;nav.recoveryNeeded=false
    nav.cancel()
    if not on then
        director.zone=nil;director.fast=false;director.boosting=false
        director.status="Auto Move off"
    end
end}
features.EventMovementMode={default="Teleport",duy=function(mode)
    if type(mode)=="table"then mode=mode[1]end
    assert(mode=="Teleport"or mode=="Walk","Movement mode must be Teleport or Walk")
    director.movementMode=mode
    if navigation then navigation.cancel();navigation.requests={};navigation.routes={}end
end}
function director.SetEnabled(on)
    director.enabled=false
    director.zone=nil;director.fast=false;director.boosting=false
    getNavigation(automationDependencies())
end
function director.IsPriority()return director.zone~=nil end
approach=function(a,position,owner,radius,zone)
    return getNavigation(a).request(position,owner,radius,zone)
end
local nextMachineOpen={}
atMachine=function(name,owner)
    local a=automationDependencies()
    if director.movementEnabled==false then return false end
    local instance=a.base.instance.Get()
    local machine
    for _,candidate in ipairs(a.machines.GetAll(name))do
        if candidate.ParentID=="ChristmasRng" then machine=candidate;break end
    end
    if not instance or not machine then return false end
    local position=machine.Pad and machine.Pad.padPosition or machine.Position
    if not approach(a,position,owner,2.5,1) or not a.machines.CanUse(name)then return false end
    local lib=game:GetService("ReplicatedStorage").Library
    local tabs=require(lib.Client.TabController)
    -- MachineScreens can alias the generic crafting tab to its event skin.
    if machine.UI and machine.UI.Enabled then
        local nav=getNavigation(a)
        nav.machineTab,nav.machineOwner=tabs.Get(),owner
        return true
    end
    if clock()<(nextMachineOpen[name]or 0)or not a.machines.IsAllowedToOpen(name)then return false end
    if machine.Pad and machine.Pad:IsStandingOn()then
        nextMachineOpen[name]=clock()+1
        if tabs.Get()~=nil then tabs.CloseTab()end
        machine.Pad:FireEnterListeners()
    end
    return false
end
nativeFunction=function(root,name)
    local seen={}
    local function visit(value,depth)
        if seen[value] or depth>10 then return end
        seen[value]=true
        if type(value)=="function"then
            if debug.info(value,"n")==name then return value end
            for _,up in ipairs(debug.getupvalues(value))do
                if type(up)=="function"then local found=visit(up,depth+1);if found then return found end end
            end
        elseif type(value)=="table"then
            for _,fn in pairs(value)do if type(fn)=="function"then local found=visit(fn,depth+1);if found then return found end end end
        end
    end
    return visit(root,0)
end
nativeButton=function(root,predicate)
    if not root then return false end
    for _,button in ipairs(root:GetDescendants())do
        if button:IsA("GuiButton")then
            local visible=true
            local parent=button
            while parent and parent~=root.Parent do
                if parent:IsA("GuiObject")and not parent.Visible or parent:IsA("LayerCollector")and not parent.Enabled then visible=false;break end
                parent=parent.Parent
            end
            if visible then
                for _,connection in ipairs(getconnections(button.Activated))do
                    local callback=connection.Function
                    if callback and predicate(button,callback)then
                        -- Invoke the exact native client button handler, including
                        -- its guards/UI state; never move or click the OS mouse.
                        callback()
                        return true
                    end
                end
            end
        end
    end
    return false
end
local diceUsing=false
local diceUseNext={}
useInventoryDice=function(a,id)
    if diceUsing or clock()<(diceUseNext[id]or 0)then return false end
    local data=a.save.Get()
    for uid,entry in pairs(data and data.Inventory and data.Inventory.Misc or {})do
        if entry.id==id then
            local item=a.items.From("Misc",table.clone(entry)):SetUID(uid)
            local module=game:GetService("ReplicatedStorage").Library.Client.UI.ActionMenu.Misc:FindFirstChild(id)
            assert(module,"Native dice inventory action unavailable: "..id)
            local can,action
            require(module).Apply({item=item,AddActionWithIncrement=function(_,name,_,allowed,callback)
                if name=="Use"then can,action=allowed,callback end
            end})
            if action and can(1)then
                diceUsing=true;diceUseNext[id]=clock()+2
                local ok,problem=pcall(action,1)
                diceUsing=false
                if not ok then error(problem,0)end
                return true
            end
        end
    end
    return false
end
-- [RNG-UPGRADE-VISIT] Own a bounded machine visit, then restore the native roll UI.
local upgradeFrontend
stopUpgrade=function()
    if upgradeVisit.ownedUI and upgradeFrontend and upgradeFrontend.IsActive()then upgradeFrontend.Stop()end
    local api=eventApi
    if upgradeVisit.restoreAuto and api and api.instance.GetInstanceID()=="ChristmasRng"and api.nativeRollUI then
        api.nativeRollUI.enableAuto(api.eggs.ChristmasRng);api.nativeRollUI.enableHiddenRolls()
    end
    upgradeVisit.priority=false;upgradeVisit.pending=nil;upgradeVisit.ownedUI=nil
    upgradeVisit.restoreAuto=nil;upgradeVisit.paused=nil;upgradeVisit.exiting=nil;upgradeVisit.deadline=nil;upgradeVisit.wasActive=nil
    upgradeVisit.exitGoal=nil;upgradeVisit.exitDeadline=nil
    if navigation then navigation.requests.upgrade=nil;navigation.cancel()end
end
upgradeStep=function(api)
    local feature=features.EventAutoUpgrade
    if director.movementEnabled==false or miniGamePriority()or sledUpgrade.priority or api.instance.GetInstanceID()~="ChristmasRng"then
        stopUpgrade();feature.status="Waiting for event movement";return 1
    end
    if clock()<upgradeVisit.retryAt then return 0.5 end
    local a=automationDependencies()
    upgradeFrontend=upgradeFrontend or(input.upgradeFrontend or require(game.ReplicatedStorage.Library.Client.ChristmasRngTreeFrontend))
    if upgradeVisit.pending then
        if api.upgrades.IsUnlocked(upgradeVisit.pending)then upgradeVisit.purchased+=1;upgradeVisit.pending=nil
        elseif clock()-upgradeVisit.sentAt<8 then feature.status="Confirming upgrade";return 0.2
        else stopUpgrade();upgradeVisit.retryAt=clock()+10;feature.status="Upgrade confirmation timed out";return 1 end
    end
    local selected,price
    for id,node in pairs(api.tree.All())do
        if not node.Root and not api.upgrades.IsUnlocked(id)and api.upgrades.IsUnlockable(id)and api.upgrades.CanAfford(id)then
            local cost=api.upgrades.Price(id)
            if not price or cost<price then selected,price=node,cost end
        end
    end
    local machine
    for _,value in ipairs(a.machines.GetAll("ChristmasRngTree"))do if value.ParentID=="ChristmasRng"then machine=value;break end end
    if not machine then stopUpgrade();feature.status="Upgrade machine unavailable";return 2 end
    if not selected and not upgradeVisit.priority then
        feature.status=api.upgrades.GetTotal and api.upgrades.GetUnlockedCount()>=api.upgrades.GetTotal()and "All upgrades owned"or "No affordable upgrade"
        return 2
    end
    local position=machine.Pad and machine.Pad.padPosition or machine.Position
    if not selected or upgradeVisit.deadline and clock()>upgradeVisit.deadline then upgradeVisit.exiting=true end
    if not upgradeVisit.priority then
        upgradeVisit.restoreAuto=(api.save.Get()or{}).RngAutoRolling==true
        upgradeVisit.wasActive=upgradeFrontend.IsActive()
    end
    if upgradeFrontend.IsActive()and not upgradeVisit.wasActive then upgradeVisit.ownedUI=true end
    upgradeVisit.priority=true;upgradeVisit.deadline=upgradeVisit.deadline or clock()+120
    if upgradeVisit.exiting then
        upgradeVisit.exitDeadline=upgradeVisit.exitDeadline or clock()+30
        if clock()>upgradeVisit.exitDeadline then stopUpgrade();upgradeVisit.retryAt=clock()+20;feature.status="Exit route blocked; retry later";return 1 end
        if upgradeVisit.ownedUI and upgradeFrontend.IsActive()then upgradeFrontend.Stop()end
        local root=a.base.player.Character and a.base.player.Character:FindFirstChild("HumanoidRootPart")
        if not root then stopUpgrade();return 1 end
        local away=Vector3.new(root.Position.X-position.X,0,root.Position.Z-position.Z)
        if not upgradeVisit.exitGoal then upgradeVisit.exitGoal=position+(away.Magnitude>0.1 and away.Unit or Vector3.new(0,0,1))*22 end
        if approach(a,upgradeVisit.exitGoal,"upgrade",3,1)then
            stopUpgrade();upgradeVisit.exitGoal=nil;upgradeVisit.retryAt=clock()+10;feature.status="Upgrade pass complete; rolls restored"
        end
        return 0.3
    end
    if not approach(a,position,"upgrade",2.5,1)then feature.status="Going to Upgrade machine";return 0.3 end
    if not upgradeVisit.paused then
        if releaseRollOwner then releaseRollOwner()end
        api.nativeRollUI.disableAuto();upgradeVisit.paused=true
    end
    if pendingRoll or ownRollEvent or nativeRollBusy(api.roll)or api.roll.IsRevealing()or api.roll.IsRollingHidden()or api.roll.IsStoppingHiddenRoll()then
        feature.status="Waiting for current roll";return 0.1
    end
    if not upgradeFrontend.IsActive()then
        if not a.machines.CanUse("ChristmasRngTree")then return 0.5 end
        if not upgradeFrontend.Show()then feature.status="Opening upgrade UI";return 0.3 end
        upgradeVisit.ownedUI=true
    end
    local view=upgradeFrontend.Singleton
    if not view or type(view.AttemptPurchase)~="function"then feature.status="Waiting for upgrade controls";return 0.3 end
    view:AttemptPurchase(selected)
    if view.PendingTap==selected.NodeId and not api.upgrades.IsUnlocked(selected.NodeId)then view:AttemptPurchase(selected)end
    upgradeVisit.pending=selected.NodeId;upgradeVisit.sentAt=clock()
    feature.status="Buying "..tostring(selected.DisplayName);return 0.2
end
-- [RNG-UPGRADE-VISIT-END]
local nextIceAttempt=0
useSpeedDice=function()
    if not enabled.EventAutoUseDice or not miniGamePlaying()or clock()<nextIceAttempt then return end
    nextIceAttempt=clock()+2
    local a=automationDependencies()
    local id="Fire Dice V3"
    local keep=0
    local configured=false
    for _,rule in ipairs(automation.useDice)do
        if rule.id==id then
            configured=true
            if rule.enabled==false then return end
            keep=math.max(keep,rule.keep or 0)
        end
    end
    if not configured then return end
    if a.buffs.GetTimer(id)<=1 and amount(a,a.items.Misc(id))>keep and miniGamePlaying()then
        useInventoryDice(a,id)
    end
end
-- [RNG-SLED-UPGRADES] Walk to the native deck pad; use its original purchase buttons.
local sledUpgradeApi
local function sledUpgradeDependencies()
    if sledUpgradeApi then return sledUpgradeApi end
    if input.sledUpgradeApi then sledUpgradeApi=input.sledUpgradeApi;return sledUpgradeApi end
    local lib:any=game:GetService("ReplicatedStorage").Library
    local function use(m:any):any return require(m)end
    sledUpgradeApi={tracks=use(lib.Util.NightSledUpgrades),upgrades=use(lib.Client.EventUpgradeCmds),
        directory=use(lib.Directory.EventUpgrades),raid=use(lib.Util.NightSledRaid),
        run=use(lib.Client.NightSledCmds.Run),pieces=use(lib.Types.NightSled.DeckPieces),
        tabs=use(lib.Client.TabController),ride=use(lib.Client.NightSledCmds.Ride)}
    return sledUpgradeApi
end
local function sledUpgradeChoice(a)
    local state=a.run.State()
    if not state then return end
    local best,bestCost,bestTier
    for _,id in ipairs(a.tracks.Tracks)do
        local definition=a.directory[id]
        local tier=definition and a.upgrades.GetTier(definition)
        if tier and tier<#definition.TierPowers then
            local required=0
            if table.find(a.raid.UPGRADES,id)then
                required=a.raid.UPGRADE_SANTAS[tier+1]or a.raid.UPGRADE_SANTAS[#a.raid.UPGRADE_SANTAS]or 0
            end
            local price=a.tracks.Cost(definition,tier+1)
            local cost=price and price:GetAmount()
            if (state.Santas or 0)>=required and cost and cost<=price:CountExact()
                and(not bestCost or cost<bestCost)then best,bestCost,bestTier=definition,cost,tier end
        end
    end
    return best,bestTier
end
features.SledUpgradeChoice=sledUpgradeChoice
local function releaseSledUpgrade()
    sledUpgrade.priority=false;sledUpgrade.startedAt=nil;sledUpgrade.openWaitAt=nil;sledUpgrade.exitPad=nil
    if navigation then
        navigation.requests.sledUpgrade=nil
        if navigation.leaseOwner=="sledUpgrade"then navigation.leaseUntil=nil end
        if navigation.activeOwner=="sledUpgrade"then navigation.cancel()end
    end
    if sledUpgradeApi then
        if sledUpgrade.ownTab and sledUpgradeApi.tabs.Get()=="NightSledUpgradeMachine"then sledUpgradeApi.tabs.CloseTab()end
        if sledUpgrade.restoreAuto~=nil then
            local restore=sledUpgrade.restoreAuto;sledUpgrade.restoreAuto=nil
            if restore and not sledUpgradeApi.run.Auto()then sledUpgradeApi.run.SetAuto(true)end
        end
    end
    sledUpgrade.ownTab=nil
end
local function sledUpgradeStep(api)
    local feature=features.EventAutoSledUpgrade
    if dismissSledSummary()then return 0.2 end
    if director.movementEnabled==false or evilSanta.priority or miniGame.entering
        or api.instance.GetInstanceID()~="ChristmasRng"or api.instance.IsBusy()then
        releaseSledUpgrade();feature.status="Waiting for a free RNG visit";return 0.5
    end
    local a=sledUpgradeDependencies()
    if a.ride.Playing()or a.run.Launching()then releaseSledUpgrade();return 0.5 end
    if not sledStateReady(miniGameDependencies())then
        releaseSledUpgrade();feature.status="Waiting for Sled Upgrade data";return 0.5
    end
    if sledUpgrade.pending then
        local pending=sledUpgrade.pending
        if a.upgrades.GetTier(pending.id)>pending.tier then
            sledUpgrade.purchased+=1;sledUpgrade.pending=nil
        elseif clock()-pending.at<10 then feature.status="Waiting for upgrade confirmation";return 0.5
        else
            sledUpgrade.pending=nil;sledUpgrade.retryAt=clock()+20;releaseSledUpgrade()
            feature.status="Upgrade unconfirmed; retrying later";return 1
        end
    end
    if clock()<sledUpgrade.retryAt then return 1 end
    local choice,tier=sledUpgradeChoice(a)
    if not choice then
        releaseSledUpgrade();sledUpgrade.retryAt=clock()+5;feature.status="No affordable unlocked Sled Upgrades";return 1
    end
    local tab=a.tabs.Get()
    if tab and tab~="NightSledUpgradeMachine"then
        dismissSledSummary()
        if a.tabs.Get()and a.tabs.Get()~="NightSledUpgradeMachine"then a.tabs.CloseTab()end
        feature.status="Closing previous tab before Sled Upgrades";return .5
    end
    if not sledUpgrade.priority then
        sledUpgrade.priority=true;sledUpgrade.startedAt=clock()
        sledUpgrade.restoreAuto=a.run.Auto()==true
        if sledUpgrade.restoreAuto then a.run.SetAuto(false)end
    end
    if clock()-sledUpgrade.startedAt>90 then
        releaseSledUpgrade();sledUpgrade.retryAt=clock()+20;feature.status="Upgrade visit timed out";return 1
    end
    local marker=a.pieces.Find(a.pieces.NAMES.UpgradeSpot)
    if not marker or not marker:IsDescendantOf(workspace)then feature.status="Waiting for Sled Upgrades pad";return 1 end
    local cf,size
    if marker:IsA("BasePart")then cf,size=marker.CFrame,marker.Size else cf,size=marker:GetBoundingBox()end
    local position=cf.Position+Vector3.new(0,size.Y/2+1,0)
    if sledUpgrade.exitPad then
        if approach(automationDependencies(),position+cf.RightVector*(size.X/2+5),"sledUpgrade",2,1)then
            sledUpgrade.exitPad=nil;sledUpgrade.openWaitAt=nil
        end
        return 0.5
    end
    if not approach(automationDependencies(),position,"sledUpgrade",3,1)then feature.status="Walking to Sled Upgrades";return 0.5 end
    if a.tabs.Get()~="NightSledUpgradeMachine"then
        sledUpgrade.openWaitAt=sledUpgrade.openWaitAt or clock()
        if clock()-sledUpgrade.openWaitAt>3 then sledUpgrade.exitPad=true end
        feature.status="Waiting for native upgrade pad";return 0.5
    end
    sledUpgrade.ownTab=true
    if stopped or not enabled.EventAutoSledUpgrade or evilSanta.priority or api.instance.GetInstanceID()~="ChristmasRng"then return 0.5 end
    -- Recheck the live tier/price/unlock after walking; never spend on a stale choice.
    choice,tier=sledUpgradeChoice(a)
    if not choice then releaseSledUpgrade();return 1 end
    local gui=api.player.PlayerGui:FindFirstChild("_MACHINES")
    gui=gui and gui:FindFirstChild("NightSledUpgradeMachine")
    local items=gui and gui:FindFirstChild("Items",true)
    local row=items and items:FindFirstChild(choice._id)
    local button=row and row:FindFirstChild("Purchase")
    if button and nativeButton(row,function(candidate)return candidate==button end)then
        sledUpgrade.pending={id=choice._id,tier=tier,at=clock()}
        feature.status="Submitted upgrade: "..choice._id
    else feature.status="Waiting for native upgrade button"end
    return 0.5
end
features.EventAutoSledUpgrade={default=false,duy=function(on)
    if not on then releaseSledUpgrade()else sledUpgrade.retryAt=0 end
    setEventToggle("EventAutoSledUpgrade",on,sledUpgradeStep)
end}
-- [RNG-SLED-UPGRADES-END]
-- [RNG-NATIVE-AUTO-BUY] Maintain the native setting; never submit purchases.
local nextDiceAutoAttempt=0
local function buyDiceStep()
    local a=automationDependencies()
    local feature=features.EventAutoBuyDice
    if not inEvent(a) then return 2 end
    local data=a.save.Get()
    if not data or not data.ChristmasRng then feature.status="Waiting for save";return 2 end
    if data.ChristmasRng.AutoDiceBuy==true then feature.status="Native Auto Dice Buy on";return 2 end
    if a.diceMerchant.AutoDiceBuyOn()==true then feature.status="Waiting for native auto-buy confirmation";return 2 end
    if clock()<nextDiceAutoAttempt then return 2 end
    if a.base.tree.Power(a.base.player,"AutoDiceBuy")<=0 then
        feature.status="Unlock native Auto Dice Buy first";return 5
    end
    nextDiceAutoAttempt=clock()+10
    local ok,reason=a.diceMerchant.SetAutoDiceBuy(true)
    feature.status=ok and "Enabled native Auto Dice Buy"or tostring(reason or "Native auto-buy setting was not accepted")
    return 2
end
features.EventAutoBuyDice={default=false,duy=function(on)
    setEventToggle("EventAutoBuyDice",on,function()return buyDiceStep()end)
end}
local chestTargetUid,chestTargetModel,chestInstance
local chestVisit={}
features.ChestVisit=chestVisit
local function clearChestTarget()
    chestTargetUid,chestTargetModel,chestInstance=nil,nil,nil
    table.clear(chestVisit)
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
    local function chestZone(candidate)
        if not isEventChest(candidate,a)then return nil end
        local position=candidate.position or candidate.model:GetPivot().Position
        if not director.zone and a.chestWorld.InsideYard(currentInstance.model,position)then return 0 end
        for zone=1,#a.chestTypes.ZONES do
            if zone~=5 and (zone==1 or a.zoneCmds.IsUnlocked(zone))and(not director.zone or director.zone==zone)
                and a.chestWorld.Inside(currentInstance.model,zone,position)then return zone end
        end
    end
    if chestTargetUid and (not chestZone(target)or target.model~=chestTargetModel)then
        clearChestTarget()
        return 0.2 -- Release the old trip before boost/machine selection plans another one.
    end
    if not target then
    local root=a.base.player.Character and a.base.player.Character:FindFirstChild("HumanoidRootPart")
    local nearest
    for _,model in ipairs(folder:GetChildren()) do
        local uid=model:GetAttribute("BreakableUID")
        local candidate=uid and a.front.Get(uid)
        local zone=chestZone(candidate)
        local distance=zone and root and((candidate.position or model:GetPivot().Position)-root.Position).Magnitude or math.huge
        if zone and(not nearest or distance<nearest)then
            nearest=distance
            chestTargetUid,chestTargetModel,chestInstance=uid,candidate.model,currentInstance
            target=candidate;chestVisit.zone=zone
        end
    end
    end
    if target then
        local position=target.position or target.model:GetPivot().Position
        local nav=getNavigation(a)
        local zone=chestZone(target)
        if chestVisit.interrupted then chestVisit.stationDone=nil;chestVisit.lootAt=nil;chestVisit.interrupted=nil end
        if zone>=2 and not chestVisit.stationDone then
            local pad=a.chestWorld.CollectPad(currentInstance.model,zone)
            local root=a.base.player.Character and a.base.player.Character:FindFirstChild("HumanoidRootPart")
            local goal=root and nav.boostGoal(currentInstance.model,zone,"loot",root.Position)
            if not pad or not goal then features.EventAutoBreakChest.status="Waiting for safe station approach";return 0.5 end
            if not approach(a,goal,"chest",0.9,zone)then return 0.5 end
            root=a.base.player.Character and a.base.player.Character:FindFirstChild("HumanoidRootPart")
            if not root or not onStationPad(pad,root.Position,0.15)then return 0.5 end
            chestVisit.lootAt=chestVisit.lootAt or clock()
            if clock()-chestVisit.lootAt<0.35 then return 0.2 end
            chestVisit.stationDone=true;chestVisit.stationVisits=(chestVisit.stationVisits or 0)+1
        end
        local root=a.base.player.Character and a.base.player.Character:FindFirstChild("HumanoidRootPart")
        local goal=zone>=2 and root and nav.boostGoal(currentInstance.model,zone,"chest",root.Position)
        if not goal and root then
            local delta=Vector3.new(root.Position.X-position.X,0,root.Position.Z-position.Z)
            goal=position+(delta.Magnitude>0.1 and delta.Unit or Vector3.new(0,0,1))*12
        end
        goal=goal or position
        if not approach(a,goal,"chest",3,zone)then return 0.5 end
        local live=a.front.Get(chestTargetUid)
        if not isEventChest(live,a)or live.model~=chestTargetModel then clearChestTarget();return 0.5 end
        tapChest(chestTargetUid,false)
        chestVisit.zone=zone;features.EventAutoBreakChest.status="Walking/tapping chest; station visited"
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
        contests=use(lib.Directory.LeaderboardContests),boardConfig=use(lib.Util.ChristmasRngBoard),
        part=use(lib.Util.ChristmasRngPart)}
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
-- [STATION-TRANSACTIONS] Native picker state, not the visible/virtualized pet cards.
local stationSelection
local function cancelStationSelection()
    local pending=stationSelection;stationSelection=nil
    if pending and pending.selector and pending.selector.SessionId()==pending.session then
        local cancel=nativeFunction(pending.selector,"yield")
        if cancel then pcall(cancel,false)else nativeButton(pending.gui,function(b)return b.Name=="Close"end)end
    end
    stationWork.active=false;stationWork.pending=nil;stationWork.deadline=nil
    if navigation then
        navigation.requests.station=nil
        if navigation.leaseOwner=="station"then navigation.leaseUntil=nil end
        if navigation.activeOwner=="station"then navigation.cancel()end
        if navigation.machineOwner=="station"then
            local tabs=require(game.ReplicatedStorage.Library.Client.TabController)
            if tabs.Get()==navigation.machineTab then tabs.CloseTab()end
            navigation.machineTab,navigation.machineOwner=nil,nil
        end
    end
end
local function sameScalarEntry(a,b)
    if not a then return false end
    for key,value in pairs(b)do if type(value)=="table"or a[key]~=value then return false end end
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
    local feature=features.EventAutoStation
    if clock()<stationWork.retryAt then return 1 end
    local s=stationDependencies();local a=s.a
    if not inEvent(a)then cancelStationSelection();return 2 end
    local instance=a.base.instance.Get();local data=a.save.Get()
    if not instance or not data then return 2 end
    local lib=game.ReplicatedStorage.Library
    local selector=require(lib.Client.UI.InventorySelect)
    local selectGui=a.base.player.PlayerGui:FindFirstChild("InventorySelect")
    local records=data.ChristmasRng and data.ChristmasRng.Stations or{}
    local pending=stationWork.pending
    if pending then
        local record=records[tostring(pending.zone)];local done=false
        if pending.kind=="pickup"then done=not(record and record.Entries and record.Entries[pending.entry])
        else
            done=s.stations.Used(record)>pending.used
            if not done then for uid in pairs(record and record.Entries or{})do if not pending.before[uid]then done=true;break end end end
        end
        if done then
            stationWork.confirmed+=1;cancelStationSelection();feature.status="Station change confirmed";return .5
        end
        if clock()>pending.deadline then
            if pending.uid then stationWork.rejected[pending.uid]=clock()+30 end
            cancelStationSelection();stationWork.retryAt=clock()+5;feature.status="Station response unconfirmed; will recheck Save";return 1
        end
        feature.status="Confirming station "..pending.kind;return .5
    end
    if stationWork.active and clock()>(stationWork.deadline or 0)then
        cancelStationSelection();stationWork.retryAt=clock()+5;feature.status="Station visit timed out";return 1
    end
    if stationSelection then
        local pick=stationSelection
        local session=selector.SessionId()
        if not pick.session then pick.session=session;return .25 end
        if session~=pick.session then cancelStationSelection();feature.status="Station picker closed; retrying";return 1 end
        if not pick.picked then
            for _,state in ipairs(debug.getupvalues(selector.HasSelection))do
                if type(state)=="table"and type(state.containers)=="table"then
                    local bag=state.containers.Pet
                    if bag and type(bag.SelectAll)=="function"and state.population.Pet and state.population.Pet[pick.uid]then
                        bag:UnselectAll()
                        bag:SelectAll(function(item)return item:GetUID()==pick.uid end)
                        pick.picked=(bag:GetSelection()[pick.uid]or 0)>0;break
                    end
                end
            end
            feature.status=pick.picked and "Selected strongest station pet"or "Waiting for native pet picker";return .25
        end
        if selector.HasSelection()then
            local record=records[tostring(pick.zone)];local before={}
            for uid in pairs(record and record.Entries or{})do before[uid]=true end
            local confirmed=nativeButton(selectGui,function(button)return button.Name=="Confirm"end)
            if confirmed then
                stationWork.pending={kind="insert",uid=pick.uid,zone=pick.zone,used=s.stations.Used(record),before=before,deadline=clock()+10}
                stationSelection=nil;feature.status="Submitted station pet; awaiting Save"
            end
        end
        return .5
    end
    if selectGui and selectGui.Enabled then feature.status="Waiting for existing inventory selection";return 1 end
    local pets={};local bestDamage=s.stations.BestDamage(a.base.player)
    for uid,entry in pairs(data.Inventory.Pet or{})do
        if clock()<(stationWork.rejected[uid]or 0)then continue end
        local pet=stationInventoryPet(a,uid,entry)
        if s.stations.CanStation(pet)then pets[#pets+1]={uid=uid,raw=entry,pet=pet,power=s.damage.Compute(pet,0)}end
    end
    local inventory=data.Inventory.Pet or{}
    for uid in pairs(stationPetCache)do if not inventory[uid]then stationPetCache[uid]=nil end end
    for uid,untilAt in pairs(stationWork.rejected)do if clock()>=untilAt or not inventory[uid]then stationWork.rejected[uid]=nil end end
    -- Fill vacancies first; upgrades of occupied slots follow in the same finite pass.
    local plan
    for _,freeOnly in ipairs({true,false})do
        for zone=2,5 do
            if not opened(a,zone)then continue end
            local record=records[tostring(zone)];local free=s.stations.Used(record)<s.stations.Slots(a.base.player,zone)
            if freeOnly~=free then continue end
            local best,weakest
            for _,row in ipairs(pets)do
                local factor=s.stations.PetFactor(row.raw,zone,bestDamage)
                if not best or factor>best.factor or factor==best.factor and row.power>best.power then
                    best={uid=row.uid,factor=factor,power=row.power}
                end
            end
            if not free then
                for uid,entry in pairs(record and record.Entries or{})do
                    if entry.State=="held"and type(entry.Pet)=="table"then
                        local pet=a.items.From("Pet",table.clone(entry.Pet));local power=s.damage.Compute(pet,0)
                        local factor=s.stations.PetFactor(entry.Pet,zone,bestDamage)
                        if not weakest or factor<weakest.factor or factor==weakest.factor and power<weakest.power then weakest={uid=uid,factor=factor,power=power}end
                    end
                end
            end
            if best and(free or weakest and(best.factor>weakest.factor or best.factor==weakest.factor and best.power>weakest.power))then
                plan={zone=zone,best=best,weakest=not free and weakest or nil};break
            end
        end
        if plan then break end
    end
    if not plan then cancelStationSelection();feature.status="Stations complete; no stronger eligible pet";stationWork.retryAt=clock()+3;return 1 end
    stationWork.active=true;stationWork.deadline=stationWork.deadline or clock()+90
    local position=piecePosition(s.world.ManagePiece(instance.model,plan.zone))
    if not position or not approach(a,position,"station",8,plan.zone)then feature.status="Going to station "..plan.zone;return .5 end
    local panel=require(lib.Client.ChristmasRngCmds.StationPanel);local tabs=require(lib.Client.TabController)
    if tabs.Get()~=panel.MACHINE then
        if tabs.Get()then dismissSledSummary();if tabs.Get()then tabs.CloseTab()end end
        panel.Open(plan.zone);feature.status="Opening station "..plan.zone;return .5
    end
    local nav=getNavigation(a);nav.machineTab=panel.MACHINE;nav.machineOwner="station"
    local gui=require(lib.Client.MachineScreens).Get(panel.MACHINE)
    if plan.weakest then
        if nativeButton(gui,function(_,callback)
            for _,up in ipairs(debug.getupvalues(callback))do if up==plan.weakest.uid then return true end end;return false
        end)then
            stationWork.pending={kind="pickup",entry=plan.weakest.uid,zone=plan.zone,deadline=clock()+10}
            feature.status="Picking up weakest station pet"
        end
    elseif nativeButton(gui,function(button)
        local title=button:FindFirstChild("Title")
        return button.Name:match("^Slot%d+$")~=nil and title and title:IsA("TextLabel")and title.Text=="Add Pet!"
    end)then
        stationSelection={uid=plan.best.uid,zone=plan.zone,selector=selector,gui=selectGui}
        feature.status="Opening station pet picker"
    end
    return .5
end
-- [STATION-TRANSACTIONS-END]
local nextStationLoot=clock()+300
local lootZone=2
local function collectStationStep()
    local s=stationDependencies()
    local a=s.a
    if not inEvent(a) then return 2 end
    local instance=a.base.instance.Get()
    if not instance then return 2 end
    if director.zone then
        -- Entry loot belongs to the director. Never leave the chest for a timer.
        return 1
    end
    if clock()<nextStationLoot then return 1 end
    while lootZone<=5 do
        local zone=lootZone
        if opened(a,zone) then
            local piece=s.world.CollectPad(instance.model,zone) or s.world.ManagePiece(instance.model,zone)
            local position=piecePosition(piece)
            if position then
                if not approach(a,position,"stationLoot",2,zone) then return 1 end
            end
        end
        lootZone+=1
        return 1
    end
    lootZone=2
    nextStationLoot=clock()+300
    return 1
end
-- [EVENT-SERVICES] Independent dialogs, ornament visits and explicitly pressed actions.
eventServices={owner=nil,merchant={pending=false,sold=0},decor={nextAt=0},dialogClosures=0}
do
    local serviceApi
    local function api()
        if serviceApi then return serviceApi end
        if input.serviceApi then serviceApi=input.serviceApi;return serviceApi end
        local lib=game:GetService("ReplicatedStorage").Library
        serviceApi={ornaments=require(lib.Client.ChristmasRngCmds.Ornaments),ornUtil=require(lib.Util.ChristmasRngOrnaments),
            types=require(lib.Types.ChristmasRng),merchant=require(lib.Client.ChristmasRngCmds.Merchant),
            merchantUtil=require(lib.Util.ChristmasRngMerchant),petCmds=require(lib.Client.PetCmds),
            petItems=require(lib.Items.PetItem),tabs=require(lib.Client.TabController),damage=require(lib.Modules.RngInstanceDamage)}
        return serviceApi
    end
    local function release(owner)
        local owned=eventServices.owner==owner
        if owned then eventServices.owner=nil end
        if navigation then
            navigation.requests[owner]=nil
            if navigation.machineOwner==owner then
                local tabs=api().tabs
                if navigation.machineTab and tabs.Get()==navigation.machineTab then tabs.CloseTab()end
                navigation.machineOwner,navigation.machineTab=nil,nil
            end
            if navigation.leaseOwner==owner then navigation.leaseUntil=nil end
            if owned or navigation.activeOwner==owner then navigation.cancel()end
        end
    end
    local function available(owner)
        if miniGamePriority()or sledUpgrade.priority or upgradeVisit.priority or director.movementEnabled==false then return false end
        local work=maintenanceOwner(automationDependencies())
        return not work or work==owner
    end
    function eventServices.PlanPets(pets,equipped,damage,refusal)
        local rows,maxDamage,powers={},-math.huge,{}
        for _,pet in pairs(pets)do
            local key=pet:StackKey()
            if powers[key]==nil then
                local ok,value=pcall(damage,pet,0)
                assert(ok and type(value)=="number"and value==value and value<math.huge,"Cannot determine pet damage; conversion cancelled")
                powers[key]=value
            end
            local power=powers[key]or 0
            if power>maxDamage then maxDamage=power end
            rows[#rows+1]={pet=pet,uid=pet:GetUID(),amount=pet:GetAmount(),power=power}
        end
        local result,skipped={},0
        for _,row in ipairs(rows)do
            if not equipped[row.uid]and row.power<maxDamage then
                if not refusal(row.pet)then result[#result+1]=row else skipped+=row.amount end
            end
        end
        table.sort(result,function(a,b)return tostring(a.uid)<tostring(b.uid)end)
        return result,skipped,maxDamage
    end
    local function planPets()
        local s=api();local equipped={}
        for _,pet in pairs(s.petCmds.GetEquippedItems())do equipped[pet:GetUID()]=true end
        return eventServices.PlanPets(s.petItems:All(),equipped,s.damage.Compute,s.merchantUtil.Refusal)
    end
    function features.PreviewPetMerchant()local rows,skipped,best=planPets();return{stacks=#rows,skipped=skipped,bestDamage=best}end
    local function merchantStep()
        local state=eventServices.merchant;local feature=features.EventPetMerchant
        if not state.pending then return 1 end
        if clock()>state.deadline then state.pending=false;release("petMerchant");feature.status="Merchant visit timed out";return 1 end
        if not inEvent(automationDependencies())or not available("petMerchant")then feature.status="Waiting for current task";return 0.5 end
        local s=api()
        if state.sent then
            local remaining=false
            for _,row in ipairs(state.sent)do if s.petItems:Get(row.uid)then remaining=true;break end end
            if remaining then
                if clock()-state.sentAt<10 then feature.status="Confirming pet conversion";return 0.5 end
                state.pending=false;state.sent=nil;release("petMerchant");feature.status="Conversion unconfirmed; press again after checking inventory";return 1
            end
            for _,row in ipairs(state.sent)do state.sold+=row.amount end
            state.sent=nil
        end
        local rows,skipped=planPets()
        if #rows==0 then
            state.pending=false;release("petMerchant")
            feature.status=("Done: %d converted; %d refused by game"):format(state.sold,skipped);return 1
        end
        eventServices.owner="petMerchant"
        if not atMachine(s.merchant.MACHINE,"petMerchant")then feature.status="Going to Pet Merchant";return 0.5 end
        local pg=automationDependencies().base.player.PlayerGui
        local gui=pg:FindFirstChild(s.merchant.MACHINE,true)
        local frame=gui and gui:FindFirstChild("Frame")
        local using=frame and frame:FindFirstChild("UsingFrame")
        local button=using and using:FindFirstChild("Ok")
        if not button then feature.status="Waiting for merchant controls";return 0.5 end
        local sell
        for _,connection in ipairs(getconnections(button.Activated))do
            if connection.Function then sell=nativeFunction(connection.Function,"sell");if sell then break end end
        end
        assert(sell,"Native Pet Merchant sell callback unavailable")
        local selector
        for _,value in ipairs(debug.getupvalues(sell))do
            if type(value)=="table"and type(value.GetSelection)=="function"and type(value.RevertSelection)=="function"then selector=value;break end
        end
        assert(selector,"Native Pet Merchant selection unavailable")
        selector:ClearSelection()
        -- Re-read equip and damage after walking/opening the screen, immediately before submission.
        rows=planPets();local batch={}
        for i=1,math.min(#rows,100)do local row=rows[i];selector:RevertSelection(row.uid,row.amount);batch[#batch+1]=row end
        if #batch==0 then return 0.5 end
        state.sent=batch;state.sentAt=clock();feature.status="Converting selected pets"
        sell() -- The exact callback of the native merchant button; no raw transaction protocol.
        return 0.5
    end
    features.EventPetMerchant={status="Press to convert unused pets",press=function()
        local state=eventServices.merchant
        if state.pending then return false,"Merchant action already running"end
        state.pending=true;state.sold=0;state.sent=nil;state.deadline=clock()+150
        features.EventPetMerchant.status="Waiting for Pet Merchant visit"
        setEventToggle("EventPetMerchant",true,function()
            local ok,delay=pcall(merchantStep)
            if not ok then
                state.pending=false;state.sent=nil;release("petMerchant")
                features.EventPetMerchant.status="Merchant stopped: "..tostring(delay)
                features.EventPetMerchant.lastError=tostring(delay)
            end
            if not state.pending then enabled.EventPetMerchant=false end
            return ok and delay or 1
        end)
        return true
    end}
    local function ornamentsReady(s,a,state,rebirth)
        local need=rebirth and s.ornUtil.Need(state.Resets+1)or state.Need
        for kind,id in ipairs(s.types.ORNAMENTS)do
            local missing=rebirth and need or math.max(0,need-(state.Kinds[kind]or 0))
            if amount(a,a.items.Misc(id))<missing then return false end
        end
        return true
    end
    local function decorateStep()
        local d=eventServices.decor;local feature=features.EventAutoDecorateTree
        if clock()<d.nextAt then return 0.5 end
        local a=automationDependencies()
        if not inEvent(a)or not available("decorTree")then return 1 end
        if d.exitPosition then
            if approach(a,d.exitPosition,"decorTree",2)or clock()>d.exitDeadline then
                d.exitPosition=nil;release("decorTree")
            end
            return 0.5
        end
        local s=api();local data=a.save.Get();local state=s.ornUtil.Read(data and data.ChristmasRng and data.ChristmasRng.Ornaments)
        local now=workspace:GetServerTimeNow()
        if (state.LuckEnds or 0)>now+2 then
            feature.status="Luck x"..tostring(s.ornUtil.Luck())..": "..math.ceil(state.LuckEnds-now).."s"
            release("decorTree");d.nextAt=clock()+math.min(30,state.LuckEnds-now-2);return 1
        end
        local stage=s.ornUtil.Stage(state)
        if stage~=2 and not ornamentsReady(s,a,state,stage==3)then
            feature.status="Waiting for all five ornament kinds";release("decorTree");d.nextAt=clock()+10;return 1
        end
        eventServices.owner="decorTree"
        d.deadline=d.deadline or clock()+120
        if clock()>d.deadline then release("decorTree");d.deadline=nil;d.nextAt=clock()+15;feature.status="Tree visit timed out";return 1 end
        local instance=a.base.instance.Get();local index=s.ornaments.MyTree()
        local position=instance and index and s.ornUtil.PadPosition(instance.model,index)
        if not position or not approach(a,position,"decorTree",2.5)then feature.status="Going to own decorated tree";return 0.5 end
        if s.tabs.Get()and s.tabs.Get()~=s.ornaments.MACHINE then
            dismissSledSummary()
            if s.tabs.Get()and s.tabs.Get()~=s.ornaments.MACHINE then s.tabs.CloseTab()end
            feature.status="Closing previous tab before tree";return 0.5
        end
        if stage==3 then
            local ok,reason=s.ornaments.PressRebirth()
            feature.status=ok and "Tree renewed"or tostring(reason);d.nextAt=clock()+(ok and 2 or 5);return 0.5
        end
        if not s.ornaments.MachineOpen()then
            local open=nativeFunction(s.ornaments,"openMachine")
            local record
            for _,value in ipairs(debug.getupvalues(s.ornaments.MyTree))do
                if type(value)=="table"and value[index]and type(value[index])=="table"and value[index].State then record=value[index];break end
            end
            if open and record then open(record)end
            feature.status="Opening tree controls";return 0.5
        end
        if navigation then navigation.machineTab=s.ornaments.MACHINE;navigation.machineOwner="decorTree"end
        if stage==1 then
            s.ornaments.SelectAll();local ok,reason=s.ornaments.PressDecorate()
            feature.status=ok and "Tree decorated"or tostring(reason);d.nextAt=clock()+(ok and 2 or 5)
        else
            local ok,reason=s.ornaments.PressClaim()
            feature.status=ok and "Tree claimed; luck renewed"or tostring(reason)
            if ok then
                d.deadline=nil
                local ground=a.chestWorld and a.chestWorld.Ground(instance.model,1)
                local direction=ground and Vector3.new(ground.Position.X-position.X,0,ground.Position.Z-position.Z)
                if direction and direction.Magnitude>0.1 then
                    d.exitPosition=position+direction.Unit*12;d.exitDeadline=clock()+15
                else release("decorTree")end
            end
            d.nextAt=clock()+(ok and 0.5 or 5)
        end
        return 0.5
    end
    features.EventAutoDecorateTree={default=false,duy=function(on)
        if not on then release("decorTree");eventServices.decor.deadline=nil;eventServices.decor.exitPosition=nil end
        setEventToggle("EventAutoDecorateTree",on,function()
            local ok,delay=pcall(decorateStep)
            if not ok then release("decorTree");eventServices.decor.nextAt=clock()+10;error(delay,0)end
            return delay
        end)
    end}
    function features.UseDiceOnce(name)
        local id=assert(diceId(name),"Unknown dice")
        if stopped then return false end
        return useInventoryDice(automationDependencies(),id)
    end
    function features.StartSupportServices()
        if jobs.__dialogs then return end
        jobs.__dialogs=task.defer(function()
            while not stopped do
                if features.TaskCycle then pcall(features.TaskCycle.Tick)end
                local ok,closed=pcall(dismissSledSummary)
                if ok and closed then eventServices.dialogClosures+=1 end
                task.wait(0.5)
            end
            jobs.__dialogs=nil
        end)
    end
    function eventServices.Stop()
        eventServices.merchant.pending=false;eventServices.merchant.sent=nil
        release("petMerchant");release("decorTree");serviceApi=nil
    end
end
-- [EVENT-SERVICES-END]
local function elfStep()
    local s=stationDependencies()
    local a=s.a
    if not inEvent(a) then return 3 end
    local lib=game:GetService("ReplicatedStorage").Library
    local native=require(lib.Client.ChristmasRngCmds.Elf)
    if native.FoundToday()or s.elf.FoundToday(a.base.player)then features.EventAutoElfToday.status="Elf already claimed today";return 30 end
    local instance=a.base.instance.Get()
    if not instance then return 3 end
    local zone=native.Zone()or instance:GetAttribute(a.chestTypes.ATTR.ElfZone)
    local spot=instance:GetAttribute(a.chestTypes.ATTR.ElfSpot)
    if type(zone)~="number"or type(spot)~="number"then features.EventAutoElfToday.status="Waiting for today's elf to spawn";return 5 end
    if not opened(a,zone)then features.EventAutoElfToday.status="Elf is in a locked zone";return 5 end
    local position=piecePosition(s.world.ElfSpot(instance.model,spot))
    if position and approach(a,position,"elf",8,zone) then
        local refresh=nativeFunction(native,"refresh")
        local handler=nativeFunction(native,"onInteract")
        if refresh and handler then
            for _,value in ipairs(debug.getupvalues(refresh))do
                if type(value)=="table"and value.Spot==spot and value.Model and value.Model.Parent then
                    handler(instance,value.Model);features.EventAutoElfToday.status="Elf interaction sent";break
                end
            end
        end
    end
    return 3
end
function stats.ReadDice()
    if stopped then return nil end
    local a=automationDependencies();local rows={}
    for _,name in ipairs({"Lucky Dice","Lucky Dice II","Lucky Dice III","Mega Lucky Dice","Mega Lucky Dice II","Icey Dice","Giga Dice"})do
        local id=diceId(name);local item=a.items.Misc(id)
        rows[#rows+1]={id=id,name=name,icon=item:GetIcon(),amount=amount(a,item)}
    end
    return rows
end
-- [RNG-BOARD-RANKS] LeaderboardCmds is keyed by board ID, never datastore keys.
local function eventBoardIds(config,part)
    if part.Current()==2 then return config.ROLLS2_ID,config.BOARD2_ID end
    return config.ROLLS_BOARD_ID,config.BOARD_ID
end
local function leaderboardRank(data)
    local playerData=data and data.LocalPlayer
    local value=playerData and tonumber(playerData.GlobalRank)
    if value and value>0 and value<math.huge and value%1==0 then return value end
    local estimate=playerData and tonumber(playerData.EstimatedRank)
    if estimate and estimate>0 then return estimate,"Estimated"end
    if value==0 then return nil,"Not ranked"end
    return nil,"Waiting for leaderboard"
end
local boardCatalog,boardCatalogUntil,boardCatalogModel={},0,nil
local function discoverBoards(s)
    local instance=s.a.base.instance.Get()
    local model=instance and instance.model
    if clock()<boardCatalogUntil and model==boardCatalogModel then return boardCatalog end
    local found={}
    local function add(id)
        if type(id)=="string"and(id:lower():find("christmasrng",1,true)or id:find("NightSled",1,true))then found[id]=true end
    end
    local interact=instance and instance.model:FindFirstChild("INTERACT")
    if interact then for _,object in ipairs(interact:GetChildren())do add(object:GetAttribute("LeaderboardID"))end end
    -- Only boards physically present in this part; old contest definitions remain in Directory.
    local result={};for id in pairs(found)do result[#result+1]=id end;table.sort(result)
    boardCatalog=result;boardCatalogUntil=clock()+60;boardCatalogModel=model
    return result
end
local nextBoardRefresh=0
local boardRefreshing=false
-- Native weather schedule: active time remaining, otherwise time to next turn.
local function readBoostTimers(weather,now)
    local rows={}
    for zone=2,5 do
        local name,ends=weather.Active(zone,now)
        local seconds=name and math.max(0,ends-now)or weather.NextIn(zone,now)
        rows[#rows+1]={zone=zone,active=name~=nil,seconds=seconds,
            text=seconds~=nil and weather.Clock(seconds)or "--:--"}
    end
    return rows
end
function stats.ReadBoostTimers()
    if stopped then return nil end
    local a=automationDependencies()
    if not inEvent(a)then return {}end
    return readBoostTimers(a.weather,workspace:GetServerTimeNow())
end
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
    local ids=discoverBoards(s)
    out.boards={}
    for _,id in ipairs(ids)do
        local rank,status=leaderboardRank(s.boards.Get(id))
        out.boards[#out.boards+1]={id=id,name=id,rank=rank,status=status}
    end
    for _,row in ipairs(out.boards)do
        local lower=row.id:lower()
        if lower:find("christmasrngroll",1,true)then out.rollBoardId=row.id;out.rollRank=row.rank;out.rollRankStatus=row.status
        elseif lower:find("christmasrngpoints",1,true)then out.luckBoardId=row.id;out.luckRank=row.rank;out.luckRankStatus=row.status end
    end
    if not boardRefreshing and clock()>=nextBoardRefresh then
        nextBoardRefresh=clock()+60
        boardRefreshing=true
        task.defer(function()
            for _,id in ipairs(ids)do
                if stopped then return end
                pcall(s.boards.RequestChunk,id,1)
            end
            boardRefreshing=false
        end)
    end
    return out
end
-- [EVENT-TASK-CYCLE] One bounded pass between mini-game rounds; never wait for a new chest.
do
    local cycle={phase="free",index=1,completed=0,history={}}
    features.TaskCycle=cycle
    local order={"EventAutoDecorateTree","EventAutoElfToday","EventAutoOpenZone","EventAutoUpgrade",
        "EventAutoSledUpgrade","EventAutoCraftPotion","EventAutoDiceTable",
        "EventAutoElfWorkshop","EventAutoBreakChest","EventAutoEvilSanta"}
    local owners={EventAutoDecorateTree="decorTree",EventAutoElfToday="elf",EventAutoOpenZone="openZone",
        EventAutoUpgrade="upgrade",EventAutoSledUpgrade="sledUpgrade",
        EventAutoCraftPotion="craftPotion",EventAutoDiceTable="diceTable",EventAutoElfWorkshop="elfWorkshop",
        EventAutoBreakChest="chest",EventAutoEvilSanta="evilSanta"}
    local function cleanup(flag)
        if flag=="EventAutoStation"then cancelStationSelection()
        elseif flag=="EventAutoUpgrade"and stopUpgrade then stopUpgrade()
        elseif flag=="EventAutoSledUpgrade"then releaseSledUpgrade()
        elseif flag=="EventAutoDecorateTree"then
            eventServices.owner=nil;eventServices.decor.exitPosition=nil;eventServices.decor.deadline=nil
        elseif flag=="EventAutoBreakChest"then clearChestTarget()
        elseif flag=="EventAutoEvilSanta"then stopSantaWalk();evilSanta.priority=false;restoreSantaAuto()end
        if navigation then
            local owner=owners[flag];navigation.requests[owner]=nil
            if navigation.leaseOwner==owner then navigation.leaseUntil=nil end
            if navigation.activeOwner==owner then navigation.cancel()end
            if navigation.machineOwner==owner then
                dismissOwnedMachineTab();navigation.machineOwner=nil;navigation.machineTab=nil
            end
        end
        if type(mutating)=="table"and mutating.flag==flag then mutating=false end
    end
    function cycle.Reset()
        if cycle.flag then cleanup(cycle.flag)end
        cycle.phase=enabled.EventAutoPlayMiniGame and "play"or "free"
        cycle.flag=nil;cycle.queue=nil;cycle.at=nil;cycle.index=1
        cycle.playAt=clock()
    end
    function cycle.Begin()
        cycle.phase="work";cycle.index=1;cycle.flag=nil;cycle.at=nil;cycle.queue={}
        for _,flag in ipairs(order)do if enabled[flag]then cycle.queue[#cycle.queue+1]=flag end end
        startMachinePass()
        stationWork.retryAt=0
        eventServices.decor.nextAt=0
        cycle.chestStarted=false
        miniGame.entering=false;miniGame.entryAt=nil
    end
    function cycle.Finish(reason)
        local flag=cycle.flag
        if flag then
            cleanup(flag)
            cycle.history[#cycle.history+1]={flag=flag,result=reason,at=clock()}
            if #cycle.history>32 then table.remove(cycle.history,1)end
        end
        cycle.flag=nil;cycle.at=nil;cycle.index+=1
    end
    function cycle.Tick()
        if not enabled.EventAutoPlayMiniGame then
            if cycle.phase~="free"then cycle.Reset()end;return
        end
        if cycle.phase=="free"then cycle.phase="play";cycle.playAt=clock()end
        if cycle.phase=="play"then
            cycle.playAt=cycle.playAt or clock()
            -- A locked/busy entry (including a roll that never releases) must
            -- not starve all idle machine work until a round eventually starts.
            if clock()-cycle.playAt>=45 and not miniGame.inside
                and(not miniGame.entryAt or clock()-miniGame.entryAt>=30)
                and eventDependencies().instance.GetInstanceID()=="ChristmasRng"then
                cycle.Begin()
                features.EventAutoPlayMiniGame.status="Mini entry deferred; doing idle tasks"
            end
        end
        if cycle.phase~="work"then return end
        if cycle.flag and not enabled[cycle.flag]then cycle.Finish("disabled")end
        if cycle.flag and(clock()-(cycle.at or clock())> (cycle.flag=="EventAutoElfWorkshop"and 600 or 180))then
            features[cycle.flag].status="Visit timed out; continuing other tasks"
            cycle.Finish("timeout")
        end
        while not cycle.flag do
            local flag=cycle.queue and cycle.queue[cycle.index]
            if not flag then cycle.phase="play";cycle.playAt=clock();cycle.completed+=1;return end
            if enabled[flag]then cycle.flag=flag;cycle.at=clock();break end
            cycle.index+=1
        end
    end
    function cycle.Owner()
        cycle.Tick()
        return cycle.phase=="work"and owners[cycle.flag]or nil
    end
    function cycle.ReadyForEntry()
        local a=automationDependencies();local instance=a.base.instance.Get()
        local root=a.base.player.Character and a.base.player.Character:FindFirstChild("HumanoidRootPart")
        if not instance or not root then return false end
        if a.chestWorld.Inside(instance.model,1,root.Position)and not a.chestWorld.InsideYard(instance.model,root.Position)then return true end
        local hub=a.chestWorld.ZoneTeleport(instance.model,1)
        return hub and approach(a,hub.Position,"miniEntry",5,1)or false
    end
    local function finished(flag)
        local status=features[flag].status or ""
        if flag=="EventAutoStation"then return status:find("Stations complete",1,true)or status:find("response unconfirmed",1,true)end
        if flag=="EventAutoCraftPotion"then return #automation.craftPotions==0 or not maintenance.pending.craftPotion end
        if flag=="EventAutoDiceTable"then return #automation.diceTable==0 or not maintenance.pending.diceTable end
        if flag=="EventAutoElfWorkshop"then return not maintenance.pending.elfWorkshop end
        if flag=="EventAutoBreakChest"then
            local alive=features.HasActiveChest()
            if alive then cycle.chestStarted=true;return false end
            return true -- No chest now, or the one owned by this pass has ended.
        end
        if flag=="EventAutoDecorateTree"then
            return not eventServices.owner and not eventServices.decor.exitPosition
                and(status:find("Luck x",1,true)or status:find("luck renewed",1,true)or status:find("Waiting for all five",1,true))
        end
        if flag=="EventAutoElfToday"then return status:find("already claimed",1,true)or status:find("spawn",1,true)or status:find("locked zone",1,true)end
        if flag=="EventAutoOpenZone"then
            local a=automationDependencies();local zone=a.zones.NextZone(function(z)return a.zoneCmds.IsUnlocked(z)end)
            local price=zone and a.zones.PriceForZone(zone)
            return not zone or not price or not a.currency.CanAfford("ChristmasRngCoins",price)
        end
        if flag=="EventAutoUpgrade"then return not upgradeVisit.priority and not upgradeVisit.pending
            and(status:find("All upgrades owned",1,true)or status:find("No affordable",1,true)or status:find("pass complete",1,true)or status:find("unavailable",1,true)or status:find("timed out",1,true))end
        if flag=="EventAutoSledUpgrade"then return not sledUpgrade.priority and not sledUpgrade.pending
            and(status:find("No affordable",1,true)or status:find("timed out",1,true))end
        if flag=="EventAutoEvilSanta"then return not evilSanta.priority and not evilSanta.entering end
        return false
    end
    function cycle.Run(flag,step,api)
        if not owners[flag]or not enabled.EventAutoPlayMiniGame then return step(api)end
        cycle.Tick()
        if cycle.phase~="work"or cycle.flag~=flag then
            features[flag].status=cycle.phase=="play"and "Waiting for Mini Game round"or "Waiting: "..tostring(cycle.flag)
            return .5
        end
        local epochAt=cycle.at
        local ok,delay=pcall(step,api)
        if cycle.flag~=flag or cycle.at~=epochAt then return .5 end -- Late response from an expired visit.
        if not ok then cycle.Finish("error: "..tostring(delay));error(delay,0)end
        if finished(flag)then
            local status=features[flag].status or ""
            local deferred=status:find("unconfirmed",1,true)or status:find("Waiting for",1,true)or status:find("unavailable",1,true)or status:find("locked zone",1,true)
            cycle.Finish(deferred and "deferred: "..status or "done")
        end
        return delay or .5
    end
end
-- [EVENT-TASK-CYCLE-END]

for flag,step in pairs({EventAutoOpenZone=openZoneStep,EventAutoCraftPotion=craftPotionStep,
    EventAutoUsePotion=usePotionStep,EventAutoUseDice=useDiceStep,EventAutoDiceTable=diceTableStep,
    EventAutoBreakChest=chestStep,EventAutoStation=stationStep,
    EventAutoCollectStationLoot=collectStationStep,EventAutoElfToday=elfStep,EventAutoElfWorkshop=workshopStep}) do
    features[flag]={default=false,duy=function(on)
        if on and not enabled[flag]and(flag=="EventAutoCraftPotion"or flag=="EventAutoDiceTable"or flag=="EventAutoElfWorkshop")then
            maintenance.initial=true
            if maintenance.active then
                local owner=flag=="EventAutoCraftPotion"and "craftPotion"or flag=="EventAutoDiceTable"and "diceTable"or "elfWorkshop"
                maintenance.pending[owner]=true
                if owner=="craftPotion"then maintenance.potionSeen={};craftRuleCursor=1 elseif owner=="diceTable"then diceRuleCursor=1 end
            end
        end
        if not on and navigation then
            local owner=({EventAutoOpenZone="openZone",EventAutoCraftPotion="craftPotion",EventAutoDiceTable="diceTable",
                EventAutoBuyDice="merchant",EventAutoBreakChest="chest",EventAutoStation="station",
                EventAutoCollectStationLoot="stationLoot",EventAutoElfToday="elf",EventAutoElfWorkshop="elfWorkshop"})[flag]
            if owner then
                navigation.requests[owner]=nil
                if navigation.leaseOwner==owner then navigation.leaseUntil=nil end
                if navigation.activeOwner==owner then navigation.cancel()end
            end
        end
        if flag=="EventAutoStation" and not on then table.clear(stationPetCache);cancelStationSelection()end
        if flag=="EventAutoBreakChest" and not on then clearChestTarget() end
        if flag=="EventAutoCollectStationLoot" and on and not enabled[flag] then
            nextStationLoot=clock()+300
            lootZone=2
        end
        setEventToggle(flag,on,function()
            if flag=="EventAutoStation"or flag=="EventAutoCollectStationLoot"then
                if stationWork.active or stationSelection then cancelStationSelection()end
                features[flag].status="Station loot follows Auto Chest; no separate station trip"
                return 5
            end
            -- Consumables own independent workers: no movement/task/weather lease.
            if flag=="EventAutoUsePotion"or flag=="EventAutoUseDice"then return step()end
            if miniGamePriority()then
                if flag=="EventAutoStation"then cancelStationSelection()end
                features[flag].status="Waiting: mini game";return 0.5
            end
            if sledUpgrade.priority then features[flag].status="Waiting: Sled Upgrades";return 0.5 end
            local a=automationDependencies()
            local work=maintenanceOwner(a)
            local consumable=flag=="EventAutoUsePotion"or flag=="EventAutoUseDice"
            if not consumable and director.movementEnabled==false then
                features[flag].status="Waiting: Auto Move off";return 0.5
            end
            local ownWork=flag=="EventAutoCraftPotion"and "craftPotion"or flag=="EventAutoDiceTable"and "diceTable"
                or flag=="EventAutoElfWorkshop"and "elfWorkshop"or nil
            if ownWork and work~=ownWork then
                features[flag].status=work and "Waiting: "..work or "Pass done; next check within 60s"
                return 1
            end
            if not consumable and work and flag~=machineFlags[work]and not(flag=="EventAutoStation"and work=="station")
                and not(features.TaskCycle and features.TaskCycle.phase=="work"and features.TaskCycle.flag==flag)then
                if flag=="EventAutoBreakChest"then chestVisit.interrupted=true end
                features[flag].status="Waiting: "..work;return 0.5
            end
            if mutating and(type(mutating)~="table"or clock()-mutating.at<25)then return .2 end
            local token={flag=flag,at=clock()};mutating=token
            local ok,result=pcall(step)
            if mutating==token then mutating=false end
            if not ok then error(result,0) end
            return result
        end)
    end}
end
function features.Stop()
    if miniGame.restoreRideAuto~=nil and miniGameApi and miniGameApi.run then
        pcall(miniGameApi.run.SetAuto,miniGame.restoreRideAuto);miniGame.restoreRideAuto=nil
    end
    if eventServices then eventServices.Stop()end
    if stopUpgrade then stopUpgrade()end
    stopEventEffects()
    releaseSledUpgrade()
    stopSantaWalk();restoreSantaAuto()
    if eventApi then restoreSantaRoll(eventApi)end
    if miniGame.nativePaused and eventApi then restoreMiniGameRoll(eventApi)end
    stopped=true
    cancelStationSelection()
    director.fast=false
    director.boosting=false
    if navigation then navigation.stop();table.clear(navigation.requests)end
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
