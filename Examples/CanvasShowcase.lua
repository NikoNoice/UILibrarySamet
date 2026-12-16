-- Canvas showcase: shows every shape type, a group, tweens and a path.
--
-- Executor:
--   loadstring(game:HttpGet("https://raw.githubusercontent.com/NikoNoice/Canvas/main/Examples/CanvasShowcase.lua"))()
-- Roblox Studio: put Canvas.lua in a ModuleScript named "Canvas" in
-- ReplicatedStorage and run this as a LocalScript.

local SOURCES = {
    "https://raw.githubusercontent.com/NikoNoice/Canvas/main/Canvas.lua",
    "https://raw.githubusercontent.com/NikoNoice/UILibrarySamet/main/Canvas.lua",
}

local function loadCanvas()
    local module = game:GetService("ReplicatedStorage"):FindFirstChild("Canvas")
    if module and module:IsA("ModuleScript") then
        return require(module)
    end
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
                error("[Canvas showcase] Canvas.lua did not compile: " .. tostring(compileError), 0)
            end
            local started, result = pcall(chunk)
            if not started then
                error("[Canvas showcase] Canvas.lua failed to start: " .. tostring(result), 0)
            end
            return result
        end
    end
    error("[Canvas showcase] could not download Canvas.lua:\n" .. table.concat(problems, "\n"), 0)
end

local Canvas = loadCanvas()

local RunService = game:GetService("RunService")
local camera = workspace.CurrentCamera

-- Panel: a group so everything inside moves and fades together.
local panel = Canvas.Group({ Position = Vector2.new(40, 120) })

panel:Add(Canvas.new("Square", {
    Size = Vector2.new(260, 200),
    Filled = true,
    Rounding = 10,
    Color = Color3.fromRGB(20, 20, 28),
    Transparency = 0.9,
    Outline = true,
    OutlineColor = Color3.fromRGB(80, 80, 110),
}))

panel:Add(Canvas.new("Text", {
    Text = "Canvas " .. Canvas.Version,
    Position = Vector2.new(130, 12),
    Center = true,
    Size = 18,
    Outline = true,
}))

panel:Add(Canvas.new("Square", {
    Position = Vector2.new(20, 50),
    Size = Vector2.new(100, 60),
    Filled = true,
    Rounding = 6,
    Gradient = ColorSequence.new(Color3.fromRGB(255, 90, 120), Color3.fromRGB(90, 140, 255)),
}))

panel:Add(Canvas.new("Circle", {
    Position = Vector2.new(190, 80),
    Radius = 30,
    Thickness = 3,
    Color = Color3.fromRGB(120, 255, 170),
    Outline = true,
}))

panel:Add(Canvas.new("Triangle", {
    PointA = Vector2.new(30, 180),
    PointB = Vector2.new(110, 180),
    PointC = Vector2.new(70, 125),
    Filled = true,
    Color = Color3.fromRGB(255, 200, 80),
}))

local wave = panel:Add(Canvas.new("Path", {
    Thickness = 2,
    Color = Color3.fromRGB(150, 200, 255),
}))

-- Crosshair in the middle of the screen (lines with outlines and round caps).
local crosshair = {}
for index = 1, 4 do
    crosshair[index] = Canvas.new("Line", {
        Thickness = 2,
        Rounded = true,
        Outline = true,
        ZIndex = 5,
    })
end

-- Slide the panel in.
panel.Transparency = 0
panel.Position = Vector2.new(-300, 120)
panel:Tween({ Position = Vector2.new(40, 120), Transparency = 1 }, 0.6, Enum.EasingStyle.Quint)

local connection = RunService.RenderStepped:Connect(function()
    local t = os.clock()

    -- Animated sine wave.
    local points = table.create(40)
    for index = 1, 40 do
        local x = 140 + (index - 1) * 3
        points[index] = Vector2.new(x, 160 + math.sin(t * 4 + index * 0.35) * 14)
    end
    wave.Points = points

    -- Spinning crosshair.
    local center = camera.ViewportSize / 2
    for index, line in ipairs(crosshair) do
        local angle = t + index * math.pi / 2
        local direction = Vector2.new(math.cos(angle), math.sin(angle))
        line.From = center + direction * 6
        line.To = center + direction * 16
    end
end)

-- Existing Drawing scripts work too:
local legacy = Canvas.Drawing.new("Text")
legacy.Text = "Drawing-compatible text"
legacy.Position = Vector2.new(40, 340)
legacy.Size = 16
legacy.Outline = true
legacy.Visible = true

task.delay(15, function()
    connection:Disconnect()
    Canvas:Clear()
    print("Canvas stats:", Canvas:GetStats().Writes, "engine writes")
end)
