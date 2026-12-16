--[[
    Canvas test: target indicators on NPC rigs, for Roblox Studio.

    Shows 2D boxes (full or corner style), names, distance and animated
    health bars on every non-player model with a Humanoid, plus a stats HUD
    (FPS, Canvas objects, engine writes per second).

    Setup:
      1. ReplicatedStorage: add a ModuleScript named "Canvas" and paste
         Canvas.lua into it.
      2. StarterPlayer > StarterPlayerScripts: add a LocalScript and paste
         this file into it.
      3. ServerScriptService: add a Script and paste NPCDriver.server.lua
         into it (walks the rigs around and changes their health).
      4. Avatar tab > Rig Builder: insert a few rigs into Workspace.
      5. Press Play.

    Keys:
      B  switch between full and corner boxes
      N  toggle names and distance
      H  toggle health bars
      V  hide / show everything
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Canvas = require(ReplicatedStorage:WaitForChild("Canvas"))

local Settings = {
    Enabled = true,
    BoxStyle = "Corner", -- "Corner" or "Full"
    Names = true,
    Health = true,
    MaxDistance = 1000,
    CornerFraction = 0.25, -- corner length as a fraction of the box's shorter side
    BoxColor = Color3.fromRGB(255, 255, 255),
    OutlineColor = Color3.fromRGB(0, 0, 0),
    NameColor = Color3.fromRGB(255, 255, 255),
    DistanceColor = Color3.fromRGB(190, 190, 190),
    TextSize = 14,
    HealthBarWidth = 3,
    HealthBarGap = 4,
}

local camera = workspace.CurrentCamera
local indicators = {} -- model -> indicator

--------------------------------------------------------------------------------
-- Indicator objects
--------------------------------------------------------------------------------

local function newIndicator(model, humanoid)
    -- Everything sits in a Group placed at the box's top-left corner, so the
    -- children use box-relative coordinates and hide/show together.
    local group = Canvas.Group()

    local indicator = {
        Model = model,
        Humanoid = humanoid,
        Group = group,
        ShownHealth = humanoid.Health / math.max(humanoid.MaxHealth, 1),
    }

    indicator.Box = group:Add(Canvas.new("Square", {
        Thickness = 1,
        Outline = true,
        OutlineColor = Settings.OutlineColor,
        Color = Settings.BoxColor,
        ZIndex = 2,
    }))

    -- Corner boxes: outlines are separate thicker black lines drawn below
    -- the coloured lines, so where two corner lines meet, one line's outline
    -- never covers the other line's colour.
    indicator.CornerOutlines, indicator.Corners = {}, {}
    for index = 1, 8 do
        indicator.CornerOutlines[index] = group:Add(Canvas.new("Line", {
            Thickness = 3,
            Color = Settings.OutlineColor,
            ZIndex = 1,
        }))
        indicator.Corners[index] = group:Add(Canvas.new("Line", {
            Thickness = 1,
            Color = Settings.BoxColor,
            ZIndex = 2,
        }))
    end

    indicator.Name = group:Add(Canvas.new("Text", {
        Text = model.Name,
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

-- Screen-space rectangle around the model, or nil if any part of it is
-- behind the camera.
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
    -- extend the outline 1px past both ends so the line is fully framed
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

local function updateIndicator(indicator, deltaTime)
    local model, humanoid, group = indicator.Model, indicator.Humanoid, indicator.Group

    local root = model.PrimaryPart or model:FindFirstChild("HumanoidRootPart")
    if not Settings.Enabled or not root or humanoid.Health <= 0 then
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

    -- Health bar (left of the box), eased towards the real value
    indicator.HealthBack.Visible = Settings.Health
    indicator.HealthFill.Visible = Settings.Health
    if Settings.Health then
        local target = math.clamp(humanoid.Health / math.max(humanoid.MaxHealth, 1), 0, 1)
        local shown = indicator.ShownHealth
        shown += (target - shown) * math.min(deltaTime * 10, 1)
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
-- Tracking NPC models (player characters are skipped)
--------------------------------------------------------------------------------

local function track(model)
    if indicators[model] or not model:IsA("Model") or Players:GetPlayerFromCharacter(model) then
        return
    end
    local humanoid = model:FindFirstChildOfClass("Humanoid")
    if humanoid then
        indicators[model] = newIndicator(model, humanoid)
    end
end

local function untrack(model)
    local indicator = indicators[model]
    if indicator then
        indicator.Group:Remove() -- removes every child too
        indicators[model] = nil
    end
end

for _, descendant in ipairs(workspace:GetDescendants()) do
    if descendant:IsA("Humanoid") and descendant.Parent then
        track(descendant.Parent)
    end
end

workspace.DescendantAdded:Connect(function(descendant)
    if descendant:IsA("Humanoid") then
        task.defer(function()
            if descendant.Parent then
                track(descendant.Parent)
            end
        end)
    end
end)

workspace.DescendantRemoving:Connect(function(descendant)
    if indicators[descendant] then
        untrack(descendant)
    end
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
        "Canvas %s | %d fps | %d targets | %d objects | %d writes/s\n[B] %s boxes  [N] names  [H] health  [V] toggle",
        Canvas.Version,
        math.floor(frames / hudTimer),
        count,
        stats.Objects,
        math.floor((stats.Writes - lastWrites) / hudTimer),
        Settings.BoxStyle
    )
    hudTimer, frames, lastWrites = 0, 0, stats.Writes
end

--------------------------------------------------------------------------------
-- Main loop and keys
--------------------------------------------------------------------------------

RunService.RenderStepped:Connect(function(deltaTime)
    camera = workspace.CurrentCamera
    for _, indicator in pairs(indicators) do
        updateIndicator(indicator, deltaTime)
    end
    updateHud(deltaTime)
end)

UserInputService.InputBegan:Connect(function(input, processed)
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
    elseif key == Enum.KeyCode.V then
        Settings.Enabled = not Settings.Enabled
    end
end)
