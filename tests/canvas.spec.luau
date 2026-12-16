--[[
    Canvas tests. Run with:  tests/run.sh
    (concatenates mock_roblox.luau + Canvas.lua + this file and runs it with
    the standalone Luau CLI)
]]

local Canvas = LoadCanvas()
local Internal = Canvas.Internal
local Drawing = Canvas.Drawing

local passed, failed = 0, 0
local EPS = 1e-6

local function test(name, fn)
    local ok, err = pcall(fn)
    if ok then
        passed += 1
        print("  ok   " .. name)
    else
        failed += 1
        print("  FAIL " .. name .. "\n       " .. tostring(err))
    end
end

local function near(a, b, eps)
    return math.abs(a - b) <= (eps or EPS)
end

local function expectNear(actual, expected, label, eps)
    if not near(actual, expected, eps) then
        error(string.format("%s: expected %.6f, got %.6f", label, expected, actual), 2)
    end
end

local function expectEq(actual, expected, label)
    if actual ~= expected then
        error(string.format("%s: expected %s, got %s", label, tostring(expected), tostring(actual)), 2)
    end
end

local function flush()
    RunDeferred()
end

local function state(object)
    return Internal.State(object)
end

local W, H = Internal.Viewport()

-- Converts a part's Position/Size (viewport scale) back to pixels.
local function pixels(instance)
    local p, s = instance.Position, instance.Size
    return p.X.Scale * W, p.Y.Scale * H, s.X.Scale * W, s.Y.Scale * H
end

print("Canvas " .. Canvas.Version .. " tests (viewport " .. W .. "x" .. H .. ")")

test("root ScreenGui is parented to gethui()", function()
    expectEq(Internal.Root.i.Parent, Mock.HiddenUI, "root parent")
    expectEq(Internal.Root.i.IgnoreGuiInset, true, "IgnoreGuiInset")
end)

test("viewport falls back to camera size", function()
    expectEq(W, 1000, "width")
    expectEq(H, 500, "height")
end)

test("horizontal line geometry", function()
    local line = Canvas.new("Line", { From = Vector2.new(100, 100), To = Vector2.new(300, 100), Thickness = 4 })
    flush()
    local main = state(line).Parts.Main.i
    local x, y, w, h = pixels(main)
    expectNear(x, 200, "center x")
    expectNear(y, 100, "center y")
    expectNear(w, 200, "length")
    expectNear(h, 4, "thickness")
    expectNear(main.Rotation, 0, "rotation")
    expectEq(state(line).Container.i.Visible, true, "visible")
    line:Remove()
end)

test("diagonal line rotation and length", function()
    local line = Canvas.new("Line", { From = Vector2.new(0, 0), To = Vector2.new(100, 100) })
    flush()
    local main = state(line).Parts.Main.i
    local _, _, w = pixels(main)
    expectNear(main.Rotation, 45, "rotation")
    expectNear(w, math.sqrt(2) * 100, "length", 1e-4)
    line:Remove()
end)

test("rounded line extends by thickness and gets a UICorner", function()
    local line = Canvas.new("Line", { From = Vector2.new(10, 10), To = Vector2.new(110, 10), Thickness = 6, Rounded = true })
    flush()
    local main = state(line).Parts.Main
    local _, _, w = pixels(main.i)
    expectNear(w, 106, "length with caps")
    expectEq(main.Corner.i.Parent, main.i, "corner parented")
    line.Rounded = false
    flush()
    expectEq(main.Corner.i.Parent, nil, "corner removed")
    line:Remove()
end)

test("line outline is a thicker frame behind", function()
    local line = Canvas.new("Line", { From = Vector2.new(10, 10), To = Vector2.new(110, 10), Thickness = 2, Outline = true })
    flush()
    local parts = state(line).Parts
    local _, _, w, h = pixels(parts.Outline.i)
    expectNear(w, 102, "outline length")
    expectNear(h, 4, "outline thickness")
    expectEq(parts.Outline.i.ZIndex < parts.Main.i.ZIndex, true, "outline behind")
    line:Remove()
end)

test("writes are batched: many sets -> one render", function()
    local line = Canvas.new("Line", { From = Vector2.new(0, 0), To = Vector2.new(10, 10) })
    flush()
    local renders = Internal.Stats.Renders
    for index = 1, 50 do
        line.To = Vector2.new(index, index)
    end
    expectEq(DeferredCount(), 1, "one deferred flush scheduled")
    flush()
    expectEq(Internal.Stats.Renders - renders, 1, "renders")
    local main = state(line).Parts.Main.i
    local x = pixels(main)
    expectNear(x, 25, "final center x")
    line:Remove()
end)

test("unchanged values cause zero engine writes", function()
    local box = Canvas.new("Square", { Position = Vector2.new(10, 10), Size = Vector2.new(50, 50) })
    flush()
    local writes = MockStats.InstanceWrites
    box.Position = Vector2.new(10, 10) -- same value
    flush()
    expectEq(MockStats.InstanceWrites - writes, 0, "writes for same value")
    box.Color = Color3.new(1, 0, 0)
    flush()
    expectEq(MockStats.InstanceWrites - writes, 1, "writes for color change")
    box:Remove()
end)

test("Drawing.new objects start hidden like Drawing", function()
    local square = Drawing.new("Square")
    flush()
    expectEq(square.Visible, false, "Visible prop")
    expectEq(state(square).Container.i.Visible, false, "container hidden")
    square.Size = Vector2.new(10, 10)
    square.Visible = true
    flush()
    expectEq(state(square).Container.i.Visible, true, "container shown")
    square:Remove()
end)

test("unfilled square: stroke centred on the edge", function()
    local box = Canvas.new("Square", { Position = Vector2.new(100, 100), Size = Vector2.new(50, 40), Thickness = 4 })
    flush()
    local main = state(box).Parts.Main
    local x, y, w, h = pixels(main.i)
    expectNear(x, 102, "x")
    expectNear(y, 102, "y")
    expectNear(w, 46, "w")
    expectNear(h, 36, "h")
    expectEq(main.Stroke.i.Thickness, 4, "stroke thickness")
    expectEq(main.Stroke.i.Enabled, true, "stroke enabled")
    expectEq(main.i.BackgroundTransparency, 1, "no fill")
    box:Remove()
end)

test("filled square with outline uses the stroke as outline", function()
    local box = Canvas.new("Square", {
        Position = Vector2.new(0, 0),
        Size = Vector2.new(20, 20),
        Filled = true,
        Outline = true,
        OutlineThickness = 2,
        Transparency = 0.5,
    })
    flush()
    local main = state(box).Parts.Main
    expectNear(main.i.BackgroundTransparency, 0.5, "fill transparency")
    expectEq(main.Stroke.i.Thickness, 2, "outline thickness")
    expectEq(main.Stroke.i.Color, Color3.new(0, 0, 0), "outline colour")
    box:Remove()
end)

test("unfilled square outline: outer and inner rings", function()
    local box = Canvas.new("Square", {
        Position = Vector2.new(100, 100),
        Size = Vector2.new(60, 60),
        Thickness = 2,
        Outline = true,
        OutlineThickness = 1,
    })
    flush()
    local parts = state(box).Parts
    expectEq(parts.Outer.i.Visible, true, "outer visible")
    expectEq(parts.Outer.Stroke.i.Thickness, 3, "outer stroke")
    local x, _, w = pixels(parts.Inner.i)
    expectNear(x, 102, "inner x")
    expectNear(w, 56, "inner w")
    box.Outline = false
    flush()
    expectEq(parts.Outer.i.Visible, false, "outer hidden")
    box:Remove()
end)

test("negative square size is normalised", function()
    local box = Canvas.new("Square", { Position = Vector2.new(100, 100), Size = Vector2.new(-50, -20), Filled = true })
    flush()
    local x, y, w, h = pixels(state(box).Parts.Main.i)
    expectNear(x, 50, "x")
    expectNear(y, 80, "y")
    expectNear(w, 50, "w")
    expectNear(h, 20, "h")
    box:Remove()
end)

test("rounding and gradient", function()
    local box = Canvas.new("Square", {
        Size = Vector2.new(100, 50),
        Filled = true,
        Rounding = 8,
        Gradient = ColorSequence.new(Color3.new(1, 0, 0), Color3.new(0, 0, 1)),
        GradientRotation = 90,
    })
    flush()
    local parts = state(box).Parts
    expectEq(parts.Main.Corner.i.Parent, parts.Main.i, "corner parented")
    expectEq(parts.Main.Corner.i.CornerRadius, UDim.new(0, 8), "radius")
    expectEq(parts.Gradient.i.Parent, parts.Main.i, "gradient on fill")
    expectEq(parts.Gradient.i.Rotation, 90, "gradient rotation")
    expectEq(parts.Main.i.BackgroundColor3, Color3.new(1, 1, 1), "white base under gradient")
    box.Filled = false
    flush()
    expectEq(parts.Gradient.i.Parent, parts.Main.Stroke.i, "gradient moves to stroke")
    box.Gradient = nil
    flush()
    expectEq(parts.Gradient.i.Parent, nil, "gradient removed")
    box:Remove()
end)

test("circle is a fully rounded box", function()
    local circle = Canvas.new("Circle", { Position = Vector2.new(200, 200), Radius = 50, Filled = true })
    flush()
    local main = state(circle).Parts.Main
    local x, y, w, h = pixels(main.i)
    expectNear(x, 150, "x")
    expectNear(y, 150, "y")
    expectNear(w, 100, "w")
    expectNear(h, 100, "h")
    expectEq(main.Corner.i.CornerRadius, UDim.new(1, 0), "full corner")
    circle.NumSides = 12 -- accepted, ignored
    circle:Remove()
end)

-- Rebuild the visible triangle of a right-triangle frame (right angle at the
-- frame's local top-left) in screen pixels.
local function triangleCorners(instance)
    local cx, cy, w, h = pixels(instance)
    local r = math.rad(instance.Rotation)
    local ux, uy = math.cos(r), math.sin(r)
    local vx, vy = -uy, ux
    local tlx, tly = cx - ux * w / 2 - vx * h / 2, cy - uy * w / 2 - vy * h / 2
    return {
        { tlx, tly },
        { tlx + ux * w, tly + uy * w },
        { tlx + vx * h, tly + vy * h },
    }, w * h / 2
end

local function triangleArea(a, b, c)
    return math.abs((b.X - a.X) * (c.Y - a.Y) - (c.X - a.X) * (b.Y - a.Y)) / 2
end

local function checkFilledTriangle(a, b, c)
    local tri = Canvas.new("Triangle", { PointA = a, PointB = b, PointC = c, Filled = true })
    flush()
    local fills = state(tri).Parts.Fills
    local area = 0
    local vertices = { a, b, c }
    local hits = { 0, 0, 0 }
    for index = 1, 2 do
        local part = fills[index]
        if part.i.Visible then
            local corners, pieceArea = triangleCorners(part.i)
            area += pieceArea
            -- the two non-right-angle corners must be original vertices,
            -- or the right-angle corner must coincide with one (degenerate piece)
            for k = 2, 3 do
                local found = false
                for v = 1, 3 do
                    if near(corners[k][1], vertices[v].X, 1e-4) and near(corners[k][2], vertices[v].Y, 1e-4) then
                        found = true
                        hits[v] += 1
                    end
                end
                if not found then
                    error(string.format("corner (%.3f, %.3f) is not a triangle vertex", corners[k][1], corners[k][2]))
                end
            end
        end
    end
    expectNear(area, triangleArea(a, b, c), "area", 1e-3)
    tri:Remove()
end

test("filled triangle decomposes exactly (acute)", function()
    checkFilledTriangle(Vector2.new(100, 300), Vector2.new(300, 300), Vector2.new(180, 120))
end)

test("filled triangle decomposes exactly (obtuse, any winding)", function()
    checkFilledTriangle(Vector2.new(400, 50), Vector2.new(50, 80), Vector2.new(120, 60))
    checkFilledTriangle(Vector2.new(50, 80), Vector2.new(400, 50), Vector2.new(120, 60))
end)

test("filled triangle decomposes exactly (right angle)", function()
    checkFilledTriangle(Vector2.new(0, 0), Vector2.new(100, 0), Vector2.new(0, 100))
end)

test("degenerate triangle hides fills", function()
    local tri = Canvas.new("Triangle", {
        PointA = Vector2.new(0, 0),
        PointB = Vector2.new(10, 10),
        PointC = Vector2.new(20, 20),
        Filled = true,
    })
    flush()
    local fills = state(tri).Parts.Fills
    expectEq(fills[1].i.Visible, false, "first hidden")
    expectEq(fills[2].i.Visible, false, "second hidden")
    tri:Remove()
end)

test("unfilled quad draws 4 edges; filled uses 4 fills", function()
    local quad = Canvas.new("Quad", {
        PointA = Vector2.new(10, 10),
        PointB = Vector2.new(110, 10),
        PointC = Vector2.new(110, 60),
        PointD = Vector2.new(10, 60),
    })
    flush()
    local parts = state(quad).Parts
    expectEq(#parts.Edges, 4, "edges")
    quad.Filled = true
    flush()
    expectEq(#parts.Fills, 4, "fills")
    for _, edge in ipairs(parts.Edges) do
        expectEq(edge.i.Visible, false, "edges hidden when filled")
    end
    quad:Remove()
end)

test("path segments grow and shrink", function()
    local path = Canvas.new("Path", {
        Points = { Vector2.new(0, 0), Vector2.new(50, 0), Vector2.new(50, 50), Vector2.new(0, 50) },
        Thickness = 2,
    })
    flush()
    local edges = state(path).Parts.Edges
    expectEq(#edges, 3, "open path segments")
    path.Closed = true
    flush()
    expectEq(edges[4].i.Visible, true, "closing segment")
    path:SetPoints({ Vector2.new(0, 0), Vector2.new(10, 10) })
    flush()
    expectEq(edges[1].i.Visible, true, "first kept")
    expectEq(edges[2].i.Visible, true, "closing segment of 2-point path")
    expectEq(edges[3].i.Visible, false, "extra hidden")
    local ok = pcall(function()
        path.Points = { 1, 2 }
    end)
    expectEq(ok, false, "non-Vector2 points rejected")
    path:Remove()
end)

test("text props, centring and outline", function()
    local text = Canvas.new("Text", {
        Text = "hello",
        Position = Vector2.new(100, 50),
        Size = 20,
        Center = true,
        Outline = true,
        Font = Drawing.Fonts.Monospace,
    })
    flush()
    local parts = state(text).Parts
    expectEq(parts.Label.i.Text, "hello", "text")
    expectEq(parts.Label.i.TextSize, 20, "size")
    expectEq(parts.Label.i.AnchorPoint, Vector2.new(0.5, 0), "centre anchor")
    expectEq(parts.Label.i.FontFace, Font.fromEnum(Enum.Font.RobotoMono), "font")
    expectEq(parts.Stroke.i.Enabled, true, "outline")
    text.Text = 123
    expectEq(text.Text, "123", "numbers coerced to string")
    text:Remove()
end)

test("TextBounds works on hidden text before the first frame", function()
    local text = Drawing.new("Text")
    text.Text = "abcd"
    text.Size = 10
    local bounds = text.TextBounds
    expectEq(bounds, Vector2.new(20, 10), "bounds")
    text:Remove()
end)

test("image Data is cached to a file via getcustomasset", function()
    local files = {}
    writefile = function(path, data)
        files[path] = data
    end
    isfile = function(path)
        return files[path] ~= nil
    end
    getcustomasset = function(path)
        return "rbxasset://custom/" .. path
    end
    local image = Drawing.new("Image")
    image.Data = "\137PNGfakeimagebytes"
    image.Size = Vector2.new(64, 64)
    image.Visible = true
    image.Rounding = 6
    flush()
    local label = state(image).Parts.Image.i
    expectEq(string.find(label.Image, "^rbxasset://custom/CanvasCache/") ~= nil, true, "custom asset")
    expectEq(string.sub(label.Image, -4), ".png", "png extension")
    expectEq(state(image).Parts.Image.Corner.i.Parent, label, "rounded")
    image:Remove()
    writefile, isfile, getcustomasset = nil, nil, nil
end)

test("image accepts asset ids directly", function()
    local image = Canvas.new("Image", { Image = "rbxassetid://123", Size = Vector2.new(10, 10) })
    flush()
    expectEq(state(image).Parts.Image.i.Image, "rbxassetid://123", "image id")
    image:Remove()
end)

test("off-screen objects are culled", function()
    local line = Canvas.new("Line", { From = Vector2.new(-500, -500), To = Vector2.new(-400, -400) })
    flush()
    expectEq(state(line).Container.i.Visible, false, "culled")
    line.To = Vector2.new(10, 10)
    flush()
    expectEq(state(line).Container.i.Visible, true, "back on screen")
    line:Remove()
end)

test("groups offset, fade and cull children", function()
    local group = Canvas.Group({ Position = Vector2.new(-1000, 0) })
    local box = Canvas.new("Square", { Position = Vector2.new(10, 10), Size = Vector2.new(20, 20), Filled = true })
    group:Add(box)
    flush()
    local boxState = state(box)
    expectEq(boxState.Container.i.Parent, state(group).Content.i, "parented to content")
    expectEq(boxState.Container.i.Visible, false, "culled with group offset")

    group.Position = Vector2.new(100, 0)
    flush()
    expectEq(boxState.Container.i.Visible, true, "visible after group moves")
    local x = pixels(state(group).Container.i)
    expectNear(x, 100, "group container x")

    group.Transparency = 0.5
    flush()
    expectNear(boxState.Parts.Main.i.BackgroundTransparency, 0.5, "inherited opacity")

    group.Visible = false
    flush()
    box.Color = Color3.new(1, 0, 0)
    flush()
    group.Visible = true
    flush()
    expectEq(boxState.Container.i.Visible, true, "child visible after group re-shown")

    expectEq(#group:GetChildren(), 1, "children")
    group:Remove()
    expectEq(box.__OBJECT_EXISTS, false, "child removed with group")
end)

test("group clipping sizes the container", function()
    local group = Canvas.Group({ Position = Vector2.new(10, 10), Size = Vector2.new(200, 100), Clip = true })
    flush()
    local container = state(group).Container.i
    local _, _, w, h = pixels(container)
    expectNear(w, 200, "clip w")
    expectNear(h, 100, "clip h")
    expectEq(container.ClipsDescendants, true, "clips")
    expectEq(state(group).Content.i.Size, UDim2.fromOffset(1000, 500), "content is viewport-sized")
    group:Remove()
end)

test("group cycles are rejected", function()
    local a = Canvas.Group()
    local b = Canvas.Group()
    b.Parent = a
    local ok = pcall(function()
        a.Parent = b
    end)
    expectEq(ok, false, "cycle rejected")
    local ok2 = pcall(function()
        local line = Canvas.new("Line")
        line.Parent = line
    end)
    expectEq(ok2, false, "non-group parent rejected")
    a:Remove()
end)

test("removed objects are pooled and reused", function()
    local line = Canvas.new("Line", { From = Vector2.new(0, 0), To = Vector2.new(10, 0) })
    flush()
    local container = state(line).Container.i
    line:Remove()
    expectEq(line.__OBJECT_EXISTS, false, "dead")
    line.From = Vector2.new(5, 5) -- ignored, no error
    local created = MockStats.InstancesCreated
    local again = Canvas.new("Line", { From = Vector2.new(0, 0), To = Vector2.new(20, 0) })
    flush()
    expectEq(state(again).Container.i, container, "container reused")
    expectEq(MockStats.InstancesCreated - created, 0, "no new instances")
    expectEq(line.__OBJECT_EXISTS, false, "old handle still dead")
    again:Remove()
end)

test("viewport resize re-renders everything", function()
    local line = Canvas.new("Line", { From = Vector2.new(0, 0), To = Vector2.new(100, 0) })
    flush()
    local root = Internal.Root.i
    rawget(root, "_props").AbsoluteSize = Vector2.new(2000, 1000)
    root:GetPropertyChangedSignal("AbsoluteSize"):Fire()
    flush()
    local main = state(line).Parts.Main.i
    expectNear(main.Size.X.Scale, 100 / 2000, "length scale")
    rawget(root, "_props").AbsoluteSize = Vector2.new(1000, 500)
    root:GetPropertyChangedSignal("AbsoluteSize"):Fire()
    flush()
    expectNear(main.Size.X.Scale, 100 / 1000, "restored")
    line:Remove()
end)

test("tweens interpolate and finish exactly", function()
    local box = Canvas.new("Square", { Position = Vector2.new(0, 0), Size = Vector2.new(10, 10), Transparency = 0 })
    local done = false
    FakeClock = 0
    box:Tween({ Position = Vector2.new(100, 50), Opacity = 1 }, 1, nil, nil, function()
        done = true
    end)
    FakeClock = 0.5
    Internal.StepTweens(FakeClock)
    expectEq(box.Position, Vector2.new(50, 25), "halfway position")
    expectNear(box.Transparency, 0.5, "halfway opacity")
    FakeClock = 2
    Internal.StepTweens(FakeClock)
    expectEq(box.Position, Vector2.new(100, 50), "final position")
    expectEq(done, true, "callback")
    expectEq(Canvas:GetStats().Tweens, 0, "tween list empty")

    local handle = box:Tween({ Position = Vector2.new(0, 0) }, 1)
    handle.Cancel()
    Internal.StepTweens(3)
    expectEq(box.Position, Vector2.new(100, 50), "cancelled tween did nothing")
    box:Remove()
end)

test("type errors and strict mode", function()
    local line = Canvas.new("Line")
    local ok, err = pcall(function()
        line.From = 5
    end)
    expectEq(ok, false, "bad type rejected")
    expectEq(string.find(tostring(err), "Line.From expects Vector2") ~= nil, true, "message")

    line.Whatever = 1
    expectEq(line.Whatever, 1, "lenient unknown props")
    Canvas.Strict = true
    expectEq(pcall(function()
        line.Whatever = 2
    end), false, "strict rejects unknown props")
    Canvas.Strict = false

    expectEq(pcall(Drawing.new, "Hexagon"), false, "unknown class")
    line:Remove()
end)

test("Install exposes Drawing globals and Uninstall restores them", function()
    local env = getgenv()
    local previous = rawget(env, "Drawing")
    expectEq(Canvas:Install(), true, "installed")
    expectEq(env.Drawing, Drawing, "global Drawing")
    local object = env.Drawing.new("Circle")
    expectEq(env.isrenderobj(object), true, "isrenderobj")
    expectEq(env.isrenderobj({}), false, "isrenderobj on table")
    env.setrenderproperty(object, "Radius", 12)
    expectEq(env.getrenderproperty(object, "Radius"), 12, "render property")
    env.cleardrawcache()
    expectEq(object.__OBJECT_EXISTS, false, "cleared")
    Canvas:Uninstall()
    expectEq(rawget(env, "Drawing"), previous, "restored")
end)

test("immediate mode renders without waiting", function()
    Canvas.Deferred = false
    local line = Canvas.new("Line", { From = Vector2.new(0, 0), To = Vector2.new(40, 0) })
    local _, _, w = pixels(state(line).Parts.Main.i)
    expectNear(w, 40, "rendered immediately")
    Canvas.Deferred = true
    line:Remove()
end)

test("RenderStepped safety flush", function()
    local line = Canvas.new("Line", { From = Vector2.new(0, 0), To = Vector2.new(30, 0) })
    Mock.Services.RunService.RenderStepped:Fire()
    local _, _, w = pixels(state(line).Parts.Main.i)
    expectNear(w, 30, "flushed by RenderStepped")
    RunDeferred()
    line:Remove()
end)

test("loading twice returns the same instance", function()
    expectEq(LoadCanvas(), Canvas, "same instance")
end)

test("no render errors were swallowed", function()
    for _, message in ipairs(Warnings) do
        if not string.find(message, "Image.Data needs") then
            error("warning: " .. message)
        end
    end
end)

test("Destroy cleans up", function()
    Canvas.new("Circle", { Radius = 4 })
    Canvas:Destroy()
    expectEq(Canvas.Alive, false, "dead")
    expectEq(rawget(Internal.Root.i, "_destroyed"), true, "root destroyed")
    expectEq(#Mock.Services.RunService.RenderStepped.Handlers, 0, "disconnected")
end)

print(string.format("\n%d passed, %d failed", passed, failed))
if failed > 0 then
    error("tests failed")
end
