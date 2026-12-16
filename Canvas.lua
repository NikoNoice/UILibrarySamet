--[[
    Canvas - a pure-Luau drawing library built on GUI instances.

    * Drop-in compatible with the common Drawing API (Drawing.new, Fonts,
      cleardrawcache, isrenderobj, getrenderproperty, setrenderproperty).
    * Everything lives in one ScreenGui parented to gethui() (falls back to
      CoreGui, then PlayerGui).
    * Faster than a naive Drawing shim:
        - property writes are batched and applied once per frame
        - only values that actually changed are sent to the engine
        - removed objects are pooled and reused instead of destroyed
        - off-screen objects are culled (hidden, no work done)
    * Looks better than classic Drawing:
        - sub-pixel positioning (no 1px jitter on moving lines/boxes)
        - real circles (not polygons), rounded corners, gradients
        - outlines on lines, boxes, circles and text
        - Groups (move / fade / clip many objects at once) and tweens

    Usage:
        local Canvas = loadstring(game:HttpGet(".../Canvas.lua"))()

        -- Native API (objects are Visible by default)
        local box = Canvas.new("Square", {
            Position = Vector2.new(100, 100),
            Size = Vector2.new(200, 120),
            Rounding = 8,
            Outline = true,
        })

        -- Drawing-compatible API (objects start hidden, like Drawing)
        local line = Canvas.Drawing.new("Line")
        line.From, line.To, line.Visible = Vector2.new(0, 0), Vector2.new(50, 50), true

        -- Make existing Drawing scripts use Canvas
        Canvas:Install()        -- only if the executor has no Drawing
        Canvas:Install(true)    -- always replace the global Drawing
]]

local VERSION = "1.0.0"

local Env = (getgenv and getgenv()) or _G

do
    local existing = rawget(Env, "__CanvasLibrary")
    if existing and existing.Alive then
        if existing.Version == VERSION then
            return existing
        end
        pcall(existing.Destroy, existing)
    end
end

--------------------------------------------------------------------------------
-- Services and constants
--------------------------------------------------------------------------------

local cloneref = cloneref or function(object)
    return object
end

local function getService(name)
    return cloneref(game:GetService(name))
end

local RunService = getService("RunService")
local TweenService = getService("TweenService")
local TextService = getService("TextService")
local Players = getService("Players")
-- CoreGui may be off-limits (e.g. a LocalScript in Studio); mountRoot falls back.
local CoreGui = nil
pcall(function()
    CoreGui = getService("CoreGui")
end)
local Workspace = getService("Workspace")

local Vector2new = Vector2.new
local Color3new = Color3.new
local UDim2new = UDim2.new
local UDimnew = UDim.new

local sqrt, atan2, max, min, floor, clamp = math.sqrt, math.atan2, math.max, math.min, math.floor, math.clamp
local DEG = 180 / math.pi

local WHITE = Color3new(1, 1, 1)
local BLACK = Color3new(0, 0, 0)
local V2_ZERO = Vector2new(0, 0)
local FULL = UDim2new(1, 0, 1, 0)
local ZERO_UDIM2 = UDim2new(0, 0, 0, 0)
local ANCHOR_TOP_LEFT = Vector2new(0, 0)
local ANCHOR_CENTER = Vector2new(0.5, 0.5)
local ANCHOR_TOP_CENTER = Vector2new(0.5, 0)
local CORNER_FULL = UDimnew(1, 0)

-- Transparency mask that keeps the top-left half of a frame (a right
-- triangle with the right angle at the top-left corner). Two of these make
-- any triangle.
local TRIANGLE_MASK = NumberSequence.new({
    NumberSequenceKeypoint.new(0, 0),
    NumberSequenceKeypoint.new(0.499, 0),
    NumberSequenceKeypoint.new(0.501, 1),
    NumberSequenceKeypoint.new(1, 1),
})

--------------------------------------------------------------------------------
-- Library table
--------------------------------------------------------------------------------

local Canvas = {
    Version = VERSION,
    Alive = true,

    -- Batch property writes and apply them once per frame (recommended).
    -- When false every property write is applied immediately.
    Deferred = true,

    -- Hide objects that are completely off-screen.
    Culling = true,

    -- Error on unknown property names instead of silently storing them.
    Strict = false,

    -- Max removed objects kept per class for reuse.
    PoolLimit = 128,

    -- Folder used to cache Image.Data as files (needs writefile + getcustomasset).
    CacheFolder = "CanvasCache",

    -- Drawing.Fonts index -> Enum.Font. Change before creating text to restyle.
    FontMap = {
        [0] = Enum.Font.Roboto, -- UI
        [1] = Enum.Font.SourceSans, -- System
        [2] = Enum.Font.Ubuntu, -- Plex
        [3] = Enum.Font.RobotoMono, -- Monospace
    },
}

--------------------------------------------------------------------------------
-- Internal state
--------------------------------------------------------------------------------

local STATE = {} -- private key: proxy[STATE] -> state table

local Classes = {}
local ClassAliases = { Rect = "Square", Rectangle = "Square", Polyline = "Path", Polygon = "Path" }
local PropAliases = { Opacity = "Transparency", Outlined = "Outline" }

local Registry = {} -- live states
local Pools = {} -- class name -> { pooled entries }
local Dirty, DirtyCount = {}, 0
local FlushScheduled = false
local Tweens = {}
local Connections = {}
local Warned = {}
local Previous = nil -- globals replaced by Install()

local ViewW, ViewH = 1920, 1080
local InvW, InvH = 1 / ViewW, 1 / ViewH

local Stats = { Flushes = 0, Renders = 0, Writes = 0 }

local function warnOnce(message)
    message = tostring(message)
    if Warned[message] then
        return
    end
    Warned[message] = true
    warn("[Canvas] " .. message)
end

--------------------------------------------------------------------------------
-- Instance helpers
--
-- A "part" is { i = Instance, c = cache }. put() only writes a property
-- when it differs from the last value written, so re-rendering an object
-- whose geometry did not change costs nothing on the engine side.
--------------------------------------------------------------------------------

local function put(part, key, value)
    local cache = part.c
    if cache[key] ~= value then
        cache[key] = value
        part.i[key] = value
        Stats.Writes += 1
    end
end

local function newInstance(className, props, parent)
    local instance = Instance.new(className)
    for key, value in next, props do
        instance[key] = value
    end
    if parent then
        instance.Parent = parent
    end
    return instance
end

local function newPart(className, props, parent)
    return { i = newInstance(className, props, parent), c = {} }
end

-- Pixel coordinates -> UDim2. Uses Scale (a float) instead of Offset (an
-- integer) so positions and sizes are sub-pixel accurate. Every container is
-- viewport-sized, so Scale always means "fraction of the viewport".
local function udim(x, y)
    return UDim2new(x * InvW, 0, y * InvH, 0)
end

local function randomName()
    local chars = table.create(16)
    for index = 1, 16 do
        chars[index] = string.char(math.random(97, 122))
    end
    return table.concat(chars)
end

--------------------------------------------------------------------------------
-- Root ScreenGui
--------------------------------------------------------------------------------

local Root = {
    i = newInstance("ScreenGui", {
        Name = randomName(),
        ResetOnSpawn = false,
        IgnoreGuiInset = true,
        ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
        DisplayOrder = 999999,
    }),
    c = {},
}

pcall(function()
    Root.i.ScreenInsets = Enum.ScreenInsets.None
end)
pcall(function()
    Root.i.ClipToDeviceSafeArea = false
end)

local function mountRoot(gui)
    if gethui then
        local ok, container = pcall(gethui)
        if ok and container and pcall(function()
            gui.Parent = container
        end) then
            return
        end
    end

    local protect = (syn and syn.protect_gui) or protectgui or protect_gui
    if protect then
        pcall(protect, gui)
    end

    if CoreGui and pcall(function()
        gui.Parent = CoreGui
    end) then
        return
    end

    gui.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")
end

mountRoot(Root.i)

--------------------------------------------------------------------------------
-- Dirty tracking and rendering
--------------------------------------------------------------------------------

local render -- forward declaration

local function flush()
    FlushScheduled = false
    if DirtyCount == 0 then
        return
    end
    Stats.Flushes += 1

    -- Rendering a Group can dirty its children; loop until settled.
    local passes = 0
    while DirtyCount > 0 and passes < 16 do
        passes += 1
        local batch = Dirty
        Dirty, DirtyCount = {}, 0
        for state in next, batch do
            if state.Alive then
                local ok, err = pcall(render, state)
                if not ok then
                    warnOnce(err)
                end
            end
        end
    end
end

local function markDirty(state)
    if not Canvas.Deferred then
        render(state)
        return
    end
    if Dirty[state] then
        return
    end
    Dirty[state] = true
    DirtyCount += 1
    if not FlushScheduled then
        FlushScheduled = true
        -- Runs right after the current script/event handler finishes, so
        -- every write made in one RenderStepped callback lands in the same
        -- frame with no extra delay.
        task.defer(flush)
    end
end

local function groupOffset(state)
    local x, y = 0, 0
    local group = state.Group
    while group do
        local position = group.Props.Position
        x += position.X
        y += position.Y
        group = group.Group
    end
    return x, y
end

local function inheritedOpacity(state)
    local opacity = 1
    local group = state.Group
    while group do
        opacity *= clamp(group.Props.Transparency, 0, 1)
        group = group.Group
    end
    return opacity
end

local function onScreen(state, x0, y0, x1, y1)
    if not Canvas.Culling then
        return true
    end
    local ox, oy = groupOffset(state)
    return x1 + ox >= 0 and y1 + oy >= 0 and x0 + ox <= ViewW and y0 + oy <= ViewH
end

function render(state)
    Stats.Renders += 1
    local props = state.Props
    local container = state.Container
    local opacity = props.Visible and clamp(props.Transparency, 0, 1) * inheritedOpacity(state) or 0

    if opacity <= 0 then
        put(container, "Visible", false)
        if state.Children then
            state.EffectiveOpacity = 0
        end
        return
    end

    put(container, "ZIndex", floor(props.ZIndex))
    local shown = state.Class.Render(state, props, opacity)
    put(container, "Visible", shown ~= false)
end

local function refreshViewport()
    local size = Root.i.AbsoluteSize
    if size.X < 1 or size.Y < 1 then
        local camera = Workspace.CurrentCamera
        if camera then
            size = camera.ViewportSize
        end
    end
    if size.X < 1 or size.Y < 1 or (size.X == ViewW and size.Y == ViewH) then
        return
    end
    ViewW, ViewH = size.X, size.Y
    InvW, InvH = 1 / ViewW, 1 / ViewH
    for state in next, Registry do
        markDirty(state)
    end
end

--------------------------------------------------------------------------------
-- Shape helpers
--------------------------------------------------------------------------------

local function newLineFrame(parent, zIndex)
    local part = newPart("Frame", {
        AnchorPoint = ANCHOR_CENTER,
        BorderSizePixel = 0,
        BackgroundColor3 = WHITE,
        ZIndex = zIndex or 2,
    }, parent)
    part.Corner = newPart("UICorner", { CornerRadius = CORNER_FULL })
    return part
end

-- Places a rotated frame between (ax, ay) and (bx, by).
-- extra: added length (rounded caps extend past the end points by thickness/2).
local function drawSegment(part, ax, ay, bx, by, thickness, extra, rounded)
    local dx, dy = bx - ax, by - ay
    local length = sqrt(dx * dx + dy * dy)
    put(part, "Position", udim((ax + bx) * 0.5, (ay + by) * 0.5))
    put(part, "Size", udim(length + extra, thickness))
    put(part, "Rotation", length > 0 and atan2(dy, dx) * DEG or 0)
    put(part.Corner, "Parent", rounded and part.i or nil)
end

local function newRightTriangle(parent)
    local part = newPart("Frame", {
        AnchorPoint = ANCHOR_CENTER,
        BorderSizePixel = 0,
        BackgroundColor3 = WHITE,
        ZIndex = 1,
    }, parent)
    newInstance("UIGradient", { Rotation = 45, Transparency = TRIANGLE_MASK }, part.i)
    return part
end

-- Right triangle with the right angle at (px, py), one leg along unit
-- vector (ux, uy) with length a, the other along (vx, vy) with length b.
local function placeRightTriangle(part, px, py, ux, uy, a, vx, vy, b)
    if a < 0.01 or b < 0.01 then
        put(part, "Visible", false)
        return
    end
    -- The frame's local x axis must be the leg for which the other leg is a
    -- clockwise (screen space) quarter turn away; swap legs if needed.
    if ux * vy - uy * vx < 0 then
        ux, uy, a, vx, vy, b = vx, vy, b, ux, uy, a
    end
    put(part, "Visible", true)
    put(part, "Position", udim(px + (ux * a + vx * b) * 0.5, py + (uy * a + vy * b) * 0.5))
    put(part, "Size", udim(a, b))
    put(part, "Rotation", atan2(uy, ux) * DEG)
end

-- Fills triangle ABC with two right triangles split along the altitude from
-- the vertex opposite the longest edge.
local function fillTriangle(first, second, ax, ay, bx, by, cx, cy)
    local ab = (bx - ax) ^ 2 + (by - ay) ^ 2
    local bc = (cx - bx) ^ 2 + (cy - by) ^ 2
    local ca = (ax - cx) ^ 2 + (ay - cy) ^ 2
    if bc >= ab and bc >= ca then
        ax, ay, bx, by, cx, cy = bx, by, cx, cy, ax, ay
        ab = bc
    elseif ca >= ab and ca >= bc then
        ax, ay, bx, by, cx, cy = cx, cy, ax, ay, bx, by
        ab = ca
    end

    local length = sqrt(ab)
    if length < 1e-4 then
        put(first, "Visible", false)
        put(second, "Visible", false)
        return
    end

    local ux, uy = (bx - ax) / length, (by - ay) / length
    local along = (cx - ax) * ux + (cy - ay) * uy
    local dx, dy = ax + ux * along, ay + uy * along
    local hx, hy = cx - dx, cy - dy
    local height = sqrt(hx * hx + hy * hy)
    if height < 1e-4 then
        put(first, "Visible", false)
        put(second, "Visible", false)
        return
    end

    local vx, vy = hx / height, hy / height
    placeRightTriangle(first, dx, dy, -ux, -uy, along, vx, vy, height)
    placeRightTriangle(second, dx, dy, ux, uy, length - along, vx, vy, height)
end

local function acquire(list, index, parent, constructor)
    local part = list[index]
    if not part then
        part = constructor(parent)
        list[index] = part
    end
    return part
end

-- Draws an outlined or filled polygon from point arrays xs/ys (n points).
-- Filled polygons use a triangle fan, so they must be convex.
local function renderPolygon(state, opacity, color, xs, ys, count, filled, thickness, closed, rounded)
    local parts = state.Parts
    local fills, edges = parts.Fills, parts.Edges
    local parent = state.Container.i
    local alpha = 1 - opacity
    local usedFills, usedEdges = 0, 0

    if filled and count >= 3 then
        for index = 2, count - 1 do
            local first = acquire(fills, usedFills + 1, parent, newRightTriangle)
            local second = acquire(fills, usedFills + 2, parent, newRightTriangle)
            usedFills += 2
            fillTriangle(first, second, xs[1], ys[1], xs[index], ys[index], xs[index + 1], ys[index + 1])
            put(first, "BackgroundColor3", color)
            put(first, "BackgroundTransparency", alpha)
            put(second, "BackgroundColor3", color)
            put(second, "BackgroundTransparency", alpha)
        end
    elseif thickness > 0 then
        local segments = closed and count or count - 1
        local extra = rounded and thickness or 0
        for index = 1, segments do
            local nextIndex = index % count + 1
            local edge = acquire(edges, usedEdges + 1, parent, newLineFrame)
            usedEdges += 1
            put(edge, "Visible", true)
            drawSegment(edge, xs[index], ys[index], xs[nextIndex], ys[nextIndex], thickness, extra, rounded)
            put(edge, "BackgroundColor3", color)
            put(edge, "BackgroundTransparency", alpha)
        end
    end

    for index = usedFills + 1, #fills do
        put(fills[index], "Visible", false)
    end
    for index = usedEdges + 1, #edges do
        put(edges[index], "Visible", false)
    end
end

local function cornerValue(radius, inset)
    if radius < 0 then
        return CORNER_FULL
    end
    local value = radius - inset
    if value <= 0 then
        return nil
    end
    return UDimnew(0, floor(value + 0.5))
end

local function setCorner(part, corner, value)
    if value then
        put(corner, "CornerRadius", value)
        put(corner, "Parent", part.i)
    else
        put(corner, "Parent", nil)
    end
end

local function setRect(part, x, y, w, h)
    put(part, "Position", udim(x, y))
    put(part, "Size", udim(max(w, 0), max(h, 0)))
end

local function newBoxFrame(parent, zIndex)
    local part = newPart("Frame", {
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        BackgroundColor3 = WHITE,
        ZIndex = zIndex,
    }, parent)
    part.Stroke = newPart("UIStroke", {
        ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
        Enabled = false,
    }, part.i)
    part.Corner = newPart("UICorner", {})
    return part
end

local function buildBox(state)
    state.Parts.Main = newBoxFrame(state.Container.i, 2)
end

local function styleStroke(stroke, thickness, color, alpha, join)
    put(stroke, "Enabled", thickness > 0)
    put(stroke, "Thickness", thickness)
    put(stroke, "Color", color)
    put(stroke, "Transparency", alpha)
    put(stroke, "LineJoinMode", join)
end

-- Shared by Square and Circle. radius < 0 means "fully round".
-- Unfilled strokes are centred on the shape's edge, like Drawing.
local function renderBox(state, props, opacity, x, y, w, h, radius, rotation)
    local parts = state.Parts
    local main = parts.Main
    local thickness = max(props.Thickness, 0)
    local outline = props.Outline and max(props.OutlineThickness, 0) or 0
    local alpha = 1 - opacity
    local gradient = props.Gradient
    local color = gradient and WHITE or props.Color
    local join = radius ~= 0 and Enum.LineJoinMode.Round or Enum.LineJoinMode.Miter

    if w < 0 then
        x, w = x + w, -w
    end
    if h < 0 then
        y, h = y + h, -h
    end

    local outer, inner = parts.Outer, parts.Inner

    put(main, "Rotation", rotation)

    if props.Filled then
        setRect(main, x, y, w, h)
        setCorner(main, main.Corner, cornerValue(radius, 0))
        put(main, "BackgroundColor3", color)
        put(main, "BackgroundTransparency", alpha)
        styleStroke(main.Stroke, outline, props.OutlineColor, alpha, join)
        if outer then
            put(outer, "Visible", false)
            put(inner, "Visible", false)
        end
    else
        local half = thickness * 0.5
        setRect(main, x + half, y + half, w - thickness, h - thickness)
        setCorner(main, main.Corner, cornerValue(radius, half))
        put(main, "BackgroundTransparency", 1)
        styleStroke(main.Stroke, thickness, color, alpha, join)

        if outline > 0 then
            if not outer then
                outer = newBoxFrame(state.Container.i, 1)
                inner = newBoxFrame(state.Container.i, 1)
                parts.Outer, parts.Inner = outer, inner
            end

            -- Outer ring: from the inside of the stroke to `outline` past it.
            put(outer, "Visible", true)
            put(outer, "Rotation", rotation)
            setRect(outer, x + half, y + half, w - thickness, h - thickness)
            setCorner(outer, outer.Corner, cornerValue(radius, half))
            styleStroke(outer.Stroke, thickness + outline, props.OutlineColor, alpha, join)

            -- Inner ring: `outline` wide, just inside the stroke.
            local inset = half + outline
            if w - 2 * inset > 0 and h - 2 * inset > 0 then
                put(inner, "Visible", true)
                put(inner, "Rotation", rotation)
                setRect(inner, x + inset, y + inset, w - 2 * inset, h - 2 * inset)
                setCorner(inner, inner.Corner, cornerValue(radius, inset))
                styleStroke(inner.Stroke, outline, props.OutlineColor, alpha, join)
            else
                put(inner, "Visible", false)
            end
        elseif outer then
            put(outer, "Visible", false)
            put(inner, "Visible", false)
        end
    end

    local gradientPart = parts.Gradient
    if gradient then
        if not gradientPart then
            gradientPart = newPart("UIGradient", {})
            parts.Gradient = gradientPart
        end
        put(gradientPart, "Color", gradient)
        put(gradientPart, "Rotation", props.GradientRotation)
        put(gradientPart, "Parent", props.Filled and main.i or main.Stroke.i)
    elseif gradientPart then
        put(gradientPart, "Parent", nil)
    end
end

--------------------------------------------------------------------------------
-- Fonts and images
--------------------------------------------------------------------------------

local FontCache = {}

local function resolveEnumFont(value)
    local kind = typeof(value)
    if kind == "EnumItem" then
        return value
    elseif kind == "number" then
        return Canvas.FontMap[value] or Canvas.FontMap[0]
    elseif kind == "string" then
        local ok, item = pcall(function()
            return Enum.Font[value]
        end)
        return ok and item or Canvas.FontMap[0]
    end
    return nil
end

local function resolveFont(value)
    local cached = FontCache[value]
    if cached then
        return cached
    end
    local font
    if typeof(value) == "Font" then
        font = value
    else
        font = Font.fromEnum(resolveEnumFont(value) or Canvas.FontMap[0])
    end
    FontCache[value] = font
    return font
end

local AssetCache = {}

local function hashString(data)
    local length = #data
    local step = max(1, floor(length / 8192))
    local a, b = 5381, 0
    for index = 1, length, step do
        local byte = string.byte(data, index)
        a = (a * 33 + byte) % 4294967296
        b = (b * 131 + byte) % 4294967296
    end
    return string.format("%08x%08x%x", a, b, length)
end

local function assetFromData(data)
    if data == "" then
        return ""
    end
    if string.find(data, "^rbxasset") or string.find(data, "^rbxthumb") or string.find(data, "^rbxhttp") then
        return data
    end

    local key = hashString(data)
    local cached = AssetCache[key]
    if cached then
        return cached
    end

    if not (writefile and getcustomasset) then
        warnOnce("Image.Data needs writefile + getcustomasset; set Image = \"rbxassetid://...\" instead")
        return ""
    end

    local extension = ".png"
    if string.sub(data, 1, 2) == "\255\216" then
        extension = ".jpg"
    end

    local folder = Canvas.CacheFolder
    local path = folder .. "/" .. key .. extension
    local ok, asset = pcall(function()
        if makefolder and isfolder and not isfolder(folder) then
            makefolder(folder)
        end
        if not (isfile and isfile(path)) then
            writefile(path, data)
        end
        return getcustomasset(path)
    end)

    if not ok then
        warnOnce("Could not load Image.Data: " .. tostring(asset))
        asset = ""
    end
    AssetCache[key] = asset
    return asset
end

--------------------------------------------------------------------------------
-- Property definitions
--------------------------------------------------------------------------------

local function prop(default, typeName, extra)
    local spec = extra or {}
    spec.Default = default
    spec.Type = typeName
    return spec
end

local setParent -- forward declaration (needs Group class)

local function withBase(props, hasColor)
    props.Visible = prop(false, "boolean")
    props.ZIndex = prop(1, "number")
    props.Transparency = prop(1, "number")
    props.Parent = prop(nil, "any", { Nilable = true, Set = function(state, value)
        setParent(state, value)
    end })
    if hasColor ~= false then
        props.Color = prop(WHITE, "Color3")
    end
    return props
end

local function boxProps(props)
    props.Thickness = prop(1, "number")
    props.Filled = prop(false, "boolean")
    props.Outline = prop(false, "boolean")
    props.OutlineColor = prop(BLACK, "Color3")
    props.OutlineThickness = prop(1, "number")
    props.Gradient = prop(nil, "ColorSequence", { Nilable = true })
    props.GradientRotation = prop(0, "number")
    return withBase(props)
end

--------------------------------------------------------------------------------
-- Classes
--------------------------------------------------------------------------------

Classes.Line = {
    Props = withBase({
        From = prop(V2_ZERO, "Vector2"),
        To = prop(V2_ZERO, "Vector2"),
        Thickness = prop(1, "number"),
        Rounded = prop(false, "boolean"),
        Outline = prop(false, "boolean"),
        OutlineColor = prop(BLACK, "Color3"),
        OutlineThickness = prop(1, "number"),
    }),

    Build = function(state)
        state.Parts.Main = newLineFrame(state.Container.i, 2)
    end,

    Render = function(state, props, opacity)
        local from, to = props.From, props.To
        local thickness = max(props.Thickness, 0)
        local outline = props.Outline and max(props.OutlineThickness, 0) or 0
        local margin = thickness + outline
        if
            not onScreen(
                state,
                min(from.X, to.X) - margin,
                min(from.Y, to.Y) - margin,
                max(from.X, to.X) + margin,
                max(from.Y, to.Y) + margin
            )
        then
            return false
        end

        local rounded = props.Rounded
        local cap = rounded and thickness or 0
        local alpha = 1 - opacity
        local main = state.Parts.Main

        drawSegment(main, from.X, from.Y, to.X, to.Y, thickness, cap, rounded)
        put(main, "BackgroundColor3", props.Color)
        put(main, "BackgroundTransparency", alpha)

        local outlinePart = state.Parts.Outline
        if outline > 0 then
            if not outlinePart then
                outlinePart = newLineFrame(state.Container.i, 1)
                state.Parts.Outline = outlinePart
            end
            put(outlinePart, "Visible", true)
            drawSegment(outlinePart, from.X, from.Y, to.X, to.Y, thickness + 2 * outline, cap + 2 * outline, rounded)
            put(outlinePart, "BackgroundColor3", props.OutlineColor)
            put(outlinePart, "BackgroundTransparency", alpha)
        elseif outlinePart then
            put(outlinePart, "Visible", false)
        end
    end,
}

Classes.Square = {
    Props = boxProps({
        Position = prop(V2_ZERO, "Vector2"),
        Size = prop(V2_ZERO, "Vector2"),
        Rounding = prop(0, "number"),
        Rotation = prop(0, "number"),
    }),

    Build = buildBox,

    Render = function(state, props, opacity)
        local position, size = props.Position, props.Size
        local x0, x1 = min(position.X, position.X + size.X), max(position.X, position.X + size.X)
        local y0, y1 = min(position.Y, position.Y + size.Y), max(position.Y, position.Y + size.Y)
        local margin = props.Thickness + (props.Outline and props.OutlineThickness or 0)
        if props.Rotation == 0 and not onScreen(state, x0 - margin, y0 - margin, x1 + margin, y1 + margin) then
            return false
        end
        renderBox(state, props, opacity, position.X, position.Y, size.X, size.Y, max(props.Rounding, 0), props.Rotation)
    end,
}

Classes.Circle = {
    Props = boxProps({
        Position = prop(V2_ZERO, "Vector2"),
        Radius = prop(0, "number"),
        NumSides = prop(0, "number"), -- accepted for compatibility; circles are always smooth
    }),

    Build = buildBox,

    Render = function(state, props, opacity)
        local center = props.Position
        local radius = max(props.Radius, 0)
        local margin = radius + props.Thickness + (props.Outline and props.OutlineThickness or 0)
        if not onScreen(state, center.X - margin, center.Y - margin, center.X + margin, center.Y + margin) then
            return false
        end
        renderBox(state, props, opacity, center.X - radius, center.Y - radius, radius * 2, radius * 2, -1, 0)
    end,
}

local function syncText(state, props)
    local label = state.Parts.Label
    put(label, "Text", props.Text)
    put(label, "TextSize", props.Size)
    put(label, "FontFace", resolveFont(props.Font))
    put(label, "RichText", props.RichText)
end

Classes.Text = {
    Props = withBase({
        Text = prop("", "string", { Coerce = tostring }),
        Position = prop(V2_ZERO, "Vector2"),
        Size = prop(14, "number"),
        Center = prop(false, "boolean"),
        Font = prop(0, "any"),
        RichText = prop(false, "boolean"),
        Outline = prop(false, "boolean"),
        OutlineColor = prop(BLACK, "Color3"),
        OutlineThickness = prop(1, "number"),
    }),

    Build = function(state)
        local label = newPart("TextLabel", {
            BackgroundTransparency = 1,
            BorderSizePixel = 0,
            AutomaticSize = Enum.AutomaticSize.XY,
            Size = ZERO_UDIM2,
            TextXAlignment = Enum.TextXAlignment.Left,
            TextYAlignment = Enum.TextYAlignment.Top,
            TextWrapped = false,
            AutoLocalize = false,
            TextColor3 = WHITE,
            Text = "",
        }, state.Container.i)
        state.Parts.Label = label
        state.Parts.Stroke = newPart("UIStroke", {
            ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual,
            Enabled = false,
            Color = BLACK,
        }, label.i)
    end,

    Render = function(state, props, opacity)
        local label = state.Parts.Label
        local position = props.Position
        local alpha = 1 - opacity
        syncText(state, props)
        put(label, "AnchorPoint", props.Center and ANCHOR_TOP_CENTER or ANCHOR_TOP_LEFT)
        put(label, "Position", udim(position.X, position.Y))
        put(label, "TextColor3", props.Color)
        put(label, "TextTransparency", alpha)

        local stroke = state.Parts.Stroke
        local outline = props.Outline and max(props.OutlineThickness, 0) or 0
        put(stroke, "Enabled", outline > 0)
        if outline > 0 then
            put(stroke, "Thickness", outline)
            put(stroke, "Color", props.OutlineColor)
            put(stroke, "Transparency", alpha)
        end
    end,

    Getters = {
        TextBounds = function(state)
            if not state.Alive then
                return V2_ZERO
            end
            local props = state.Props
            syncText(state, props)
            local bounds = state.Parts.Label.i.TextBounds
            if bounds.X <= 0 and props.Text ~= "" then
                local enumFont = resolveEnumFont(props.Font)
                if enumFont then
                    local ok, size = pcall(function()
                        return TextService:GetTextSize(props.Text, props.Size, enumFont, Vector2new(1e6, 1e6))
                    end)
                    if ok then
                        bounds = size
                    end
                end
            end
            return bounds
        end,
    },
}

Classes.Image = {
    Props = withBase({
        Data = prop("", "string", { Set = function(state, data)
            if state.Props.Data == data then
                return
            end
            state.Props.Data = data
            state.Asset = assetFromData(data)
            markDirty(state)
        end }),
        Image = prop("", "string"),
        Position = prop(V2_ZERO, "Vector2"),
        Size = prop(V2_ZERO, "Vector2"),
        Rounding = prop(0, "number"),
    }),

    Build = function(state)
        local image = newPart("ImageLabel", {
            BackgroundTransparency = 1,
            BorderSizePixel = 0,
            ScaleType = Enum.ScaleType.Stretch,
            Image = "",
        }, state.Container.i)
        image.Corner = newPart("UICorner", {})
        state.Parts.Image = image
    end,

    Render = function(state, props, opacity)
        local position, size = props.Position, props.Size
        if not onScreen(state, position.X, position.Y, position.X + size.X, position.Y + size.Y) then
            return false
        end
        local image = state.Parts.Image
        local asset = state.Asset
        put(image, "Image", (asset and asset ~= "") and asset or props.Image)
        put(image, "ImageColor3", props.Color)
        put(image, "ImageTransparency", 1 - opacity)
        setRect(image, position.X, position.Y, size.X, size.Y)
        setCorner(image, image.Corner, cornerValue(max(props.Rounding, 0), 0))
    end,
}

local function buildPolygon(state)
    state.Parts.Fills = {}
    state.Parts.Edges = {}
    state.Xs, state.Ys = {}, {}
end

local function polygonBounds(state, xs, ys, count, margin)
    local x0, y0, x1, y1 = math.huge, math.huge, -math.huge, -math.huge
    for index = 1, count do
        local x, y = xs[index], ys[index]
        x0, x1 = min(x0, x), max(x1, x)
        y0, y1 = min(y0, y), max(y1, y)
    end
    return onScreen(state, x0 - margin, y0 - margin, x1 + margin, y1 + margin)
end

local function fixedPolygon(pointNames)
    local props = {
        Thickness = prop(1, "number"),
        Filled = prop(false, "boolean"),
        Rounded = prop(false, "boolean"),
    }
    for _, name in ipairs(pointNames) do
        props[name] = prop(V2_ZERO, "Vector2")
    end
    local count = #pointNames

    return {
        Props = withBase(props),
        Build = buildPolygon,
        Render = function(state, props, opacity)
            local xs, ys = state.Xs, state.Ys
            for index = 1, count do
                local point = props[pointNames[index]]
                xs[index], ys[index] = point.X, point.Y
            end
            local thickness = max(props.Thickness, 0)
            if not polygonBounds(state, xs, ys, count, thickness) then
                return false
            end
            renderPolygon(state, opacity, props.Color, xs, ys, count, props.Filled, thickness, true, props.Rounded)
        end,
    }
end

Classes.Triangle = fixedPolygon({ "PointA", "PointB", "PointC" })
Classes.Quad = fixedPolygon({ "PointA", "PointB", "PointC", "PointD" })

Classes.Path = {
    Props = withBase({
        Points = prop(nil, "table", {
            Make = function()
                return {}
            end,
            Set = function(state, points)
                local copy = table.create(#points)
                for index, point in ipairs(points) do
                    if typeof(point) ~= "Vector2" then
                        error("Canvas: Path.Points must only contain Vector2 values", 4)
                    end
                    copy[index] = point
                end
                state.Props.Points = copy
                markDirty(state)
            end,
        }),
        Thickness = prop(1, "number"),
        Closed = prop(false, "boolean"),
        Filled = prop(false, "boolean"),
        Rounded = prop(true, "boolean"),
    }),

    Build = buildPolygon,

    Render = function(state, props, opacity)
        local points = props.Points
        local count = #points
        if count < 2 then
            return false
        end
        local xs, ys = state.Xs, state.Ys
        for index = 1, count do
            local point = points[index]
            xs[index], ys[index] = point.X, point.Y
        end
        local thickness = max(props.Thickness, 0)
        if not polygonBounds(state, xs, ys, count, thickness) then
            return false
        end
        renderPolygon(
            state,
            opacity,
            props.Color,
            xs,
            ys,
            count,
            props.Filled and count >= 3,
            thickness,
            props.Closed,
            props.Rounded
        )
    end,

    Methods = {
        SetPoints = function(self, points)
            self.Points = points
        end,
    },
}

Classes.Group = {
    NoPool = true,

    Props = withBase({
        Position = prop(V2_ZERO, "Vector2"),
        Size = prop(V2_ZERO, "Vector2"),
        Clip = prop(false, "boolean"),
    }, false),

    Build = function(state)
        state.Content = newPart("Frame", {
            BackgroundTransparency = 1,
            BorderSizePixel = 0,
        }, state.Container.i)
    end,

    Init = function(state)
        state.Children = {}
    end,

    Render = function(state, props, opacity)
        local container = state.Container
        local position = props.Position
        put(container, "Position", udim(position.X, position.Y))
        if props.Clip then
            put(container, "Size", udim(max(props.Size.X, 0), max(props.Size.Y, 0)))
            put(container, "ClipsDescendants", true)
        else
            put(container, "Size", FULL)
            put(container, "ClipsDescendants", false)
        end
        put(state.Content, "Size", UDim2.fromOffset(ViewW, ViewH))

        -- Children depend on our opacity (always) and position (for culling).
        local moved = Canvas.Culling and state.LastPosition ~= position
        if state.EffectiveOpacity ~= opacity or moved then
            state.EffectiveOpacity = opacity
            state.LastPosition = position
            for child in next, state.Children do
                markDirty(child)
            end
        end
    end,

    Methods = {
        Add = function(self, object)
            object.Parent = self
            return object
        end,
        Clear = function(self)
            local children = {}
            for child in next, self[STATE].Children do
                children[#children + 1] = child
            end
            for _, child in ipairs(children) do
                child.Proxy:Remove()
            end
        end,
        GetChildren = function(self)
            local list = {}
            for child in next, self[STATE].Children do
                list[#list + 1] = child.Proxy
            end
            return list
        end,
    },
}

for name, class in next, Classes do
    class.Name = name
    if not class.NoPool then
        Pools[name] = {}
    end
end

--------------------------------------------------------------------------------
-- Objects
--------------------------------------------------------------------------------

local Methods = {}
local Getters = {
    __OBJECT_EXISTS = function(state)
        return state.Alive
    end,
    ClassName = function(state)
        return state.Class.Name
    end,
}

local function setProp(state, key, value)
    local class = state.Class
    key = PropAliases[key] or key
    local spec = class.Props[key]

    if not spec then
        if Canvas.Strict then
            error(string.format("Canvas: '%s' is not a valid property of %s", tostring(key), class.Name), 3)
        end
        state.Extra[key] = value
        return
    end

    if not state.Alive then
        return
    end

    if spec.Coerce and value ~= nil then
        value = spec.Coerce(value)
    end

    local expected = spec.Type
    if expected ~= "any" then
        local actual = typeof(value)
        if actual ~= expected and not (value == nil and spec.Nilable) then
            error(string.format("Canvas: %s.%s expects %s, got %s", class.Name, key, expected, actual), 3)
        end
    end

    if spec.Set then
        spec.Set(state, value)
        return
    end

    local props = state.Props
    if props[key] == value then
        return
    end
    props[key] = value
    markDirty(state)
end

local ObjectMeta = {}

ObjectMeta.__index = function(proxy, key)
    local state = proxy[STATE]
    local class = state.Class

    local method = (class.Methods and class.Methods[key]) or Methods[key]
    if method then
        return method
    end

    local getter = (class.Getters and class.Getters[key]) or Getters[key]
    if getter then
        return getter(state)
    end

    key = PropAliases[key] or key
    local value = state.Props[key]
    if value == nil then
        value = state.Extra[key]
    end
    return value
end

ObjectMeta.__newindex = function(proxy, key, value)
    setProp(proxy[STATE], key, value)
end

ObjectMeta.__tostring = function(proxy)
    return "Canvas." .. proxy[STATE].Class.Name
end

local function createObject(class, compat)
    local state = {
        Class = class,
        Alive = true,
        Props = {},
        Extra = {},
    }

    local pool = Pools[class.Name]
    local entry = pool and pool[#pool]
    if entry then
        pool[#pool] = nil
        state.Container = entry.Container
        state.Parts = entry.Parts
        state.Content = entry.Content
        state.Xs, state.Ys = entry.Xs, entry.Ys
    else
        state.Container = newPart("Frame", {
            Name = class.Name,
            BackgroundTransparency = 1,
            BorderSizePixel = 0,
            Size = FULL,
            Visible = false,
        })
        state.Parts = {}
        class.Build(state)
    end
    put(state.Container, "Parent", Root.i)

    local props = state.Props
    for key, spec in next, class.Props do
        if spec.Make then
            props[key] = spec.Make()
        else
            props[key] = spec.Default
        end
    end
    if not compat then
        props.Visible = true
    end

    if class.Init then
        class.Init(state)
    end

    local proxy = setmetatable({ [STATE] = state }, ObjectMeta)
    state.Proxy = proxy
    Registry[state] = true
    markDirty(state)
    return proxy
end

local Tween -- forward declarations used by removeObject
local cancelTweens

local function removeObject(state)
    if not state.Alive then
        return
    end
    state.Alive = false
    Registry[state] = nil
    if Dirty[state] then
        Dirty[state] = nil
        DirtyCount -= 1
    end
    cancelTweens(state)

    if state.Children then
        for child in next, state.Children do
            removeObject(child)
        end
    end
    if state.Group then
        state.Group.Children[state] = nil
        state.Group = nil
    end

    local container = state.Container
    put(container, "Visible", false)

    local pool = Pools[state.Class.Name]
    if pool and #pool < Canvas.PoolLimit then
        put(container, "Parent", Root.i)
        pool[#pool + 1] = {
            Container = container,
            Parts = state.Parts,
            Content = state.Content,
            Xs = state.Xs,
            Ys = state.Ys,
        }
    else
        container.i:Destroy()
    end
end

function setParent(state, value)
    local groupState = nil
    if value ~= nil then
        groupState = type(value) == "table" and rawget(value, STATE)
        if not groupState or groupState.Class ~= Classes.Group then
            error("Canvas: Parent must be a Canvas Group or nil", 4)
        end
        if not groupState.Alive then
            error("Canvas: cannot parent to a removed Group", 4)
        end
        local ancestor = groupState
        while ancestor do
            if ancestor == state then
                error("Canvas: a Group cannot be parented to itself or its descendants", 4)
            end
            ancestor = ancestor.Group
        end
    end

    if state.Group == groupState then
        return
    end
    if state.Group then
        state.Group.Children[state] = nil
    end
    state.Group = groupState or nil
    state.Props.Parent = value
    if groupState then
        groupState.Children[state] = true
    end
    put(state.Container, "Parent", groupState and groupState.Content.i or Root.i)
    markDirty(state)
end

function Methods.Remove(self)
    removeObject(self[STATE])
end

Methods.Destroy = Methods.Remove

-- Sets many properties at once: obj:Set({ Position = ..., Color = ... })
function Methods.Set(self, props)
    local state = self[STATE]
    for key, value in next, props do
        setProp(state, key, value)
    end
    return self
end

--------------------------------------------------------------------------------
-- Tweens
--------------------------------------------------------------------------------

local function lerpValue(from, to, alpha)
    local kind = typeof(from)
    if kind == "number" then
        return from + (to - from) * alpha
    elseif kind == "Vector2" or kind == "Color3" or kind == "UDim2" then
        return from:Lerp(to, alpha)
    end
    return alpha >= 1 and to or from
end

function cancelTweens(state, keys)
    for _, tween in ipairs(Tweens) do
        if tween.State == state then
            if keys then
                for key in next, keys do
                    tween.From[key] = nil
                end
            else
                tween.Cancelled = true
            end
        end
    end
end

-- obj:Tween({ Position = Vector2.new(10, 10), Transparency = 0 }, 0.3,
--           Enum.EasingStyle.Quad, Enum.EasingDirection.Out, onDone)
function Tween(self, goals, duration, style, direction, callback)
    local state = self[STATE]
    local from, to = {}, {}
    for key, value in next, goals do
        key = PropAliases[key] or key
        local spec = state.Class.Props[key]
        if not spec then
            error(string.format("Canvas: '%s' is not a valid property of %s", tostring(key), state.Class.Name), 2)
        end
        if typeof(value) ~= typeof(state.Props[key]) then
            error(string.format("Canvas: cannot tween %s.%s to a %s", state.Class.Name, key, typeof(value)), 2)
        end
        from[key] = state.Props[key]
        to[key] = value
    end

    local handle = { Cancelled = false }
    if not state.Alive then
        handle.Cancelled = true
        return handle
    end

    cancelTweens(state, from)
    local tween = {
        State = state,
        From = from,
        To = to,
        Start = os.clock(),
        Duration = max(duration or 0.25, 1e-3),
        Style = style or Enum.EasingStyle.Quad,
        Direction = direction or Enum.EasingDirection.Out,
        Callback = callback,
        Handle = handle,
    }
    Tweens[#Tweens + 1] = tween

    function handle.Cancel()
        tween.Cancelled = true
        handle.Cancelled = true
    end
    return handle
end

Methods.Tween = Tween

local function stepTweens(now)
    local index = 1
    while index <= #Tweens do
        local tween = Tweens[index]
        local state = tween.State
        local finished = tween.Cancelled or not state.Alive

        if not finished then
            local alpha = min((now - tween.Start) / tween.Duration, 1)
            if alpha >= 1 then
                for key in next, tween.From do
                    setProp(state, key, tween.To[key])
                end
                finished = true
                tween.Handle.Cancelled = true
                if tween.Callback then
                    task.spawn(tween.Callback)
                end
            else
                local eased = TweenService:GetValue(alpha, tween.Style, tween.Direction)
                for key, from in next, tween.From do
                    setProp(state, key, lerpValue(from, tween.To[key], eased))
                end
            end
        end

        if finished then
            table.remove(Tweens, index)
        else
            index += 1
        end
    end
end

--------------------------------------------------------------------------------
-- Public API
--------------------------------------------------------------------------------

local function findClass(className)
    local class = Classes[ClassAliases[className] or className]
    if not class then
        error(string.format("Canvas: unknown class '%s'", tostring(className)), 3)
    end
    return class
end

-- Canvas.new("Square", { Position = ..., Size = ... }) - visible by default.
function Canvas.new(className, props)
    local proxy = createObject(findClass(className), false)
    if props then
        local state = proxy[STATE]
        for key, value in next, props do
            setProp(state, key, value)
        end
    end
    return proxy
end

function Canvas.Group(props)
    return Canvas.new("Group", props)
end

function Canvas.IsObject(value)
    return type(value) == "table" and rawget(value, STATE) ~= nil
end

-- Applies all pending changes now (normally done automatically).
function Canvas:Flush()
    flush()
end

-- Removes every object.
function Canvas:Clear()
    for state in next, Registry do
        removeObject(state)
    end
end

function Canvas:GetStats()
    local objects, pooled = 0, 0
    for _ in next, Registry do
        objects += 1
    end
    for _, pool in next, Pools do
        pooled += #pool
    end
    return {
        Objects = objects,
        Pooled = pooled,
        Pending = DirtyCount,
        Tweens = #Tweens,
        Flushes = Stats.Flushes,
        Renders = Stats.Renders,
        Writes = Stats.Writes,
    }
end

-- Drawing-compatible API ------------------------------------------------------

local Drawing = {
    Fonts = { UI = 0, System = 1, Plex = 2, Monospace = 3 },
}

function Drawing.new(className)
    return createObject(findClass(className), true)
end

function Drawing.clear()
    Canvas:Clear()
end

Canvas.Drawing = Drawing

local function cleardrawcache()
    Canvas:Clear()
end

local function isrenderobj(value)
    return Canvas.IsObject(value)
end

local function getrenderproperty(object, key)
    return object[key]
end

local function setrenderproperty(object, key, value)
    object[key] = value
end

Canvas.cleardrawcache = cleardrawcache
Canvas.isrenderobj = isrenderobj
Canvas.getrenderproperty = getrenderproperty
Canvas.setrenderproperty = setrenderproperty

local GLOBALS = { "Drawing", "cleardrawcache", "isrenderobj", "getrenderproperty", "setrenderproperty" }

-- Exposes Canvas as the global Drawing library so existing scripts use it.
-- Returns false (and changes nothing) if a Drawing library already exists,
-- unless force is true.
function Canvas:Install(force)
    if rawget(Env, "Drawing") ~= nil and rawget(Env, "Drawing") ~= Drawing and not force then
        return false
    end
    if not Previous then
        Previous = {}
        for _, name in ipairs(GLOBALS) do
            Previous[name] = rawget(Env, name)
        end
    end
    Env.Drawing = Drawing
    Env.cleardrawcache = cleardrawcache
    Env.isrenderobj = isrenderobj
    Env.getrenderproperty = getrenderproperty
    Env.setrenderproperty = setrenderproperty
    return true
end

-- Restores whatever globals Install() replaced.
function Canvas:Uninstall()
    if not Previous then
        return
    end
    for _, name in ipairs(GLOBALS) do
        Env[name] = Previous[name]
    end
    Previous = nil
end

-- Removes everything, disconnects, and destroys the ScreenGui.
function Canvas:Destroy()
    if not Canvas.Alive then
        return
    end
    Canvas:Clear()
    Canvas:Uninstall()
    for _, connection in ipairs(Connections) do
        connection:Disconnect()
    end
    table.clear(Connections)
    for _, pool in next, Pools do
        for _, entry in ipairs(pool) do
            entry.Container.i:Destroy()
        end
        table.clear(pool)
    end
    Root.i:Destroy()
    Canvas.Alive = false
    if rawget(Env, "__CanvasLibrary") == Canvas then
        Env.__CanvasLibrary = nil
    end
end

-- Internals, for tests and debugging.
Canvas.Internal = {
    State = function(object)
        return object[STATE]
    end,
    Root = Root,
    Stats = Stats,
    StepTweens = stepTweens,
    Viewport = function()
        return ViewW, ViewH
    end,
}

--------------------------------------------------------------------------------
-- Startup
--------------------------------------------------------------------------------

refreshViewport()

Connections[#Connections + 1] = Root.i:GetPropertyChangedSignal("AbsoluteSize"):Connect(refreshViewport)

Connections[#Connections + 1] = RunService.RenderStepped:Connect(function()
    if #Tweens > 0 then
        stepTweens(os.clock())
    end
    -- Safety net: anything still pending is drawn before the frame.
    if DirtyCount > 0 then
        flush()
    end
end)

Env.__CanvasLibrary = Canvas

return Canvas
