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
local jobs,enabled={},{}
local eventApi,rollConnection
local nextRoll=0
local function eventDependencies()
    if eventApi then return eventApi end
    if input.eventApi then eventApi=input.eventApi;return eventApi end
    local lib=assert(game:GetService("ReplicatedStorage"):WaitForChild("Library",10),"Game Library unavailable")
    local function use(module:any):any return require(module) end
    eventApi={
        roll=use(lib.Client.RngEggCmds),front=use(lib.Client.RngEggFrontend),
        eggs=use(lib.Directory.RngEggs),tree=use(lib.Util.ChristmasRngTree),
        upgrades=use(lib.Client.ChristmasRngTreeCmds),instance=use(lib.Client.InstancingCmds),
        player=game:GetService("Players").LocalPlayer,
    }
    return eventApi
end
local function observeRolls(api)
    if rollConnection then return end
    rollConnection=api.roll.Rolled:Connect(function(definition)
        if definition and definition._id=="ChristmasRng" then
            nextRoll=clock()+api.roll.ComputeCooldown(definition)+0.1
        end
    end)
end
-- [RNG-ROLL] Dùng API gốc, giữ khóa/reveal/guard/cooldown; không sửa xác suất hoặc animation.
local function rollStep(api)
    if api.instance.GetInstanceID()~="ChristmasRng" then return 1 end
    local roll=api.roll
    if clock()<nextRoll or roll.IsRollingHidden() or roll.IsStoppingHiddenRoll()
        or roll.IsRevealing() or roll.UpgradesOpen() or roll.PressGuarded() then return 0.2 end
    local definition=api.eggs.ChristmasRng
    nextRoll=clock()+roll.ComputeCooldown(definition)+0.1
    local ok,_,result=roll.Roll("ChristmasRng")
    if ok and result then
        api.front.PlayAnimation("ChristmasRng",result)
        roll.Pressed:FireAsync(definition,result)
    end
    return ok and 0.2 or 1
end
-- [RNG-UPGRADE] Chỉ nút có prerequisite, chưa sở hữu và đủ tiền; rẻ trước, mỗi lần một nút.
local function upgradeStep(api)
    if api.instance.GetInstanceID()~="ChristmasRng" or not api.upgrades.IsLoaded() then return 2 end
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
        while enabled[flag] and not stopped do
            local ok,delay=pcall(function()
                local api=eventDependencies()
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
        if flag=="EventAutoRoll" and rollConnection then rollConnection:Disconnect();rollConnection=nil end
    end)
end
features.EventAutoRoll={default=false,duy=function(on)setEventToggle("EventAutoRoll",on,rollStep)end}
features.EventAutoUpgrade={default=false,duy=function(on)setEventToggle("EventAutoUpgrade",on,upgradeStep)end}
function features.Stop()
    stopped=true
    -- Để request native đang chờ hoàn tất và nhả khóa của game; không cancel giữa Invoke.
    for flag in pairs(jobs) do enabled[flag]=false end
    table.clear(jobs)
    if rollConnection then rollConnection:Disconnect();rollConnection=nil end
    eventApi=nil
    petCache=nil
    statsApi=nil
    table.clear(base)
end
return features
