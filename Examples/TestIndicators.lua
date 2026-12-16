--[[
    Canvas test: indicators on your own character and on NPCs.

    Run in an executor:
        loadstring(game:HttpGet("https://raw.githubusercontent.com/NikoNoice/Canvas/main/Examples/TestIndicators.lua"))()

    Draws 2D boxes (full or corner style), names, distance and health bars on
    your own character (visible in third person) and on non-player models
    with a Humanoid, plus a stats HUD. Other players are not tracked.

    Keys:
      B    full / corner boxes
      N    names and distance
      H    health bars
      J    demo health (animates the bars so you can see them change)
      V    hide / show everything
      End  unload
]]

--------------------------------------------------------------------------------
-- Load Canvas
--------------------------------------------------------------------------------

local SOURCES = {
    "https://raw.githubusercontent.com/NikoNoice/Canvas/main/Canvas.lua",
    "https://raw.githubusercontent.com/NikoNoice/UILibrarySamet/main/Canvas.lua",
}

local function loadCanvas()
    local problems = {}
    for _, url in ipairs(SOURCES) do
        -- game:HttpGet must be called with ':' inside the pcall; some
        -- executors error on the bare game.HttpGet lookup.
        local ok, source = pcall(function()
            return game:HttpGet(url)
        end)
        if not ok then
            table.insert(problems, url .. " -> download failed: " .. tostring(source))
        elseif type(source) ~= "string" or source:find("^%s*404") then
            table.insert(problems, url .. " -> not found")
        else
            local chunk, compileError = loadstring(source)
            if not chunk then
                error("[Canvas test] Canvas.lua did not compile: " .. tostring(compileError), 0)
            end
            local started, result = pcall(chunk)
            if not started then
                error("[Canvas test] Canvas.lua failed to start: " .. tostring(result), 0)
            end
            return result
        end
    end
    error("[Canvas test] could not download Canvas.lua:\n" .. table.concat(problems, "\n"), 0)
end

local env = getgenv and getgenv() or _G

-- Running the script again replaces the previous run.
if env.CanvasTest then
    pcall(env.CanvasTest.Unload)
end

local Canvas = loadCanvas()

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local LocalPlayer = Players.LocalPlayer

--------------------------------------------------------------------------------
-- Settings
--------------------------------------------------------------------------------

local Settings = {
    Enabled = true,
    BoxStyle = "Corner", -- "Corner" or "Full"
    Names = true,
    Health = true,
    DemoHealth = true, -- fake animated health so the bar can be seen changing
    Self = true, -- your own character (third person)
    NPCs = true, -- non-player models with a Humanoid
    MaxDistance = 1000,
    CornerFraction = 0.25,
    BoxColor = Color3.fromRGB(255, 255, 255),
    SelfColor = Color3.fromRGB(120, 200, 255),
    OutlineColor = Color3.fromRGB(0, 0, 0),
    NameColor = Color3.fromRGB(255, 255, 255),
    DistanceColor = Color3.fromRGB(190, 190, 190),
    TextSize = 14,
    HealthBarWidth = 3,
    HealthBarGap = 4,
}

local camera = workspace.CurrentCamera
local indicators = {} -- model -> indicator
local connections = {}

--------------------------------------------------------------------------------
-- Indicator objects
--------------------------------------------------------------------------------

local function newIndicator(model, humanoid, label, color)
    -- Everything sits in a Group placed at the box's top-left corner, so the
    -- children use box-relative coordinates and hide/show together.
    local group = Canvas.Group()

    local indicator = {
        Model = model,
        Humanoid = humanoid,
        Group = group,
        ShownHealth = 1,
        Phase = math.random() * math.pi * 2,
    }

    indicator.Box = group:Add(Canvas.new("Square", {
        Thickness = 1,
        Outline = true,
        OutlineColor = Settings.OutlineColor,
        Color = color,
        ZIndex = 2,
    }))

    -- Corner outlines are separate thicker black lines below the coloured
    -- ones, so where two corner lines meet no outline covers a colour.
    indicator.CornerOutlines, indicator.Corners = {}, {}
    for index = 1, 8 do
        indicator.CornerOutlines[index] = group:Add(Canvas.new("Line", {
            Thickness = 3,
            Color = Settings.OutlineColor,
            ZIndex = 1,
        }))
        indicator.Corners[index] = group:Add(Canvas.new("Line", {
            Thickness = 1,
            Color = color,
            ZIndex = 2,
        }))
    end

    indicator.Name = group:Add(Canvas.new("Text", {
        Text = label,
        Center = true,
        Outline = true,
        Size = Settings.TextSize,
        Color = Settings.NameColor,
        ZIndex = 3,
    }))

    indicator.Distance = group:Add(Canvas.new("Text", {
        Center = true,
        Outline = true,
        Size = Settings.TextSize - 2,
        Color = Settings.DistanceColor,
        ZIndex = 3,
    }))

    indicator.HealthBack = group:Add(Canvas.new("Square", {
        Filled = true,
        Color = Color3.new(0, 0, 0),
        Transparency = 0.6,
        Outline = true,
        OutlineColor = Settings.OutlineColor,
        ZIndex = 1,
    }))

    indicator.HealthFill = group:Add(Canvas.new("Square", {
        Filled = true,
        ZIndex = 2,
    }))

    return indicator
end

--------------------------------------------------------------------------------
-- Projection
--------------------------------------------------------------------------------

local CORNER_SIGNS = {}
for _, x in ipairs({ -1, 1 }) do
    for _, y in ipairs({ -1, 1 }) do
        for _, z in ipairs({ -1, 1 }) do
            table.insert(CORNER_SIGNS, Vector3.new(x, y, z))
        end
    end
end

-- Screen rectangle around the model, or nil if any of it is behind the camera.
local function screenBounds(model)
    local cframe, size = model:GetBoundingBox()
    local half = size / 2
    local minX, minY = math.huge, math.huge
    local maxX, maxY = -math.huge, -math.huge

    for _, sign in ipairs(CORNER_SIGNS) do
        local point = camera:WorldToViewportPoint(cframe * (half * sign))
        if point.Z <= 0 then
            return nil
        end
        minX, maxX = math.min(minX, point.X), math.max(maxX, point.X)
        minY, maxY = math.min(minY, point.Y), math.max(maxY, point.Y)
    end

    return math.floor(minX), math.floor(minY), math.ceil(maxX - minX), math.ceil(maxY - minY)
end

--------------------------------------------------------------------------------
-- Updating
--------------------------------------------------------------------------------

local function setCorner(indicator, index, from, to)
    local direction = (to - from).Unit
    indicator.Corners[index].From = from
    indicator.Corners[index].To = to
    indicator.CornerOutlines[index].From = from - direction
    indicator.CornerOutlines[index].To = to + direction
end

local function updateCorners(indicator, w, h, visible)
    for index = 1, 8 do
        indicator.Corners[index].Visible = visible
        indicator.CornerOutlines[index].Visible = visible
    end
    if not visible then
        return
    end

    local length = math.max(math.floor(math.min(w, h) * Settings.CornerFraction), 2)
    setCorner(indicator, 1, Vector2.new(0, 0), Vector2.new(length, 0))
    setCorner(indicator, 2, Vector2.new(0, 0), Vector2.new(0, length))
    setCorner(indicator, 3, Vector2.new(w, 0), Vector2.new(w - length, 0))
    setCorner(indicator, 4, Vector2.new(w, 0), Vector2.new(w, length))
    setCorner(indicator, 5, Vector2.new(0, h), Vector2.new(length, h))
    setCorner(indicator, 6, Vector2.new(0, h), Vector2.new(0, h - length))
    setCorner(indicator, 7, Vector2.new(w, h), Vector2.new(w - length, h))
    setCorner(indicator, 8, Vector2.new(w, h), Vector2.new(w, h - length))
end

local function healthFraction(indicator)
    if Settings.DemoHealth then
        return 0.55 + 0.45 * math.sin(os.clock() * 1.5 + indicator.Phase)
    end
    local humanoid = indicator.Humanoid
    return math.clamp(humanoid.Health / math.max(humanoid.MaxHealth, 1), 0, 1)
end

local function updateIndicator(indicator, deltaTime)
    local model, humanoid, group = indicator.Model, indicator.Humanoid, indicator.Group
    local isSelf = model == LocalPlayer.Character

    local root = model.PrimaryPart or model:FindFirstChild("HumanoidRootPart")
    local allowed = Settings.Enabled and (isSelf and Settings.Self or not isSelf and Settings.NPCs)
    if not allowed or not root or humanoid.Health <= 0 then
        group.Visible = false
        return
    end

    local distance = (camera.CFrame.Position - root.Position).Magnitude
    local x, y, w, h
    if distance <= Settings.MaxDistance then
        x, y, w, h = screenBounds(model)
    end
    if not x then
        group.Visible = false
        return
    end

    group.Visible = true
    group.Position = Vector2.new(x, y)

    -- Boxes
    local full = Settings.BoxStyle == "Full"
    indicator.Box.Visible = full
    if full then
        indicator.Box.Size = Vector2.new(w, h)
    end
    updateCorners(indicator, w, h, not full)

    -- Name and distance
    indicator.Name.Visible = Settings.Names
    indicator.Distance.Visible = Settings.Names
    if Settings.Names then
        indicator.Name.Position = Vector2.new(w / 2, -Settings.TextSize - 3)
        indicator.Distance.Text = string.format("%d studs", math.floor(distance))
        indicator.Distance.Position = Vector2.new(w / 2, h + 3)
    end

    -- Health bar (left of the box), eased towards the target value
    indicator.HealthBack.Visible = Settings.Health
    indicator.HealthFill.Visible = Settings.Health
    if Settings.Health then
        local shown = indicator.ShownHealth
        shown += (healthFraction(indicator) - shown) * math.min(deltaTime * 10, 1)
        indicator.ShownHealth = shown

        local barX = -(Settings.HealthBarGap + Settings.HealthBarWidth)
        local fillHeight = math.floor(h * shown + 0.5)
        indicator.HealthBack.Position = Vector2.new(barX, 0)
        indicator.HealthBack.Size = Vector2.new(Settings.HealthBarWidth, h)
        indicator.HealthFill.Position = Vector2.new(barX, h - fillHeight)
        indicator.HealthFill.Size = Vector2.new(Settings.HealthBarWidth, fillHeight)
        indicator.HealthFill.Color = Color3.fromHSV(shown * 0.33, 0.85, 1) -- red -> green
    end
end

--------------------------------------------------------------------------------
-- Tracking: your own character and NPCs (other players are skipped)
--------------------------------------------------------------------------------

local function track(model)
    if indicators[model] or not model:IsA("Model") then
        return
    end
    local isSelf = model == LocalPlayer.Character
    if not isSelf and Players:GetPlayerFromCharacter(model) then
        return
    end
    local humanoid = model:FindFirstChildOfClass("Humanoid")
    if not humanoid then
        return
    end
    local label = isSelf and (LocalPlayer.DisplayName .. " (you)") or model.Name
    indicators[model] = newIndicator(model, humanoid, label, isSelf and Settings.SelfColor or Settings.BoxColor)
end

local function untrack(model)
    local indicator = indicators[model]
    if indicator then
        indicator.Group:Remove() -- removes every child too
        indicators[model] = nil
    end
end

local function connect(signal, fn)
    local connection = signal:Connect(fn)
    table.insert(connections, connection)
    return connection
end

for _, descendant in ipairs(workspace:GetDescendants()) do
    if descendant:IsA("Humanoid") and descendant.Parent then
        track(descendant.Parent)
    end
end

connect(workspace.DescendantAdded, function(descendant)
    if descendant:IsA("Humanoid") then
        task.defer(function()
            if descendant.Parent then
                track(descendant.Parent)
            end
        end)
    end
end)

connect(workspace.DescendantRemoving, function(descendant)
    if indicators[descendant] then
        untrack(descendant)
    end
end)

connect(LocalPlayer.CharacterAdded, function(character)
    character:WaitForChild("Humanoid", 10)
    track(character)
end)

--------------------------------------------------------------------------------
-- Stats HUD
--------------------------------------------------------------------------------

local hud = Canvas.new("Text", {
    Position = Vector2.new(12, 64),
    Size = 14,
    Outline = true,
    Font = Enum.Font.RobotoMono,
    ZIndex = 10,
})

local hudTimer, frames, lastWrites = 0, 0, Canvas:GetStats().Writes

local function updateHud(deltaTime)
    hudTimer += deltaTime
    frames += 1
    if hudTimer < 0.5 then
        return
    end
    local stats = Canvas:GetStats()
    local count = 0
    for _ in pairs(indicators) do
        count += 1
    end
    hud.Text = string.format(
        "Canvas %s | %d fps | %d targets | %d objects | %d writes/s\n"
            .. "[B] %s boxes  [N] names  [H] health  [J] demo health: %s  [V] toggle  [End] unload",
        Canvas.Version,
        math.floor(frames / hudTimer),
        count,
        stats.Objects,
        math.floor((stats.Writes - lastWrites) / hudTimer),
        Settings.BoxStyle,
        Settings.DemoHealth and "on" or "off"
    )
    hudTimer, frames, lastWrites = 0, 0, stats.Writes
end

--------------------------------------------------------------------------------
-- Main loop, keys, unload
--------------------------------------------------------------------------------

local function unload()
    for _, connection in ipairs(connections) do
        connection:Disconnect()
    end
    table.clear(connections)
    for model in pairs(indicators) do
        untrack(model)
    end
    hud:Remove()
    if env.CanvasTest and env.CanvasTest.Unload == unload then
        env.CanvasTest = nil
    end
end

connect(RunService.RenderStepped, function(deltaTime)
    camera = workspace.CurrentCamera
    for _, indicator in pairs(indicators) do
        updateIndicator(indicator, deltaTime)
    end
    updateHud(deltaTime)
end)

connect(UserInputService.InputBegan, function(input, processed)
    if processed then
        return
    end
    local key = input.KeyCode
    if key == Enum.KeyCode.B then
        Settings.BoxStyle = Settings.BoxStyle == "Full" and "Corner" or "Full"
    elseif key == Enum.KeyCode.N then
        Settings.Names = not Settings.Names
    elseif key == Enum.KeyCode.H then
        Settings.Health = not Settings.Health
    elseif key == Enum.KeyCode.J then
        Settings.DemoHealth = not Settings.DemoHealth
    elseif key == Enum.KeyCode.V then
        Settings.Enabled = not Settings.Enabled
    elseif key == Enum.KeyCode.End then
        unload()
    end
end)

env.CanvasTest = { Unload = unload, Settings = Settings, Canvas = Canvas }
