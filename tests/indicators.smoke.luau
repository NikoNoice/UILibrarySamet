--[[
    Smoke test for Examples/TestIndicators.lua: runs the real script against
    the mock environment and drives a few frames and key presses.
]]

local passed, failed = 0, 0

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

local function expectEq(actual, expected, label)
    if actual ~= expected then
        error(string.format("%s: expected %s, got %s", label, tostring(expected), tostring(actual)), 2)
    end
end

local RunService = Mock.Services.RunService
local Input = Mock.Services.UserInputService
local Players = Mock.Services.Players

local function frames(count)
    for _ = 1, count do
        FakeClock += 1 / 60
        RunService.RenderStepped:Fire(1 / 60)
        RunDeferred()
    end
end

local function press(keyName)
    Input.InputBegan:Fire({ KeyCode = Enum.KeyCode[keyName] }, false)
    frames(1)
end

print("TestIndicators smoke test")

local npc = MakeRig("Dummy", Vector3.new(-8, 0, 0))
local selfRig = MakeRig("Tester", Vector3.new(8, 0, 0))
MakeRig("SomeoneElse", Vector3.new(0, 0, 0), { OtherPlayer = true })
Players.LocalPlayer.Character = selfRig

RunTestIndicators()
RunDeferred()

local env = getgenv()
local Canvas = env.CanvasTest and env.CanvasTest.Canvas

test("script loads Canvas via the fallback URL", function()
    assert(Canvas, "env.CanvasTest.Canvas missing")
    expectEq(Canvas.Version, "1.0.0", "version")
    expectEq(HttpRequests, 2, "tried new URL, then old URL")
end)

test("tracks the NPC and yourself, not other players", function()
    frames(3)
    -- 2 indicators x (1 group + 1 box + 16 corner lines + 2 texts + 2 bars) + HUD
    expectEq(Canvas:GetStats().Objects, 2 * 22 + 1, "objects")
end)

test("boxes, names and health bars render without errors", function()
    frames(30)
    for _, message in ipairs(Warnings) do
        error("warning: " .. message)
    end
end)

test("keys toggle styles", function()
    press("B")
    expectEq(env.CanvasTest.Settings.BoxStyle, "Full", "full boxes")
    press("B")
    expectEq(env.CanvasTest.Settings.BoxStyle, "Corner", "corner boxes")
    press("J")
    expectEq(env.CanvasTest.Settings.DemoHealth, false, "demo health off")
    press("N")
    press("H")
    press("V")
    expectEq(env.CanvasTest.Settings.Enabled, false, "hidden")
    press("V")
    frames(5)
end)

test("NPC removal untracks it", function()
    Mock.Services.Workspace.DescendantRemoving:Fire(npc)
    frames(1)
    expectEq(Canvas:GetStats().Objects, 22 + 1, "objects")
end)

test("running again replaces the previous run", function()
    RunTestIndicators()
    RunDeferred()
    frames(2)
    -- the old run is unloaded; the new run tracks yourself and the NPC (still
    -- in the fake workspace list) again, plus its own HUD
    expectEq(Canvas:GetStats().Objects, 2 * 22 + 1, "objects after re-run")
    expectEq(#RunService.RenderStepped.Handlers, 2, "one Canvas + one test connection")
end)

test("End unloads everything", function()
    press("End")
    expectEq(Canvas:GetStats().Objects, 0, "objects")
    expectEq(env.CanvasTest, nil, "global cleared")
    expectEq(#RunService.RenderStepped.Handlers, 1, "only Canvas's own connection left")
end)

print(string.format("\n%d passed, %d failed", passed, failed))
if failed > 0 then
    error("tests failed")
end
