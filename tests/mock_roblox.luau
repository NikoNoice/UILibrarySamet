--[[
    Minimal Roblox environment for running Canvas.lua under the standalone
    Luau CLI. Instances only accept property names listed in PROPERTIES, so a
    misspelled property fails the tests instead of failing in game.
]]

local rawTypeof = typeof

local function datatype(name)
    local mt = { __type = name }
    mt.__index = mt
    return mt
end

function typeof(value)
    if type(value) == "table" then
        local mt = getmetatable(value)
        if type(mt) == "table" and rawget(mt, "__type") then
            return mt.__type
        end
    end
    return rawTypeof(value)
end

-- Vector2 --------------------------------------------------------------------
local V2 = { __type = "Vector2" }
Vector2 = {}
function Vector2.new(x, y)
    return setmetatable({ X = x or 0, Y = y or 0 }, V2)
end
V2.__index = function(self, key)
    if key == "Magnitude" then
        return math.sqrt(self.X ^ 2 + self.Y ^ 2)
    elseif key == "Unit" then
        local m = math.sqrt(self.X ^ 2 + self.Y ^ 2)
        return Vector2.new(self.X / m, self.Y / m)
    end
    return V2[key]
end
V2.__eq = function(a, b)
    return a.X == b.X and a.Y == b.Y
end
V2.__add = function(a, b)
    return Vector2.new(a.X + b.X, a.Y + b.Y)
end
V2.__sub = function(a, b)
    return Vector2.new(a.X - b.X, a.Y - b.Y)
end
V2.__mul = function(a, b)
    if type(a) == "number" then
        a, b = b, a
    end
    if type(b) == "number" then
        return Vector2.new(a.X * b, a.Y * b)
    end
    return Vector2.new(a.X * b.X, a.Y * b.Y)
end
V2.__tostring = function(self)
    return string.format("Vector2(%g, %g)", self.X, self.Y)
end
function V2.Lerp(a, b, t)
    return Vector2.new(a.X + (b.X - a.X) * t, a.Y + (b.Y - a.Y) * t)
end
Vector2.zero = Vector2.new(0, 0)
Vector2.one = Vector2.new(1, 1)

-- Color3 ---------------------------------------------------------------------
local C3 = datatype("Color3")
Color3 = {}
function Color3.new(r, g, b)
    return setmetatable({ R = r or 0, G = g or 0, B = b or 0 }, C3)
end
function Color3.fromRGB(r, g, b)
    return Color3.new(r / 255, g / 255, b / 255)
end
function Color3.fromHSV(h, s, v)
    assert(h >= 0 and h <= 1 and s >= 0 and s <= 1 and v >= 0 and v <= 1, "fromHSV out of range")
    return Color3.new(h, s, v) -- colour accuracy doesn't matter for tests
end
C3.__eq = function(a, b)
    return a.R == b.R and a.G == b.G and a.B == b.B
end
function C3.Lerp(a, b, t)
    return Color3.new(a.R + (b.R - a.R) * t, a.G + (b.G - a.G) * t, a.B + (b.B - a.B) * t)
end

-- UDim / UDim2 ---------------------------------------------------------------
local UD = datatype("UDim")
UDim = {}
function UDim.new(scale, offset)
    return setmetatable({ Scale = scale or 0, Offset = offset or 0 }, UD)
end
UD.__eq = function(a, b)
    return a.Scale == b.Scale and a.Offset == b.Offset
end

local UD2 = datatype("UDim2")
UDim2 = {}
function UDim2.new(xs, xo, ys, yo)
    return setmetatable({ X = UDim.new(xs, xo), Y = UDim.new(ys, yo) }, UD2)
end
function UDim2.fromScale(x, y)
    return UDim2.new(x, 0, y, 0)
end
function UDim2.fromOffset(x, y)
    return UDim2.new(0, x, 0, y)
end
UD2.__eq = function(a, b)
    return a.X == b.X and a.Y == b.Y
end
UD2.__tostring = function(self)
    return string.format("UDim2(%g, %g, %g, %g)", self.X.Scale, self.X.Offset, self.Y.Scale, self.Y.Offset)
end

-- Sequences / Font -----------------------------------------------------------
local NSK = datatype("NumberSequenceKeypoint")
NumberSequenceKeypoint = {
    new = function(time, value)
        return setmetatable({ Time = time, Value = value }, NSK)
    end,
}
local NS = datatype("NumberSequence")
NumberSequence = {
    new = function(keypoints)
        local last = -1
        for _, keypoint in ipairs(keypoints) do
            assert(keypoint.Time > last, "NumberSequence keypoints must be increasing")
            last = keypoint.Time
        end
        assert(#keypoints <= 20, "too many keypoints")
        return setmetatable({ Keypoints = keypoints }, NS)
    end,
}
local CS = datatype("ColorSequence")
ColorSequence = {
    new = function(a, b)
        return setmetatable({ A = a, B = b or a }, CS)
    end,
}

local FontMT = datatype("Font")
FontMT.__eq = function(a, b)
    return a.Family == b.Family
end
Font = {
    fromEnum = function(item)
        assert(typeof(item) == "EnumItem", "Font.fromEnum expects an EnumItem")
        return setmetatable({ Family = item.Name }, FontMT)
    end,
}

-- Enum -----------------------------------------------------------------------
local EnumItemMT = datatype("EnumItem")
EnumItemMT.__tostring = function(self)
    return "Enum." .. self.EnumType .. "." .. self.Name
end
local enumCache = {}
Enum = setmetatable({}, {
    __index = function(_, enumName)
        local items = enumCache[enumName]
        if not items then
            items = setmetatable({}, {
                __index = function(self, itemName)
                    local item = setmetatable({ Name = itemName, EnumType = enumName }, EnumItemMT)
                    rawset(self, itemName, item)
                    return item
                end,
            })
            enumCache[enumName] = items
        end
        return items
    end,
})

-- Signals --------------------------------------------------------------------
local function Signal()
    local signal = { Handlers = {} }
    function signal:Connect(fn)
        local handlers = self.Handlers
        handlers[#handlers + 1] = fn
        return {
            Disconnect = function()
                for index, handler in ipairs(handlers) do
                    if handler == fn then
                        table.remove(handlers, index)
                        break
                    end
                end
            end,
        }
    end
    function signal:Fire(...)
        for _, handler in ipairs(table.clone(self.Handlers)) do
            handler(...)
        end
    end
    return signal
end

-- Instances ------------------------------------------------------------------
local GUI_OBJECT = {
    "Name", "Parent", "Position", "Size", "AnchorPoint", "Rotation", "Visible", "ZIndex",
    "BackgroundColor3", "BackgroundTransparency", "BorderSizePixel", "ClipsDescendants",
    "AutomaticSize", "AutoLocalize", "Active", "Selectable",
}

local function list(base, extra)
    local set = {}
    for _, name in ipairs(base) do
        set[name] = true
    end
    for _, name in ipairs(extra or {}) do
        set[name] = true
    end
    return set
end

local PROPERTIES = {
    Frame = list(GUI_OBJECT),
    TextLabel = list(GUI_OBJECT, {
        "Text", "TextSize", "FontFace", "TextColor3", "TextTransparency", "TextXAlignment",
        "TextYAlignment", "TextWrapped", "RichText", "TextStrokeTransparency", "TextStrokeColor3",
    }),
    ImageLabel = list(GUI_OBJECT, { "Image", "ImageColor3", "ImageTransparency", "ScaleType" }),
    UIStroke = list({ "Name", "Parent", "Enabled", "Color", "Thickness", "Transparency", "ApplyStrokeMode", "LineJoinMode" }),
    UICorner = list({ "Name", "Parent", "CornerRadius" }),
    UIGradient = list({ "Name", "Parent", "Color", "Rotation", "Transparency", "Offset", "Enabled" }),
    ScreenGui = list({
        "Name", "Parent", "ResetOnSpawn", "IgnoreGuiInset", "ScreenInsets", "ZIndexBehavior",
        "DisplayOrder", "ClipToDeviceSafeArea", "Enabled",
    }),
    Folder = list({ "Name", "Parent" }),
}

MockStats = { InstanceWrites = 0, InstancesCreated = 0, Destroyed = 0 }

local InstanceMT = { __type = "Instance" }
local InstanceMethods = {}

InstanceMT.__index = function(self, key)
    local props = rawget(self, "_props")
    local value = props[key]
    if value ~= nil then
        return value
    end
    local method = InstanceMethods[key]
    if method then
        return method
    end
    if key == "TextBounds" then
        local text = props.Text or ""
        local size = props.TextSize or 14
        return Vector2.new(#text * size * 0.5, text == "" and 0 or size)
    end
    if key == "AbsoluteSize" then
        return Vector2.new(0, 0)
    end
    if key == "ClassName" then
        return rawget(self, "_class")
    end
    return nil
end

InstanceMT.__newindex = function(self, key, value)
    local class = rawget(self, "_class")
    if rawget(self, "_destroyed") then
        error("attempt to set " .. key .. " on a destroyed " .. class, 2)
    end
    local allowed = PROPERTIES[class]
    if allowed and not allowed[key] then
        error(string.format("%s is not a valid member of %s", tostring(key), class), 2)
    end
    if key == "Parent" then
        local old = rawget(self, "_props").Parent
        if old then
            old._children[self] = nil
        end
        if value then
            value._children[self] = true
        end
    end
    rawget(self, "_props")[key] = value
    MockStats.InstanceWrites += 1
end

InstanceMT.__tostring = function(self)
    return rawget(self, "_props").Name or rawget(self, "_class")
end

function InstanceMethods:Destroy()
    self.Parent = nil
    rawset(self, "_destroyed", true)
    MockStats.Destroyed += 1
end

function InstanceMethods:GetChildren()
    local children = {}
    for child in next, rawget(self, "_children") do
        children[#children + 1] = child
    end
    return children
end

function InstanceMethods:GetPropertyChangedSignal(name)
    local signals = rawget(self, "_signals")
    signals[name] = signals[name] or Signal()
    return signals[name]
end

function InstanceMethods:WaitForChild(name)
    for child in next, rawget(self, "_children") do
        if child.Name == name then
            return child
        end
    end
    error("WaitForChild would yield forever: " .. name)
end

Instance = {
    new = function(className)
        MockStats.InstancesCreated += 1
        return setmetatable({
            _class = className,
            _props = { Name = className },
            _children = {},
            _signals = {},
        }, InstanceMT)
    end,
}

-- Services -------------------------------------------------------------------
local HiddenUI = Instance.new("Folder")
HiddenUI.Name = "HiddenUI"

local Camera = { ViewportSize = Vector2.new(1000, 500) }

local Services = {
    RunService = { RenderStepped = Signal() },
    TweenService = {
        GetValue = function(_, alpha)
            return alpha -- linear easing is enough for tests
        end,
    },
    TextService = {
        GetTextSize = function(_, text, size)
            return Vector2.new(#text * size * 0.5, size)
        end,
    },
    Players = { LocalPlayer = {} },
    CoreGui = Instance.new("Folder"),
    Workspace = { CurrentCamera = Camera },
}

game = {
    GetService = function(_, name)
        return assert(Services[name], "unknown service " .. name)
    end,
}

local GlobalEnv = {}
getgenv = function()
    return GlobalEnv
end

gethui = function()
    return HiddenUI
end

-- Fake clock so tweens can be tested deterministically.
FakeClock = 0
os = setmetatable({
    clock = function()
        return FakeClock
    end,
}, { __index = os })

-- task.defer queues; RunDeferred() drains the queue (like the engine does
-- at the end of each resumption point).
local deferred = {}
task = {
    defer = function(fn, ...)
        deferred[#deferred + 1] = { fn, ... }
    end,
    spawn = function(fn, ...)
        fn(...)
    end,
}

function RunDeferred()
    while #deferred > 0 do
        local job = table.remove(deferred, 1)
        job[1](table.unpack(job, 2))
    end
end

function DeferredCount()
    return #deferred
end

Warnings = {}
warn = function(...)
    local parts = {}
    for index = 1, select("#", ...) do
        parts[index] = tostring((select(index, ...)))
    end
    Warnings[#Warnings + 1] = table.concat(parts, " ")
end

Mock = {
    HiddenUI = HiddenUI,
    Camera = Camera,
    Services = Services,
    Signal = Signal,
}

-- Vector3 / CFrame (just enough for the indicator test) ----------------------
local V3 = datatype("Vector3")
Vector3 = {}
function Vector3.new(x, y, z)
    return setmetatable({ X = x or 0, Y = y or 0, Z = z or 0 }, V3)
end
V3.__index = function(self, key)
    if key == "Magnitude" then
        return math.sqrt(self.X ^ 2 + self.Y ^ 2 + self.Z ^ 2)
    end
    return V3[key]
end
V3.__add = function(a, b)
    return Vector3.new(a.X + b.X, a.Y + b.Y, a.Z + b.Z)
end
V3.__sub = function(a, b)
    return Vector3.new(a.X - b.X, a.Y - b.Y, a.Z - b.Z)
end
V3.__mul = function(a, b)
    if type(b) == "number" then
        return Vector3.new(a.X * b, a.Y * b, a.Z * b)
    end
    return Vector3.new(a.X * b.X, a.Y * b.Y, a.Z * b.Z)
end
V3.__div = function(a, b)
    return Vector3.new(a.X / b, a.Y / b, a.Z / b)
end

local CF = datatype("CFrame")
CFrame = {}
function CFrame.new(x, y, z)
    return setmetatable({ Position = Vector3.new(x, y, z) }, CF)
end
CF.__mul = function(cf, v)
    return cf.Position + v -- translation only
end

-- Workspace, camera projection, local player, input ---------------------------
local WorkspaceService = Services.Workspace
WorkspaceService.Children = {}
WorkspaceService.DescendantAdded = Signal()
WorkspaceService.DescendantRemoving = Signal()
function WorkspaceService:GetDescendants()
    local list = {}
    local function walk(node)
        for _, child in ipairs(node.Children or {}) do
            table.insert(list, child)
            walk(child)
        end
    end
    walk(self)
    return list
end
workspace = WorkspaceService

-- Camera at (0, 0, 20) looking towards -Z; 10 px per stud.
Camera.CFrame = CFrame.new(0, 0, 20)
function Camera:WorldToViewportPoint(point)
    local depth = 20 - point.Z
    return Vector3.new(500 + point.X * 10, 250 - point.Y * 10, depth), depth > 0
end

local LocalPlayer = Services.Players.LocalPlayer
LocalPlayer.Name = "Tester"
LocalPlayer.DisplayName = "Tester"
LocalPlayer.CharacterAdded = Signal()
function Services.Players:GetPlayerFromCharacter(model)
    if model == LocalPlayer.Character then
        return LocalPlayer
    end
    return model.IsOtherPlayer and {} or nil
end

Services.UserInputService = { InputBegan = Signal() }

function game:HttpGet(url)
    HttpRequests = (HttpRequests or 0) + 1
    if string.find(url, "NikoNoice/Canvas/") then
        return "404: Not Found" -- not renamed yet
    end
    return "-- Canvas.lua source"
end

-- loadstring("-- Canvas.lua source") hands back the Canvas loader.
loadstring = function(source)
    assert(source == "-- Canvas.lua source", "unexpected source: " .. tostring(source))
    return LoadCanvas
end

-- Fake humanoid models.
local function fakeClass(className, props)
    props.ClassName = className
    props.Children = props.Children or {}
    function props:IsA(name)
        return self.ClassName == name
    end
    function props:FindFirstChild(name)
        for _, child in ipairs(self.Children) do
            if child.Name == name then
                return child
            end
        end
        return nil
    end
    function props:FindFirstChildOfClass(name)
        for _, child in ipairs(self.Children) do
            if child.ClassName == name then
                return child
            end
        end
        return nil
    end
    function props:WaitForChild(name)
        return self:FindFirstChild(name)
    end
    return props
end

function MakeRig(name, position, options)
    options = options or {}
    local root = fakeClass("Part", { Name = "HumanoidRootPart", Position = position })
    local humanoid = fakeClass("Humanoid", { Name = "Humanoid", Health = options.Health or 100, MaxHealth = 100 })
    local model = fakeClass("Model", { Name = name, Children = { root, humanoid }, IsOtherPlayer = options.OtherPlayer })
    root.Parent, humanoid.Parent = model, model
    function model:GetBoundingBox()
        return CFrame.new(position.X, position.Y, position.Z), Vector3.new(4, 5, 2)
    end
    model.Parent = WorkspaceService
    table.insert(WorkspaceService.Children, model)
    return model, humanoid
end
