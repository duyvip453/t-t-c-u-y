-- duyvip453/t-t-c-u-y: local UI1.lua -> GitHub UI.lua.
-- Launcher: getgenv().DuyDuyConfig = {farm={fast=true},booth={sell=true}}
-- Sau khi nạp: getgenv().DuyDuyUI:Set("farm.fast",true/false)
-- Mỗi lần chạy chỉ áp launcher hiện tại và mặc định; không đọc/ghi config cũ.
-- MỤC LỤC (Ctrl+F theo mã):
-- UI-00 Khởi chạy | UI-01 Registry | UI-02 Dịch vụ | UI-03 Tải event
-- UI-04 Runtime/cleanup | UI-05 Mẫu native | UI-06 Hàm style
-- UI-07 Khung/resize | UI-08 Logo | UI-09 Cuộn chung | UI-10 Thông tin
-- UI-11 Inventory | UI-12 Bố cục chức năng | UI-13 Hàm tạo nút
-- UI-14 Áp config lúc mở | UI-15 KHAI BÁO NÚT | UI-16 Khởi tạo có cleanup
-- UI-STATS-INFO1/INFO2/PETS: render ba vùng; UI-STATS-WORKER: cập nhật/dọn.
-- Tìm lỗi: cấu hình -> UI-14; sai bố cục -> UI-06..UI-12;
-- bấm không chạy -> UI-13 rồi logic MS-* trong event 1.lua.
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
-- [UI-CONFIG-GROUPS] Tên ngắn dùng cho launcher và DuyDuyUI:Set("nhóm.flag",value).
-- Giữ ID nội bộ ổn định để launcher cũ vẫn hoạt động.
local CONTROL_GROUPS = {
    farm={fast="EventStoreFastFarm"},
    register={upgrade="EventStoreAutoRegister"},
    house={upgrade="EventStoreAutoLevel"},
    decor={place="EventStoreAutoDecor",buy="EventStoreAutoMerchant"},
    box={combine="EventStoreAutoCombine",autoLock="EventStoreAutoLockBoxes",locked="EventStoreLockedBoxes"},
    booth={sell="EventStoreAutoStock",vipOnly="EventStoreVipOnly"},
    chest={rainbow="EventStoreAutoRainbowChest"},
    gumball={auto="EventStoreAutoGumball"},
    gift={open="EventStoreAutoGift"},
    boost={use="EventStoreAutoBoost"},
    optimize={event="EventStoreOptimize"},
}
local groupedControls={}
assert(launchConfig.eventStore==nil or type(launchConfig.eventStore)=="table","eventStore must be a table")
local eventSettings=table.clone(launchConfig.eventStore or {})
local extraFields={box={keep=true},boost={box=true,customer=true}}
for group,fields in pairs(CONTROL_GROUPS) do
    local values=launchConfig[group]
    if values~=nil then
        assert(type(values)=="table",group.." must be a table")
        for key,value in pairs(values) do
            local id=fields[key]
            assert(id or (extraFields[group] and extraFields[group][key]),"Unknown config: "..group.."."..tostring(key))
            if id then
                if key=="locked" then assert(type(value)=="table","box.locked must be a list of box IDs")
                else assert(type(value)=="boolean",group.."."..key.." requires true/false") end
                groupedControls[id]=value
            end
        end
    end
end
if launchConfig.box and launchConfig.box.keep~=nil then eventSettings.keepBoxes=launchConfig.box.keep end
if launchConfig.boost then
    local selected=table.clone(eventSettings.boosts or {})
    for key,family in pairs({box="BoxDrops",customer="CustomerRarity"}) do
        local value=launchConfig.boost[key]
        if value~=nil then
            assert(type(value)=="boolean","boost."..key.." requires true/false")
            selected[family]=value
        end
    end
    eventSettings.boosts=selected
end
if launchConfig.movement~=nil then
    local move=launchConfig.movement
    assert(type(move)=="table","movement must be a table")
    for key in pairs(move) do assert(key=="mode" or key=="timeout","Unknown movement field: "..tostring(key)) end
    if move.mode~=nil then eventSettings.movement=move.mode end
    if move.timeout~=nil then eventSettings.walkTimeout=move.timeout end
end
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
local eventContext=state and state.eventContext or {}
if type(eventContext)~="table" then eventContext={} end
if eventContext.startedAt==nil then eventContext.startedAt=scriptStartedAt end
local features=featureChunk(eventContext)
assert(type(features)=="table" and type(features.Stop)=="function" and type(features.Statistics)=="table",
    "event.lua must return features, Stop and Statistics")
-- [UI-04] RUNTIME — thay bản cũ, API và dọn UI/worker khi đóng
-- Bỏ qua control của bản rank đã tách riêng và các nút đã nghỉ.
local retiredControls={AutoFarm=true,AutoRank=true,AutoRebirth=true,RankMastery99=true,CloseUI=true,EventStoreRainbowUseChestBreaker=true}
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
controller.boostReaderVersion="boost-ui-3"
local settings


-- [UI-BACKGROUND] Khởi tạo setting và đăng ký nền; không chứa nút hay xử lý quest.
local function configureBackground(registerBackground)
    settings=settingChunk()
    assert(type(settings)=="table" and type(settings.Configure)=="function"
     and type(settings.Stop)=="function" and type(settings.Defaults)=="table",
     "setting.lua must return Configure, Stop and Defaults")
    local background=settings.Configure(launchConfig,gui)
    for id in pairs(settings.Defaults) do
     features[id]=assert(background[id],"Missing background feature: "..id)
     registerBackground(id,features[id])
    end
    features.EventStoreSettings.configure(eventSettings)
end

local originalSet = registry.Set
function registry:Set(id,value)
    assert(not controller.stopped,"Duy Duy UI has stopped")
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
scroll.Position = UDim2.fromOffset(20,34)
scroll.Size = UDim2.new(1,-40,1,-54)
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
local rowCounts={8,10}
for index=1,2 do
    local box = group(scroll,"Information"..index,(index-1)*352,0,336,0)
    box.AutomaticSize=Enum.AutomaticSize.Y
    informationBoxes[index]=box
    header(box,"INFORMATION "..index,336)
    informationLabels[index]={}
    local rows=group(box,"Rows",8,36,320,0)
    rows.AutomaticSize=Enum.AutomaticSize.Y
    local layout=Instance.new("UIListLayout")
    layout.Padding=UDim.new(0,6)
    layout.SortOrder=Enum.SortOrder.LayoutOrder
    layout.Parent=rows
    for row=1,rowCounts[index] do
        local label=text(rows,"Wait...",0,0,320,24,true)
        label.Name="Row"..row
        label.LayoutOrder=row
        label.AutomaticSize=Enum.AutomaticSize.Y
        label.TextScaled=false
        label.TextSize=20
        if index==2 and row==8 then label.TextSize=15 end
        label.TextWrapped=true
        label.RichText=true
        label.TextXAlignment=Enum.TextXAlignment.Left
        label.TextYAlignment=Enum.TextYAlignment.Top
        informationLabels[index][row]=label
    end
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
local function repositionFunctions()
    local logicalHeight=inventory.AbsoluteSize.Y/math.max(0.1,scale.Scale)
    local y=inventory.Position.Y.Offset+logicalHeight+16
    if math.abs(functions.Position.Y.Offset-y)>0.5 then
        functions.Position=UDim2.fromOffset(0,y)
    end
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
-- [UI-STATS-INFO1] — trái: thông tin chung; phải: event.
local function renderInfo1(data)
    local left,right=informationLabels[1],informationLabels[2]
    setText(left[1],"Diamonds: "..formatNumber(data.diamonds)..growthText(data.diamondRate))
    setText(left[2],"Pet slots: "..formatNumber(data.equipped).." / "..formatNumber(data.petSlots))
    setText(left[3],"Egg slots: "..formatNumber(data.eggSlots))
    local seconds=math.floor(data.elapsed or 0)
    setText(left[4],("Uptime: %02d:%02d:%02d"):format(math.floor(seconds/3600),math.floor(seconds/60)%60,seconds%60))
    setText(right[1],"Event coins: "..formatNumber(data.coins)..growthText(data.coinRate))
    setText(right[2],"Level: "..tostring(data.level or "X"))
    setText(right[8],"Upd: "..tostring(data.upgradeText or "X"))
end
-- [UI-STATS-INFO2] — pet/rate trái; booth/decor/points/rank phải.
local function boostTimerText(tiers)
    -- Chấp nhận cả snapshot cũ có đủ hai bậc và snapshot mới đọc bậc cao trước.
    for tier=2,1,-1 do
        local seconds=tiers and tiers[tier]
        if type(seconds)~="number" or seconds~=seconds or seconds<0 or seconds==math.huge then
            return "Wait..."
        end
        if seconds>0 then
            local n=math.ceil(seconds)
            return tostring(tier)..": "..string.format("%02d:%02d:%02d",math.floor(n/3600),math.floor(n/60)%60,n%60)
        end
    end
    return "Off"
end
local function renderBoostInfo(data)
    local right=informationLabels[2]
    local timers=data.boostTimers or {}
    setText(right[9],"Customer boost: "..boostTimerText(timers.CustomerRarity))
    setText(right[10],"Box boost: "..boostTimerText(timers.BoxDrops))
    controller.boostDiagnostics=data.diagnostics
end
local function renderInfo2(data)
    local left,right=informationLabels[1],informationLabels[2]
    for index,kind in ipairs({"Huge","Titanic","Gargantuan"}) do
        setText(left[index+4],kind..": "..string.format("%.0f",data.counts[kind] or 0)..growthText(data.rates[kind]))
    end
    setText(left[8],"Eggs/h: "..(data.eggRate~=nil and formatNumber(data.eggRate) or "Wait..."))
    local count=data.boothCount~=nil and tostring(data.boothCount) or "—"
    local capacity=data.boothCapacity~=nil and tostring(data.boothCapacity) or "?"
    setText(right[3],"Booth boxes: "..count.." / "..capacity)
    setText(right[4],"Decor: "..(data.decorPercent~=nil and formatNumber(data.decorPercent).."%" or "—"))
    setText(right[5],"Points: "..(data.points~=nil and formatNumber(data.points) or "—")..growthText(data.pointRate))
    setText(right[6],"Clan points: "..(data.clanPoints~=nil and formatNumber(data.clanPoints) or "—")..growthText(data.clanRate))
    local rank=data.rank and (data.rank>0 and "#"..tostring(data.rank) or "Unranked") or "Wait..."
    setText(right[7],"Rank: "..rank..growthText(data.rankRate and -data.rankRate))
    -- Tương thích event.lua cũ; bản mới cập nhật timer bằng lượt đọc riêng.
    if not features.Statistics.ReadBoostInfo then renderBoostInfo(data) end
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
    if type(statistics.ReadBoostInfo)=="function" then
        updateStatistic("Boosts",statistics.ReadBoostInfo,renderBoostInfo)
    end
end
local function startStatistics()
    if statsJob then return end
    local statistics=features.Statistics
    statsJob=task.defer(function()
        local now=os.clock()
        local nextInfo,nextInventory,nextBoost=now+2,now+5,now+1
        while not controller.stopped do
            local visible=panel.Visible
            local now=os.clock()
            if gui.Enabled then
                if visible and now>=nextBoost and type(statistics.ReadBoostInfo)=="function" then
                    nextBoost=now+1
                    updateStatistic("Boosts",statistics.ReadBoostInfo,renderBoostInfo)
                end
                if now>=nextInfo then
                    nextInfo=now+(visible and 2 or 10)
                    updateStatistic("Info1",statistics.ReadInfo1,renderInfo1)
                    updateStatistic("Info2",statistics.ReadInfo2,renderInfo2)
                end
                if visible and now>=nextInventory then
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
        if playMode=="normal" and id=="EventStoreOptimize" then value=false end
        self.value = value
        controlLabel.Text = value and "ON" or "Off"
        gradientFrom(value and greenTemplate or redTemplate,controlButton)
    end
    control:Set(feature.default==true)
    registry:Register(id,"toggle",control,function(on) feature.duy(on,features) end,
        {name=caption,tab="Functions"})
    registered[#registered+1] = id
    connections[#connections+1] = controlButton.Activated:Connect(function()
        registry:Set(id,not control.value)
    end)
end
local function createBoxLockDropdown()
    local id="EventStoreLockedBoxes"
    local feature=assert(features[id],"Missing feature: "..id)
    local options=feature.getOptions()
    local slot=group(list,id,0,0,338,66)
    slot.LayoutOrder=#list:GetChildren()
    local title=text(slot,"Boxes to lock",4,19,178,28,true)
    title.TextXAlignment=Enum.TextXAlignment.Left
    local selector,label=button(slot,greenTemplate,"ChooseBoxes","Select",190,4,140,58)
    selector.AnchorPoint=Vector2.new(1,0);selector.Position=UDim2.new(1,-6,0,4)
    local menu=frame(panel,"BoxLockOptions",0,0,390,320,true,2)
    menu.AnchorPoint=Vector2.new(0.5,0.5);menu.Position=UDim2.fromScale(0.5,0.5)
    menu.Visible=false;menu.ZIndex=50
    local scroll=Instance.new("ScrollingFrame")
    scroll.BackgroundTransparency=1;scroll.BorderSizePixel=0
    scroll.Position=UDim2.fromOffset(8,8);scroll.Size=UDim2.fromOffset(374,260)
    scroll.CanvasSize=UDim2.fromOffset(0,#options*44);scroll.ScrollBarThickness=6
    scroll.ZIndex=51;scroll.Parent=menu
    local control={value={},options=options,multiSelect=true}
    local labels={}
    function control:Set(values)
        assert(type(values)=="table","Choose boxes as a list")
        local selected={}
        for _,value in ipairs(values)do
            assert(table.find(options,value),"Unknown lockable box: "..tostring(value))
            if not table.find(selected,value)then selected[#selected+1]=value end
        end
        self.value=selected;label.Text=tostring(#selected).." selected"
        for value,itemLabel in pairs(labels)do
            itemLabel.Text=(table.find(selected,value)and "✓ "or "○ ")..value:gsub("MysteryStore ","")
        end
    end
    for index,value in ipairs(options)do
        local option,itemLabel=button(scroll,greenTemplate,"Box"..index,value,4,(index-1)*44,354,40)
        labels[value]=itemLabel
        connections[#connections+1]=option.Activated:Connect(function()
            local selected=table.clone(control.value);local at=table.find(selected,value)
            if at then table.remove(selected,at)else selected[#selected+1]=value end
            registry:Set(id,selected)
        end)
    end
    local close=button(menu,redTemplate,"CloseBoxOptions","Done",145,274,100,36)
    for _,child in ipairs(menu:GetDescendants())do if child:IsA("GuiObject")then child.ZIndex=52 end end
    connections[#connections+1]=close.Activated:Connect(function()menu.Visible=false end)
    connections[#connections+1]=selector.Activated:Connect(function()menu.Visible=not menu.Visible end)
    registry:Register(id,"dropdown",control,function(values)feature.duy(values)end,{name="Boxes to lock",tab="Functions"})
    registered[#registered+1]=id
    control:Set({})
end
-- BACKGROUND SETTINGS: API qua registry, không tạo nút.
local function registerBackground(id,feature)
 local control={value=false}
 function control:Set(value) assert(type(value)=="boolean");self.value=value end
 registry:Register(id,"toggle",control,function(on) feature.duy(on,features) end,
  {name=id,tab="Background"})
 registered[#registered+1]=id
end
-- [UI-14] STARTUP CONFIG — mặc định mới + launcher hiện tại, không phục hồi phiên cũ
local function finish()
    -- Luôn làm mới bảng trước khi áp cấu hình bật tính năng.
    refreshStatistics()
    -- Chỉ áp cấu hình sau khi đã tạo hết control, và đã hợp nhất override.
    local known, merged = {}, {}
    for id,value in pairs(settings.Defaults) do merged[id]=value end
    for _,entry in ipairs(registry:List()) do
        known[entry.id] = entry.type
        if features[entry.id]and features[entry.id].default~=nil then merged[entry.id]=features[entry.id].default end
    end
    local ok, problem = pcall(function()
        for _,key in ipairs({"controls","toggles","flags"}) do
            local values = launchConfig[key]
            if values~=nil then
                assert(type(values)=="table",key.." must be a table")
                for id,value in pairs(values) do
                    if retiredControls[id] then continue end
                    id=registry:Resolve(id)
                    assert(known[id] and known[id]~="button","Unknown config flag: "..tostring(id))
                    merged[id] = value
                end
            end
        end
        for id,value in pairs(groupedControls) do merged[id]=value end
        if playMode=="normal" then
            for id,kind in pairs(known) do
                if kind=="toggle" and (settings.Defaults[id]==nil or id:find("Optimize",1,true)) then
                    merged[id]=false
                end
            end
        end
        registry:Apply(merged)
        local actions={}
        for _,action in ipairs(launchConfig.actions or {}) do
            local id=type(action)=="table" and registry:Resolve(action.set)
            if playMode=="normal" and id and known[id]=="toggle"
                and (settings.Defaults[id]==nil or id:find("Optimize",1,true)) then continue end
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
    startStatistics()
    return controller
end

-- 5. KHAI BÁO CONTROL — thêm/sửa nút thường xuyên tại cuối file.
-- ============================================================================
-- [UI-15] EDIT HERE: KHAI BÁO NÚT — logic cùng tên đặt trong event 1.lua
-- BACKGROUND: không có nút; tải độc lập từ repo này.
configureBackground(registerBackground)
-- EVENT STORE
createToggle("EventStoreFastFarm","Event Fast Farm")
createToggle("EventStoreAutoRainbowChest","Auto Rainbow Chest")
createToggle("EventStoreAutoGumball","Auto Gumball Machine")
createToggle("EventStoreAutoRegister","Auto Upgrade Register")
createToggle("EventStoreAutoLevel","Auto Upgrade House")
createToggle("EventStoreAutoDecor","Auto Place Best Decor")
createBoxLockDropdown()
createToggle("EventStoreAutoLockBoxes","Auto Lock Boxes")
createToggle("EventStoreAutoStock","Auto Stock Booth")
createToggle("EventStoreVipOnly","Keep Box 7 / 8 / 9 Stocked")
createToggle("EventStoreAutoGift","Auto Open Event Gift")
createToggle("EventStoreAutoBoost","Auto Use Event Boost")
createToggle("EventStoreAutoMerchant","Auto Buy Decor")
createToggle("EventStoreAutoCombine","Auto Combine Boxes")
createToggle("EventStoreOptimize","Optimize Event")


-- Alias đăng ký sau control: cùng registry, không thêm nút/worker trùng.
for group,fields in pairs(CONTROL_GROUPS) do
    for key,id in pairs(fields) do registry:Alias(group.."."..key,id) end
end

-- Hoàn tất: áp launcher hiện tại và hiện giao diện.
return finish()
end

-- [UI-16] BOOTSTRAP GUARD — lỗi khởi tạo phải dọn bản chưa hoàn tất
local built, result = pcall(buildUI)
if not built then stop(); error(result) end
return result
