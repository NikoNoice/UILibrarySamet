--[[
    Canvas test helper (server Script, Roblox Studio).

    Makes every NPC rig in Workspace wander around and randomly lose and
    regain health, so the indicators in TargetIndicators.client.lua have
    something to track. Health never drops below 5, so the rigs don't die.
]]

local Players = game:GetService("Players")

local random = Random.new()

local function npcs()
    local list = {}
    for _, model in ipairs(workspace:GetChildren()) do
        local humanoid = model:IsA("Model") and model:FindFirstChildOfClass("Humanoid")
        if humanoid and not Players:GetPlayerFromCharacter(model) then
            table.insert(list, { Model = model, Humanoid = humanoid, Root = model:FindFirstChild("HumanoidRootPart") })
        end
    end
    return list
end

-- Rig Builder rigs can come anchored; free them so they can walk.
for _, npc in ipairs(npcs()) do
    if npc.Root then
        npc.Root.Anchored = false
    end
end

while true do
    for _, npc in ipairs(npcs()) do
        local humanoid = npc.Humanoid
        humanoid.Health = math.clamp(humanoid.Health + random:NextNumber(-15, 10), 5, humanoid.MaxHealth)

        if npc.Root and random:NextNumber() < 0.25 then
            local offset = Vector3.new(random:NextNumber(-25, 25), 0, random:NextNumber(-25, 25))
            humanoid:MoveTo(npc.Root.Position + offset)
        end
    end
    task.wait(0.5)
end
