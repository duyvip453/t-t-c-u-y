-- duyvip453/t-t-c-u-y: local UI1.lua -> GitHub UI.lua.
-- Launcher: getgenv().DuyDuyConfig = {mode="normal",toggles={MailAutoClaim=true}}
-- Điều khiển nền qua flag registry; nút sự kiện mới khai báo tại UI-15.
-- Mỗi lần chạy chỉ áp launcher hiện tại và mặc định; không đọc/ghi config cũ.
-- MỤC LỤC (Ctrl+F theo mã):
-- UI-00 Khởi chạy | UI-01 Registry | UI-02 Dịch vụ | UI-03 Tải event
-- UI-04 Runtime/cleanup | UI-05 Mẫu native | UI-06 Hàm style
-- UI-07 Khung/resize | UI-08 Logo | UI-09 Cuộn chung | UI-10 Thông tin
-- UI-11 Inventory | UI-12 Bố cục chức năng | UI-13 Hàm tạo nút
-- UI-14 Áp config lúc mở | UI-15 KHAI BÁO NÚT | UI-16 Khởi tạo có cleanup
-- UI-STATS-INFO1/INFO2/PETS: render ba vùng; UI-STATS-WORKER: cập nhật/dọn.
-- Tìm lỗi: cấu hình -> UI-14; sai bố cục -> UI-06..UI-12;
-- bấm không chạy -> UI-13 rồi feature cùng flag trong event 1.lua.
-- ============================================================================
-- [UI-00] KHỞI CHẠY / NHẬN CẤU HÌNH NGOÀI
local state = ...
-- Launcher: mode = "normal" hoặc "kaitun".
local DEFAULT_MODE = "kaitun"
local scriptStartedAt = os.clock()
local env = getgenv()
local launchConfig = env.DuyDuyConfig
env.DuyDuyConfig = nil
if type(launchConfig)~="table" then launchConfig = {} end
local playMode=tostring(launchConfig.mode or DEFAULT_MODE):lower()
assert(playMode=="normal" or playMode=="kaitun","mode must be normal or kaitun")
launchConfig.mode=playMode
-- [UI-RETIRED] Chỉ nhận diện tên cũ để launcher không lỗi; không đăng ký hay chạy chúng.
local retiredControls = {
    AutoBoostZones=true,AutoPeppermintSpeed=true,EventAutoBoostZones=true,
    EventAutoCollectStationLoot=true,AutoCollectStationLoot=true,
    AutoFarm=true,
    AutoRank=true,
    AutoRebirth=true,
    RankMastery99=true,
    CloseUI=true,
    EventStoreRainbowUseChestBreaker=true,
    EventStoreFastFarm=true,
    EventStoreAutoRegister=true,
    EventStoreAutoLevel=true,
    EventStoreAutoDecor=true,
    EventStoreAutoStock=true,
    EventStoreAutoGift=true,
    EventStoreAutoMerchant=true,
    EventStoreAutoCombine=true,
    EventStoreAutoBoost=true,
    EventStoreOptimize=true,
    EventStoreAutoRainbowChest=true,
    EventStoreAutoGumball=true,
    EventStoreAutoLockBoxes=true,
    EventStoreVipOnly=true,
    EventStoreLockedBoxes=true,
}
for _,alias in ipairs({"farm.fast","register.upgrade","house.upgrade","decor.place","decor.buy","box.combine","box.autoLock","box.locked","booth.sell","booth.vipOnly","chest.rainbow","gumball.auto","gift.open","boost.use","optimize.event"}) do retiredControls[alias]=true end
local RAW_BASE = "https://raw.githubusercontent.com/duyvip453/t-t-c-u-y/main/"
local moduleReload = "?reload="..tostring(os.time())

-- 1. REGISTRY: ui_controls.lua đóng gói nguyên nguồn, không tải registry ngoài.
-- [UI-01] BEGIN REGISTRY — dùng chung cho UI và API bên ngoài
local createRegistry = (function()
-- Registry chung cho bố cục UI và điều khiển từ launcher/script bên ngoài.
return function(window)
    local api = { ready = false }
    local records, order, aliases = {}, {}, {}
    local function copy(value)
        if type(value) ~= "table" then return value end
        local result = {}
        for key, entry in pairs(value) do result[key] = copy(entry) end
        return result
    end
    local function record(id)
        id = aliases[id] or id
        return assert(records[id], "Không có control: " .. tostring(id))
    end
    -- Native game UI previews can register controls without creating a Rayfield tab.
    function api:Register(id, kind, control, callback, metadata)
        assert(type(id) == "string" and not records[id] and not aliases[id], "Trùng/sai flag control: " .. tostring(id))
        assert(kind == "toggle" or kind == "input" or kind == "dropdown" or kind == "button", "Loại control chưa hỗ trợ")
        metadata = metadata or {}
        records[id] = {kind=kind, control=control, callback=callback,
            name=metadata.name or id, tab=metadata.tab or "external"}
        order[#order+1] = id
        return control
    end
    -- Alias chỉ đổi tên gọi, vẫn dùng đúng control/callback hiện có.
    function api:Alias(alias, id)
        assert(type(alias)=="string" and not records[alias] and not aliases[alias], "Trùng alias: "..tostring(alias))
        id = aliases[id] or id
        record(id)
        aliases[alias] = id
    end
    function api:Resolve(id)
        return aliases[id] or id
    end
    function api:Unregister(id)
        if aliases[id] then aliases[id]=nil; return end
        for alias,target in pairs(aliases) do if target==id then aliases[alias]=nil end end
        if not records[id] then return end
        records[id] = nil
        local index = table.find(order, id)
        if index then table.remove(order, index) end
    end
    function api:Get(id)
        return copy(record(id).control.value)
    end
    function api:Set(id, value)
        local entry = record(id)
        assert(entry.kind ~= "button", "Dùng Press để bấm nút: " .. id)
        if entry.kind == "toggle" then assert(type(value) == "boolean", id .. " cần true/false") end
        if entry.kind == "input" then
            assert(type(value) == "string" or type(value) == "number", id .. " cần chuỗi/số")
        end
        if entry.kind == "dropdown" then
            local requested = type(value) == "table" and value or { value }
            for _, name in ipairs(requested) do
                assert(table.find(entry.control.options, name), id .. " không có lựa chọn: " .. tostring(name))
            end
        end
        -- Cập nhật hình thức im lặng rồi gọi cùng callback, chờ xong trước lệnh tiếp.
        entry.control:Set(copy(value), true)
        local actual = entry.control.value
        if entry.kind == "dropdown" then
            actual = entry.control.multiSelect and actual or actual[1]
        end
        if entry.callback then entry.callback(copy(actual)) end
        return self:Get(id)
    end
    function api:Press(id)
        local entry = record(id)
        assert(entry.kind == "button", "Control không phải nút: " .. id)
        if entry.callback then return entry.callback() end
    end
    function api:List()
        local result = {}
        for _, id in ipairs(order) do
            local entry = records[id]
            result[#result + 1] = { id = id, name = entry.name, type = entry.kind, tab = entry.tab }
        end
        return result
    end
    function api:Snapshot()
        local result = {}
        for _, id in ipairs(order) do
            if records[id].kind ~= "button" then result[id] = self:Get(id) end
        end
        return result
    end
    function api:Apply(values, phase)
        local normalized = {}
        for id,value in pairs(values or {}) do normalized[self:Resolve(id)] = value end
        values = normalized
        -- Báo lỗi flag sai thay vì âm thầm bỏ qua.
        for id in pairs(values) do
            assert(record(id).kind ~= "button", "Đặt nút trong actions: " .. id)
        end
        -- Class được tạo trước Item; cấu hình chạy trước toggle.
        for _, toggles in ipairs({ false, true }) do
            for _, id in ipairs(order) do
                local entry = records[id]
                if (entry.kind == "toggle") == toggles and values[id] ~= nil
                    and (not phase or (phase == "toggles") == toggles) then
                    self:Set(id, values[id])
                end
            end
        end
    end
    function api:Run(actions)
        for _, action in ipairs(actions or {}) do
            assert(type(action) == "table", "Mỗi action cần là bảng {set=..., value=...} hoặc {press=...}")
            if action.set then self:Set(action.set, action.value)
            elseif action.press then self:Press(action.press)
            else error("Action thiếu set hoặc press") end
        end
    end
    function api:WrapTab(tab, tabName)
        -- Dùng chung một luồng dọc trên Tab để giữ đúng thứ tự Create... .
        -- Group của Rayfield thiếu CreateInput; tách control sang nhiều parent
        -- khiến section đứng sai chỗ. Group qua registry là nhóm logic, không
        -- tạo thêm parent/column và không tự gom toggle lên đầu.
        local function wrap(container)
            return setmetatable({}, { __index = function(_, method)
                if method == "CreateGroup" then
                    return function(_, _props) return wrap(container) end
                end
                local kinds = { CreateToggle = "toggle", CreateInput = "input", CreateDropdown = "dropdown", CreateButton = "button" }
                local kind = kinds[method]
                if kind then
                    return function(_, props)
                        local options = {}
                        for key, value in pairs(props) do options[key] = value end
                        local id = props.flag or (tabName .. "/" .. props.name)
                        assert(not records[id], "Trùng flag control: " .. id)
                        local control = container[method](container, options)
                        api:Register(id, kind, control, props.callback, {name=props.name, tab=tabName})
                        return control
                    end
                end
                if type(container[method]) == "function" then
                    return function(_, ...) return container[method](container, ...) end
                end
                return container[method]
            end })
        end
        return wrap(tab)
    end
    return api
end

end)()

-- 2. CONFIG / MODULE / LIFECYCLE — phần ổn định, ít cần sửa.
-- [UI-01] END REGISTRY
-- ============================================================================
-- [UI-02] SERVICES — không đọc/ghi cấu hình trên ổ đĩa.
local http = game:GetService("HttpService")
local players = game:GetService("Players")
local player = players.LocalPlayer
-- Queued code can run before Roblox has replicated Library after a teleport.
do
    local deadline=os.clock()+90
    local ready=false
    repeat
        player=players.LocalPlayer
        local library=game:GetService("ReplicatedStorage"):FindFirstChild("Library")
        local client=library and library:FindFirstChild("Client")
        if game:IsLoaded()and player and client and client:FindFirstChild("Save")
            and client:FindFirstChild("InstancingCmds")and library:FindFirstChild("Directory")
            and library:FindFirstChild("Items")and library:FindFirstChild("Types")and library:FindFirstChild("Util")then
            local ok,data=pcall(function()return require(client.Save).Get()end)
            ready=ok and data~=nil
        end
        if not ready then task.wait(.25)end
    until ready or os.clock()>=deadline
    assert(ready,"Game data did not become ready within 90 seconds; run the loader again")
end
-- [UI-03] LOAD MODULES — chỉ tải/biên dịch file, không kiểm marker/phiên bản.
-- Tải đủ hai module trước khi dừng phiên cũ hoặc khởi tạo chức năng mới.
local resolvedModuleBase
local function currentModuleBase()
    if resolvedModuleBase then return resolvedModuleBase end
    local fetch=request or http_request or (http and http.request)
    if type(fetch)~="function"then return RAW_BASE end
    local response=fetch({
        Url="https://api.github.com/repos/duyvip453/t-t-c-u-y/commits/main",
        Method="GET",Headers={["Cache-Control"]="no-cache",["Accept"]="application/vnd.github+json"},
    })
    assert(type(response)=="table"and response.StatusCode==200,"Cannot resolve latest event revision; retry later")
    local data=http:JSONDecode(response.Body)
    assert(type(data.sha)=="string"and #data.sha==40 and data.sha:match("^%x+$"),"Invalid event revision")
    resolvedModuleBase="https://raw.githubusercontent.com/duyvip453/t-t-c-u-y/"..data.sha.."/"
    return resolvedModuleBase
end
local function loadModule(name,providedSource)
    local source=providedSource
    if source==nil then
        local ok,value=pcall(function()
            return game:HttpGet(currentModuleBase()..name..moduleReload,false)
        end)
        if not ok then error("Cannot download "..name.."; previous session was left running",0) end
        source=value
    end
    if type(source)~="string" then error(name.." did not return source text",0) end
    source=source:gsub("^"..string.char(239,187,191),""):gsub("^%s+","")
    if source=="" or source:match("^404") or source:match("^<") then
        error("Cannot load "..name..": empty file or HTTP error page",0)
    end
    local chunk,problem=loadstring(source,"@duyvip453/"..name)
    if not chunk then error(name..": "..tostring(problem),0) end
    return chunk
end
local featureChunk=loadModule("event.lua",state and state.eventSource)
local settingChunk=loadModule("setting.lua",state and state.settingSource)
local previous=env.DuyDuyController
if previous and previous.Stop then previous.Stop() end
-- [EVENT-BOOT-PLACEMENT] Runs before entering RNG, creating features, or starting workers.
local function initialPlacement()
    local on=true
    for _,key in ipairs({"controls","toggles","flags"})do
        local wanted=launchConfig[key]
        if type(wanted)=="table"then
            if wanted.HopLowOnce~=nil then on=wanted.HopLowOnce end
            if wanted.EventHopLowOnce~=nil then on=wanted.EventHopLowOnce end
        end
    end
    if on==false then return false end
    local tele=game:GetService("TeleportService")
    local ok,saved=pcall(tele.GetTeleportSetting,tele,"DuyDuyEventInitialPlacement")
    if env.DuyDuyEventHopComplete or ok and saved==true or env.DuyDuyEventStartupHop==game.JobId then return false end
    env.DuyDuyEventStartupHop=game.JobId
    pcall(tele.SetTeleportSetting,tele,"DuyDuyEventInitialPlacement",true)
    local queue=queue_on_teleport or queue_on_tp
    if type(queue)~="function"then env.DuyDuyEventBootStatus="No teleport queue; staying in this server";return false end
    local http=game:GetService("HttpService");local players=game:GetService("Players")
    local target,cursor
    local fetched,problem=pcall(function()
        for _=1,3 do
            local url=("https://games.roblox.com/v1/games/%d/servers/Public?sortOrder=Asc&limit=100&excludeFullGames=true"):format(game.PlaceId)
            if cursor then url..="&cursor="..http:UrlEncode(cursor)end
            local data=http:JSONDecode(game:HttpGet(url))
            for _,server in ipairs(data.data or{})do
                if type(server.id)=="string"and type(server.playing)=="number"and type(server.maxPlayers)=="number"
                    and server.id~=game.JobId and server.playing>0 and server.playing<server.maxPlayers
                    and(not target or server.playing<target.playing)then target=server end
            end
            cursor=data.nextPageCursor;if target or not cursor then break end
        end
    end)
    if not fetched then env.DuyDuyEventBootStatus="Server list unavailable: "..tostring(problem);return false end
    if not target or #players:GetPlayers()<=target.playing+1 then
        env.DuyDuyEventBootStatus="Already in a low-population server";return false
    end
    local config=http:JSONEncode(launchConfig)
    local ticket=game.JobId..":"..tostring(os.clock())
    pcall(tele.SetTeleportSetting,tele,"DuyDuyEventPlacementTicket",ticket)
    local source=("if game.PlaceId==%d and os.time()-%d<120 and game:GetService('TeleportService'):GetTeleportSetting('DuyDuyEventPlacementTicket')==%q then game:GetService('TeleportService'):SetTeleportSetting('DuyDuyEventPlacementTicket',false);getgenv().DuyDuyEventHopComplete=true;getgenv().DuyDuyConfig=game:GetService('HttpService'):JSONDecode(%q);loadstring(game:HttpGet(%q))()end")
        :format(game.PlaceId,os.time(),ticket,config,RAW_BASE.."UI.lua?entry="..os.time())
    local queued,reason=pcall(queue,source)
    if not queued then env.DuyDuyEventBootStatus="Could not queue launcher: "..tostring(reason);return false end
    local boot={active=true,startup="Joining a low-population server before starting Event"}
    local failureConnection
    local function stopBoot()
        boot.active=false
        if failureConnection then failureConnection:Disconnect();failureConnection=nil end
    end
    boot.Stop=stopBoot
    if state and state.onCleanup then state.onCleanup(stopBoot)end
    local origin=game.JobId
    local function resumeHere()
        if not boot.active or game.JobId~=origin then return end
        stopBoot();env.DuyDuyConfig=launchConfig
        pcall(tele.SetTeleportSetting,tele,"DuyDuyEventPlacementTicket",false)
        env.DuyDuyEventBootStatus="Teleport failed; starting in the current server"
        local loaded,result=pcall(function()return assert(loadstring(game:HttpGet(RAW_BASE.."UI.lua?resume="..os.time())))(state)end)
        if not loaded then warn("[Duy Duy] Restart after teleport failure: "..tostring(result))end
    end
    failureConnection=tele.TeleportInitFailed:Connect(function(player)
        if player==players.LocalPlayer then task.defer(resumeHere)end
    end)
    local sent,err=pcall(tele.TeleportToPlaceInstance,tele,game.PlaceId,target.id,players.LocalPlayer)
    if not sent then
        stopBoot();pcall(tele.SetTeleportSetting,tele,"DuyDuyEventPlacementTicket",false)
        env.DuyDuyEventBootStatus=tostring(err);return false
    end
    task.delay(35,resumeHere)
    env.DuyDuyController=boot
    return boot
end
local placement=initialPlacement()
if placement then return placement end
-- [EVENT-BOOT-PLACEMENT-END]

local eventContext=state and state.eventContext or {}
if type(eventContext)~="table" then eventContext={} end
if eventContext.startedAt==nil then eventContext.startedAt=scriptStartedAt end
eventContext.mode=playMode
local features=featureChunk(eventContext)
assert(type(features)=="table" and type(features.Stop)=="function" and type(features.Statistics)=="table",
    "event.lua must return features, Stop and Statistics")
-- [UI-04] RUNTIME — thay bản cũ, API và dọn UI/worker khi đóng
-- Bỏ qua control của bản rank đã tách riêng và các nút đã nghỉ.
local registry = createRegistry(nil)
local connections, registered = {}, {}
local statsJob
local gui = Instance.new("ScreenGui")
gui.Name = "DuyDuyAdminCommand"
gui.ResetOnSpawn = false
gui.IgnoreGuiInset = true
gui.ScreenInsets = Enum.ScreenInsets.None
gui.DisplayOrder = 1500
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
local controller = {gui=gui,registry=registry,stopped=false}
controller.zoneDirector=features.ZoneDirector
controller.features=features
local settings


-- [UI-BACKGROUND] Khởi tạo setting và đăng ký nền; không chứa nút hay xử lý quest.
local function configureBackground(registerBackground)
    settings=settingChunk()
    assert(type(settings)=="table" and type(settings.Configure)=="function"
     and type(settings.Stop)=="function" and type(settings.Defaults)=="table",
     "setting.lua must return Configure, Stop and Defaults")
    local background=settings.Configure(launchConfig,gui)
    if features.SetPriorityReader and background.AutoPeppermintSpeed then
        if background.AutoPeppermintSpeed.SetDirector and features.ZoneDirector then
            background.AutoPeppermintSpeed.SetDirector(features.ZoneDirector)
        end
        features.SetPriorityReader(background.AutoPeppermintSpeed.IsPriority)
    end
    for id in pairs(settings.Defaults) do
     features[id]=assert(background[id],"Missing background feature: "..id)
     if not retiredControls[id]then registerBackground(id,features[id])end
    end
end

local originalSet = registry.Set
function registry:Set(id,value)
    assert(not controller.stopped,"Duy Duy UI has stopped")
    if retiredControls[id] then return false end
    return originalSet(self,id,value)
end
-- Giữ API Save cũ cho launcher; chỉ trả snapshot, không lưu ra ổ đĩa.
function registry:Save()
    assert(not controller.stopped,"Duy Duy UI has stopped")
    return self:Snapshot()
end
local function stop()
    if controller.stopped then return end
    controller.stopped = true
    registry.ready = false
    if statsJob then pcall(task.cancel,statsJob); statsJob=nil end
    if settings then pcall(settings.Stop) end
    local ok = pcall(features.Stop)
    if not ok then warn("[Duy Duy] Feature cleanup failed.") end
    for _,connection in ipairs(connections) do connection:Disconnect() end
    table.clear(connections)
    for _,id in ipairs(registered) do registry:Unregister(id) end
    table.clear(registered)
    gui:Destroy()
end
controller.Stop = stop
env.DuyDuyController = controller
env.DuyDuyUI = registry
if state and state.onCleanup then state.onCleanup(stop) end
connections[#connections+1] = gui.Destroying:Connect(stop)

-- ============================================================================
-- [UI-05] NATIVE TEMPLATES — chờ giao diện game tải xong, lỗi có cleanup
local function buildUI()
    assert(type(features.EnterEvent)=="function","Update event.lua: missing Christmas RNG entry")
    controller.startup="Entering Christmas RNG"
    local entered,entryError=features.EnterEvent(function()return controller.stopped end)
    assert(entered,entryError)
    controller.startup=entryError or "Christmas RNG ready"
local pg = player:WaitForChild("PlayerGui")
-- Ưu tiên mẫu game, nhưng không phụ thuộc GUI game còn tồn tại/đã tải.
local templateStorage=Instance.new("Folder")
templateStorage.Name="StyleTemplates"
templateStorage.Parent=gui
local fallbackPanel=Instance.new("Frame")
fallbackPanel.Visible=false
fallbackPanel.BackgroundColor3=Color3.fromRGB(255,255,255)
fallbackPanel.Parent=templateStorage
local corner=Instance.new("UICorner")
corner.CornerRadius=UDim.new(0,14)
corner.Parent=fallbackPanel
local stroke=Instance.new("UIStroke")
stroke.Color=Color3.fromRGB(48,49,55)
stroke.Thickness=3
stroke.Parent=fallbackPanel
local fallbackTitle=Instance.new("TextLabel")
fallbackTitle.Name="Title"
fallbackTitle.BackgroundTransparency=1
fallbackTitle.Font=Enum.Font.FredokaOne
fallbackTitle.TextColor3=Color3.new(1,1,1)
fallbackTitle.TextScaled=true
fallbackTitle.Parent=fallbackPanel
stroke:Clone().Parent=fallbackTitle
local function fallbackButton(top,bottom)
 local b=Instance.new("ImageButton")
 b.Visible=false
 b.BackgroundColor3=Color3.new(1,1,1)
 b.Image=""
 b.Parent=templateStorage
 local g=Instance.new("UIGradient")
 g.Color=ColorSequence.new(top,bottom)
 g.Rotation=90
 g.Parent=b
 corner:Clone().Parent=b
 stroke:Clone().Parent=b
 local label=fallbackTitle:Clone()
 label.Name="TextLabel"
 label.Size=UDim2.fromScale(1,1)
 label.Parent=b
 return b
end
local fallbackRed=fallbackButton(Color3.fromRGB(255,86,106),Color3.fromRGB(224,25,64))
local fallbackGreen=fallbackButton(Color3.fromRGB(163,255,45),Color3.fromRGB(52,189,0))
local function nativePath(...)
 if state and state.nativeTemplates==false then return nil end
 local node=pg
 for _,part in ipairs({...}) do node=node and node:FindFirstChild(part) end
 return node
end
local panelTemplate=nativePath("HatchSettings","Frame")
if not panelTemplate or not panelTemplate:IsA("GuiObject") then panelTemplate=fallbackPanel end
local titleTemplate=panelTemplate:FindFirstChild("Title")
if not titleTemplate or not titleTemplate:IsA("TextLabel") then titleTemplate=fallbackTitle end
local function buttonTemplate(id,fallback)
 local found=nativePath("Message","Frame","Contents",id)
 if found and found:IsA("ImageButton") then
  local label=found:FindFirstChild("TextLabel")
  if label and label:IsA("TextLabel") then return found end
 end
 return fallback
end
local redTemplate=buttonTemplate("No",fallbackRed)
local greenTemplate=buttonTemplate("Yes",fallbackGreen)
local dividerTemplate=nativePath("Inventory","Frame","Main","Pets","Title","div")
if dividerTemplate and not dividerTemplate:IsA("GuiObject") then dividerTemplate=nil end

-- 3. STYLE / KHUNG NATIVE — giữ bố cục đã chốt.
-- [UI-06] STYLE HELPERS — clone hình thức, font, viền, gradient, header, button
local surface = Instance.new("Frame")
surface.Name = "Viewport"
surface.Size = UDim2.fromScale(1,1)
surface.BackgroundTransparency = playMode=="normal" and 1 or 0
surface.BackgroundColor3 = Color3.new(1,1,1)
surface.Parent = gui

-- Chỉ sao chép các lớp hình thức, không mang mã game hay hành động gốc theo.
local function visualClone(source)
    local copy = source:Clone()
    for _, object in ipairs(copy:GetDescendants()) do
        if object:IsA("LuaSourceContainer") then object:Destroy() end
    end
    return copy
end
local function decorate(frame, patterned, thickness)
    for _, child in ipairs(panelTemplate:GetChildren()) do
        if child:IsA("UICorner") or child:IsA("UIStroke")
            or (patterned and (child.Name == "background" or child.Name == "shadow")) then
            local copy = visualClone(child)
            if copy:IsA("UIStroke") then copy.Thickness = thickness end
            copy.Parent = frame
        end
    end
end
local function frame(parent, name, x, y, w, h, patterned, thickness)
    local box = Instance.new("Frame")
    box.Name = name
    box.BackgroundColor3 = panelTemplate.BackgroundColor3
    box.BorderSizePixel = 0
    box.Position = UDim2.fromOffset(x,y)
    box.Size = UDim2.fromOffset(w,h)
    box.ClipsDescendants = false
    box.Parent = parent
    decorate(box, patterned, thickness or 2)
    return box
end
local function text(parent, value, x, y, w, h, dark)
    local label = visualClone(titleTemplate)
    for _, child in ipairs(label:GetChildren()) do
        if not child:IsA("UIStroke") then child:Destroy() end
    end
    label.Name = "Label"
    label.AnchorPoint = Vector2.zero
    label.Position = UDim2.fromOffset(x,y)
    label.Size = UDim2.fromOffset(w,h)
    label.Text = value
    label.TextScaled = true
    label.Visible = true
    label.BackgroundTransparency = 1
    label.ZIndex = 5
    if dark then
        label.TextColor3 = Color3.fromRGB(69,70,76)
        local outline = label:FindFirstChildOfClass("UIStroke")
        if outline then outline:Destroy() end
    else
        local outline = label:FindFirstChildOfClass("UIStroke")
        if outline then outline.Thickness = 2.5 end
    end
    label.Parent = parent
    return label
end
local function gradientFrom(source, destination)
    for _, child in ipairs(destination:GetChildren()) do
        if child:IsA("UIGradient") then child:Destroy() end
    end
    local gradient = source:FindFirstChildOfClass("UIGradient")
    if gradient then gradient:Clone().Parent = destination end
end
local function header(parent, value, width)
    local strip = Instance.new("Frame")
    strip.Name = "Heading"
    strip.BackgroundTransparency = 1
    strip.Size = UDim2.fromOffset(width,32)
    strip.ZIndex = 3
    strip.Parent = parent
    local titleWidth = math.min(width-72, math.max(150, (utf8.len(value) or #value)*13+12))
    local label = text(strip,value,(width-titleWidth)/2,4,titleWidth,24,true)
    label.TextXAlignment = Enum.TextXAlignment.Center
    local lineWidth = (width-titleWidth)/2-20
    for side=1,2 do
        local line = dividerTemplate and visualClone(dividerTemplate) or Instance.new("Frame")
        line.Name = "Divider"..side
        line.AnchorPoint = Vector2.new(0,0.5)
        line.Position = UDim2.fromOffset(side==1 and 8 or (width+titleWidth)/2+12,16)
        line.Size = UDim2.fromOffset(lineWidth,2)
        line.BorderSizePixel = 0
        line.ZIndex = 3
        if not dividerTemplate then
            line.BackgroundColor3 = Color3.new(0,0,0)
            line.BackgroundTransparency = 0.9
        end
        line.Parent = strip
    end
end
local function group(parent, name, x, y, w, h)
    local box = Instance.new("Frame")
    box.Name = name
    box.BackgroundTransparency = 1
    box.Position = UDim2.fromOffset(x,y)
    box.Size = UDim2.fromOffset(w,h)
    box.Parent = parent
    return box
end
local function button(parent, source, name, caption, x, y, w, h)
    local copy = visualClone(source)
    for _, child in ipairs(copy:GetChildren()) do
        if not child:IsA("UIGradient") and not child:IsA("UICorner") and not child:IsA("UIStroke") and child.Name ~= "TextLabel" then child:Destroy() end
    end
    copy.Name = name
    copy.AnchorPoint = Vector2.zero
    copy.Position = UDim2.fromOffset(x,y)
    copy.Size = UDim2.fromOffset(w,h)
    copy.Visible = true
    copy.Active = true
    copy.Selectable = true
    copy.ZIndex = 10
    copy.SliceScale = 0.65
    local label = copy:FindFirstChild("TextLabel")
    assert(label and label:IsA("TextLabel"), "Native button template is missing its label")
    label.Text = caption
    copy.Parent = parent
    return copy, label
end

-- [UI-07] MAIN PANEL — kích thước, căn tâm, bóng và co giãn màn hình
local panel = frame(surface,"Panel",0,0,740,460,true,4)
panel.AnchorPoint = Vector2.new(0.5,0.5)
panel.Position = UDim2.fromScale(0.5,0.5)
local scale = Instance.new("UIScale")
scale.Parent = panel
-- Bóng là sibling phía sau, tránh phủ xám lên nền trắng của panel.
local shadow = panel:FindFirstChild("shadow")
local shadowScale
if shadow and shadow:IsA("ImageLabel") then
    shadow.Name = "PanelShadow"
    shadow.AnchorPoint = panel.AnchorPoint
    shadow.Position = panel.Position
    shadow.Size = UDim2.fromOffset(775,495)
    shadow.ZIndex = 0
    shadow.Parent = surface
    shadowScale = Instance.new("UIScale")
    shadowScale.Parent = shadow
end
local function resize()
    local size = surface.AbsoluteSize
    scale.Scale = math.min(0.9,(size.X-40)/740,(size.Y-100)/460)
    scale.Scale = math.max(0.1,scale.Scale)
    if shadowScale then shadowScale.Scale = scale.Scale end
end
connections[#connections+1] = surface:GetPropertyChangedSignal("AbsoluteSize"):Connect(resize)

-- [UI-VISIBILITY] Normal: ẩn bảng và mở lại bằng nút nhỏ trên hotbar.
if playMode=="normal" then
    local hideButton=button(panel,redTemplate,"HideUI","−",674,8,48,38)
    local showButton=button(surface,greenTemplate,"ShowUI","Event",0,0,64,38)
    showButton.AnchorPoint=Vector2.new(0.5,1)
    showButton.Position=UDim2.new(0.5,0,1,-112)
    showButton.Visible=false
    local function setVisible(visible)
        panel.Visible=visible
        if shadow then shadow.Visible=visible end
        showButton.Visible=not visible
    end
    for id,callback in pairs({
        HideUI=function()setVisible(false)end,
        ShowUI=function()setVisible(true)end,
    }) do
        registry:Register(id,"button",{},callback,{name=id,tab="Window"})
        registered[#registered+1]=id
    end
    connections[#connections+1]=hideButton.Activated:Connect(function()registry:Press("HideUI")end)
    connections[#connections+1]=showButton.Activated:Connect(function()registry:Press("ShowUI")end)
end

-- Tiêu đề và SideIcon giống Inventory: nổi trực tiếp trên mép, không có nền badge.
-- [UI-08] BRAND — ảnh pet, khoảng cách và chữ Admin Command
local badge = group(panel,"Brand",8,-31,350,64)
badge.ZIndex = 20
local lib = assert(game:GetService("ReplicatedStorage"):WaitForChild("Library",15),"Game Library is unavailable")
local cat = require(lib.Directory.Pets).Cat
local logo = Instance.new("ImageLabel")
logo.Name = "PetLogo"
logo.Image = cat and cat.thumbnail or ""
logo.BackgroundTransparency = 1
logo.AnchorPoint = Vector2.zero
logo.Position = UDim2.fromOffset(-17,-13)
logo.Size = UDim2.fromOffset(83,83)
logo.ScaleType = Enum.ScaleType.Fit
logo.ZIndex = 22
logo.Parent = badge
local name = text(badge,"Admin Command",73,11,263,42)
name.ZIndex = 22
name.TextXAlignment = Enum.TextXAlignment.Left

-- Một vùng cuộn chung cho toàn bộ nội dung; logo/tên/nút đóng giữ cố định.
-- [UI-09] SCROLL — chỉ một vùng cuộn chung, không tạo cuộn lồng
local scroll = Instance.new("ScrollingFrame")
scroll.Name = "Content"
scroll.BackgroundTransparency = 1
scroll.BorderSizePixel = 0
scroll.Position = UDim2.fromOffset(20,78)
scroll.Size = UDim2.new(1,-40,1,-98)
scroll.CanvasSize = UDim2.fromOffset(0,0)
scroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
scroll.ScrollingDirection = Enum.ScrollingDirection.Y
scroll.ElasticBehavior = Enum.ElasticBehavior.WhenScrollable
scroll.VerticalScrollBarInset = Enum.ScrollBarInset.Always
scroll.ScrollBarThickness = 5
scroll.ScrollBarImageColor3 = Color3.fromRGB(100,102,110)
scroll.ScrollBarImageTransparency = 0.45
scroll.Active = true
scroll.ClipsDescendants = true
scroll.Parent = panel

-- Hai vùng thông tin để thiết kế nội dung sau.
-- [UI-10] INFORMATION — chỉ dựng nhãn; dữ liệu/tính toán nằm ở ST-INFO1/2.
local informationLabels={}
local informationBoxes={}
local informationRows={}
local rowCounts={7,6}
for index=1,2 do
    local box = group(scroll,"Information"..index,(index-1)*352,0,336,0)
    box.AutomaticSize=Enum.AutomaticSize.Y
    informationBoxes[index]=box
    header(box,"INFORMATION "..index,336)
    informationLabels[index]={}
    local rows=group(box,"Rows",8,36,320,0)
    informationRows[index]=rows
    rows.AutomaticSize=Enum.AutomaticSize.Y
    local layout=Instance.new("UIListLayout")
    layout.Padding=UDim.new(0,6)
    layout.SortOrder=Enum.SortOrder.LayoutOrder
    layout.Parent=rows
    for row=1,rowCounts[index] do
        local label=text(rows,index==2 and "Event: awaiting update" or "Wait...",0,0,320,24,true)
        label.Name="Row"..row
        label.LayoutOrder=row
        label.AutomaticSize=Enum.AutomaticSize.Y
        label.TextScaled=false
        label.TextSize=20
        label.TextWrapped=true
        label.RichText=true
        label.TextXAlignment=Enum.TextXAlignment.Left
        label.TextYAlignment=Enum.TextYAlignment.Top
        informationLabels[index][row]=label
    end
end
do
    local frames,seconds=0,0
    connections[#connections+1]=game:GetService("RunService").RenderStepped:Connect(function(dt)
        frames+=1;seconds+=dt
        if seconds>=1 then
            controller.fps=frames/seconds;frames,seconds=0,0
            if panel.Visible then informationLabels[1][7].Text="FPS: "..math.floor(controller.fps+0.5)end
        end
    end)
end

-- Vùng kiểm tra kho; chưa đọc hoặc sửa inventory.
-- [UI-11] INVENTORY — sprite native, số lượng góc phải, tên đầy đủ xuống dòng.
local inventory = group(scroll,"Inventory",0,266,688,0)
inventory.AutomaticSize=Enum.AutomaticSize.Y
header(inventory,"CHECK INVENTORY",688)
local hint = text(inventory,"Wait...",20,42,648,28,true)
hint.TextScaled=false
hint.TextSize=17
hint.TextXAlignment = Enum.TextXAlignment.Center
hint.TextColor3 = Color3.fromRGB(135,137,144)
local petList=group(inventory,"Pets",0,38,688,0)
petList.AutomaticSize=Enum.AutomaticSize.Y
local petGrid=Instance.new("UIGridLayout")
petGrid.CellSize=UDim2.new(0.25,-12,0,122)
petGrid.CellPadding=UDim2.fromOffset(16,12)
petGrid.FillDirectionMaxCells=4
petGrid.SortOrder=Enum.SortOrder.LayoutOrder
petGrid.Parent=petList

-- Vùng chức năng; logic thực tế nằm trong event 1.lua (GitHub: event.lua).
-- [UI-12] FUNCTIONS LAYOUT — grid và tự tăng chiều dài nội dung
local functions = group(scroll,"Functions",0,354,688,0)
functions.Position=UDim2.fromOffset(0,0)
functions.AutomaticSize = Enum.AutomaticSize.Y
header(functions,"FUNCTIONS",688)
local list = group(functions,"List",0,36,688,0)
list.AutomaticSize = Enum.AutomaticSize.Y
local padding = Instance.new("UIPadding")
padding.PaddingLeft = UDim.new(0,8)
padding.PaddingRight = UDim.new(0,8)
padding.PaddingBottom = UDim.new(0,6)
padding.Parent = list
local grid = Instance.new("UIGridLayout")
grid.CellSize = UDim2.new(0.5,-8,0,66)
grid.CellPadding = UDim2.fromOffset(16,6)
grid.FillDirectionMaxCells = 2
grid.SortOrder = Enum.SortOrder.LayoutOrder
grid.Parent = list
local eventHint=text(functions,"Waiting for the new event",20,40,648,28,true)
eventHint.TextSize=17
eventHint.TextXAlignment=Enum.TextXAlignment.Center
eventHint.TextColor3=Color3.fromRGB(135,137,144)
local function refreshEventHint() eventHint.Visible=grid.AbsoluteContentSize.Y<=0 end
connections[#connections+1]=grid:GetPropertyChangedSignal("AbsoluteContentSize"):Connect(refreshEventHint)
refreshEventHint()
local function repositionFunctions()
    functions.Position=UDim2.fromOffset(0,0)
end
connections[#connections+1]=inventory:GetPropertyChangedSignal("AbsoluteSize"):Connect(repositionFunctions)
connections[#connections+1]=inventory:GetPropertyChangedSignal("Position"):Connect(repositionFunctions)
local function repositionInventory()
    local height=math.max(informationBoxes[1].AbsoluteSize.Y,informationBoxes[2].AbsoluteSize.Y)
        /math.max(0.1,scale.Scale)
    local y=height+16
    if math.abs(inventory.Position.Y.Offset-y)>0.5 then inventory.Position=UDim2.fromOffset(0,y) end
end
for _,box in ipairs(informationBoxes) do
    connections[#connections+1]=box:GetPropertyChangedSignal("AbsoluteSize"):Connect(repositionInventory)
end

-- [UI-PAGES] Reuse the existing native design; one content surface per tab.
local activePage="Stats"
local merchantStatus
local dicePage=group(scroll,"Dice",0,0,688,0);dicePage.AutomaticSize=Enum.AutomaticSize.Y
local diceLayout=Instance.new("UIListLayout");diceLayout.Padding=UDim.new(0,10);diceLayout.Parent=dicePage
local toolsPage=group(scroll,"Tools",0,0,688,0);toolsPage.AutomaticSize=Enum.AutomaticSize.Y
local toolsLayout=Instance.new("UIListLayout");toolsLayout.Padding=UDim.new(0,10);toolsLayout.Parent=toolsPage
local pageButtons={}
local function selectPage(page)
    activePage=page
    for _,box in ipairs(informationBoxes)do box.Visible=page=="Stats"end
    inventory.Visible=page=="Stats";functions.Visible=page=="Automation"
    dicePage.Visible=page=="Dice";toolsPage.Visible=page=="Tools"
    scroll.CanvasPosition=Vector2.zero
    for name,b in pairs(pageButtons)do b.BackgroundColor3=name==page and Color3.fromRGB(160,210,240)or Color3.fromRGB(230,230,230)end
end
for index,page in ipairs({"Stats","Automation","Dice","Tools"})do
    local b=Instance.new("TextButton");b.Size=UDim2.fromOffset(160,32)
    b.Position=UDim2.fromOffset(22+(index-1)*174,38);b.Text=page;b.TextSize=19;b.Parent=panel
    pageButtons[page]=b
    local id="Open"..page.."Tab"
    registry:Register(id,"button",{},function()selectPage(page)end,{name=page,tab="Window"})
    registered[#registered+1]=id
    connections[#connections+1]=b.Activated:Connect(function()registry:Press(id)end)
end
local diceCards={}
local function renderDice(rows)
    for index,row in ipairs(rows)do
        local card=diceCards[row.id]
        if not card then
            local slot=group(dicePage,row.id,0,0,688,86);slot.LayoutOrder=index
            local image=Instance.new("ImageLabel");image.Size=UDim2.fromOffset(72,72);image.Position=UDim2.fromOffset(4,5)
            image.BackgroundTransparency=1;image.Parent=slot
            local label=text(slot,"",86,20,398,42,true);label.TextXAlignment=Enum.TextXAlignment.Left;label.TextSize=20
            card={slot=slot,image=image,label=label};diceCards[row.id]=card
        end
        card.image.Image=row.icon or"";card.label.Text=row.name.."  x"..tostring(row.amount or 0)
    end
end
selectPage("Stats")

-- ============================================================================
-- [UI-STATS] RENDER ONLY — số liệu/baseline/rate do ST-* trong event 1.lua cung cấp.
local function formatNumber(value)
    if type(value)~="number" then return "Wait..." end
    local sign=value<0 and "-" or ""
    local n=math.abs(value)
    if n>=1e15 then return sign..string.format("%.2e",n):gsub("e%+","e") end
    for _,unit in ipairs({{1e12,"T"},{1e9,"B"},{1e6,"M"},{1e3,"K"}}) do
        if n>=unit[1] then
            local s=string.format("%.2f",n/unit[1]):gsub("0+$",""):gsub("%.$","")
            return sign..s..unit[2]
        end
    end
    local s=string.format("%.2f",n):gsub("0+$",""):gsub("%.$","")
    return sign..s
end
local function growthText(value)
    if value==nil then return "" end
    if value==0 then return " | 0/h" end
    local color=value>0 and "#51A932" or "#D25252"
    local arrow=value>0 and "↑ " or "↓ "
    return ' | <font color="'..color..'">'..arrow..formatNumber(math.abs(value))..'/h</font>'
end
local function setText(label,value)
    if label.Text~=value then label.Text=value end
end
-- [UI-STATS-INFO1] — dữ liệu chung; vùng bên phải chờ sự kiện mới.
local function renderInfo1(data)
    local left=informationLabels[1]
    setText(left[1],"Diamonds: "..formatNumber(data.diamonds)..growthText(data.diamondRate))
    setText(left[2],"Pet slots: "..formatNumber(data.equipped).." / "..formatNumber(data.petSlots))
    local seconds=math.floor(data.elapsed or 0)
    setText(left[3],("Uptime: %02d:%02d:%02d"):format(math.floor(seconds/3600),math.floor(seconds/60)%60,seconds%60))
end
-- [UI-STATS-INFO2] — tổng pet hiếm và tốc độ mở trứng.
local function renderInfo2(data)
    local left=informationLabels[1]
    for index,kind in ipairs({"Huge","Titanic","Gargantuan"}) do
        setText(left[index+3],kind..": "..string.format("%.0f",data.counts[kind] or 0)..growthText(data.rates[kind]))
    end
end
local function renderEvent(data)
    local right=informationLabels[2]
    if data.outside then
        for _,label in ipairs(right) do setText(label,"") end
        setText(right[1],"Enter Christmas RNG")
        return
    end
    setText(right[1],"Zones: "..data.zones.." / "..data.totalZones)
    setText(right[2],"Coins: "..formatNumber(data.coin))
    setText(right[3],"Upgrades: "..data.upgrades.." / "..data.totalUpgrades)
    setText(right[4],"Station slots: "..data.stationUsed.." / "..data.stationSlots)
    setText(right[5],"Rolls: "..formatNumber(data.rolls))
    setText(right[6],"Luck: x"..formatNumber(data.luck))
    local count=6
    for _,row in ipairs(data.boards or{})do
        count+=1
        if not right[count]then
            local label=text(informationRows[2],"",0,0,320,24,true)
            label.LayoutOrder=count;label.AutomaticSize=Enum.AutomaticSize.Y;label.TextScaled=false
            label.TextSize=18;label.TextWrapped=true;label.TextXAlignment=Enum.TextXAlignment.Left
            right[count]=label
        end
        right[count].Visible=true
        setText(right[count],row.name..": "..(row.rank and "#"..formatNumber(row.rank)..(row.status=="Estimated"and " ~"or "")or row.status or "Waiting"))
    end
    for i=count+1,#right do right[i].Visible=false end
end
-- [UI-STATS-PETS] — thẻ theo key, chỉ sửa/chèn/xóa phần đã đổi.
local cards={}
local previousSignature
local textService=game:GetService("TextService")
local function renderInventory(data)
    if data.signature==previousSignature then return end
    local present={}
    local maxNameHeight=38
    -- Không dồn cả kho vào một frame, kể cả danh sách dưới32thẻ.
    -- Mỗi lô tối đa3thẻ hoặc khoảng1.5ms; một thẻ đơn lẻ không thể ngắt giữa chừng.
    local batchStarted,batchCount=os.clock(),0
    local function yieldBatch()
        if batchCount>=3 or os.clock()-batchStarted>=0.0015 then
            task.wait()
            batchStarted,batchCount=os.clock(),0
        end
        return controller.stopped
    end
    for index,row in ipairs(data.rows) do
        if yieldBatch() then return end
        present[row.key]=true
        local card=cards[row.key]
        if not card then
            local box=group(petList,"Pet",0,0,160,122)
            local image=Instance.new("ImageLabel")
            image.Name="Icon"
            image.BackgroundTransparency=1
            image.AnchorPoint=Vector2.new(0.5,0)
            image.Position=UDim2.new(0.5,0,0,3)
            image.Size=UDim2.fromOffset(68,68)
            image.ScaleType=Enum.ScaleType.Fit
            image.Parent=box
            local title=text(box,"",6,76,148,38,true)
            title.Name="FullName"
            title.Size=UDim2.new(1,-12,0,38)
            title.TextScaled=false
            title.TextSize=16
            title.TextWrapped=true
            title.TextXAlignment=Enum.TextXAlignment.Center
            title.TextYAlignment=Enum.TextYAlignment.Top
            local amount=text(box,"",0,2,76,22,true)
            amount.Name="Quantity"
            amount.AnchorPoint=Vector2.new(1,0)
            amount.Position=UDim2.new(1,-3,0,2)
            amount.TextScaled=false
            amount.TextSize=15
            amount.TextXAlignment=Enum.TextXAlignment.Right
            amount.ZIndex=8
            card={box=box,image=image,title=title,amount=amount,nameHeight=38}
            cards[row.key]=card
        end
        card.box.LayoutOrder=index
        if card.image.Image~=row.icon then card.image.Image=row.icon end
        if card.title.Text~=row.name then
            card.title.Text=row.name
            local bounds=textService:GetTextSize(row.name,16,card.title.Font,Vector2.new(148,10000))
            card.nameHeight=math.max(38,math.ceil(bounds.Y)+6)
            card.title.Size=UDim2.new(1,-12,0,card.nameHeight)
        end
        maxNameHeight=math.max(maxNameHeight,card.nameHeight)
        setText(card.amount,"×"..string.format("%.0f",row.amount))
        batchCount+=1
    end
    for key,card in pairs(cards) do
        if not present[key] then
            if yieldBatch() then return end
            card.box:Destroy();cards[key]=nil
            batchCount+=1
        end
    end
    petGrid.CellSize=UDim2.new(0.25,-12,0,84+maxNameHeight)
    hint.Visible=#data.rows==0
    hint.Text="No matching pets"
    previousSignature=data.signature
end
-- [UI-STATS-WORKER] — một worker hiển thị, hủy qua lifecycle UI khi đóng/reload.
local statsErrors={}
local function updateStatistic(key,reader,render)
    local ok,value=pcall(reader)
    if ok and value and not controller.stopped then ok,value=pcall(render,value) end
    if not ok then
        local problem=tostring(value)
        if statsErrors[key]~=problem then
            statsErrors[key]=problem
            warn("[Duy Duy / "..key.."] "..problem)
        end
    else statsErrors[key]=nil end
end
-- Một lượt đọc/hiển thị trước khi Apply bật worker; baseline lấy từ phiên mới.
local function refreshStatistics()
    local statistics=features.Statistics
    updateStatistic("Info1",statistics.ReadInfo1,renderInfo1)
    updateStatistic("Inventory",statistics.ReadInventory,renderInventory)
    updateStatistic("Info2",statistics.ReadInfo2,renderInfo2)
    updateStatistic("Event",statistics.ReadEvent,renderEvent)
    updateStatistic("Dice",statistics.ReadDice,renderDice)
end
local function startStatistics()
    if statsJob then return end
    local statistics=features.Statistics
    statsJob=task.defer(function()
        local now=os.clock()
        local nextInfo,nextInventory,nextDice=now+2,now+5,now+5
        while not controller.stopped do
            local visible=panel.Visible
            local now=os.clock()
            if gui.Enabled then
                if visible and activePage=="Tools"and merchantStatus then
                    setText(merchantStatus,features.EventPetMerchant.status or "Press the button to start.")
                end
                if now>=nextDice and activePage=="Dice"and visible then
                    nextDice=now+5
                    updateStatistic("Dice",statistics.ReadDice,renderDice)
                end
                if visible and activePage=="Stats"and now>=nextInfo then
                    nextInfo=now+2
                    updateStatistic("Info1",statistics.ReadInfo1,renderInfo1)
                    updateStatistic("Info2",statistics.ReadInfo2,renderInfo2)
                    updateStatistic("Event",statistics.ReadEvent,renderEvent)
                end
                if visible and activePage=="Stats"and now>=nextInventory then
                    nextInventory=now+5
                    updateStatistic("Inventory",statistics.ReadInventory,renderInventory)
                end
            end
            task.wait(visible and 1 or 5)
        end
    end)
end

-- 4. HÀM TẠO CONTROL — UI và script ngoài cùng đi qua registry.
-- [UI-13] CONTROL HELPERS — tạo nút, đăng ký flag, nối callback sang event
local function createToggle(id,caption)
    local feature = assert(features[id],"Missing feature: "..id)
    assert(type(feature.duy)=="function","Feature has no duy: "..id)
    local order = #list:GetChildren()
    local slot = group(list,id,0,0,338,66)
    slot.LayoutOrder = order
    local label = text(slot,caption,4,19,178,28,true)
    label.Size = UDim2.new(1,-164,0,28)
    label.TextXAlignment = Enum.TextXAlignment.Left
    local controlButton, controlLabel = button(slot,redTemplate,"Toggle","Off",190,4,140,58)
    controlButton.AnchorPoint = Vector2.new(1,0)
    controlButton.Position = UDim2.new(1,-6,0,4)
    local control = {value=false}
    function control:Set(value,_silent)
        assert(type(value)=="boolean","Toggle value must be true/false")
        if playMode=="normal" and id:find("Optimize",1,true) then value=false end
        self.value = value
        controlLabel.Text = value and "ON" or "Off"
        gradientFrom(value and greenTemplate or redTemplate,controlButton)
    end
    control:Set(feature.default==true)
    registry:Register(id,"toggle",control,function(on) feature.duy(on,features) end,
        {name=caption,tab="Automation"})
    registered[#registered+1] = id
    connections[#connections+1] = controlButton.Activated:Connect(function()
        registry:Set(id,not control.value)
    end)
end
-- BACKGROUND SETTINGS: API qua registry, không tạo nút.
local automationRules={craftPotions={},usePotions={},useDice={},diceTable={}}
local function createRulesInput(id,caption,key)
    local shortKey=({craftPotions="craftPotion",usePotions="usePotion",useDice="useDice",diceTable="diceTable"})[key]
    local initialRules=launchConfig[shortKey] or {}
    local initialText=next(initialRules)==nil and "[]" or game:GetService("HttpService"):JSONEncode(initialRules)



    local control={value=initialText}
    function control:Set(value)
        assert(type(value)=="string","Rules must be JSON text")
        self.value=value

    end
    registry:Register(id,"input",control,function(value)
        local decoded=game:GetService("HttpService"):JSONDecode(value)
        assert(type(decoded)=="table","Rules must be a JSON array")
        local candidate=table.clone(automationRules)
        candidate[key]=decoded
        features.ConfigureAutomation(candidate)
        automationRules=candidate
    end,{name=caption,tab="Functions"})
    registered[#registered+1]=id

end
local function createMovementMode()
    local id="EventMovementMode"
    local slot=group(list,id,0,0,338,60);slot.LayoutOrder=#list:GetChildren()
    slot.Visible=playMode~="kaitun"
    local button=Instance.new("TextButton");button.Size=UDim2.new(1,-8,1,-8);button.Position=UDim2.fromOffset(4,4)
    button.TextSize=19;button.Parent=slot
    local control={value={"Teleport"},options={"Teleport","Walk"},multiSelect=false}
    function control:Set(value)
        local mode=type(value)=="table"and value[1]or value
        assert(table.find(self.options,mode),"Movement mode must be Teleport or Walk")
        self.value={mode};button.Text="Movement: "..mode
    end
    control:Set("Teleport")
    registry:Register(id,"dropdown",control,function(value)features.EventMovementMode.duy(value)end,{name="Movement",tab="Functions"})
    registry:Alias("MovementMode",id);registered[#registered+1]=id
    connections[#connections+1]=button.Activated:Connect(function()registry:Set(id,control.value[1]=="Teleport"and "Walk"or "Teleport")end)
end
local function registerBackground(id,feature)
 if id=="AutoPeppermintSpeed"then
  createToggle(id,"Auto Boost Zones")
  return
 end
 local control={value=false}
 function control:Set(value) assert(type(value)=="boolean");self.value=value end
 registry:Register(id,"toggle",control,function(on) feature.duy(on,features) end,
  {name=id,tab="Background"})
 registered[#registered+1]=id
end
local function createMiniGamePercent()
    local id="EventMiniGamePercent"
    local slot=group(list,id,0,0,338,66)
    slot.LayoutOrder=#list:GetChildren()
    local label=text(slot,"Mini Game %",4,19,178,28,true)
    label.TextXAlignment=Enum.TextXAlignment.Left
    local box=Instance.new("TextBox")
    box.Size=UDim2.new(0,130,0,44);box.AnchorPoint=Vector2.new(1,0)
    box.Position=UDim2.new(1,-8,0,11);box.BackgroundColor3=Color3.fromRGB(245,245,245)
    box.TextColor3=Color3.fromRGB(35,35,35);box.TextSize=22;box.Font=Enum.Font.FredokaOne
    box.ClearTextOnFocus=false;box.Parent=slot
    local control={value=100}
    function control:Set(value)
        local n=tonumber(type(value)=="string"and value:gsub("%%","")or value)
        assert(n and n==n and n>=0 and n<=100,"Mini game percent must be 0..100")
        self.value=n;box.Text=tostring(n).."%"
    end
    control:Set(features[id].default)
    registry:Register(id,"input",control,function(value)features[id].duy(value)end,{name="Mini Game %",tab="Functions"})
    registry:Alias("MiniGamePercent",id)
    registered[#registered+1]=id
    connections[#connections+1]=box.FocusLost:Connect(function()
        local ok=pcall(registry.Set,registry,id,box.Text)
        if not ok then box.Text=tostring(control.value).."%"end
    end)
end
-- [UI-14] STARTUP CONFIG — mặc định mới + launcher hiện tại, không phục hồi phiên cũ
local function finish()
    -- Luôn làm mới bảng trước khi áp cấu hình bật tính năng.
    refreshStatistics()
    -- Chỉ áp cấu hình sau khi đã tạo hết control, và đã hợp nhất override.
    local known, merged = {}, {}
    for id,value in pairs(settings.Defaults) do if not retiredControls[id]then merged[id]=value end end
    for _,entry in ipairs(registry:List()) do
        known[entry.id] = entry.type
        if entry.type=="input" then merged[entry.id]=registry:Get(entry.id) end
        if entry.type~="input"and features[entry.id]and features[entry.id].default~=nil then merged[entry.id]=features[entry.id].default end
    end
    local ok, problem = pcall(function()
        for _,key in ipairs({"controls","toggles","flags"}) do
            local values = launchConfig[key]
            if values~=nil then
                assert(type(values)=="table",key.." must be a table")
                for id,value in pairs(values) do
                    if retiredControls[id] then continue end
                    id=registry:Resolve(id)
                    if id=="EventWorkshopPriority"and type(value)=="table"then value=game:GetService("HttpService"):JSONEncode(value)end
                    assert(known[id] and known[id]~="button","Unknown config flag: "..tostring(id))
                    merged[id] = value
                end
            end
        end
        if playMode=="normal" then
            for id,kind in pairs(known) do
                if kind=="toggle" and id:find("Optimize",1,true) then
                    merged[id]=false
                end
            end
        end
        registry:Apply(merged)
        local actions={}
        for _,action in ipairs(launchConfig.actions or {}) do
            local id=type(action)=="table" and registry:Resolve(action.set)
            if playMode=="normal" and id and known[id]=="toggle"
                and id:find("Optimize",1,true) then continue end
            if type(action)~="table" or not retiredControls[action.set or action.press] then
                actions[#actions+1]=action
            end
        end
        registry:Run(actions)
    end)
    if not ok then stop(); error(problem) end
    if controller.stopped then return controller end
    registry.ready = true
    gui.Parent = pg
    resize()
    features.StartSupportServices()
    startStatistics()
    return controller
end

-- 5. KHAI BÁO CONTROL — thêm/sửa nút thường xuyên tại cuối file.
-- ============================================================================
-- [UI-15] EDIT HERE: KHAI BÁO NÚT — logic cùng tên đặt trong event 1.lua
-- BACKGROUND: không có nút; tải độc lập từ repo này.
configureBackground(registerBackground)

features.EventHopLowOnce={default=true,status=env.DuyDuyEventBootStatus,duy=function()end}
createToggle("EventHopLowOnce","Low Server (Startup Once)")
registry:Alias("HopLowOnce","EventHopLowOnce")

createMovementMode()
createRulesInput("EventCraftPotionRules","Craft potion rules (JSON)","craftPotions")
createRulesInput("EventUsePotionRules","Use potion rules (JSON)","usePotions")
createRulesInput("EventUseDiceRules","Use dice rules (JSON)","useDice")
createRulesInput("EventDiceTableRules","Dice table rules (JSON)","diceTable")
-- EVENT MỚI: thêm {id="Flag", name="Caption"} và feature tương ứng trong event.lua.
local eventControls = {
    {id="EventAutoMove",name="Auto Move"},
    {id="EventReduceEffects",name="Reduce Effects (Coins / Auras)"},
    {id="EventAutoRoll",name="Auto Roll"},
    {id="EventTopRoll",name="Top Roll"},
    {id="EventAutoUpgrade",name="Auto Upgrade"},
    {id="EventAutoOpenZone",name="Auto Open Zone"},
    {id="EventAutoCraftPotion",name="Auto Craft Potion"},
    {id="EventAutoUsePotion",name="Auto Use Potion"},
    {id="EventAutoBreakChest",name="Auto Break Chest"},
    {id="EventAutoBuyDice",name="Auto Buy Dice"},
    {id="EventAutoUseDice",name="Auto Use Dice"},
    {id="EventAutoDiceTable",name="Auto Dice Table"},
    {id="EventAutoElfWorkshop",name="Auto Elf Workshop"},
    {id="EventAutoSledUpgrade",name="Auto Sled Upgrades"},
    {id="EventAutoPlayMiniGame",name="Auto Play Mini Game"},
    {id="EventAutoEvilSanta",name="Auto Evil Santa"},
    {id="EventAutoStation",name="Auto Station"},
    {id="EventAutoDecorateTree",name="Auto Decorated Tree"},
    {id="EventAutoElfToday",name="Auto Elf Today"},
}
for _,entry in ipairs(eventControls) do
    if entry.id=="EventAutoPlayMiniGame"then createMiniGamePercent()end
    createToggle(entry.id,entry.name)
end
for _,entry in ipairs(eventControls) do
    registry:Alias(entry.id:gsub("^Event",""),entry.id)
end
-- Every press uses the registry, including external launchers and Kaitun.
do
    local id="EventWorkshopPriority"
    local value=game:GetService("HttpService"):JSONEncode(launchConfig.workshopPriority or features[id].default)
    local slot=group(list,id,0,0,338,66);slot.LayoutOrder=#list:GetChildren()
    local box=Instance.new("TextBox");box.Size=UDim2.new(1,-8,1,-8);box.Position=UDim2.fromOffset(4,4)
    box.TextSize=14;box.TextWrapped=true;box.ClearTextOnFocus=false;box.Parent=slot
    local control={value=value}
    function control:Set(v)assert(type(v)=="string","Workshop priority must be JSON text");self.value=v;box.Text=v end
    control:Set(value)
    registry:Register(id,"input",control,function(v)features[id].duy(v)end,{name="Workshop priority (JSON)",tab="Automation"})
    registry:Alias("WorkshopPriority",id);registered[#registered+1]=id
    connections[#connections+1]=box.FocusLost:Connect(function()local ok=pcall(registry.Set,registry,id,box.Text);if not ok then box.Text=control.value end end)
end
do
local rows=features.Statistics.ReadDice();renderDice(rows)
for index,name in ipairs({"Lucky Dice","Lucky Dice II","Lucky Dice III","Mega Lucky Dice","Mega Lucky Dice II","Icey Dice","Giga Dice"})do
    local id="Use"..name:gsub(" ","")
    local row=rows[index];local slot=diceCards[row.id].slot
    local b=Instance.new("TextButton");b.Text="Use";b.TextSize=22;b.Size=UDim2.fromOffset(150,50);b.Position=UDim2.fromOffset(522,18);b.Parent=slot
    registry:Register(id,"button",{},function()return features.UseDiceOnce(name)end,{name=name,tab="Dice"})
    registered[#registered+1]=id
    connections[#connections+1]=b.Activated:Connect(function()registry:Press(id)end)
end
end
do
    local id="EventPetMerchant"
    local b=Instance.new("TextButton");b.Name=id;b.Text="Pet Merchant: convert unused pets";b.TextSize=22;b.Size=UDim2.fromOffset(680,60);b.Parent=toolsPage
    local hint=text(toolsPage,"Keeps equipped pets and every highest-damage pet. Other eligible pets become coins.",0,0,680,60,true)
    hint.LayoutOrder=1;hint.TextSize=18;hint.TextWrapped=true
    local status=text(toolsPage,"Press the button to start.",0,0,680,60,true);status.LayoutOrder=2;status.TextSize=18;status.TextWrapped=true
    merchantStatus=status
    registry:Register(id,"button",{},features[id].press,{name="Pet Merchant",tab="Tools"})
    registry:Alias("PetMerchant",id);registered[#registered+1]=id
    connections[#connections+1]=b.Activated:Connect(function()registry:Press(id);status.Text=features[id].status end)
end
if features.SetRollControl then
    features.SetRollControl(function(on)
        if not controller.stopped then registry:Set("EventAutoRoll",on)end
    end)
end

-- Hoàn tất: áp launcher hiện tại và hiện giao diện.
return finish()
end

-- [UI-16] BOOTSTRAP GUARD — lỗi khởi tạo phải dọn bản chưa hoàn tất
local built, result = pcall(buildUI)
if not built then stop(); error(result) end
return result

