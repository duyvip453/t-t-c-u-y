-- DUY_DUY_SETTINGS_V1
-- Chức năng nền độc lập; không tải mã từ tài khoản khác.
local moduleFactories={}

-- ==================== FARM ====================
moduleFactories.farm=function()
local features = {}
local player = game:GetService("Players").LocalPlayer
local playerPet = require(game:GetService("ReplicatedStorage").Library.Client.PlayerPet)
local originalSpeedMultiplier = playerPet.CalculateSpeedMultiplier
local client = game:GetService("ReplicatedStorage").Library.Client
local instancing = require(client.InstancingCmds)
local net = require(client.Network)
local map = require(client.MapCmds)
local zones = require(client.ZoneCmds)
local breaks = require(client.BreakableCmds)
local orb = require(client.OrbCmds.Orb)
local orbDist = orb.CollectDistance
local jobs = {}

-- Quản lý một vòng lặp farm theo khóa tính năng.
local function run(key, on, delay, step)
    if jobs[key] then
        task.cancel(jobs[key])
        jobs[key] = nil
    end
    if on then
        jobs[key] = task.defer(function()
            while true do
                local ok, more = pcall(step)
                if ok and more == false then break end
                task.wait(type(more) == "number" and more or delay)
            end
            jobs[key] = nil
        end)
    end
end

-- Nhân tốc độ di chuyển của pet thuộc người chơi hiện tại.
local function boostedSpeedMultiplier(pet)
    local multiplier = originalSpeedMultiplier(pet)
    return pet.owner == player and multiplier * 100 or multiplier
end
-- Cày / Tốc độ thú cưng vô hạn
features.FarmInfinityPetSpeed = {
    duy = function(enabled)
        playerPet.CalculateSpeedMultiplier = enabled and boostedSpeedMultiplier or originalSpeedMultiplier
    end,
}

-- Fast Farm dùng đội pet mạnh nhất theo Equip Best.
local petCmds = require(client.PetCmds)
local breakableFrontend = require(client.BreakableFrontend)
local zoneParentType = require(client.Parent.Types.Breakables).ParentType.Zone
local fastFarmState

-- Xếp breaker trong vòng farm hiện tại theo chest và lượng máu.
local function fastFarmTargets(zone)
    local things = workspace:FindFirstChild("__THINGS")
    local folder = things and things:FindFirstChild("Breakables")
    local targets = {}
    if not folder then return targets end

    for _, model in ipairs(folder:GetChildren()) do
        if model:GetAttribute("ParentType") ~= zoneParentType or model:GetAttribute("ParentID") ~= zone then
            continue
        end
        local uid = model:GetAttribute("BreakableUID")
        local data = uid and breakableFrontend.Get(uid)
        if not data or data.health <= 0 or data.disableDamage then continue end
        local owner = data.modifier and data.modifier.Owner
        if owner and owner ~= player.Name then continue end

        table.insert(targets, { uid = uid, health = data.health, chest = data.class == "Chest" })
    end
    table.sort(targets, function(a, b)
        if a.chest ~= b.chest then return a.chest end
        if a.health ~= b.health then return a.health < b.health end
        return tostring(a.uid) < tostring(b.uid)
    end)
    return targets
end

-- Thu hồi pet còn nhắm vào breaker do Fast Farm gán.
local function clearFastFarmTargets(pets, assigned)
    for _, pet in pairs(pets) do
        local uid = pet.euid and assigned[pet.euid]
        if uid and pet:GetTargetType() == "Breakable" and pet:GetTargetValue() == uid then
            pet:ClearTarget()
        end
    end
    table.clear(assigned)
end

-- Gửi cả đội pet theo lô và ưu tiên giữ mục tiêu còn sống.
local function fastFarmStep(state)
    if instancing.GetInstanceID() then
        if state.zone then clearFastFarmTargets(playerPet.GetByPlayer(player) or {}, state.assigned);state.zone=nil end
        return -- Event instances have their own scoped farmer.
    end
    local zone = map.IsInDottedBox() and map.GetCurrentZone() or nil
    local pets = playerPet.GetByPlayer(player) or {}
    if zone ~= state.zone then
        clearFastFarmTargets(pets, state.assigned)
        state.zone = zone
    end
    if not zone then return end

    local now = os.clock()
    if now >= state.nextEquip then
        petCmds.EquipBest()
        state.nextEquip = now + 15
    end

    local targets = fastFarmTargets(zone)
    if #targets == 0 then
        clearFastFarmTargets(pets, state.assigned)
        return
    end

    local assigned, eligible, counts, idle = {}, {}, {}, {}
    for _, target in ipairs(targets) do eligible[target.uid] = true end
    for _, pet in pairs(pets) do
        local id = pet.euid
        if id == nil then continue end
        local uid = state.assigned[id]
        if uid and eligible[uid] then
            assigned[id] = uid
            counts[uid] = (counts[uid] or 0) + 1
        else
            table.insert(idle, id)
        end
    end
    for _, id in ipairs(idle) do
        local best = targets[1].uid
        for _, target in ipairs(targets) do
            if (counts[target.uid] or 0) < (counts[best] or 0) then best = target.uid end
            if not counts[best] then break end
        end
        assigned[id] = best
        counts[best] = (counts[best] or 0) + 1
    end

    if not next(assigned) then
        table.clear(state.assigned)
        return
    end
    local changed = false
    for id, uid in pairs(assigned) do
        if state.assigned[id] ~= uid then
            changed = true
            break
        end
    end
    if changed or now >= state.nextSend then
        net.Fire("Breakables_JoinPetBulk", assigned)
        state.nextSend = now + 1
    end
    state.assigned = assigned
    if not jobs.tap then
        net.UnreliableFire("Breakables_PlayerDealDamage", targets[1].uid)
    end
end

-- Bật Fast Farm từ toggle có sẵn trong tab farm.
features.FarmFastFarm = {
    duy = function(on)
        if on then
            if fastFarmState then return end
            local state = { assigned = {}, nextEquip = 0, nextSend = 0 }
            fastFarmState = state
            run("fastFarm", true, 0.2, function() fastFarmStep(state) end)
        elseif fastFarmState then
            run("fastFarm", false)
            local state = fastFarmState
            fastFarmState = nil
            clearFastFarmTargets(playerPet.GetByPlayer(player) or {}, state.assigned)
        end
    end,
}


-- Tự đánh một breakable ngẫu nhiên trong zone hiện tại.
features.FarmAutoTap = {
    duy = function(on)
        run("tap", on, 0.08, function()
            if instancing.GetInstanceID() then return 0.5 end
            local zone = map.GetCurrentZone()
            if not zone then return end

            local ids = {}
            for _, class in ipairs({ "Normal", "Chest" }) do
                for _, obj in pairs(breaks.AllByZoneAndClass(zone, class)) do
                    local id = obj:GetAttribute("BreakableUID")
                    if id then ids[#ids + 1] = id end
                end
            end
            if #ids > 0 then
                net.UnreliableFire("Breakables_PlayerDealDamage", ids[math.random(#ids)])
            end
        end)
    end,
}


-- Thử mua area kế tiếp mỗi 5 giây.
features.FarmAutoBuyNextArea = {
    duy = function(on)
        run("buy", on, 5, function()
            -- Game lấy khu cao nhất đã mở rồi cộng 1.
            local _, nextZone = zones.GetNextZone()
            if nextZone then
                net.Invoke("Zones_RequestPurchase", nextZone._id)
            end
        end)
    end,
}

-- Mở rộng bán kính nhặt orb khi bật toggle.
features.FarmAutoCollectOrb = {
    duy = function(on)
        -- Dùng luồng nhặt có sẵn của game với bán kính lớn hơn.
        orb.CollectDistance = on and 150 or orbDist
    end,
}


return features

end

-- ==================== AUTOMATIC ====================
moduleFactories.automatic=function()
local features = {}

-- Phần dùng chung
local lib = game:GetService("ReplicatedStorage").Library
local net = require(lib.Client.Network)
local save = require(lib.Client.Save)
local dir = require(lib.Directory)
local job
-- Khai báo ID quà theo thứ tự Auto Open xử lý.
local giftOrder = {
    "Gift Bag","Large Gift Bag","Mini Chest","Enchant Bundle","Large Enchant Bundle","Potion Bundle","Large Potion Bundle","Toy Bundle",
    "Flag Bundle",
    "Fruit Bundle",
    "Rainbow Mini Chest",
    "",
    "",
    
}

-- Điền ID tên enchant tại đây, mỗi dòng một ID đúng như trong game.
local enchantOrder = {
    "Tap Power","Criticals","Treasure Hunter","Strong Pets","Lucky Eggs","Coins","Diamonds","Magnet","Walkspeed","Chest Breaker","Large Taps","Tap Teamwork","Swift Taps","Explosive","Shiny Supercharge","Shiny Hunter","Angelic",
    "Demonic","Corruption","Fruity","Boss Chest Mimic",
    "Chest Mimic",
    "Lucky Block",
    "Fireworks",
    "Party Time",
    "Magic Orb",
    "Fortune",
    "Huge Hunter",
    "Super Lightning",
    "Happy Pets",
    "Massive Comet",
    "Boss Lucky Block",
    "Super Magnet",
    "Super Treasure Hunter",
    "Lucky Block Breaker",
    
}

local resolveCatalog
local enchantRules = {}
local giftByName = {}
local selectedGifts = {}
local openingGifts = false
local giftJob

-- Automatic / Tự nhận quà online
features.AutoClaimFreeGift = {
    duy = function(on)
        if job then task.cancel(job); job = nil end
        if not on then return end

        job = task.defer(function()
            while true do
                local data = save.Get()
                if data then
                    for _, gift in pairs(dir.FreeGifts) do
                        if gift.WaitTime <= data.FreeGiftsTime
                            and not table.find(data.FreeGiftsRedeemed, gift.Id) then
                            pcall(net.Invoke, "Redeem Free Gift", gift.Id)
                            break
                        end
                    end
                end
                task.wait(3)
            end
        end)
    end,
}

-- Automatic / Mở hết từng loại quà đã chọn.
-- Đếm số lượng còn lại của từng loại quà đã chọn.
local function readGiftAmounts()
    local data = save.Get()
    if not data then return nil end
    local misc = data.Misc or (data.Inventory and data.Inventory.Misc)
    if type(misc) ~= "table" then return nil end

    local amounts = {}
    for _, item in pairs(misc) do
        if selectedGifts[item.id] then
            amounts[item.id] = (amounts[item.id] or 0) + (item._am or 1)
        end
    end
    return amounts
end

-- Mở từng món cho tới khi hết loại quà đang xử lý.
local function openSelectedGifts()
    local current
    local retryDelay = 0.25
    while openingGifts do
        local amounts = readGiftAmounts()
        if amounts then
            if not current or not amounts[current] or amounts[current] <= 0 then
                current = nil
                for _, name in ipairs(giftOrder) do
                    local id = giftByName[name] and giftByName[name].id or name
                    if (amounts[id] or 0) > 0 then
                        current = id
                        retryDelay = 0.25
                        break
                    end
                end
            end

            if current then
                local before = amounts[current]
                local ok, success, reason = pcall(net.Invoke, "GiftBag_Open", current, 1)
                if ok and success then
                    retryDelay = 0.25
                    -- Chờ inventory xác nhận để lần kế tiếp đọc đúng số quà còn lại.
                    while openingGifts and selectedGifts[current] do
                        local live = readGiftAmounts()
                        if live and (live[current] or 0) < before then break end
                        task.wait(0.15)
                    end
                else
                    local message = tostring((ok and reason or (not ok and success)) or ""):lower()
                    local seconds = tonumber(message:match("([%d.]+)%s*second")) or 0
                    retryDelay = math.max(seconds, math.min(retryDelay * 2, 30))
                    task.wait(retryDelay)
                end
            else
                task.wait(2)
            end
        else
            task.wait(2)
        end
    end
    giftJob = nil
end

-- Xuất tính năng tự mở quà cho tab Automatic.
features.AutoOpenGifts = {
    configureCatalog = function(values, resolve)
        local entries, labels, byName = resolve(dir, "Misc", values)
        for _, entry in ipairs(entries) do
            assert(not entry.tier, "GiftBag_Open nhận ID quà, không chọn được tier; dùng đúng ID quà riêng")
        end
        giftOrder, giftByName = labels, byName
    end,
    getOptions = function() return table.clone(giftOrder) end,
    setSelection = function(values)
        selectedGifts = {}
        for _, name in ipairs(values or {}) do
            local id = giftByName[name] and giftByName[name].id or name
            selectedGifts[id] = true
        end
    end,
    duy = function(on)
        openingGifts = on
        if on and not giftJob then
            giftJob = task.defer(openSelectedGifts)
        end
    end,
}

-- Automatic / Enchant: thứ tự Add là thứ tự equip, tên trùng là nhiều quyển.
local enchantItems = require(lib.Items.EnchantItem)
local enchantCmds = require(lib.Client.EnchantCmds)
-- Giữ danh sách sách theo thứ tự Add.
local enchantWanted = {}
local enchantRevision = 0
local appliedEnchantRevision
local enchantJob

-- Đọc UID đang trang bị ở một slot enchant.
local function equippedAt(data, slot)
    local equipped = data.EquippedEnchants or {}
    return equipped[tostring(slot)] or equipped[slot]
end

-- Liệt kê slot enchant đã mở theo thứ tự equip.
local function enchantSlots(data)
    local slots = {}
    for slot = 1, enchantCmds.GetMaxEquippedEnchants() do slots[#slots + 1] = slot end
    for slot = 7, 6 + (data.MaxPaidEnchantsEquipped or 0) do slots[#slots + 1] = slot end
    return slots
end

-- Xếp các stack enchant trong kho từ cấp cao xuống thấp.
local enchantCache,enchantCacheAt,enchantCacheRevision
local function enchantCandidates()
    local now=os.clock()
    if enchantCache and enchantCacheRevision==enchantRevision and now-enchantCacheAt<3 then return enchantCache end
    local items = {}
    for uid, item in pairs(enchantItems:All()) do
        items[#items + 1] = {
            uid = uid, name = item:GetId(), tier = item:GetTier(), amount = item:GetAmount(),
        }
    end
    table.sort(items, function(a, b)
        if a.tier == b.tier then return a.uid < b.uid end
        return a.tier > b.tier
    end)
    enchantCache,enchantCacheAt,enchantCacheRevision=items,now,enchantRevision
    return items
end

-- Chọn từ cấp cao xuống thấp, trừ số bản sao đã dành cho các mục trước.
-- Hết sách hoặc mọi cấp đều bị từ chối: bỏ qua mục đó, tiếp tục mục kế.
local function enchantPlan(items, slots, rejected)
    local plan, used = {}, {}
    for index, name in ipairs(enchantWanted) do
        if #plan >= #slots then break end
        for _, item in ipairs(items) do
            if item.name == (enchantRules[name] and enchantRules[name].id or name)
                and (not enchantRules[name] or not enchantRules[name].tier or item.tier == enchantRules[name].tier)
                and not rejected[index .. ":" .. item.uid]
                and (used[item.uid] or 0) < item.amount then
                plan[#plan + 1] = {uid = item.uid, index = index}
                used[item.uid] = (used[item.uid] or 0) + 1
                break
            end
        end
    end
    return plan
end

-- Xuất tính năng trang bị theo danh sách Add Enchant.
features.AutoEquipEnchant = {
    configureCatalog = function(values, resolve)
        local _, labels, byName = resolve(dir, "Enchant", values)
        enchantOrder, enchantRules, resolveCatalog = labels, byName, resolve
    end,
    getNames = function() return table.clone(enchantOrder) end,
    getList = function() return table.clone(enchantWanted) end,
    add = function(name)
        if resolveCatalog then
            local entries = resolveCatalog(dir, "Enchant", {name})
            local entry = entries[1]
            enchantRules[entry.name] = entry
            name = entry.name
        elseif not table.find(enchantOrder, name) then return false end
        enchantWanted[#enchantWanted + 1] = name
        enchantRevision += 1
        return true
    end,
    clear = function()
        table.clear(enchantWanted)
        enchantRevision += 1
    end,
    duy = function(on)
        if enchantJob then task.cancel(enchantJob); enchantJob = nil end
        if not on then return end
        local rejected, pending = {}, nil
        local revision = enchantRevision
        local rebuild = appliedEnchantRevision ~= nil and appliedEnchantRevision ~= revision
        local rank
        local lastError

        -- Đồng bộ bộ enchant đang đeo với danh sách yêu cầu.
        local function step()
            local data = save.Get()
            if not data then return end
            -- Mỗi request chờ data xác nhận tối đa 3s trước khi thao tác tiếp.
            if pending then
                local actual = equippedAt(data, pending.slot)
                local done = pending.clear and actual == nil or not pending.clear and actual == pending.uid
                if not done and os.clock() < pending.deadline then return end
                if not done and not pending.clear and pending.revision == enchantRevision then
                    rejected[pending.index .. ":" .. pending.uid] = true
                end
                pending = nil
            end
            if revision ~= enchantRevision then
                revision = enchantRevision
                rebuild = true
                table.clear(rejected)
            end
            if rank ~= data.Rank then
                rank = data.Rank
                table.clear(rejected)
            end
            -- Clear button reset danh sách yêu cầu; danh sách rỗng thì dừng equip.
            if #enchantWanted == 0 then return end
            local slots = enchantSlots(data)
            local plan = enchantPlan(enchantCandidates(), slots, rejected)
            if #plan == 0 then return end

            -- Gửi một thao tác slot và đánh dấu đang chờ xác nhận.
            local function send(clear, slot, entry)
                if clear then net.Fire("Enchants_ClearSlot", slot)
                else net.Fire("Enchants_Equip", entry.uid) end
                pending = {
                    clear = clear, slot = slot, uid = entry and entry.uid,
                    index = entry and entry.index, revision = revision, deadline = os.clock() + 3,
                }
            end

            -- Đổi danh sách thì tháo từng ô trước khi gắn lại theo thứ tự mới.
            -- Mở thêm slot không đổi revision, nên giữ nguyên các ô đã đúng.
            -- Tháo lần lượt các ô khi danh sách yêu cầu thay đổi.
            if rebuild then
                for _, slot in ipairs(slots) do
                    if equippedAt(data, slot) then
                        send(true, slot)
                        return
                    end
                end
                rebuild = false
            end
            appliedEnchantRevision = revision

            -- Game tự lấp ô trống đầu tiên. Xử lý từ trái sang phải để giữ
            -- đúng thứ tự Add và tránh tháo lại các quyển đã gắn đúng ô.
            for index, slot in ipairs(slots) do
                local entry = plan[index]
                local actual = equippedAt(data, slot)
                if actual ~= (entry and entry.uid) then
                    if actual then
                        send(true, slot)
                    elseif entry then
                        send(false, slot, entry)
                    end
                    return
                end
            end
        end

        enchantJob = task.defer(function()
            while true do
                local ok, err = pcall(step)
                if not ok and tostring(err) ~= lastError then
                    lastError = tostring(err)
                    warn("[Auto Enchant] " .. lastError)
                elseif ok then lastError = nil end
                task.wait(1)
            end
        end)
    end,
}

return features

end

-- ==================== MAIL ====================
moduleFactories.mail=function()
local features = {}

local lib = game:GetService("ReplicatedStorage").Library
local net = require(lib.Client.Network)
local save = require(lib.Client.Save)
local items = require(lib.Items)
local constants = require(lib.Balancing.Constants)
local mailbox = require(lib.Types.Mailbox)
local flags = require(lib.Client.FFlags)
local player = game:GetService("Players").LocalPlayer
local mailJob

-- Tự nhận toàn bộ thư; khi server báo cooldown thì đợi 30 giây.
features.MailAutoClaim = {
    duy = function(on)
        if mailJob then
            task.cancel(mailJob)
            mailJob = nil
        end
        if not on then return end

        mailJob = task.defer(function()
            while true do
                local ok, result, message = pcall(net.Invoke, "Mailbox: Claim All")
                local responseText = string.lower(tostring(message or result or ""))
                local cooldown = responseText:find("wait") and responseText:find("second")
                task.wait(cooldown and 30 or 5)
            end
        end)
    end,
}

-- Auto Gift / Mỗi dòng là một món, có thể gửi qua nhiều stack cùng tên.
-- Sửa Class và ID nội bộ của món tại đây. Thứ tự ID trong mỗi nhóm là thứ tự dropdown.
local giftCatalog = {
    Currency = { "Diamonds" },
    Pet = { "Stingray" },
    Consumable = { "Patch Coin Boost II", "Pumpkin Damage Boost II", "Island Luck Boost II" },
}

-- Ghép tên boost cấp II với ID gốc và cấp trong inventory.
local configuredItems
local resolveConfigured
local directory = require(lib.Directory)
local tierTwoBoostIds = {
    ["Patch Coin Boost II"] = "Patch Coin Boost",
    ["Pumpkin Damage Boost II"] = "Pumpkin Damage Boost",
    ["Island Luck Boost II"] = "Island Luck Boost",
}

-- Giữ các dòng Auto Gift theo thứ tự Add Item.
local rules = {}
local recipient = ""
local giftEnabled = false
local giftJob
local giftRevision = 0
-- Quy đổi hậu tố k, m, b và t sang hệ số.
local suffixes = { [""] = 1, k = 1e3, m = 1e6, b = 1e9, t = 1e12 }

-- Đổi Amount hoặc Keep thành số nguyên hợp lệ.
local function parseAmount(text)
    local number, suffix = tostring(text or ""):lower():gsub(",", ""):match("^%s*(%d+%.?%d*)%s*([kmbt]?)%s*$")
    if not number then return nil end
    local amount = tonumber(number) * suffixes[suffix]
    if amount > 2^53 - 1 or amount % 1 ~= 0 then return nil end
    return amount
end

-- Kiểm tra stack có đủ điều kiện gửi qua mail.
local function canGiftItem(class, entry)
    if entry._lk then return false end
    local ok, tradable = pcall(function()
        return items.From(class, table.clone(entry)):IsTradable()
    end)
    return ok and tradable
end

-- Lấy kho hiện tại từ Save của client.
local function giftInventory()
    local data = save.Get()
    return data and data.Inventory or {}, data
end

-- Tính phí gửi thư theo dữ liệu mailbox của game.
local function mailFee(data)
    local multiplier = flags.Get(flags.Keys.DiamondSink_MailboxFee_Mult)
    if type(multiplier) ~= "number" or multiplier <= 0 then multiplier = 1 end
    local base = math.floor(constants.MailboxDiamondCost * multiplier)
    if not data.MailboxResetTime or data.MailboxResetTime < workspace:GetServerTimeNow()
        or (data.Gamepasses and data.Gamepasses.VIP) or player:GetAttribute("Partner") then
        return base
    end
    return math.min(math.floor(base * mailbox.DiamondCostGrowthRate^(data.MailboxSendsSinceReset or 0)),
        math.floor(mailbox.DiamondCostCap * multiplier))
end

-- Đếm Diamonds có thể dùng để kiểm tra phí.
local function countDiamonds(inventory)
    local count = 0
    for _, entry in pairs(inventory.Currency or {}) do
        if entry.id == "Diamonds" then count += entry._am or 1 end
    end
    return count
end

-- Tìm số lượng và stack lớn nhất theo đúng Class và Item ID.
local function findGiftStock(inventory, rule)
    local stock, largestUid, largest = 0, nil, 0
    for uid, entry in pairs(inventory[rule.class] or {}) do
        if entry.id == rule.id and (not rule.tier or (entry.tn or 1) == rule.tier) and canGiftItem(rule.class, entry) then
            local amount = entry._am or 1
            stock += amount
            if amount > largest then largestUid, largest = uid, amount end
        end
    end
    return stock, largestUid, largest
end

-- Gửi đúng Amount trong một thư khi stack và phần Keep đều đủ.
local function sendRule(rule, revision)
    local inventory, data = giftInventory()
    if not data then return end
    local stock, uid, stack = findGiftStock(inventory, rule)
    local quantity = rule.amount
    if not uid or stack < quantity then return end
    local fee = mailFee(data)
    if countDiamonds(inventory) < fee then return end
    local isDiamonds = rule.class == "Currency" and rule.id == "Diamonds"
    local available = stock - rule.keep - (isDiamonds and fee or 0)
    if available < quantity or not giftEnabled or revision ~= giftRevision then return end

    -- Chờ trước khi đọc lại kho nếu server báo gửi lỗi.
    local ok, accepted = pcall(net.Invoke, "EF_Relay", recipient, "", rule.class, uid, quantity)
    if not ok or not accepted then
        task.wait(5)
        return
    end

    -- Đợi kho xác nhận trừ stack trước khi gửi thư kế tiếp.
    repeat
        task.wait(0.25)
        local live, liveData = giftInventory()
        local entry = live[rule.class] and live[rule.class][uid]
        if liveData and (not entry or (entry._am or 1) < stack) then break end
    until not giftEnabled or revision ~= giftRevision
end

-- Duyệt lần lượt các quy tắc gửi quà khi Auto Gift đang bật.
local function autoGift()
    while giftEnabled do
        local revision = giftRevision
        if recipient ~= "" and recipient:lower() ~= player.Name:lower() then
            for _, rule in ipairs(rules) do
                if not giftEnabled or revision ~= giftRevision then break end
                sendRule(rule, revision)
            end
        end
        task.wait(2)
    end
    giftJob = nil
end

-- Xuất chức năng cấu hình Auto Gift cho tab Mail.
features.MailAutoGift = {
    configureCatalog = function(values, resolve)
        assert(type(values) == "table", "lists.mail phải là bảng Class -> danh sách")
        local catalog, resolved = {}, {}
        for class, names in pairs(values) do
            assert(items.Types[class], "Mail Class không hợp lệ: " .. tostring(class))
            local _, labels, byName = resolve(directory, class, names)
            catalog[class], resolved[class] = labels, byName
        end
        giftCatalog, configuredItems, resolveConfigured = catalog, resolved, resolve
    end,
    getFee = mailFee,
    setRecipient = function(value)
        local name = value:match("^%s*(.-)%s*$")
        if recipient ~= name then recipient = name; giftRevision += 1 end
    end,
    -- Liệt kê Class từ bảng giftCatalog.
    getClasses = function()
        local classes = {}
        for class in pairs(giftCatalog) do classes[#classes + 1] = class end
        table.sort(classes)
        return classes
    end,
    -- Lấy riêng các Item ID của Class đã chọn.
    getNames = function(class)
        return table.clone(giftCatalog[class] or {})
    end,
    add = function(class, name, amountText, keepText)
        local ids = giftCatalog[class]
        local selected
        if configuredItems and ids and name then
            local ok, entries = pcall(resolveConfigured, directory, class, {name})
            if not ok then return false, tostring(entries) end
            selected = entries[1]
            name = selected.name
        end
        if not ids or not name or (not selected and not table.find(ids, name)) then
            return false, "Chọn Item Class và Item ID trong cùng nhóm"
        end
        local amount, keep = parseAmount(amountText), parseAmount(keepText)
        if not amount or amount <= 0 or keep == nil then
            return false, "Amount phải lớn hơn 0 và Keep từ 0 trở lên"
        end
        local boostId = not configuredItems and class == "Consumable" and tierTwoBoostIds[name]
        rules[#rules + 1] = {
            class = class,
            name = name,
            id = selected and selected.id or boostId or name,
            tier = selected and selected.tier or (boostId and 2 or nil),
            amount = amount,
            keep = keep,
        }
        giftRevision += 1
        return true
    end,
    -- Xóa quy tắc Auto Gift được thêm gần nhất.
    removeLast = function()
        if #rules > 0 then table.remove(rules); giftRevision += 1 end
    end,
    getList = function() return table.clone(rules) end,
    duy = function(enabled)
        if giftEnabled ~= enabled then giftRevision += 1 end
        giftEnabled = enabled
        if enabled and not giftJob then giftJob = task.defer(autoGift) end
    end,
}

return features

end

-- ==================== WEBHOOK ====================
moduleFactories.webhook=function()
local features = {}
local library = game:GetService("ReplicatedStorage").Library
local http = game:GetService("HttpService")
local player = game:GetService("Players").LocalPlayer
local save = require(library.Client.Save)
local inventoryCmds = require(library.Client.InventoryCmds)
local petItem = require(library.Items.PetItem)
local exist = require(library.Client.GlobalExistCmds)
local rap = require(library.Client.RAPCmds)

-- Khai báo các loại pet có thể chọn để nhận thông báo.
local eventOptions = { "Huge", "Titanic", "Gargantuan" }
local selected = {}
local webhookUrl = ""
local watchJob
local webhookRevision=0
-- Giữ URL ảnh đã tra theo ID asset Roblox.
local thumbnails = {}

-- Phân loại pet theo cờ Huge, Titanic hoặc Gargantuan.
local function petCategory(item)
    if item:IsGargantuan() then return "Gargantuan" end
    if item:IsTitanic() then return "Titanic" end
    if item:IsHuge() then return "Huge" end
end

-- So sánh theo ID và biến thể để việc gộp stack hoặc đổi UID không tạo báo giả.
local function readPets()
    local data = save.Get()
    if not data or type(data.Inventory) ~= "table" then return nil end
    local container = inventoryCmds.Container()
    if not container then return nil end
    local inventory = petItem:All()
    local snapshot = {}
    for _, item in pairs(inventory) do
        local category = petCategory(item)
        if category then
            local id = item:GetId()
            local petType = item:GetType()
            local shiny = item:IsShiny()
            local key = id .. ":" .. petType .. ":" .. tostring(shiny)
            local record = snapshot[key]
            if not record then
                record = { id = id, petType = petType, shiny = shiny, category = category, amount = 0 }
                snapshot[key] = record
            end
            record.amount += item:GetAmount()
        end
    end
    return snapshot, container
end

-- Định dạng số Exist và RAP có dấu phân cách hàng nghìn.
local function formatNumber(value)
    if type(value) ~= "number" then return "Chưa có dữ liệu" end
    local digits = string.format("%.0f", value)
    return (digits:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", ""))
end

-- Đổi ID asset của pet sang URL ảnh dùng trong Discord.
local function thumbnailUrl(icon)
    local id = type(icon) == "string" and icon:match("^rbxassetid://(%d+)$")
    if not id then return nil end
    if thumbnails[id] then return thumbnails[id] end
    local ok, result = pcall(function()
        local source = game:HttpGet("https://thumbnails.roblox.com/v1/assets?assetIds=" .. id
            .. "&size=150x150&format=Png&isCircular=false")
        local row = http:JSONDecode(source).data[1]
        return row and row.state == "Completed" and row.imageUrl or nil
    end)
    if ok and type(result) == "string" and result:match("^https://") then
        thumbnails[id] = result
        return result
    end
end

-- Dựng embed thông báo pet với dữ liệu theo biến thể.
local function buildDropPayload(record)
    local item = petItem(record.id):SetType(record.petType):SetShiny(record.shiny)
    local embed = {
        title = record.category:upper() .. " DROP",
        description = ("**Name Pet: %s**\n**Exist: %s**\n**Rap: %s**\n**Account:**\n||%s||"):format(
            item:GetName(), formatNumber(exist.Get(item)), formatNumber(rap.Get(item)), player.Name),
        color = 16769288,
    }
    local image = thumbnailUrl(item:GetIcon())
    if image then embed.thumbnail = { url = image } end
    return { embeds = { embed }, allowed_mentions = { parse = {} } }
end

-- Gửi payload JSON tới URL Discord và kiểm tra mã HTTP.
local function postWebhook(url, buildPayload, value)
    if not url:match("^https://discord%.com/api/webhooks/%d+/[%w_-]+$") then
        return false, "Hãy nhập URL webhook Discord hợp lệ"
    end
    local send = request or http_request
    if type(send) ~= "function" then return false, "Executor không hỗ trợ HTTP request" end

    local ok, result = pcall(function()
        return send({
            Url = url .. "?wait=true",
            Method = "POST",
            Headers = { ["Content-Type"] = "application/json" },
            Body = http:JSONEncode(buildPayload(value)),
        })
    end)
    -- Không đưa URL/token vào Output khi request lỗi.
    if not ok or type(result) ~= "table" then return false, "Không gửi được tới Discord" end
    local status = tonumber(result.StatusCode)
    if not status or status < 200 or status >= 300 then
        return false, "Discord HTTP " .. tostring(status or "không rõ")
    end
    return true
end

-- Chia sẻ luồng gửi Discord với tab Trading.
features.WebhookDelivery = { post = postWebhook, thumbnail = thumbnailUrl }

-- Gửi thông báo pet tới URL webhook chung.
local function postDrop(record)
    return postWebhook(webhookUrl, buildDropPayload, record)
end

-- Lấy kho đã tải làm mốc rồi chỉ báo lượng pet tăng sau đó.
local function watchDrops()
    local previous, previousContainer,previousRevision
    while true do
        local revision=webhookRevision
        local current,container
        if webhookUrl~="" and next(selected) then current,container=readPets()end
        if current then
            local baseline = revision==previousRevision and container == previousContainer and previous
            previous, previousContainer = current, container
            previousRevision=revision
            if baseline then
                for key, record in pairs(current) do
                    local oldAmount = baseline[key] and baseline[key].amount or 0
                    if record.amount > oldAmount and selected[record.category] then
                        local ok, reason = postDrop(record)
                        if not ok then warn("[Webhook] " .. reason) end
                    end
                end
            end
        else
            previous, previousContainer,previousRevision = nil, nil, nil
        end
        task.wait(1)
    end
end

-- Xuất chức năng cấu hình và bật webhook báo pet.
features.WebhookEnabled = {
    getOptions = function() return table.clone(eventOptions) end,
    setUrl = function(value)
        local url=value:match("^%s*(.-)%s*$")
        if webhookUrl~=url then webhookRevision+=1 end
        webhookUrl=url
    end,
    setSelection = function(values)
        webhookRevision+=1
        selected = {}
        for _, value in ipairs(values or {}) do selected[value] = true end
    end,
    duy = function(enabled)
        if enabled and not watchJob then
            watchJob = task.defer(watchDrops)
        elseif not enabled and watchJob then
            task.cancel(watchJob)
            watchJob = nil
        end
    end,
    test = function()
        task.defer(function()
            if next(selected) == nil then
                warn("[Webhook] Chọn Huge, Titanic hoặc Gargantuan trước khi test")
                return
            end
            local snapshot = readPets()
            if not snapshot then
                warn("[Webhook] Chưa đọc được kho pet")
                return
            end
            -- Kho không có thứ tự cố định. Chọn ID/biến thể đầu tiên theo thứ tự tên.
            local firstKey, firstPet
            for key, record in pairs(snapshot) do
                if selected[record.category] and record.amount > 0 and (not firstKey or key < firstKey) then
                    firstKey, firstPet = key, record
                end
            end
            if not firstPet then
                warn("[Webhook] Kho chưa có pet thuộc các loại đã chọn")
                return
            end
            local ok, reason = postDrop(firstPet)
            if ok then print("[Webhook] Discord đã nhận tin test")
            else warn("[Webhook] " .. reason) end
        end)
    end,
}

-- Webhook Rank dùng URL, mốc và vòng theo dõi riêng.
local rankWebhookUrl = ""
local targetRank
local rankJob
-- Ghi nhớ các cặp URL và mốc rank đã báo trong phiên.
local notifiedRanks = {}

-- Dựng embed báo mốc rank theo mẫu đã chọn.
local function buildRankPayload(rank)
    return {
        embeds = {{
            title = "Rank quest completed",
            description = ("||%s|| **has reached rank %s**\n\nbecause your mom is fat!😂"):format(player.Name, rank),
            color = 65464,
        }},
        allowed_mentions = { parse = {} },
    }
end

-- Theo dõi rank hiện tại để gửi khi đạt mốc.
local function watchRank()
    while true do
        local url, target = rankWebhookUrl, targetRank
        local data = save.Get()
        local currentRank = data and tonumber(data.Rank)
        local delay = 1
        if url ~= "" and target and currentRank and currentRank >= target then
            local key = url .. ":" .. target
            if not notifiedRanks[key] then
                local ok, reason = postWebhook(url, buildRankPayload, currentRank)
                if ok then
                    notifiedRanks[key] = true
                else
                    warn("[Webhook Rank] " .. reason)
                    delay = 10
                end
            end
        end
        task.wait(delay)
    end
end

-- Xuất chức năng cấu hình và bật Webhook Rank.
features.RankWebhookEnabled = {
    setUrl = function(value) rankWebhookUrl = value:match("^%s*(.-)%s*$") end,
    -- Nhận rank mục tiêu là số nguyên dương.
    setTarget = function(value)
        local number = tonumber(value)
        targetRank = number and number >= 1 and number < math.huge and number % 1 == 0 and number or nil
    end,
    duy = function(enabled)
        if enabled and not rankJob then
            rankJob = task.defer(watchRank)
        elseif not enabled and rankJob then
            task.cancel(rankJob)
            rankJob = nil
        end
    end,
    test = function()
        local url, target = rankWebhookUrl, targetRank
        if not target then
            warn("[Webhook Rank] Nhập Target Rank là số nguyên dương để test")
            return
        end
        task.defer(function()
            local ok, reason = postWebhook(url, buildRankPayload, target)
            if ok then print("[Webhook Rank] Discord đã nhận tin test")
            else warn("[Webhook Rank] " .. reason) end
        end)
    end,
}

return features

end

-- ==================== OPTIMIZE ====================
moduleFactories.optimize=function()
local features = {}
local lighting = game:GetService("Lighting")
local soundService = game:GetService("SoundService")
local players = game:GetService("Players")
local localPlayer = players.LocalPlayer
local tweenService = game:GetService("TweenService")
local runService = game:GetService("RunService")
local environment = type(getgenv) == "function" and getgenv() or _G
local previous = environment.DuyDuy209Optimize
if type(previous) == "table" and type(previous.stop) == "function" then pcall(previous.stop) end
local session = type(previous) == "table" and type(previous.session) == "table" and previous.session or {}
session.renderOwners = session.renderOwners or {}
session.sceneRecovery = session.sceneRecovery or {}
if session.renderDisabled == nil then session.renderDisabled = false end
local controller = {active=true, session=session, renderError=false, refreshEvent=false}
local connections = {}
local queue, pending = {}, setmetatable({}, {__mode="k"})
local first, last = 1, 0
local processing = false
local scanStack={}
local rescanRoots=setmetatable({},{__mode="k"})
local metrics={processed=0,failed=0,dropped=0,maxChunkMs=0,skippedFX=0,bindings=0}
controller.metrics=metrics
local visualBindings={}
local visualGeneration=0
local syncItemPopups
local sceneVault
local parkedGeometry={}
local parkedParents={}
local effectGuards={}
local parkScopes=setmetatable({}, {__mode="k"})
local maintenance,maintenancePending={},setmetatable({}, {__mode="k"})
local maintenanceFirst,maintenanceLast=1,0
local startProcessing,restoreGeometry
local restoreProducing=false
metrics.parked,metrics.restored,metrics.restoreFailed=0,0,0
metrics.sceneQueued,metrics.maxStepMs,metrics.yields=0,0,0

-- Port rank/setting.lua 0381261: giữ geometry gốc để Off có thể trả lại.
local states = {
    lootBoxes = false,
    objects = false,
    super = false,
}
local originals = setmetatable({}, { __mode = "k" })
local applied = setmetatable({}, { __mode = "k" })
-- Theo dõi khối thay thế của từng vật thể trong zone.
local objectBoxes = {}
local damageConnection
local boxSize = Vector3.new(1.75, 1.75, 1.75)
local bounceInfo = TweenInfo.new(0.11, Enum.EasingStyle.Quad, Enum.EasingDirection.Out, 0, true)
local invisibleParticles = NumberSequence.new(1)

-- Khai báo các nhóm vật thể được thay bằng khối xám.
local objectFolders = {
    Breakables = true,
    AnimatedBreakables = true,
    Chests = true,
    RandomEvents = true,
}

-- Tìm vật thể gốc thuộc nhóm đối tượng trong zone.
local function getZoneObject(instance)
    local current = instance
    while current and current ~= workspace do
        local parent = current.Parent
        local things = parent and parent.Parent
        if things and things.Name == "__THINGS" and things.Parent == workspace then
            if objectFolders[parent.Name] and (current:IsA("Model") or current:IsA("BasePart")) then
                return current
            end
            return nil
        end
        current = parent
    end
    return nil
end

-- Nhận diện nhân vật của người chơi khác.
local function isOtherCharacter(instance)
    local current = instance
    while current and current.Parent ~= workspace do current = current.Parent end
    if not current or not current:IsA("Model") then return false end
    local player = players:GetPlayerFromCharacter(current)
    return player ~= nil and player ~= localPlayer
end

-- Gắn khối xám hiển thị vào part của vật thể.
local function ensureObjectBox(object)
    local record = objectBoxes[object]
    if record and record.box.Parent then return end
    local anchor = object:IsA("BasePart") and object
        or object.PrimaryPart or object:FindFirstChildWhichIsA("BasePart", true)
    if not anchor then return end
    local box = Instance.new("BoxHandleAdornment")
    box.Name = "OptimizeObjectBox"
    box.Adornee = anchor
    box.Size = boxSize
    box.Color3 = Color3.fromRGB(128, 128, 128)
    objectBoxes[object] = { box = box, nextBounce = 0 }
    box.Parent = anchor
end

-- Dọn khối xám do script tạo cho vật thể.
local function removeObjectBox(object)
    local record = objectBoxes[object]
    if not record then return end
    objectBoxes[object] = nil
    record.box:Destroy()
end

-- Làm khối xám nảy khi vật thể nhận sát thương.
local function connectObjectDamage()
    if damageConnection then return end
    local client = game:GetService("ReplicatedStorage").Library.Client
    local breakables = require(client.BreakableCmds)
    if not controller.active or not states.objects or states.super or damageConnection then return end
    damageConnection = breakables.DamageDealt:Connect(function(data)
        if not controller.active or not states.objects or states.super or not data.model then return end
        local object = getZoneObject(data.model)
        local record = object and objectBoxes[object]
        local now = os.clock()
        if not record or not record.box.Parent or now < record.nextBounce then return end
        record.nextBounce = now + 0.24
        record.box.CFrame = CFrame.identity
        tweenService:Create(record.box, bounceInfo, { CFrame = CFrame.new(0, 0.55, 0) }):Play()
    end)
end

-- Nhận diện tên các thư mục chứa đồ rơi.
local dropFolderNames = {
    coins = true,
    orbs = true,
    lootbags = true,
    lootboxes = true,
    lootbox = true,
}

-- Chỉ ẩn hình khối trong các nhóm render đã xác nhận dưới Workspace.__THINGS.
local superVisualFolders = {
    pets = true,
    shinyrelics = true,
    hoverboards = true,
}

-- Liệt kê nhóm map đặc biệt nằm trực tiếp dưới Workspace.
local mapRoots = {
    ["PSX Hall"] = true,
    ["PSX Portal"] = true,
    GREYBOX_WIP = true,
}

-- Liệt kê nhóm map nằm trong Workspace.__THINGS.
local mapThings = {
    Ornaments = true,
    __FAKE_GROUND = true,
    __FAKE_INSTANCE_GROUND = true,
    __FAKE_INSTANCE_BREAK_ZONES = true,
}

-- Nhận diện hình khối map có thể ẩn trong Super Optimize.
local function isMapGeometry(instance)
    if not (instance:IsA("BasePart") or instance:IsA("Decal") or instance:IsA("Texture")) then
        return false
    end
    local current = instance
    while current and current ~= workspace do
        local name = current.Name
        local lowerName = string.lower(name)
        if lowerName:find("chest", 1, true) or lowerName:find("breakable", 1, true) then
            return false
        end
        local parent = current.Parent
        if parent == workspace then
            return mapRoots[name] == true or name:match("^Map%d*$") ~= nil
                or name:match("^Border%d+$") ~= nil or name:match("^ALWAYS_RENDERING_%d+$") ~= nil
                or name:match("^Zone %d+$") ~= nil
        end
        if parent and parent.Parent == workspace and parent.Name == "__THINGS" then
            return mapThings[name] == true
        end
        current = parent
    end
    return false
end

-- Nhận diện thư mục hiển thị theo đúng cây object của game.
local function getVisualFolderName(instance)
    local parent = instance.Parent
    if not parent or parent.Parent ~= workspace then return nil end
    if not (instance:IsA("Folder") or instance:IsA("Model")) then return nil end
    local name = string.lower(instance.Name)
    if parent.Name == "__THINGS" and (dropFolderNames[name] or superVisualFolders[name]) then
        return name
    end
    if parent.Name == "__DEBRIS" and name == "currency" then return name end
    return nil
end

-- Nhận diện thư mục túi quà và hộp quà.
local function isLootBoxFolder(name)
    name = string.lower(name)
    return name == "lootbags" or name == "lootboxes" or name == "lootbox"
end

-- Kiểm tra toggle hiện tại có yêu cầu ẩn nhóm đó không.
local function isFolderDisabled(name)
    if states.super then return true end
    if states.lootBoxes and isLootBoxFolder(name) then return true end
    return states.objects and (name == "coins" or name == "orbs" or name == "currency")
end

-- Chọn thuộc tính hiển thị cần đổi theo loại instance.
-- Same shared property tables as rank; avoid allocating a table per scanned part.
local hiddenPart={{"LocalTransparencyModifier",1}}
-- Avoid rebuilding streamed mesh materials while 3D rendering is already off.
local hiddenSuperPart={{"LocalTransparencyModifier",1},{"CastShadow",false}}
local hiddenTexture={{"Transparency",1}}
local hiddenSound={{"Volume",0}}
local hiddenSky={{"CelestialBodiesShown",false},{"StarCount",0}}
local hiddenAtmosphere={{"Density",0},{"Haze",0},{"Glare",0}}
local hiddenParticles={{"Enabled",false},{"Transparency",invisibleParticles}}
local hiddenPortalParticles={{"Rate",0},{"Transparency",invisibleParticles}}
local hiddenEffect={{"Enabled",false}}
local function getHiddenProperties(instance)
    if instance:IsA("BasePart") then
        return states.super and hiddenSuperPart or hiddenPart
    elseif instance:IsA("Decal") or instance:IsA("Texture") then
        return hiddenTexture
    elseif instance:IsA("Sound") and states.super then
        return hiddenSound
    elseif instance:IsA("Sky") then
        return hiddenSky
    elseif instance:IsA("Atmosphere") then
        return hiddenAtmosphere
    elseif instance:IsA("ParticleEmitter") then
        -- Portal dùng Enabled làm trạng thái sẵn sàng: chỉ ngăn phát hạt.
        local teleports=instance.Parent and instance.Parent.Parent
        if states.super and instance.Name=="sparkles" and teleports and teleports.Name=="Teleports" then
            return hiddenPortalParticles
        end
        return hiddenParticles
    elseif instance:IsA("Trail")
        or instance:IsA("Beam") or instance:IsA("BillboardGui")
        or instance:IsA("SurfaceGui") or instance:IsA("Highlight")
        or instance:IsA("Smoke") or instance:IsA("Fire")
        or instance:IsA("Sparkles") or instance:IsA("PostEffect")
        or instance:IsA("Clouds") or instance:IsA("PointLight")
        or instance:IsA("SpotLight") or instance:IsA("SurfaceLight") then
        return hiddenEffect
    end
    return nil
end

-- Lưu từng thuộc tính theo trạng thái mong muốn để các toggle không khôi phục đè nhau.
local function readProperty(instance, property)
    local ok, value = pcall(function() return instance[property] end)
    if not ok and type(gethiddenproperty) == "function" then ok, value = pcall(gethiddenproperty, instance, property) end
    return ok and value ~= nil, value
end

local function writeProperty(instance, property, value)
    local ok = pcall(function() instance[property] = value end)
    if not ok and type(sethiddenproperty) == "function" then ok = pcall(sethiddenproperty, instance, property, value) end
    return ok
end

local function applyProperties(instance, desired)
    local saved = originals[instance]
    local written = applied[instance] or {}
    if saved then
        for property, value in pairs(saved) do
            if desired[property] == nil then
                local ok, current = readProperty(instance, property)
                -- Không ghi đè thay đổi mới của game hoặc Optimize Event.
                if ok and current == written[property] then writeProperty(instance, property, value) end
                saved[property] = nil
                written[property] = nil
            end
        end
    end
    for property, value in pairs(desired) do
        local ok, current = readProperty(instance, property)
        if ok then
            saved = saved or {}
            originals[instance] = saved
            if saved[property] == nil then saved[property] = current end
            if current == value or writeProperty(instance, property, value) then written[property] = value end
        end
    end
    if saved and next(saved) then applied[instance] = written
    else originals[instance], applied[instance] = nil, nil end
end

local function setLocalHidden(instance, hidden)
    local desired = {}
    if hidden then
        for _, entry in ipairs(getHiddenProperties(instance) or {}) do desired[entry[1]] = entry[2] end
    end
    if instance:IsA("Terrain") and states.super then
        desired.WaterWaveSize, desired.WaterWaveSpeed = 0, 0
        desired.WaterReflectance, desired.WaterTransparency, desired.Decoration = 0, 1, false
    end
    applyProperties(instance, desired)
end

-- [EVENT-RANK-SCENE] Rank scenery rules, with active instance dependencies retained.
local requiredZoneBranches={INTERACT=true,PERSISTENT=true,SPAWNS=true,PARTS=true,PARTS_LOD=true}
local requiredSceneryChildren={Ground=true,GROUND=true,TradingPlazaPortal=true}
local protectedGeometryNames={
    "zone","spawn","tele","bound","trigger","portal","egg","gate","break",
    "chest","dotted","marker","landing","center","prompt","interact","merchant",
    "machine","orb","sign","ground","floor","wall","collision","limit","pad",
    "station","collect","elf","safety","weather",
}
local function isMapZone(instance)
    local root=instance and instance.Parent
    return root~=nil and root.Parent==workspace and root.Name:match("^Map%d*$")~=nil
end
local function canParkGeometry(instance)
    if not states.super or not instance:IsDescendantOf(workspace) then return false end
    if not(instance:IsA("BasePart") or instance:IsA("Folder") or instance:IsA("Model"))then return false end
    local parent=instance.Parent
    if not parent then return false end
    -- Protect live breakable identity and descendants before every scenery classifier.
    -- Model names can change; BreakableUID is refreshed by the game on each spawn.
    local live=instance
    while live and live~=workspace do
        if live:GetAttribute("BreakableUID")~=nil then return false end
        local owner=live.Parent
        if owner and owner.Name=="__THINGS" and owner.Parent==workspace
            and objectFolders[live.Name] then return false end
        live=owner
    end
    if parkScopes[instance]then return false end
    -- A large decorative root stays in place. Only its small static pieces move.
    local ancestor=parent
    while ancestor and ancestor~=workspace do
        if parkScopes[ancestor]then
            if instance:IsA("Folder") or instance:IsA("Model")then return true end
            return instance:IsA("BasePart") and instance.Anchored
                and not(parent:IsA("Model") and parent.PrimaryPart==instance)
        end
        ancestor=ancestor.Parent
    end
    -- Exact rank exterior roots; never move __THINGS, Instances, actors or loot folders.
    if parent==workspace and (instance:IsA("Folder") or instance:IsA("Model")) then
        local name=instance.Name
        return name=="ALWAYS_RENDERING" or name:match("^ALWAYS_RENDERING_%d+$")~=nil
            or name:match("^Border%d+$")~=nil or name:match("^FlyBorder%d+$")~=nil
            or name=="PSX Hall" or name=="PSX Portal"
    end
    if isMapZone(parent) then return not requiredZoneBranches[instance.Name] end
    if (parent.Name=="PARTS" or parent.Name=="PARTS_LOD") and isMapZone(parent.Parent) then
        return not requiredSceneryChildren[instance.Name]
    end
    -- ChristmasRng World/MachineCmds look up live markers under instance.model.
    -- Only rank's anchored, non-colliding decorative leaf rule is allowed there.
    if not instance:IsA("BasePart") or not instance.Anchored or instance.CanCollide
        or #instance:GetChildren()>0 then return false end
    local underMap=false
    local node=instance
    while node and node~=workspace do
        if node.Name:match("^Map%d*$") then underMap=true end
        local lower=string.lower(node.Name)
        for _,word in ipairs(protectedGeometryNames)do
            if lower:find(word,1,true)then return false end
        end
        local model=node.Parent
        if model and model:IsA("Model") and model.PrimaryPart==node then return false end
        node=model
    end
    return underMap
end
local function clearParentRecord(parent)
    local record=parkedParents[parent]
    if not record then return end
    parkedParents[parent]=nil
    record.closed=true
    for _,connection in ipairs(record.connections)do pcall(function()connection:Disconnect()end)end
end
local function forgetParked(instance)
    local parent=parkedGeometry[instance]
    if not parent then return end
    parkedGeometry[instance]=nil
    metrics.parked-=1
    local record=parkedParents[parent]
    if record then
        record.children[instance]=nil
        if not next(record.children)then clearParentRecord(parent)end
    end
end
local function finishSceneCleanup()
    if not next(parkedGeometry)then
        if sceneVault then pcall(function()sceneVault:Destroy()end);sceneVault=nil end
        table.clear(parkScopes)
        session.sceneRecovery[controller]=nil
    else session.sceneRecovery[controller]=restoreGeometry end
end
local function enqueueMaintenance(kind,instance,parent)
    if maintenancePending[instance]==kind then return end
    if maintenanceFirst>1024 then
        local compact={}
        for index=maintenanceFirst,maintenanceLast do compact[#compact+1]=maintenance[index]end
        maintenance=compact;maintenanceFirst=1;maintenanceLast=#compact
    end
    maintenanceLast+=1
    maintenance[maintenanceLast]={kind=kind,instance=instance,parent=parent}
    maintenancePending[instance]=kind
    metrics.sceneQueued+=1
    if startProcessing then startProcessing()end
end
local function queueSceneItems(kind,children,parent)
    task.defer(function()
        local count=0
        for child in pairs(children)do
            if kind=="restore" and controller.active and states.super then break end
            enqueueMaintenance(kind,child,parent or parkedGeometry[child])
            count+=1
            if count%16==0 then runService.Heartbeat:Wait()end
        end
        if kind=="restore"then restoreProducing=false end
        finishSceneCleanup()
    end)
end
local function processMaintenance(entry)
    local instance,parent=entry.instance,entry.parent
    if not parent or parkedGeometry[instance]~=parent then return end
    if entry.kind=="restore"then
        if controller.active and states.super then return end
        if instance.Parent==sceneVault then
            if parent==workspace or parent:IsDescendantOf(workspace)then instance.Parent=parent
            else instance:Destroy()end
        end
        assert(instance.Parent~=sceneVault,"Scene restore rejected")
        metrics.restored+=1
    else
        if parent==workspace or parent:IsDescendantOf(workspace)then
            local record=parkedParents[parent];if record then record.unloading=false end
            return
        end
        if instance.Parent==sceneVault then instance:Destroy()end
        assert(instance.Parent~=sceneVault,"Scene cleanup rejected")
    end
    forgetParked(instance)
    finishSceneCleanup()
end
local function isSmallSceneBranch(root)
    -- Bound the number of descendants affected by ONE synchronous Parent write.
    -- A single engine call cannot be interrupted by a time budget.
    local stack={root}
    local count=0
    while #stack>0 do
        local node=table.remove(stack)
        count+=1
        if count>16 then return false end
        local children=node:GetChildren()
        if #children+#stack+count>16 then return false end
        for _,child in ipairs(children)do stack[#stack+1]=child end
    end
    return true
end
local function parkGeometry(instance)
    if not canParkGeometry(instance)then return false end
    if not isSmallSceneBranch(instance)then
        if instance:IsA("Model") or instance:IsA("Folder")then parkScopes[instance]=true end
        return false
    end
    if not sceneVault then
        sceneVault=Instance.new("Folder")
        sceneVault.Name="DuyDuyEventSceneVault"
        sceneVault.Parent=game:GetService("ReplicatedStorage")
    end
    local parent=instance.Parent
    local record=parkedParents[parent]
    if not record then
        record={children={},connections={}}
        parkedParents[parent]=record
        local function unload(force)
            if record.closed or record.unloading then return end
            if not force and(parent:IsDescendantOf(workspace) or parent==workspace)then return end
            record.unloading=true
            queueSceneItems("unload",record.children,parent)
        end
        record.connections[1]=parent.AncestryChanged:Connect(function()task.defer(unload)end)
        record.connections[2]=parent.Destroying:Connect(function()
            unload(true)
        end)
    end
    -- Mark before reparent: DescendantRemoving must not restore this object's properties.
    parkedGeometry[instance]=parent
    record.children[instance]=true
    local ok=pcall(function()instance.Parent=sceneVault end)
    if ok and instance.Parent==sceneVault then metrics.parked+=1;return true end
    parkedGeometry[instance]=nil;record.children[instance]=nil
    if not next(record.children)then clearParentRecord(parent)end
    metrics.failed+=1
    return false
end
restoreGeometry=function()
    finishSceneCleanup()
    if restoreProducing or not next(parkedGeometry)then return end
    restoreProducing=true
    queueSceneItems("restore",parkedGeometry)
end
for _,recover in pairs(session.sceneRecovery)do pcall(recover)end
local function removeEffectGuard(instance)
    local guard=effectGuards[instance]
    if not guard then return end
    effectGuards[instance]=nil
    for _,connection in ipairs(guard)do pcall(function()connection:Disconnect()end)end
end
local function guardReactivatedEffect(instance)
    if effectGuards[instance]then return end
    if not (instance:IsA("ParticleEmitter") or instance:IsA("Trail") or instance:IsA("Beam")
        or instance:IsA("Light") or instance:IsA("PostEffect"))then return end
    local desired=getHiddenProperties(instance)
    if not desired or desired[1][1]~="Enabled"then return end
    local guard={}
    effectGuards[instance]=guard
    guard[1]=instance:GetPropertyChangedSignal("Enabled"):Connect(function()
        if controller.active and states.super and instance.Enabled then pcall(setLocalHidden,instance,true)end
    end)
    guard[2]=instance.Destroying:Connect(function()removeEffectGuard(instance)end)
end
local function clearEffectGuards()
    for instance in pairs(effectGuards)do removeEffectGuard(instance)end
end
-- [EVENT-RANK-SCENE] END

-- Nhận diện các instance thuộc nhóm hiệu ứng hiển thị.
local function isWorldEffect(instance)
    return instance:IsA("BillboardGui") or instance:IsA("SurfaceGui")
        or instance:IsA("ParticleEmitter") or instance:IsA("Trail")
        or instance:IsA("Beam") or instance:IsA("Highlight")
        or instance:IsA("Smoke") or instance:IsA("Fire")
        or instance:IsA("Sparkles") or instance:IsA("PostEffect")
        or instance:IsA("Clouds") or instance:IsA("PointLight")
        or instance:IsA("SpotLight") or instance:IsA("SurfaceLight")
        or instance:IsA("Atmosphere")
end

-- Kiểm tra instance có nằm trong nhóm đang bị ẩn không.
local function hasDisabledFolderAncestor(instance)
    local current = instance
    while current and current ~= workspace do
        local name = getVisualFolderName(current)
        if name and isFolderDisabled(name) then
            return true
        end
        current = current.Parent
    end
    return false
end

-- Xác định instance có cần ẩn theo cấu hình hiện tại không.
local function shouldHide(instance)
    if states.super then
        -- Giữ ScreenGui và UI có nút tương tác; không sửa dữ liệu/collision/Transparency của part.
        if instance:IsA("BillboardGui") or instance:IsA("SurfaceGui") then
            return not instance:FindFirstChildWhichIsA("GuiButton", true)
        end
        return instance:IsDescendantOf(workspace) or instance:IsDescendantOf(lighting)
    end
    if states.objects then
        if getZoneObject(instance) then return true end
        if isWorldEffect(instance) then
            local current = instance
            while current and current.Parent ~= workspace do
                local parent = current.Parent
                if parent and parent.Name == "__DEBRIS" and parent.Parent == workspace then
                    if current.Name:match("^ParticleHost_") or current.Name == "RewardBillboard" then return true end
                    break
                end
                current = parent
            end
        end
    end
    if states.super and isMapGeometry(instance) then return true end
    if instance:IsA("BasePart") and instance.CanCollide then return false end
    return hasDisabledFolderAncestor(instance)
        or ((states.lootBoxes or states.super) and isWorldEffect(instance))
end

-- Dùng chung quyền tắt cảnh 3D giữa Super và Stats Event.
local function requestRendering(owner, off)
    if not controller.active then
        local current = environment.DuyDuy209Optimize
        if current and current ~= controller then return current.requestRendering(owner, off) end
        return false
    end
    session.renderOwners[owner] = off and true or nil
    local disabled = next(session.renderOwners) ~= nil
    if session.renderDisabled == disabled then return true end
    local ok, problem = pcall(function() runService:Set3dRenderingEnabled(not disabled) end)
    if ok then session.renderDisabled = disabled
    elseif controller.renderError ~= tostring(problem) then
        controller.renderError = tostring(problem)
        warn("[Super Optimize] Tắt cảnh 3D không khả dụng, dùng bộ lọc hiển thị: " .. controller.renderError)
    end
    return ok
end
controller.requestRendering = requestRendering

local function applyGlobalSettings()
    local values = {}
    if states.super or states.lootBoxes then values.FogStart, values.FogEnd = 0, 1000000 end
    if states.super then
        values.GlobalShadows, values.ShadowSoftness = false, 0
        values.EnvironmentDiffuseScale, values.EnvironmentSpecularScale = 0, 0
    end
    applyProperties(lighting, values)
    applyProperties(soundService,states.super and {
        AmbientReverb=Enum.ReverbType.NoReverb,DopplerScale=0,AcousticSimulationEnabled=false,
    } or {})
    local ok, rendering = pcall(function() return settings().Rendering end)
    if ok then
        applyProperties(rendering, states.super and {
            QualityLevel=Enum.QualityLevel.Level01,
            MeshPartDetailLevel=Enum.MeshPartDetailLevel.Level01,
        } or {})
    end
    local got, userSettings = pcall(function() return UserSettings():GetService("UserGameSettings") end)
    if got then
        applyProperties(userSettings, states.super and {
            SavedQualityLevel=Enum.SavedQualitySetting.QualityLevel1,
            ReducedMotion=true,VignetteEnabled=false,
        } or {})
    end
end

local function anyVisual()
    return states.super or states.objects or states.lootBoxes
end

local function enqueue(instance, walk)
    if walk then
        scanStack[#scanStack+1]={items={instance},index=1,root=instance}
        return
    end
    local existing = pending[instance]
    if existing then existing.walk = existing.walk or walk; return end
    -- Bound sparse array indices during continuous arrivals, not only when idle.
    if first>1024 then
        local compact={}
        for index=first,last do compact[#compact+1]=queue[index]end
        queue=compact;first=1;last=#compact
    end
    if last-first+1>=2048 then
        metrics.dropped+=1
        -- Streaming bursts are coalesced into a bounded root rescan, never a scan per event.
        local root=instance
        while root.Parent and root.Parent~=workspace and root.Parent~=lighting do root=root.Parent end
        local count=0;for _ in pairs(rescanRoots)do count+=1 end
        if count<16 or rescanRoots[root]then rescanRoots[root]=true end
        return
    end
    last += 1
    local item = {instance=instance, walk=walk}
    pending[instance], queue[last] = item, item
    metrics.queuePeak=math.max(metrics.queuePeak or 0,last-first+1)
end
local function nextScan()
    while #scanStack>0 do
        local frame=scanStack[#scanStack]
        if frame.root and not frame.root.Parent and frame.root~=workspace and frame.root~=lighting then
            scanStack[#scanStack]=nil
            continue -- Release snapshots of maps destroyed before their scan finishes.
        end
        local item=frame.items[frame.index]
        if item then frame.index+=1;return item end
        scanStack[#scanStack]=nil
    end
    return nil
end

local function processOne(instance)
    -- Lighting có bộ thuộc tính toàn cục riêng, không phục hồi trong lượt quét cảnh.
    if instance == lighting then return false end
    if sceneVault and instance:IsDescendantOf(sceneVault)then return false end
    if not instance:IsDescendantOf(workspace)and not instance:IsDescendantOf(lighting)then
        if originals[instance]then applyProperties(instance,{})end
        return false
    end
    if states.super then
        if parkGeometry(instance)then return true end
        guardReactivatedEffect(instance)
    end
    if states.objects and not states.super and instance:IsA("BasePart") then
        local object = getZoneObject(instance)
        if object then ensureObjectBox(object) end
    end
    setLocalHidden(instance, shouldHide(instance))
    return false
end

local function refreshEventVisuals()
    local shared = controller.shared
    local feature = shared and shared.EventOptimize
    if feature and type(feature.refresh) == "function" then feature.refresh() end
end

startProcessing=function()
    if processing then return end
    processing = true
    task.defer(function()
        -- Start on the next Heartbeat too: a restarted worker must not add a
        -- second scene mutation to the frame that just finished its predecessor.
        metrics.yields+=1
        runService.Heartbeat:Wait()
        local lastError
        while maintenanceFirst<=maintenanceLast or (controller.active and (first <= last or #scanStack>0 or next(rescanRoots))) do
            local began=os.clock()
            local deadline = began+0.0005
            for step=1,12 do
                if os.clock()>=deadline then break end
                if maintenanceFirst<=maintenanceLast then
                    local entry=maintenance[maintenanceFirst]
                    maintenance[maintenanceFirst]=nil;maintenanceFirst+=1
                    if maintenancePending[entry.instance]==entry.kind then maintenancePending[entry.instance]=nil end
                    metrics.sceneQueued-=1
                    local stepAt=os.clock()
                    local success,problem=pcall(processMaintenance,entry)
                    metrics.maxStepMs=math.max(metrics.maxStepMs,(os.clock()-stepAt)*1000)
                    if not success then
                        metrics.failed+=1;metrics.restoreFailed+=1;metrics.lastError=tostring(problem)
                        session.sceneRecovery[controller]=restoreGeometry
                    end
                    break -- At most one scene mutation per Heartbeat, including restore/unload.
                end
                if not controller.active then break end
                if first>last and #scanStack==0 then
                    local root=next(rescanRoots)
                    if root then rescanRoots[root]=nil;scanStack[1]={items={root},index=1,root=root};metrics.rescans=(metrics.rescans or 0)+1 end
                end
                local object,walk
                if first<=last and (step%4==1 or #scanStack==0) then
                    local entry=queue[first];queue[first]=nil;first+=1
                    object=entry.instance;pending[object]=nil
                else object=nextScan();walk=object~=nil end
                if not object then break end
                local stepAt=os.clock()
                local ok, problem=pcall(function()
                    if object.Parent then return processOne(object)
                    elseif originals[object] then applyProperties(object,{}) end
                    return false
                end)
                metrics.processed+=1
                -- A property failure on one node must not skip its entire subtree.
                if walk and (not sceneVault or object.Parent~=sceneVault) then
                    local got,children=pcall(function()return object:GetChildren()end)
                    if got and #children>0 then scanStack[#scanStack+1]={items=children,index=1,root=object} end
                    if not got then metrics.failed+=1 end
                end
                if not ok then metrics.failed+=1 end
                if not ok and tostring(problem)~=lastError then
                    lastError=tostring(problem)
                    if metrics.failed<=5 then warn("[Optimize] Skipped object: " .. lastError) end
                end
                local elapsed=(os.clock()-stepAt)*1000
                if elapsed>metrics.maxStepMs then
                    metrics.maxStepMs=elapsed
                    metrics.slowestClass=object.ClassName;metrics.slowestName=object.Name
                end
                if ok and problem==true then break end
            end
            metrics.maxChunkMs=math.max(metrics.maxChunkMs,(os.clock()-began)*1000)
            if maintenanceFirst<=maintenanceLast or (controller.active and (first<=last or #scanStack>0 or next(rescanRoots)))then
                metrics.yields+=1
                runService.Heartbeat:Wait()
            end
        end
        table.clear(maintenance);table.clear(maintenancePending)
        maintenanceFirst,maintenanceLast=1,0
        table.clear(queue);table.clear(pending);table.clear(scanStack);table.clear(rescanRoots)
        first,last,processing=1,0,false
        if controller.active and controller.refreshEvent and not states.super then
            controller.refreshEvent = false
            refreshEventVisuals()
        end
    end)
end

local function disconnectWatches()
    for _, connection in ipairs(connections) do pcall(function()connection:Disconnect()end) end
    table.clear(connections)
end

local function watchRoots()
    if #connections>0 or not anyVisual() then return end
    for _, root in ipairs({workspace, lighting}) do
        connections[#connections+1]=root.DescendantAdded:Connect(function(instance)
            if not controller.active or not anyVisual() then return end
            local ok,relevant=pcall(function()return originals[instance] or getHiddenProperties(instance)end)
            if not ok then metrics.failed+=1;return end
            if not relevant then return end
            -- DescendantAdded đã báo riêng từng node; không duyệt lại cả cây con.
            enqueue(instance,false)
            startProcessing()
        end)
    end
    connections[#connections+1]=workspace.DescendantRemoving:Connect(function(instance)
        if objectBoxes[instance] then pcall(removeObjectBox,instance) end
        if parkedGeometry[instance] or (sceneVault and instance:IsDescendantOf(sceneVault))then return end
        removeEffectGuard(instance)
        if originals[instance] then
            -- Map unload can remove thousands of nodes in one frame. Restore in the
            -- same paced worker instead of doing all property writes inside the signal.
            enqueue(instance,false);startProcessing()
        end
    end)
end

-- Chỉ quét khi đổi trạng thái; xử lý theo lô, không quét lại toàn map mỗi frame.
local function refreshVisuals()
    table.clear(scanStack);table.clear(rescanRoots)
    if anyVisual() then
        watchRoots()
        for _,root in ipairs({workspace,lighting}) do enqueue(root,true) end
    else
        disconnectWatches()
        for instance in pairs(originals) do enqueue(instance,false) end
    end
    applyGlobalSettings()
    startProcessing()
end

-- [EVENT-NATIVE-FX] Port the rank binding lifecycle, preserving native hit events.
local function restoreNativeVisuals()
    visualGeneration+=1
    for i=#visualBindings,1,-1 do
        local binding=visualBindings[i]
        pcall(function()
            if binding.environment[binding.name]==binding.replacement then
                binding.environment[binding.name]=binding.original
            end
        end)
        visualBindings[i]=nil
    end
    metrics.bindings=0
end
local function startNativeVisuals()
    restoreNativeVisuals()
    local generation=visualGeneration
    task.defer(function()
        local ok,problem=pcall(function()
            local lib:any=assert(game:GetService("ReplicatedStorage"):WaitForChild("Library",10))
            local function use(module:any):any return require(module) end
            local frontend=use(lib.Client.BreakableFrontend)
            local env=getfenv(frontend.Get)
            if not controller.active or not states.super or visualGeneration~=generation then return end
            local function bind(name,make)
                local success=pcall(function()
                    local original=env[name]
                    if type(original)~="function" then return end
                    local replacement=make(original)
                    if not replacement then return end
                    env[name]=replacement
                    if env[name]==replacement then
                        visualBindings[#visualBindings+1]={environment=env,name=name,
                            original=original,replacement=replacement}
                        metrics.bindings+=1
                    end
                end)
                if not success then metrics.failed+=1 end
            end
            bind("AutoTapEffect",function(original)
                return function(...)
                    if controller.active and states.super then metrics.skippedFX+=1;return end
                    return original(...)
                end
            end)
            bind("playHitAnimation",function(original)
                if not debug or type(debug.getupvalues)~="function" then return end
                local event
                for _,value in pairs(debug.getupvalues(original)) do
                    if type(value)=="table" then
                        local got,yes=pcall(function()
                            return type(value.FireAsync)=="function" and type(value.Connect)=="function"
                        end)
                        if got and yes then
                            if event then return end
                            event=value
                        end
                    end
                end
                if not event then return end
                return function(record,...)
                    if not controller.active or not states.super then return original(record,...) end
                    metrics.skippedFX+=1
                    event:FireAsync(record)
                    return nil
                end
            end)
        end)
        if not ok then metrics.failed+=1;metrics.nativeError=tostring(problem) end
    end)
end

-- Đồng bộ tùy chọn Item Popups theo Super Optimize.
syncItemPopups = function()
    if session.popupBusy then return end
    if not states.super and session.itemPopupOriginal == nil then return end
    session.popupBusy = true
    task.defer(function()
        local ok, err = pcall(function()
            local library = game:GetService("ReplicatedStorage").Library
            local settings = require(library.Client.SettingsCmds)
            local save = require(library.Client.Save)
            local network = require(library.Client.Network)
            local key = "ItemNotifications"
            local options = require(library.Shared.Variables).SettingsInfo[key].options
            local off = assert(table.find(options, "Off"), "Không tìm thấy tùy chọn Off")
            local current = settings.GetValue(key)
            assert(options[current], "Chưa đọc được Item Popups")

            -- Remote của menu chỉ chuyển sang lựa chọn kế tiếp trong vòng.
            local attempts = 0
            local lastTarget
            while true do
                local owner=environment.DuyDuy209Optimize
                local on=owner and owner.active and owner.states.super
                if on and session.itemPopupOriginal == nil then session.itemPopupOriginal = current end
                local target = on and off or session.itemPopupOriginal
                if not target or current == target then
                    if not on then session.itemPopupOriginal = nil end
                    return
                end
                if target ~= lastTarget then
                    lastTarget = target
                    attempts = 0
                end
                assert(attempts < #options, "Không chuyển được Item Popups tới lựa chọn yêu cầu")
                attempts += 1
                local success, reason, newValue = network.Invoke("Toggle Setting", key)
                assert(success and options[newValue], reason or "Game từ chối đổi Item Popups")
                current = newValue
                local data = save.Get()
                if data and data.Settings then data.Settings[key] = current end
                if current ~= target then task.wait(0.2) end
            end
        end)
        session.popupBusy = false
        if not ok then warn("[Super Optimize] Item Popups: " .. tostring(err)) end
    end)
end

-- Áp dụng thay đổi trạng thái của một toggle Optimize.
local function updateState(key, enabled)
    if not controller.active then return end
    enabled = enabled == true
    if states[key] == enabled then
        if key=="super" and not enabled then restoreGeometry()end
        return
    end
    states[key] = enabled
    if key == "objects" or key == "super" then
        if states.objects and not states.super then
            task.defer(connectObjectDamage)
        else
            if damageConnection then damageConnection:Disconnect(); damageConnection = nil end
            for object in pairs(objectBoxes) do pcall(removeObjectBox,object) end
        end
    end
    if key == "super" then
        controller.refreshEvent = not enabled
        requestRendering("super", enabled)
        syncItemPopups()
        if enabled then startNativeVisuals()
        else
            clearEffectGuards()
            restoreNativeVisuals()
            restoreGeometry()
        end
    end
    refreshVisuals()
end
local function safeUpdateState(key,on)
    local ok,problem=pcall(updateState,key,on)
    if not ok then
        metrics.failed+=1
        metrics.lastError=tostring(problem)
        warn("[Optimize] Skipped failed operation: "..metrics.lastError)
    end
end

-- Xuất toggle ẩn loot box và hiệu ứng liên quan.
features.OptimizeDisableLootBoxes = {
    duy = function(enabled)
        safeUpdateState("lootBoxes", enabled)
    end,
}

-- Xuất toggle thay vật thể trong zone bằng khối xám.
features.OptimizeDisableObjects = {
    duy = function(enabled)
        safeUpdateState("objects", enabled)
    end,
}

-- Xuất toggle tối ưu hiển thị tổng hợp.
features.OptimizeSuper = {
    requestRendering = requestRendering,
    duy = function(enabled, shared)
        if shared then controller.shared = shared end
        safeUpdateState("super", enabled)
    end,
}

-- Lưu giới hạn FPS của client trước khi bật toggle.
local fpsTarget = 30
local previousFpsCap
local fpsEnabled = false
local setFpsCap = setfpscap or set_fps_cap
local getFpsCap = getfpscap or get_fps_cap

-- Áp dụng giới hạn FPS qua API của executor.
local function applyFpsCap(value)
    if type(setFpsCap) ~= "function" then
        warn("[FPS Limit] Executor không hỗ trợ giới hạn FPS")
        return false
    end
    local ok, err = pcall(setFpsCap, value)
    if not ok then warn("[FPS Limit] " .. tostring(err)) end
    return ok
end

features.OptimizeFpsLimit = {
    setTarget = function(value)
        if not controller.active then return false end
        local fps = tonumber(value)
        if not fps or fps < 1 or fps > 2000 or fps % 1 ~= 0 then
            warn("[FPS Limit] Nhập số nguyên từ 1 đến 2000")
            return false
        end
        fpsTarget = fps
        if fpsEnabled then applyFpsCap(fpsTarget) end
        return true
    end,
    duy = function(enabled)
        if not controller.active or enabled == fpsEnabled then return end
        if enabled then
            local saved = 0
            if type(getFpsCap) == "function" then
                local ok, value = pcall(getFpsCap)
                if ok and type(value) == "number" then saved = value end
            end
            if applyFpsCap(fpsTarget) then
                previousFpsCap = saved
                fpsEnabled = true
            end
        elseif applyFpsCap(previousFpsCap) then
            previousFpsCap = nil
            fpsEnabled = false
        end
    end,
}

controller.states=states
controller.stop=function()
    if not controller.active then restoreGeometry();return end
    states.super,states.objects,states.lootBoxes=false,false,false
    restoreNativeVisuals()
    disconnectWatches()
    clearEffectGuards()
    restoreGeometry()
    if damageConnection then damageConnection:Disconnect();damageConnection=nil end
    for object in pairs(objectBoxes) do pcall(removeObjectBox,object) end
    for instance in pairs(originals) do pcall(applyProperties,instance,{}) end
    refreshEventVisuals()
    table.clear(queue);table.clear(pending);table.clear(scanStack);table.clear(rescanRoots)
    first,last=1,0
    requestRendering("super",false)
    syncItemPopups()
    features.OptimizeFpsLimit.duy(false)
    controller.active=false
end
environment.DuyDuy209Optimize=controller

return features

end

-- ==================== CẤU HÌNH / VÒNG ĐỜI ====================
-- ANTI-AFK: luôn bật, không có control/launcher flag để tắt.
local antiAfkStop
local function startAntiAfk()
 local env=getgenv()
 if type(env.DuyDuy209AntiAfk)=="function" then env.DuyDuy209AntiAfk() end
 local input=game:GetService("UserInputService")
 local player=game:GetService("Players").LocalPlayer
 local active=true
 local connections={}
 local pulse,release
 local methods={}
 local status={attempts=0,confirmed=0,lastInputAt=os.clock(),lastEngineIdle=0,key="KeypadPlus"}
 env.DuyDuy209AntiAfkStatus=status
 local function add(name,prepare)
  methods[#methods+1]={name=name,prepare=prepare}
 end
 -- Ưu tiên input bên trong client, kể cả mobile/cửa sổ nền.
 local ok,virtual=pcall(function()return input:CreateVirtualInput()end)
 if ok and virtual then
  add("VirtualInput",function()
   if input:GetFocusedTextBox() then return end
   return function(down)virtual:SendKey(down,Enum.KeyCode.KeypadPlus,false)end
  end)
 end
 local managerOk,manager=pcall(function()return game:GetService("VirtualInputManager")end)
 if managerOk and manager then
  add("VirtualInputManager",function()
   if input:GetFocusedTextBox() then return end
   return function(down)manager:SendKeyEvent(down,Enum.KeyCode.KeypadPlus,false,game)end
  end)
 end
 local userOk,user=pcall(function()return game:GetService("VirtualUser")end)
 if userOk and user then
  add("VirtualUser",function()
   local camera=workspace.CurrentCamera
   if not camera then return end
   user:CaptureController()
   return function(down)
    if down then user:Button2Down(Vector2.new(0,0),camera.CFrame)
    else user:Button2Up(Vector2.new(0,0),camera.CFrame) end
   end
  end)
 end
 if type(keypress)=="function" and type(keyrelease)=="function" then
  add("Native",function()
   if input:GetFocusedTextBox() or (type(isrbxactive)=="function" and not isrbxactive()) then return end
   return function(down)if down then keypress(0x6B) else keyrelease(0x6B) end end -- VK_ADD
  end)
 end
 local function observed(event)
  -- Cùng nhóm input mà EngineIdleRule của game chấp nhận; không tính di chuột.
  local kind=event.UserInputType
  if kind==Enum.UserInputType.Keyboard or kind==Enum.UserInputType.Touch
   or kind==Enum.UserInputType.MouseButton1 or kind==Enum.UserInputType.MouseButton2
   or kind==Enum.UserInputType.MouseButton3 then
   status.lastInputAt=os.clock()
   status.confirmed+=1
  end
 end
 connections[#connections+1]=input.InputBegan:Connect(observed)
 local nextInput=os.clock()+30
 local function cleanup()
  active=false
  for _,connection in ipairs(connections)do connection:Disconnect()end
  table.clear(connections)
  if pulse then pcall(task.cancel,pulse);pulse=nil end
  if release then pcall(release,false);release=nil end
  status.stopped=true
  if env.DuyDuy209AntiAfk==cleanup then env.DuyDuy209AntiAfk=nil end
 end
 antiAfkStop=cleanup;env.DuyDuy209AntiAfk=cleanup
 connections[#connections+1]=player.Idled:Connect(function(seconds)
  status.lastEngineIdle=seconds
  nextInput=0 -- Cần thử lại dù API lần trước không ném lỗi.
 end)
 local preferred=1
 local warned=false
 connections[#connections+1]=game:GetService("RunService").Heartbeat:Connect(function()
  if not active or pulse or os.clock()<nextInput then return end
  nextInput=os.clock()+30
  pulse=task.defer(function()
   if release then
    local released=pcall(release,false)
    if not released then nextInput=os.clock()+10;pulse=nil;return end
    release=nil
   end
   local confirmed=false
   for offset=0,#methods-1 do
    if not active then break end
    local index=(preferred+offset-1)%#methods+1
    local method=methods[index]
    local ready,send=pcall(method.prepare)
    if ready and send then
     local before=status.confirmed
     status.attempts+=1;status.method=method.name
     release=send
     local down=pcall(send,true)
     if down then task.wait(0.08)end
     local up=pcall(send,false)
     if up or not down then release=nil end
     if down and up then
      task.wait(0.25)
      if status.confirmed>before then
       preferred=index;confirmed=true;warned=false;break
      end
     end
     if down and not up then break end -- Không chồng phương thức khi chưa nhả được phím.
    end
   end
   status.inputConfirmed=confirmed
   if not confirmed then
    nextInput=os.clock()+10
    if not warned then
     warned=true
     warn("[Duy Duy / Anti-AFK] Chưa xác nhận input được Roblox ghi nhận; executor có thể không hỗ trợ. Sẽ thử lại.")
    end
   end
   pulse=nil
  end)
 end)
end
-- [PEPPERMINT-PRIORITY] Weather priority stays in background settings.
moduleFactories.peppermint=function()
 local enabled=false
 local useHoverboard=true
 local director
 local feature={default=true}
 function feature.SetDirector(value)
  assert(type(value)=="table" and type(value.SetEnabled)=="function","Zone director unavailable")
  director=value
  director.useHoverboard=useHoverboard
  director.SetEnabled(enabled)
 end
 function feature.IsPriority()
  return enabled and director~=nil and director.IsPriority()
 end
 function feature.duy(on)
  enabled=on==true
  if director then director.SetEnabled(enabled)end
 end
 local board={default=true}
 function board.duy(on)
  useHoverboard=on==true
  if director then
   director.useHoverboard=useHoverboard
   if director.SetHoverboard then director.SetHoverboard(useHoverboard)end
  end
 end
 return {AutoPeppermintSpeed=feature,AutoHoverboard=board}
end
local api={}
api.Defaults={FarmAutoTap=false,FarmInfinityPetSpeed=true,FarmFastFarm=false,
 FarmAutoCollectOrb=true,OptimizeDisableLootBoxes=true,OptimizeDisableObjects=true,
 OptimizeSuper=true,AutoOpenGifts=true,AutoClaimFreeGift=true,AutoEquipEnchant=true,
 WebhookEnabled=true,MailAutoClaim=true,AutoPeppermintSpeed=true,AutoHoverboard=true}
local loaded,all={},{}
local hidden=setmetatable({},{__mode="k"})
local uiConnections={}
local uiAddedConnection
local protectedGui
local function restoreGameUI()
 if uiAddedConnection then uiAddedConnection:Disconnect();uiAddedConnection=nil end
 for _,record in pairs(uiConnections) do
  record.enabled:Disconnect();record.destroying:Disconnect()
 end
 table.clear(uiConnections)
 for gui,enabled in pairs(hidden) do
  pcall(function()if gui.Parent and gui.Enabled==false then gui.Enabled=enabled end end)
 end
 table.clear(hidden)
end
local function suppressGameUI(on)
 restoreGameUI()
 if not on then return end
 local pg=game:GetService("Players").LocalPlayer:WaitForChild("PlayerGui")
 local function hide(gui)
  if gui==protectedGui or not gui:IsA("ScreenGui") or hidden[gui]~=nil then return end
  -- Machine/popup Enabled is also native control state, not just decoration.
  local name=gui.Name:lower()
  if gui.Name=="_MACHINES"or gui.Name=="InventorySelect"or gui.Name=="NightSledSummary"or gui.Name=="Message"
   or name:find("notification",1,true)or name:find("notice",1,true)or name:find("alert",1,true)then return end
  hidden[gui]=gui.Enabled
  gui.Enabled=false
  local record={}
  uiConnections[gui]=record
  record.enabled=gui:GetPropertyChangedSignal("Enabled"):Connect(function()
   if gui.Enabled then gui.Enabled=false end
  end)
  record.destroying=gui.Destroying:Connect(function()
   record.enabled:Disconnect();record.destroying:Disconnect()
   uiConnections[gui]=nil;hidden[gui]=nil
  end)
 end
 local function safeHide(gui)
  local ok,problem=pcall(hide,gui)
  if not ok then
   local controller=getgenv().DuyDuy209Optimize
   if controller and controller.metrics then
    controller.metrics.failed+=1
    controller.metrics.lastError=tostring(problem)
   end
  end
 end
 for _,gui in ipairs(pg:GetChildren()) do safeHide(gui) end
 uiAddedConnection=pg.ChildAdded:Connect(safeHide)
end
function api.Stop()
 if antiAfkStop then antiAfkStop();antiAfkStop=nil end
 restoreGameUI()
 for flag in pairs(api.Defaults) do
  if all[flag] then pcall(all[flag].duy,false,all) end
 end
 local opt=getgenv().DuyDuy209Optimize
 if loaded.optimize and opt and opt.stop then pcall(opt.stop) end
end
function api.Configure(config,gui)
 config=config or {}
 protectedGui=gui
 for _,name in ipairs({"farm","automatic","mail","webhook","optimize","peppermint"}) do
  loaded[name]=moduleFactories[name]()
  for flag,feature in pairs(loaded[name]) do all[flag]=feature end
 end
 -- Event farming is handled by Auto Break Chest. Retire background tap/fast-farm flags.
 for _,flag in ipairs({"FarmAutoTap","FarmFastFarm"}) do
  all[flag].duy=function() end
 end
 local wanted=config.enchants or {"Explosive","Strong Pets","Strong Pets","Criticals","Criticals"}
 all.AutoEquipEnchant.clear()
 for _,name in ipairs(wanted) do assert(all.AutoEquipEnchant.add(name),"Unknown enchant: "..tostring(name)) end
 local gifts=config.gifts or "all"
 if gifts=="all" then
  gifts={}
  for _,name in ipairs(all.AutoOpenGifts.getOptions()) do if name~="" then table.insert(gifts,name) end end
 end
 all.AutoOpenGifts.setSelection(gifts)
 local webhook=config.petWebhook or {}
 all.WebhookEnabled.setUrl(webhook.url or "")
 all.WebhookEnabled.setSelection(webhook.events or {"Huge","Titanic","Gargantuan"})
 local super=all.OptimizeSuper
 local original=super.duy
 super.duy=function(on,shared)
  original(on,shared)
  local ok,problem=pcall(suppressGameUI,on)
  if not ok then warn("[Optimize] Skipped GUI operation: "..tostring(problem)) end
 end
 if config.mode=="normal" then
  for id,feature in pairs(all) do
   if type(id)=="string" and id:match("^Optimize") and type(feature)=="table" and type(feature.duy)=="function" then
    local disable=feature.duy
    feature.duy=function(_,shared)return disable(false,shared)end
   end
  end
 end
 startAntiAfk()
 return all
end
return api
