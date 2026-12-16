# Canvas

A drawing library written in pure Luau and built on GUI instances: Frames, TextLabels, ImageLabels and UIStroke, inside one ScreenGui parented to `gethui()`. You can use it in place of the common `Drawing` API, and it adds extra shapes and effects.

```lua
local Canvas = loadstring(game:HttpGet("https://raw.githubusercontent.com/NikoNoice/Canvas/main/Canvas.lua"))()
```

### Quick test

Run either of these in an executor:

```lua
-- Boxes (full and corner styles), names, distance and health bars on your own
-- character (third person) and on NPCs, plus a stats HUD
loadstring(game:HttpGet("https://raw.githubusercontent.com/NikoNoice/Canvas/main/Examples/TestIndicators.lua"))()

-- Every shape type: gradients, rounded boxes, circles, filled triangles,
-- an animated path and tweens
loadstring(game:HttpGet("https://raw.githubusercontent.com/NikoNoice/Canvas/main/Examples/CanvasShowcase.lua"))()
```

In the indicator test, use these keys:
- **B** switches between full and corner boxes.
- **N** toggles names and distance.
- **H** toggles health bars.
- **J** toggles demo health, which animates the bars.
- **V** hides or shows everything.
- **End** unloads the test.

Running the script again replaces the previous run.

## Why use it instead of a Drawing shim

| | Typical Lua Drawing shim | Canvas |
|---|---|---|
| Positioning | Integer pixel offsets, so moving lines jitter | Sub-pixel positions, using UDim2 Scale |
| Property writes | Every write goes straight to the engine | Writes are batched once per frame, and only changed values are sent |
| Removing objects | Instances are destroyed and created again | Instances are pooled and reused |
| Off-screen objects | Still updated | Culled |
| Circles | Polygons | Real smooth circles |
| Extras | None | Rounded corners, gradients, outlines, groups, clipping, tweens, paths |

## Drawing-compatible API

```lua
local Drawing = Canvas.Drawing          -- or Canvas:Install() to set the global

local line = Drawing.new("Line")        -- objects start hidden, like Drawing
line.From = Vector2.new(0, 0)
line.To = Vector2.new(200, 200)
line.Color = Color3.new(1, 0, 0)
line.Thickness = 2
line.Visible = true
line:Remove()
```

This covers the following:
- The classes `Line`, `Square`, `Circle`, `Text`, `Image`, `Triangle` and `Quad`.
- `Drawing.Fonts`, `cleardrawcache`, `isrenderobj`, `getrenderproperty`, `setrenderproperty`, `__OBJECT_EXISTS`, and the `:Remove()` and `:Destroy()` methods.

`Transparency` works as in Drawing: **1 is opaque and 0 is invisible**. `Opacity` is an alias for it.

- `Canvas:Install()` sets the global `Drawing` and its helper functions, but only if the executor doesn't already have them.
- `Canvas:Install(true)` replaces them even if they exist.
- `Canvas:Uninstall()` puts back whatever was there before.

## Native API

`Canvas.new(class, props)` creates objects that are visible by default and accept a property table:

```lua
local box = Canvas.new("Square", {
    Position = Vector2.new(100, 100),
    Size = Vector2.new(200, 120),
    Filled = true,
    Rounding = 8,
    Gradient = ColorSequence.new(Color3.fromRGB(255, 90, 120), Color3.fromRGB(90, 140, 255)),
    GradientRotation = 90,
})

box:Set({ Position = Vector2.new(50, 50), Transparency = 0.8 })
box:Tween({ Size = Vector2.new(300, 150) }, 0.4, Enum.EasingStyle.Quint)
```

### Properties

Every class has `Visible`, `ZIndex`, `Transparency`, `Color` (Group has no `Color`) and `Parent`.

| Class | Drawing properties | Extra properties |
|---|---|---|
| Line | `From`, `To`, `Thickness` | `Rounded` (round caps), `Outline`, `OutlineColor`, `OutlineThickness` |
| Square | `Position`, `Size`, `Thickness`, `Filled` | `Rounding`, `Rotation`, `Outline`, `OutlineColor`, `OutlineThickness`, `Gradient`, `GradientRotation` |
| Circle | `Position`, `Radius`, `Thickness`, `Filled`, `NumSides` (ignored) | `Outline`, `OutlineColor`, `OutlineThickness`, `Gradient`, `GradientRotation` |
| Text | `Text`, `Position`, `Size`, `Center`, `Outline`, `OutlineColor`, `Font`, `TextBounds` (read-only) | `OutlineThickness`, `RichText`; `Font` also accepts an `Enum.Font`, a `Font` object or a font name |
| Image | `Data`, `Position`, `Size`, `Rounding` | `Image` (an asset id such as `"rbxassetid://..."`); `Color` tints the image |
| Triangle | `PointA`, `PointB`, `PointC`, `Thickness`, `Filled` | `Rounded` |
| Quad | `PointA` to `PointD`, `Thickness`, `Filled` | `Rounded` |
| Path | – | `Points` (a list of Vector2), `Thickness`, `Closed`, `Filled` (convex shapes only), `Rounded`, `:SetPoints(list)` |
| Group | – | `Position`, `Size`, `Clip`, `:Add(obj)`, `:Clear()`, `:GetChildren()` |

`Path.Points` is copied when you assign it. Assign a new table to update the path, because editing the old table in place does nothing.

### Groups

```lua
local panel = Canvas.Group({ Position = Vector2.new(40, 40) })
panel:Add(Canvas.new("Text", { Text = "Hello", Position = Vector2.new(10, 10) }))
panel.Transparency = 0.5   -- fades every child
panel.Position = Vector2.new(80, 40)  -- moves every child
panel.Clip, panel.Size = true, Vector2.new(200, 100)  -- clips children
panel:Remove()             -- removes the children too
```

Children's positions are relative to the group. Groups can be nested.

### Settings

| Setting | Default | Meaning |
|---|---|---|
| `Canvas.Deferred` | `true` | Batch writes and apply them once per frame. Set it to `false` to apply every write immediately. |
| `Canvas.Culling` | `true` | Hide objects that are entirely off-screen. |
| `Canvas.Strict` | `false` | Raise an error when you set an unknown property. |
| `Canvas.PoolLimit` | `128` | The most removed objects kept for reuse, per class. |
| `Canvas.FontMap` | see source | Which `Enum.Font` each `Drawing.Fonts` index maps to. |

### Other methods

`Canvas:Flush()`, `Canvas:Clear()`, `Canvas:GetStats()`, `Canvas:Destroy()`, `Canvas.IsObject(value)`.

## How it works

- **Sub-pixel positions.** Every container is the size of the viewport, so positions and sizes are written as UDim2 *Scale* (`pixels / viewport size`). Scale is a float, unlike the integer *Offset*, so objects can sit between pixels.
- **Batching.** The first property write in a frame queues a single `task.defer` flush. That flush runs right after your RenderStepped handler finishes, in the same frame. A `RenderStepped` connection also flushes anything still pending.
- **Change detection.** Each instance keeps a cache of the values last written to it. A render recomputes everything in Lua, but sends only changed values to the engine.
- **Lines** are rotated Frames. **Circles** and **rounded corners** use `UICorner`. **Outlines** use `UIStroke`.
- **Filled triangles** are split along an altitude into two right triangles. Each right triangle is a rotated Frame cut diagonally with a hard-edged `UIGradient` transparency mask.

## Known limits

- Everything is drawn through Roblox's UI engine. Several thousand objects will still cost more than a native renderer would.
- `Group.Clip` cannot clip rotated objects (lines, triangles, rotated squares), because Roblox doesn't clip rotated GUI.
- Filled `Path` shapes and `Quad`s must be convex.
- `Image.Data` (raw image bytes) needs the `writefile` and `getcustomasset` functions. Without them, use `Image = "rbxassetid://..."`.

## Testing in Roblox Studio

You can also test without an executor. `Examples/Studio/` contains a visual test that shows 2D boxes (full and corner styles), names, distance, animated health bars and a stats HUD on NPC rigs:

1. In **ReplicatedStorage**, add a ModuleScript named `Canvas` and paste `Canvas.lua` into it.
2. In **StarterPlayer > StarterPlayerScripts**, add a LocalScript and paste `Examples/Studio/TargetIndicators.client.lua` into it.
3. In **ServerScriptService**, add a Script and paste `Examples/Studio/NPCDriver.server.lua` into it. This makes the rigs walk around and lose and regain health.
4. On the **Avatar** tab, use **Rig Builder** to add a few rigs to Workspace, then press **Play**.

Keys: **B** switches between full and corner boxes, **N** toggles names, **H** toggles health bars and **V** hides or shows everything. Player characters are not tracked.

`Examples/CanvasShowcase.lua` draws every shape type, including filled triangles, gradients and an animated path. It works as a LocalScript in Studio when the `Canvas` ModuleScript is present.

In Studio, Canvas parents its ScreenGui to **PlayerGui** because CoreGui is off-limits there. You can inspect everything it creates in the Explorer while the game runs.

## Tests

`tests/run.sh` runs the library tests and a smoke test of `Examples/TestIndicators.lua` with the standalone [Luau CLI](https://github.com/luau-lang/luau/releases), using a mock Roblox environment in `tests/mock_roblox.luau`. The tests cover geometry (including the triangle decomposition), batching, change detection, pooling, groups, culling, tweens and the Drawing-compatible API. They do not check how things look in game.
