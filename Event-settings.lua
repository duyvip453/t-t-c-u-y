-- Christmas RNG: normal chỉ tắt Optimize; các setting khác vẫn được áp dụng.
-- Bản GitHub cần đủ UI.lua / event.lua / setting.lua mới cùng phiên bản.
getgenv().DuyDuyConfig = {
    mode = "normal", -- normal / kaitun
    -- Normal: Teleport/Walk. Kaitun: luôn tele tọa độ tới vị trí native, không walk/ván.
    controls = { MovementMode = "Teleport", MiniGamePercent = 100 }, -- 0 = mức1, 100 = mức cao nhất đã mở
    -- Đổi thứ tự tùy ý; không có offer trong danh sách thì chọn ngẫu nhiên.
    workshopPriority = {"Icey Dice", "Lucky Dice", "Lucky Dice III", "Mega Lucky Dice II", "Mega Lucky Dice", "Lucky Dice II"},
    -- Nút tùy chọn, chỉ bấm một lần sau bước chọn server. Để trống nếu tự bấm UI.
    actions = {
        -- { press = "UseLuckyDice" },
        -- { press = "UseLuckyDiceII" },
        -- { press = "UseLuckyDiceIII" },
        -- { press = "UseMegaLuckyDice" },
        -- { press = "UseMegaLuckyDiceII" },
        -- { press = "UseIceyDice" },
        -- { press = "UseGigaDice" },
        -- { press = "PetMerchant" }, -- chuyển pet hợp lệ thành coin, giữ equip + đồng hạng damage cao nhất
    },

    toggles = {
        AutoMove = true, -- tắt để ngừng toàn bộ di chuyển của script và tự đi
        ReduceEffects = true, -- tắt popup coin, confetti và particle/aura; dùng được cả normal
        HopLowOnce = true, -- trước khi vào event/bật worker; đúng một lần, không đổi vì người mới vào
        AutoHoverboard = true, -- đoạn dài dùng ván, gần đích đi bộ
        AutoRoll = false,      -- tăng tốc thủ công; Auto + Hide của game vẫn chạy khi false
        TopRoll = true,        -- boost speed bật AutoRoll tạm, hết boost trả trạng thái trước đó; false không đổi AutoRoll
        AutoUseDice = true,
        AutoDiceTable = true,
        AutoUsePotion = true,
        AutoCraftPotion = true,
        AutoElfWorkshop = false, -- potion -> dice table -> Workshop hết key; thứ tự ở workshopPriority
        AutoDecorateTree = false, -- đủ cả5 nguyên liệu: decorate/claim, renew khi buff luck hết (~15p)
        AutoPlayMiniGame = false, -- Mini Game -> một vòng toàn bộ việc đã bật -> Mini Game; chest tối đa1, không có thì bỏ qua
        AutoSledUpgrade = false, -- đi máy Sled Upgrades ở hub giữa các lượt; nhường Santa/lượt đang chạy
        AutoEvilSanta = false, -- chờ Santa mở, native entry rồi đi bộ/tap/gửi pet; cần AutoMove

        AutoUpgrade = false, -- tới máy, mua nâng cấp đủ tiền rồi đóng bảng và phục hồi roll
        AutoOpenZone = false,
        AutoBreakChest = false, -- đi bộ tới chest, ghé loot station một lần mỗi chuyến; chỉ zone đã mở
        AutoBuyDice = false, -- giữ Auto Dice Buy gốc bật; không tới merchant/mua từng món
        -- Station loot tự ghé khi AutoBreakChest có chest; không có chuyến station riêng.
        AutoElfToday = false,

        FarmAutoTap = false,
        FarmFastFarm = false,
        FarmInfinityPetSpeed = false,
        FarmAutoCollectOrb = false,
        AutoOpenGifts = false,
        AutoClaimFreeGift = false,
        AutoEquipEnchant = false,
        MailAutoClaim = false,
        WebhookEnabled = false,
        OptimizeSuper = false,
        OptimizeDisableObjects = false,
        OptimizeDisableLootBoxes = false,
    },

    -- Chỉ dùng thêm khi buff sắp hết; keep là số lượng giữ lại.
    -- Icey Dice chỉ dùng khi lượt Mini Game đang thực sự hoạt động.
    useDice = {
        { id = "Lucky Dice", keep = 10 },
        { id = "Lucky Dice II", keep = 10 },
        { id = "Lucky Dice III", keep = 0 },
        { id = "Icey Dice", keep = 0 },
        -- { id = "Mega Lucky Dice", keep = 0 },
        -- { id = "Mega Lucky Dice II", keep = 0 },
        -- { id = "Giga Dice", keep = 0 }, -- update mới; tự dùng khi không còn lượt buff Mega/Giga
    },

    -- amount hoặc amout đều nhận; "max" hoặc 0 = ghép tối đa sau khi trừ keep.
    -- keep của một dice cũng bảo vệ dice đó khi làm nguyên liệu cho công thức khác.
    diceTable = {
        { id = "Lucky Dice II", amount = "max", keep = 10 },
        { id = "Lucky Dice III", amount = "max", keep = 0 },
        { id = "Icey Dice", amount = "max", keep = 0 },
        -- { id = "Mega Lucky Dice", amount = 1, keep = 0 },
        -- { id = "Mega Lucky Dice II", amount = 1, keep = 0 },
        -- { id = "Giga Dice", amount = "max", keep = 0 }, -- chỉ bật nếu muốn dùng nguyên liệu ghép loại mới
    },

    -- Mỗi loại 1 hành động: craft max hoặc claim; đang chế thì bỏ qua, không chờ timer.
    -- Máy chạy một vòng hữu hạn, kiểm tra lại sau 60 giây; không chờ zone boost.
    craftPotion = {
        "RNG Roll Potion I", "RNG Roll Potion II", "RNG Roll Potion III",
        "RNG Coins Potion I", "RNG Coins Potion II", "RNG Coins Potion III",
        "RNG Rarity Potion I", "RNG Rarity Potion II", "RNG Rarity Potion III",
        "RNG Shiny Potion I", "RNG Shiny Potion II", "RNG Shiny Potion III",
    },

    -- I/II luôn được duy trì nếu có, kể cả khi buff cấp cao hơn đang chạy.
    -- Potion I/II/III độc lập zone và tác vụ, vẫn giữ keep và chờ buff cùng tier sắp hết.
    usePotion = {
        { id = "RNG Roll Potion I", keep = 0 },
        { id = "RNG Roll Potion II", keep = 0 },
        { id = "RNG Roll Potion III", keep = 0 },
        { id = "RNG Coins Potion I", keep = 0 },
        { id = "RNG Coins Potion II", keep = 0 },
        { id = "RNG Coins Potion III", keep = 0 },
        { id = "RNG Rarity Potion I", keep = 0 },
        { id = "RNG Rarity Potion II", keep = 0 },
        { id = "RNG Rarity Potion III", keep = 0 },
        { id = "RNG Shiny Potion I", keep = 0 },
        { id = "RNG Shiny Potion II", keep = 0 },
        { id = "RNG Shiny Potion III", keep = 0 },
    },
}

loadstring(game:HttpGet(
    "https://raw.githubusercontent.com/duyvip453/t-t-c-u-y/refs/heads/main/UI.lua?t=" .. os.time()
))()

-- Khi giao diện ở server đích đã ready, cũng có thể gọi DuyDuyUI:Press("UseIceyDice").
-- Dùng actions ở trên nếu muốn bấm qua launcher, để không gọi UI giữa lúc đang tele.
