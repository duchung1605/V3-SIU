--!strict

-- Configuration
local CONFIG = {
    MenuToggleKey = Enum.KeyCode.RightShift,

    WalkSpeedMin = 16,
    WalkSpeedMax = 100,
    WalkSpeedDefault = 16,

    JumpMin = 7.2,
    JumpMax = 100,
    JumpDefault = 50,

    DistanceAboveEnemy = 8,
    LootStoppingDistance = 6,
    TweenSpeed = 0.35,
    TargetSearchInterval = 0.5,
    FallbackEnemyFolder = "Workspace.Enemies",
    LootTags = { "LootChest", "DevilFruit" },

    ESP = {
        OutlineColor = Color3.fromRGB(255, 80, 80),
        FillColor = Color3.fromRGB(255, 80, 80),
        HealthColor = Color3.fromRGB(80, 255, 120),
        TextColor = Color3.fromRGB(255, 255, 255),
        Opacity = 0.45,
        FillTransparency = 0.72,
        UpdateInterval = 0.5,
        HideSameTeam = false,
        ShowName = true,
        ShowHealth = true,
        ShowDistance = true,
    },
}

local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")
local Lighting = game:GetService("Lighting")
local CollectionService = game:GetService("CollectionService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local RunService = game:GetService("RunService")

local LocalPlayer = Players.LocalPlayer
local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")

local existingMenu = PlayerGui:FindFirstChild("MrDonUtilityMenu")
if existingMenu then
    existingMenu:Destroy()
end

local State = {
    enabled = {},
    cleanup = {},
    noclipRequests = {},
    noclipOriginals = {},
    lightingOriginal = nil,
    farmTarget = nil,
    lootTarget = nil,
    farmTween = nil,
    lootTween = nil,
    farmSelectedType = nil,
    lootSelectedTypes = {},
    espObjects = {},
    espConnections = {},
}

local function notify(message: string)
    if State.cleanup.notificationTween then
        State.cleanup.notificationTween:Cancel()
    end

    local notification = PlayerGui:FindFirstChild("UtilityNotification")
    if not notification then
        notification = Instance.new("ScreenGui")
        notification.Name = "UtilityNotification"
        notification.ResetOnSpawn = false
        notification.Parent = PlayerGui
    end

    local label = notification:FindFirstChild("Label")
    if not label then
        label = Instance.new("TextLabel")
        label.Name = "Label"
        label.Size = UDim2.fromOffset(260, 38)
        label.Position = UDim2.new(0.5, -130, 1, -70)
        label.AnchorPoint = Vector2.new(0.5, 1)
        label.BackgroundColor3 = Color3.fromRGB(32, 36, 46)
        label.TextColor3 = Color3.fromRGB(255, 255, 255)
        label.Font = Enum.Font.GothamMedium
        label.TextSize = 14
        label.BorderSizePixel = 0
        label.ZIndex = 50
        label.Parent = notification
    end

    label.Text = message
    label.Visible = true

    task.delay(2.5, function()
        if label and label.Parent then
            label.Visible = false
        end
    end)
end

local function getCharacter()
    return LocalPlayer.Character
end

local function getHumanoid()
    local character = getCharacter()
    if character then
        return character:FindFirstChildOfClass("Humanoid")
    end
    return nil
end

local function getHumanoidRootPart()
    local character = getCharacter()
    if character then
        return character:FindFirstChild("HumanoidRootPart")
    end
    return nil
end

local function cancelTween(tween)
    if tween then
        tween:Cancel()
    end
end

local function cancelCleanupHandle(handle)
    if typeof(handle) == "thread" then
        task.cancel(handle)
    elseif handle and handle.Disconnect then
        handle:Disconnect()
    elseif handle and handle.Cancel then
        handle:Cancel()
    end
end

local function startCleanup(name: string, connection)
    if State.cleanup[name] then
        cancelCleanupHandle(State.cleanup[name])
    end
    State.cleanup[name] = connection
end

local function stopCleanup(name: string)
    local connection = State.cleanup[name]
    if connection then
        cancelCleanupHandle(connection)
    end
    State.cleanup[name] = nil
end

-- Shared noclip management
local function applyCharacterNoclip(enabled: boolean)
    local character = getCharacter()
    if not character then
        return
    end

    if enabled then
        for _, part in ipairs(character:GetDescendants()) do
            if part:IsA("BasePart") then
                if State.noclipOriginals[part] == nil then
                    State.noclipOriginals[part] = part.CanCollide
                end
                part.CanCollide = false
            end
        end
    else
        for part, canCollide in pairs(State.noclipOriginals) do
            if part and part.Parent then
                part.CanCollide = canCollide
            end
            State.noclipOriginals[part] = nil
        end
    end
end

local function requestNoclip(owner: string)
    State.noclipRequests[owner] = true
    applyCharacterNoclip(true)
end

local function releaseNoclip(owner: string)
    State.noclipRequests[owner] = nil
    if next(State.noclipRequests) == nil then
        applyCharacterNoclip(false)
    end
end

local function refreshNoclip()
    for _, _ in pairs(State.noclipRequests) do
        applyCharacterNoclip(true)
        return
    end
    if State.enabled.Noclip then
        applyCharacterNoclip(true)
    else
        applyCharacterNoclip(false)
    end
end

-- Fix Lag
local LagOriginals = {}
local LagConnections = {}

local LagTypes = {
    ParticleEmitter = true,
    Trail = true,
    Beam = true,
    Smoke = true,
    Fire = true,
    Sparkles = true,
    PointLight = true,
    SpotLight = true,
    SurfaceLight = true,
}

local function isProtectedForLag(instance)
    local character = getCharacter()
    if character and instance:IsDescendantOf(character) then
        return true
    end
    if CollectionService:HasTag(instance, "FarmableEnemy") then
        return true
    end
    if instance:IsA("Model") then
        local humanoid = instance:FindFirstChildOfClass("Humanoid")
        if humanoid then
            return true
        end
    end
    return false
end

local function applyLagToInstance(instance)
    if isProtectedForLag(instance) then
        return
    end

    if instance:IsA("ParticleEmitter") then
        local key = instance
        LagOriginals[key] = LagOriginals[key] or {
            Enabled = instance.Enabled,
        }
        instance.Enabled = false
    elseif LagTypes[instance.ClassName] then
        local key = instance
        LagOriginals[key] = LagOriginals[key] or {
            Enabled = instance.Enabled,
        }
        instance.Enabled = false
    elseif instance:IsA("PostEffect") then
        local key = instance
        LagOriginals[key] = LagOriginals[key] or {
            Enabled = instance.Enabled,
        }
        instance.Enabled = false
    end
end

local function processLagExisting()
    for _, effect in ipairs(Workspace:GetDescendants()) do
        applyLagToInstance(effect)
    end
    for _, effect in ipairs(Lighting:GetDescendants()) do
        applyLagToInstance(effect)
    end
end

local function setFixLag(enabled: boolean)
    State.enabled.FixLag = enabled
    if enabled then
        processLagExisting()

        LagConnections.Descendant = Workspace.DescendantAdded:Connect(applyLagToInstance)
        LagConnections.Lighting = Lighting.DescendantAdded:Connect(applyLagToInstance)
        notify("Fix Lag enabled")
    else
        for _, connection in pairs(LagConnections) do
            connection:Disconnect()
        end
        table.clear(LagConnections)

        for instance, originals in pairs(LagOriginals) do
            if instance and instance.Parent then
                if originals.Enabled ~= nil then
                    instance.Enabled = originals.Enabled
                end
            end
        end
        table.clear(LagOriginals)
        notify("Fix Lag disabled")
    end
end

-- Full Bright
local FullBrightOriginals = {}

local function setFullBright(enabled: boolean)
    State.enabled.FullBright = enabled
    if enabled then
        local properties = {
            "Brightness",
            "Ambient",
            "OutdoorAmbient",
            "ExposureCompensation",
            "GlobalShadows",
        }

        FullBrightOriginals = {}
        for _, property in ipairs(properties) do
            FullBrightOriginals[property] = Lighting[property]
        end

        Lighting.Brightness = 3
        Lighting.Ambient = Color3.fromRGB(180, 180, 180)
        Lighting.OutdoorAmbient = Color3.fromRGB(180, 180, 180)
        Lighting.ExposureCompensation = 0.35
        Lighting.GlobalShadows = false
        notify("Full Bright enabled")
    else
        for property, value in pairs(FullBrightOriginals) do
            Lighting[property] = value
        end
        table.clear(FullBrightOriginals)
        notify("Full Bright disabled")
    end
end

-- Speed and jump
local WalkOriginalValue = nil
local JumpOriginal = nil
local WalkWarningConnection = nil
local JumpWarningConnection = nil

local function clamp(value: number, minimum: number, maximum: number)
    return math.clamp(value, minimum, maximum)
end

local function setWalkSpeed(enabled: boolean, value: number)
    State.enabled.WalkSpeed = enabled
    local humanoid = getHumanoid()
    if not humanoid then
        return
    end

    if enabled then
        if WalkOriginalValue == nil then
            WalkOriginalValue = humanoid.WalkSpeed
        end
        humanoid.WalkSpeed = clamp(value, CONFIG.WalkSpeedMin, CONFIG.WalkSpeedMax)

        if WalkWarningConnection then
            WalkWarningConnection:Disconnect()
        end
        WalkWarningConnection = humanoid:GetPropertyChangedSignal("WalkSpeed"):Connect(function()
            if State.enabled.WalkSpeed and math.abs(humanoid.WalkSpeed - value) > 0.1 then
                notify("Warning: the server changed Walk Speed")
            end
        end)
    else
        humanoid.WalkSpeed = WalkOriginalValue or CONFIG.WalkSpeedDefault
        WalkOriginalValue = nil
        if WalkWarningConnection then
            WalkWarningConnection:Disconnect()
            WalkWarningConnection = nil
        end
    end
end

local function setJump(enabled: boolean, value: number)
    State.enabled.HighJump = enabled
    local humanoid = getHumanoid()
    if not humanoid then
        return
    end

    if enabled then
        if JumpOriginal == nil then
            JumpOriginal = {
                UseJumpPower = humanoid.UseJumpPower,
                JumpHeight = humanoid.JumpHeight,
                JumpPower = humanoid.JumpPower,
            }
        end
        value = clamp(value, CONFIG.JumpMin, CONFIG.JumpMax)

        if humanoid.UseJumpPower then
            humanoid.JumpPower = value
        else
            humanoid.JumpHeight = value
        end
    else
        if JumpOriginal then
            humanoid.UseJumpPower = JumpOriginal.UseJumpPower
            humanoid.JumpHeight = JumpOriginal.JumpHeight
            humanoid.JumpPower = JumpOriginal.JumpPower
            JumpOriginal = nil
        end
    end
end

-- Character respawning
local RespawnConnection = nil
RespawnConnection = LocalPlayer.CharacterAdded:Connect(function(character)
    task.wait()
    refreshNoclip()

    if State.enabled.WalkSpeed then
        setWalkSpeed(true, State.pendingWalkSpeed or CONFIG.WalkSpeedDefault)
    end
    if State.enabled.HighJump then
        setJump(true, State.pendingJump or CONFIG.JumpDefault)
    end
end)

-- Enemy utilities
local function resolveEnemyFolder()
    local current = Workspace
    for _, name in ipairs(string.split(CONFIG.FallbackEnemyFolder, ".")) do
        if name ~= "Workspace" then
            current = current:FindFirstChild(name)
            if not current then
                return nil
            end
        end
    end
    return current
end

local function getEnemyTypes()
    local types = {}
    local found = {}

    for _, model in ipairs(CollectionService:GetTagged("FarmableEnemy")) do
        if model:IsA("Model") and model.Name ~= "" then
            found[model.Name] = true
        end
    end

    if next(found) then
        for name in pairs(found) do
            table.insert(types, name)
        end
    else
        local folder = resolveEnemyFolder()
        if folder then
            for _, child in ipairs(folder:GetChildren()) do
                if child:IsA("Model") then
                    found[child.Name] = true
                end
            end
        end
        for name in pairs(found) do
            table.insert(types, name)
        end
    end

    table.sort(types)
    return types
end

local function enemyIsAlive(enemy)
    if not enemy or not enemy.Parent or not enemy:IsA("Model") then
        return false
    end
    local humanoid = enemy:FindFirstChildOfClass("Humanoid")
    if not humanoid or humanoid.Health <= 0 then
        return false
    end
    return true
end

local function getEnemyRoot(enemy)
    if enemy and enemy:IsA("Model") then
        return enemy:FindFirstChild("HumanoidRootPart") or enemy.PrimaryPart
    end
    return nil
end

local function findNearestEnemy(enemyType)
    local root = getHumanoidRootPart()
    if not root then
        return nil
    end

    local nearest = nil
    local nearestDistance = math.huge
    for _, enemy in ipairs(CollectionService:GetTagged("FarmableEnemy")) do
        if enemy:IsA("Model") and enemy.Name == enemyType and enemyIsAlive(enemy) then
            local enemyRoot = getEnemyRoot(enemy)
            if enemyRoot then
                local distance = (enemyRoot.Position - root.Position).Magnitude
                if distance < nearestDistance then
                    nearest = enemy
                    nearestDistance = distance
                end
            end
        end
    end

    if nearest then
        return nearest
    end

    local folder = resolveEnemyFolder()
    if not folder then
        return nil
    end
    for _, enemy in ipairs(folder:GetChildren()) do
        if enemy:IsA("Model") and enemy.Name == enemyType and enemyIsAlive(enemy) then
            local enemyRoot = getEnemyRoot(enemy)
            if enemyRoot then
                local distance = (enemyRoot.Position - root.Position).Magnitude
                if distance < nearestDistance then
                    nearest = enemy
                    nearestDistance = distance
                end
            end
        end
    end
    return nearest
end

-- Must be connected to the experience's existing combat system.
local function attackTarget(target)
    -- Safe placeholder: no damage or RemoteEvent is invented.
    -- Example integration:
    -- existingCombatAPI.Attack(target)
    if not target then
        return
    end
end

local function stopAutoFarm()
    State.enabled.AutoFarm = false
    State.farmTarget = nil
    cancelTween(State.farmTween)
    State.farmTween = nil
    releaseNoclip("AutoFarm")
    stopCleanup("AutoFarmLoop")
    stopCleanup("AutoFarmHeartbeat")
    notify("Auto Farm disabled")
end

local function startAutoFarm()
    if not State.farmSelectedType then
        notify("Select an enemy type")
        return
    end
    if State.enabled.AutoLoot then
        stopAutoLoot()
    end

    State.enabled.AutoFarm = true
    requestNoclip("AutoFarm")
    notify("Auto Farm enabled")

    startCleanup("AutoFarmLoop", task.spawn(function()
        while State.enabled.AutoFarm do
            local target = State.farmTarget
            if not target or not enemyIsAlive(target) then
                State.farmTarget = findNearestEnemy(State.farmSelectedType)
                target = State.farmTarget
            end
            if target then
                attackTarget(target)
            else
                notify("Waiting for enemy to spawn")
            end
            task.wait(CONFIG.TargetSearchInterval)
        end
    end))

    startCleanup("AutoFarmHeartbeat", RunService.Heartbeat:Connect(function()
        if not State.enabled.AutoFarm then
            return
        end
        local character = getCharacter()
        local root = getHumanoidRootPart()
        if not character or not root or not State.farmTarget then
            return
        end
        if not enemyIsAlive(State.farmTarget) then
            State.farmTarget = nil
            return
        end

        local enemyRoot = getEnemyRoot(State.farmTarget)
        if not enemyRoot then
            State.farmTarget = nil
            return
        end

        local targetPosition = enemyRoot.Position + Vector3.new(
            0,
            CONFIG.DistanceAboveEnemy,
            0
        )
        local targetCFrame = CFrame.lookAt(targetPosition, enemyRoot.Position)
        if (root.Position - targetPosition).Magnitude > 4 then
            cancelTween(State.farmTween)
            State.farmTween = TweenService:Create(
                root,
                TweenInfo.new(CONFIG.TweenSpeed, Enum.EasingStyle.Linear),
                { CFrame = targetCFrame }
            )
            State.farmTween:Play()
        end
    end))
end

-- Loot utilities
local function getLootTags()
    local tags = {}
    for _, tag in ipairs(CONFIG.LootTags) do
        tags[tag] = true
    end
    return tags
end

local function getLootPosition(item)
    if item:IsA("BasePart") then
        return item.Position
    elseif item:IsA("Model") then
        if item.PrimaryPart then
            return item.PrimaryPart.Position
        end
        local root = item:FindFirstChild("Root") or item:FindFirstChild("HumanoidRootPart")
        if root and root:IsA("BasePart") then
            return root.Position
        end
        local firstPart = item:FindFirstChildWhichIsA("BasePart")
        if firstPart then
            return firstPart.Position
        end
    end
    return nil
end

local function findNearestLoot()
    local root = getHumanoidRootPart()
    if not root then
        return nil
    end

    local nearest = nil
    local nearestDistance = math.huge
    local tags = getLootTags()

    for tag in pairs(tags) do
        if State.lootSelectedTypes[tag] then
            for _, item in ipairs(CollectionService:GetTagged(tag)) do
                if item and item:IsDescendantOf(Workspace) then
                    local position = getLootPosition(item)
                    if position then
                        local distance = (position - root.Position).Magnitude
                        if distance < nearestDistance then
                            nearest = item
                            nearestDistance = distance
                        end
                    end
                end
            end
        end
    end
    return nearest
end

-- May use the experience's existing ProximityPrompt or ClickDetector.
-- This function never creates or fires invented RemoteEvents.
local function collectLoot(item)
    if not item or not item:IsDescendantOf(Workspace) then
        return false
    end
    local prompt = item:FindFirstChildWhichIsA("ProximityPrompt", true)
    if prompt and prompt.Enabled then
        -- Example: connect this to your known interaction system.
        return true
    end
    -- Existing loot system integration belongs here.
    return false
end

local function stopAutoLoot()
    State.enabled.AutoLoot = false
    State.lootTarget = nil
    cancelTween(State.lootTween)
    State.lootTween = nil
    releaseNoclip("AutoLoot")
    stopCleanup("AutoLootLoop")
    stopCleanup("AutoLootHeartbeat")
    notify("Auto Loot disabled")
end

local function startAutoLoot()
    if next(State.lootSelectedTypes) == nil then
        notify("Select at least one loot type")
        return
    end
    if State.enabled.AutoFarm then
        stopAutoFarm()
    end

    State.enabled.AutoLoot = true
    requestNoclip("AutoLoot")
    notify("Auto Loot enabled")

    startCleanup("AutoLootLoop", task.spawn(function()
        while State.enabled.AutoLoot do
            local target = State.lootTarget
            if not target or not target:IsDescendantOf(Workspace) then
                State.lootTarget = findNearestLoot()
                target = State.lootTarget
            end
            if target then
                collectLoot(target)
            else
                notify("Waiting for loot to spawn")
            end
            task.wait(CONFIG.TargetSearchInterval)
        end
    end))

    startCleanup("AutoLootHeartbeat", RunService.Heartbeat:Connect(function()
        if not State.enabled.AutoLoot then
            return
        end
        local root = getHumanoidRootPart()
        if not root then
            return
        end

        local target = State.lootTarget
        if not target or not target:IsDescendantOf(Workspace) then
            State.lootTarget = nil
            return
        end
        local position = getLootPosition(target)
        if not position then
            State.lootTarget = nil
            return
        end
        if (position - root.Position).Magnitude <= CONFIG.LootStoppingDistance then
            return
        end

        local targetCFrame = CFrame.lookAt(position, position + Vector3.yAxis)
        cancelTween(State.lootTween)
        State.lootTween = TweenService:Create(
            root,
            TweenInfo.new(CONFIG.TweenSpeed, Enum.EasingStyle.Linear),
            { CFrame = targetCFrame }
        )
        State.lootTween:Play()
    end))
end

-- Player ESP
local function removeESPObject(player)
    local objects = State.espObjects[player]
    if objects then
        if objects.Highlight then
            objects.Highlight:Destroy()
        end
        if objects.Billboard then
            objects.Billboard:Destroy()
        end
    end
    State.espObjects[player] = nil
end

local function removePlayerESP()
    for player in pairs(State.espObjects) do
        removeESPObject(player)
    end
    for _, connection in pairs(State.espConnections) do
        cancelCleanupHandle(connection)
    end
    table.clear(State.espConnections)
    table.clear(State.espObjects)
end

local function createPlayerESP(player)
    if player == LocalPlayer then
        return
    end
    if State.espObjects[player] then
        return
    end
    if CONFIG.ESP.HideSameTeam and player.Team and player.Team == LocalPlayer.Team then
        return
    end

    local character = player.Character
    if not character then
        return
    end
    local head = character:FindFirstChild("Head")
    if not head then
        return
    end

    local highlight = Instance.new("Highlight")
    highlight.Name = "UtilityESPHighlight"
    highlight.Adornee = character
    highlight.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
    highlight.FillColor = CONFIG.ESP.FillColor
    highlight.OutlineColor = CONFIG.ESP.OutlineColor
    highlight.FillTransparency = CONFIG.ESP.FillTransparency
    highlight.OutlineTransparency = 0
    highlight.Parent = character

    local billboard = Instance.new("BillboardGui")
    billboard.Name = "UtilityESP"
    billboard.Adornee = head
    billboard.AlwaysOnTop = true
    billboard.Size = UDim2.fromOffset(180, 70)
    billboard.StudsOffsetWorldSpace = Vector3.new(0, 3, 0)
    billboard.Parent = head

    local frame = Instance.new("Frame")
    frame.Size = UDim2.fromScale(1, 1)
    frame.BackgroundColor3 = Color3.fromRGB(20, 22, 28)
    frame.BackgroundTransparency = 0.25
    frame.BorderSizePixel = 0
    frame.Parent = billboard
    Instance.new("UICorner", frame).CornerRadius = UDim.new(0, 6)

    local text = Instance.new("TextLabel")
    text.Name = "Info"
    text.Size = UDim2.new(1, -12, 0, 42)
    text.Position = UDim2.fromOffset(6, 4)
    text.BackgroundTransparency = 1
    text.TextColor3 = CONFIG.ESP.TextColor
    text.TextXAlignment = Enum.TextXAlignment.Left
    text.Font = Enum.Font.GothamMedium
    text.TextSize = 12
    text.Parent = frame

    local healthBack = Instance.new("Frame")
    healthBack.Size = UDim2.new(1, -12, 0, 5)
    healthBack.Position = UDim2.new(0, 6, 1, -10)
    healthBack.BackgroundColor3 = Color3.fromRGB(60, 60, 60)
    healthBack.BorderSizePixel = 0
    healthBack.Parent = frame
    Instance.new("UICorner", healthBack).CornerRadius = UDim.new(1, 0)

    local healthFill = Instance.new("Frame")
    healthFill.Name = "HealthFill"
    healthFill.Size = UDim2.fromScale(1, 1)
    healthFill.BackgroundColor3 = CONFIG.ESP.HealthColor
    healthFill.BorderSizePixel = 0
    healthFill.Parent = healthBack
    Instance.new("UICorner", healthFill).CornerRadius = UDim.new(1, 0)

    State.espObjects[player] = {
        Highlight = highlight,
        Billboard = billboard,
        Text = text,
        HealthFill = healthFill,
    }
end

local function updateESP()
    local localRoot = getHumanoidRootPart()
    for player, objects in pairs(State.espObjects) do
        local character = player.Character
        local humanoid = character and character:FindFirstChildOfClass("Humanoid")
        local head = character and character:FindFirstChild("Head")
        if not humanoid or not head then
            removeESPObject(player)
        else
            local parts = {}
            if CONFIG.ESP.ShowName then
                table.insert(parts, player.DisplayName)
            end
            if CONFIG.ESP.ShowHealth then
                table.insert(parts, string.format("HP %d", math.max(0, humanoid.Health)))
            end
            if CONFIG.ESP.ShowDistance and localRoot then
                local distance = (head.Position - localRoot.Position).Magnitude
                table.insert(parts, string.format("%dm", math.floor(distance)))
            end
            objects.Text.Text = table.concat(parts, " | ")

            local ratio = math.clamp(humanoid.Health / math.max(humanoid.MaxHealth, 1), 0, 1)
            objects.HealthFill.Size = UDim2.fromScale(ratio, 1)
        end
    end
end

local function setESP(enabled: boolean)
    State.enabled.ESP = enabled
    if not enabled then
        removePlayerESP()
        notify("Player ESP disabled")
        return
    end

    for _, player in ipairs(Players:GetPlayers()) do
        createPlayerESP(player)
    end

    State.espConnections.PlayerAdded = Players.PlayerAdded:Connect(function(player)
        player.CharacterAdded:Connect(function()
            task.wait()
            if State.enabled.ESP then
                removeESPObject(player)
                createPlayerESP(player)
            end
        end)
    end)

    State.espConnections.PlayerRemoving = Players.PlayerRemoving:Connect(removeESPObject)
    State.espConnections.CharacterRemoving = RunService.Heartbeat:Connect(function()
    end)

    State.espConnections.Update = task.spawn(function()
        while State.enabled.ESP do
            updateESP()
            task.wait(CONFIG.ESP.UpdateInterval)
        end
    end)
    notify("Player ESP enabled")
end

-- UI
local function makeCorner(parent, radius)
    local corner = Instance.new("UICorner")
    corner.CornerRadius = UDim.new(0, radius)
    corner.Parent = parent
    return corner
end

local screenGui = Instance.new("ScreenGui")
screenGui.Name = "MrDonUtilityMenu"
screenGui.ResetOnSpawn = false
screenGui.IgnoreGuiInset = true
screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
screenGui.Parent = PlayerGui

local menu = Instance.new("Frame")
menu.Name = "Menu"
menu.Size = UDim2.fromOffset(330, 500)
menu.Position = UDim2.new(0, 80, 0.5, -250)
menu.BackgroundColor3 = Color3.fromRGB(26, 29, 38)
menu.BorderSizePixel = 0
menu.Parent = screenGui
makeCorner(menu, 10)

local titleBar = Instance.new("Frame")
titleBar.Name = "TitleBar"
titleBar.Size = UDim2.new(1, 0, 0, 42)
titleBar.BackgroundColor3 = Color3.fromRGB(34, 38, 49)
titleBar.BorderSizePixel = 0
titleBar.Parent = menu
makeCorner(titleBar, 10)

local title = Instance.new("TextLabel")
title.Size = UDim2.new(1, -100, 1, 0)
title.Position = UDim2.fromOffset(14, 0)
title.BackgroundTransparency = 1
title.Text = "Utility Menu"
title.TextXAlignment = Enum.TextXAlignment.Left
title.TextColor3 = Color3.fromRGB(255, 255, 255)
title.Font = Enum.Font.GothamBold
title.TextSize = 15
title.Parent = titleBar

local minimizeButton = Instance.new("TextButton")
minimizeButton.Size = UDim2.fromOffset(38, 28)
minimizeButton.Position = UDim2.new(1, -82, 0.5, -14)
minimizeButton.Text = "-"
minimizeButton.Font = Enum.Font.GothamBold
minimizeButton.TextSize = 18
minimizeButton.TextColor3 = Color3.fromRGB(255, 255, 255)
minimizeButton.BackgroundColor3 = Color3.fromRGB(52, 56, 68)
minimizeButton.BorderSizePixel = 0
minimizeButton.Parent = titleBar
makeCorner(minimizeButton, 7)

local closeButton = Instance.new("TextButton")
closeButton.Size = UDim2.fromOffset(38, 28)
closeButton.Position = UDim2.new(1, -40, 0.5, -14)
closeButton.Text = "X"
closeButton.Font = Enum.Font.GothamBold
closeButton.TextSize = 13
closeButton.TextColor3 = Color3.fromRGB(255, 255, 255)
closeButton.BackgroundColor3 = Color3.fromRGB(170, 67, 67)
closeButton.BorderSizePixel = 0
closeButton.Parent = titleBar
makeCorner(closeButton, 7)

local content = Instance.new("ScrollingFrame")
content.Name = "Content"
content.Position = UDim2.fromOffset(10, 52)
content.Size = UDim2.new(1, -20, 1, -62)
content.CanvasSize = UDim2.fromOffset(0, 800)
content.ScrollBarThickness = 5
content.BackgroundTransparency = 1
content.BorderSizePixel = 0
content.Parent = menu
Instance.new("UIListLayout", content).Padding = UDim.new(0, 8)

local dragInput = nil
local dragging = false
local dragStart = nil
local startPosition = nil

titleBar.InputBegan:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1
        or input.UserInputType == Enum.UserInputType.Touch then
        dragging = true
        dragStart = input.Position
        startPosition = menu.Position
        input.Changed:Connect(function()
            if input.UserInputState == Enum.UserInputState.End then
                dragging = false
            end
        end)
    end
end)

UserInputService.InputChanged:Connect(function(input)
    if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement
        or input.UserInputType == Enum.UserInputType.Touch) then
        local delta = input.Position - dragStart
        menu.Position = UDim2.new(
            startPosition.X.Scale,
            startPosition.X.Offset + delta.X,
            startPosition.Y.Scale,
            startPosition.Y.Offset + delta.Y
        )
    end
end)

closeButton.Activated:Connect(function()
    menu.Visible = false
end)

local minimized = false
minimizeButton.Activated:Connect(function()
    minimized = not minimized
    content.Visible = not minimized
    menu.Size = minimized and UDim2.fromOffset(330, 42) or UDim2.fromOffset(330, 500)
end)

UserInputService.InputBegan:Connect(function(input, processed)
    if not processed and input.KeyCode == CONFIG.MenuToggleKey then
        menu.Visible = not menu.Visible
    end
end)

local function createToggle(name, callback)
    local row = Instance.new("Frame")
    row.Size = UDim2.new(1, 0, 0, 38)
    row.BackgroundColor3 = Color3.fromRGB(38, 42, 54)
    row.BorderSizePixel = 0
    row.Parent = content
    makeCorner(row, 8)

    local label = Instance.new("TextLabel")
    label.Position = UDim2.fromOffset(10, 0)
    label.Size = UDim2.new(1, -70, 1, 0)
    label.BackgroundTransparency = 1
    label.Text = name
    label.TextXAlignment = Enum.TextXAlignment.Left
    label.TextColor3 = Color3.fromRGB(245, 245, 245)
    label.Font = Enum.Font.GothamMedium
    label.TextSize = 14
    label.Parent = row

    local button = Instance.new("TextButton")
    button.Position = UDim2.new(1, -52, 0.5, -13)
    button.Size = UDim2.fromOffset(42, 26)
    button.Text = ""
    button.BackgroundColor3 = Color3.fromRGB(80, 84, 96)
    button.BorderSizePixel = 0
    button.Parent = row
    makeCorner(button, 13)

    local knob = Instance.new("Frame")
    knob.Size = UDim2.fromOffset(20, 20)
    knob.Position = UDim2.fromOffset(3, 3)
    knob.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
    knob.BorderSizePixel = 0
    knob.Parent = button
    makeCorner(knob, 10)

    local enabled = false
    button.Activated:Connect(function()
        enabled = not enabled
        TweenService:Create(button, TweenInfo.new(0.12), {
            BackgroundColor3 = enabled and Color3.fromRGB(60, 180, 105) or Color3.fromRGB(80, 84, 96),
        }):Play()
        TweenService:Create(knob, TweenInfo.new(0.12), {
            Position = enabled and UDim2.fromOffset(19, 3) or UDim2.fromOffset(3, 3),
        }):Play()
        callback(enabled)
    end)

    return row
end

local function createSlider(name, minimum, maximum, defaultValue, callback)
    local row = Instance.new("Frame")
    row.Size = UDim2.new(1, 0, 0, 58)
    row.BackgroundColor3 = Color3.fromRGB(38, 42, 54)
    row.BorderSizePixel = 0
    row.Parent = content
    makeCorner(row, 8)

    local label = Instance.new("TextLabel")
    label.Position = UDim2.fromOffset(10, 4)
    label.Size = UDim2.new(1, -90, 0, 18)
    label.BackgroundTransparency = 1
    label.Text = name
    label.TextXAlignment = Enum.TextXAlignment.Left
    label.TextColor3 = Color3.fromRGB(245, 245, 245)
    label.Font = Enum.Font.GothamMedium
    label.TextSize = 13
    label.Parent = row

    local input = Instance.new("TextBox")
    input.Position = UDim2.new(1, -70, 0, 4)
    input.Size = UDim2.fromOffset(60, 24)
    input.Text = tostring(defaultValue)
    input.BackgroundColor3 = Color3.fromRGB(28, 31, 40)
    input.TextColor3 = Color3.fromRGB(255, 255, 255)
    input.Font = Enum.Font.Gotham
    input.TextSize = 12
    input.ClearTextOnFocus = false
    input.Parent = row
    makeCorner(input, 6)

    local bar = Instance.new("TextButton")
    bar.Position = UDim2.fromOffset(10, 34)
    bar.Size = UDim2.new(1, -20, 0, 8)
    bar.Text = ""
    bar.BackgroundColor3 = Color3.fromRGB(68, 72, 84)
    bar.BorderSizePixel = 0
    bar.Parent = row
    makeCorner(bar, 4)

    local fill = Instance.new("Frame")
    fill.Size = UDim2.fromScale((defaultValue - minimum) / (maximum - minimum), 1)
    fill.BackgroundColor3 = Color3.fromRGB(95, 165, 255)
    fill.BorderSizePixel = 0
    fill.Parent = bar
    makeCorner(fill, 4)

    local drag = false
    local function applyPosition(position)
        local relative = math.clamp((position - bar.AbsolutePosition.X) / bar.AbsoluteSize.X, 0, 1)
        local value = clamp(minimum + (maximum - minimum) * relative, minimum, maximum)
        value = math.round(value * 10) / 10
        fill.Size = UDim2.fromScale(relative, 1)
        input.Text = tostring(value)
        callback(value)
    end

    bar.InputBegan:Connect(function(inputObject)
        if inputObject.UserInputType == Enum.UserInputType.MouseButton1
            or inputObject.UserInputType == Enum.UserInputType.Touch then
            drag = true
            applyPosition(inputObject.Position.X)
            inputObject.Changed:Connect(function()
                if inputObject.UserInputState == Enum.UserInputState.End then
                    drag = false
                end
            end)
        end
    end)

    UserInputService.InputChanged:Connect(function(inputObject)
        if drag and (inputObject.UserInputType == Enum.UserInputType.MouseMovement
            or inputObject.UserInputType == Enum.UserInputType.Touch) then
            applyPosition(inputObject.Position.X)
        end
    end)

    input.FocusLost:Connect(function()
        local value = tonumber(input.Text)
        if not value then
            input.Text = tostring(defaultValue)
            callback(defaultValue)
            notify("Invalid numeric value")
            return
        end
        value = clamp(value, minimum, maximum)
        input.Text = tostring(value)
        local relative = (value - minimum) / (maximum - minimum)
        fill.Size = UDim2.fromScale(relative, 1)
        callback(value)
    end)

    return row
end

local function createDropdown(name, options, callback, allowMultiple)
    local container = Instance.new("Frame")
    container.Size = UDim2.new(1, 0, 0, 82)
    container.BackgroundColor3 = Color3.fromRGB(38, 42, 54)
    container.BorderSizePixel = 0
    container.Parent = content
    makeCorner(container, 8)

    local label = Instance.new("TextLabel")
    label.Position = UDim2.fromOffset(10, 4)
    label.Size = UDim2.new(1, -20, 0, 18)
    label.BackgroundTransparency = 1
    label.Text = name
    label.TextXAlignment = Enum.TextXAlignment.Left
    label.TextColor3 = Color3.fromRGB(245, 245, 245)
    label.Font = Enum.Font.GothamMedium
    label.TextSize = 13
    label.Parent = container

    local search = Instance.new("TextBox")
    search.Position = UDim2.fromOffset(10, 28)
    search.Size = UDim2.new(1, -20, 0, 24)
    search.PlaceholderText = "Search..."
    search.Text = ""
    search.BackgroundColor3 = Color3.fromRGB(28, 31, 40)
    search.TextColor3 = Color3.fromRGB(255, 255, 255)
    search.Font = Enum.Font.Gotham
    search.TextSize = 12
    search.Parent = container
    makeCorner(search, 6)

    local list = Instance.new("ScrollingFrame")
    list.Position = UDim2.fromOffset(10, 58)
    list.Size = UDim2.new(1, -20, 0, 80)
    list.CanvasSize = UDim2.fromOffset(0, 0)
    list.AutomaticCanvasSize = Enum.AutomaticSize.Y
    list.ScrollBarThickness = 4
    list.BackgroundColor3 = Color3.fromRGB(30, 33, 43)
    list.BorderSizePixel = 0
    list.Visible = false
    list.Parent = container
    makeCorner(list, 6)
    Instance.new("UIListLayout", list).Padding = UDim.new(0, 2)

    local selected = {}
    local function rebuild(filter)
        for _, child in ipairs(list:GetChildren()) do
            if child:IsA("TextButton") then
                child:Destroy()
            end
        end
        local count = 0
        for _, option in ipairs(options) do
            if filter == "" or string.find(string.lower(option), string.lower(filter), 1, true) then
                count += 1
                local button = Instance.new("TextButton")
                button.Size = UDim2.new(1, -4, 0, 24)
                button.BackgroundColor3 = selected[option]
                    and Color3.fromRGB(60, 160, 105)
                    or Color3.fromRGB(43, 47, 60)
                button.Text = option
                button.TextColor3 = Color3.fromRGB(255, 255, 255)
                button.Font = Enum.Font.Gotham
                button.TextSize = 12
                button.BorderSizePixel = 0
                button.Parent = list
                makeCorner(button, 5)

                button.Activated:Connect(function()
                    if allowMultiple then
                        selected[option] = not selected[option]
                        button.BackgroundColor3 = selected[option]
                            and Color3.fromRGB(60, 160, 105)
                            or Color3.fromRGB(43, 47, 60)
                        callback(selected)
                    else
                        for key in pairs(selected) do
                            selected[key] = nil
                        end
                        selected[option] = true
                        list.Visible = false
                        search.Text = option
                        callback(option)
                    end
                end)
            end
        end
        list.CanvasSize = UDim2.fromOffset(0, count * 26)
    end

    search.Focused:Connect(function()
        list.Visible = true
        rebuild(search.Text)
    end)
    search:GetPropertyChangedSignal("Text"):Connect(function()
        rebuild(search.Text)
    end)
    search.FocusLost:Connect(function(pressed)
        task.delay(0.12, function()
            if not allowMultiple then
                local exact = selected
                if next(exact) == nil then
                    search.Text = ""
                end
            end
        end)
    end)

    rebuild("")
    return {
        container = container,
        refresh = function(newOptions)
            options = newOptions
            rebuild(search.Text)
        end,
    }
end

createToggle("Fix Lag", setFixLag)
createToggle("Full Bright", setFullBright)

createSlider(
    "Walk Speed",
    CONFIG.WalkSpeedMin,
    CONFIG.WalkSpeedMax,
    CONFIG.WalkSpeedDefault,
    function(value)
        if State.enabled.WalkSpeed then
            setWalkSpeed(true, value)
        else
            State.pendingWalkSpeed = value
        end
    end
)

createToggle("Speed Walk", function(enabled)
    setWalkSpeed(enabled, State.pendingWalkSpeed or CONFIG.WalkSpeedDefault)
end)

createSlider(
    "Jump",
    CONFIG.JumpMin,
    CONFIG.JumpMax,
    CONFIG.JumpDefault,
    function(value)
        if State.enabled.HighJump then
            setJump(true, value)
        else
            State.pendingJump = value
        end
    end
)

createToggle("High Jump", function(enabled)
    setJump(enabled, State.pendingJump or CONFIG.JumpDefault)
end)

createToggle("Noclip", function(enabled)
    State.enabled.Noclip = enabled
    if enabled then
        requestNoclip("Noclip")
    else
        releaseNoclip("Noclip")
    end
end)

createToggle("Player ESP", setESP)

local enemyDropdown = createDropdown(
    "Auto Farm Enemy",
    getEnemyTypes(),
    function(selected)
        for enemyType in pairs(selected) do
            State.farmSelectedType = enemyType
        end
    end,
    false
)

createToggle("Auto Farm", function(enabled)
    if enabled then
        startAutoFarm()
    else
        stopAutoFarm()
    end
end)

createDropdown(
    "Auto Loot",
    getLootTags and CONFIG.LootTags or {},
    function(selected)
        State.lootSelectedTypes = {}
        for lootType, isSelected in pairs(selected) do
            if isSelected then
                State.lootSelectedTypes[lootType] = true
            end
        end
    end,
    true
)

createToggle("Auto Loot", function(enabled)
    if enabled then
        startAutoLoot()
    else
        stopAutoLoot()
    end
end)

task.spawn(function()
    while screenGui.Parent do
        if State.enabled.AutoFarm then
            enemyDropdown.refresh(getEnemyTypes())
        end
        task.wait(2)
    end
end)

LocalPlayer.CharacterRemoving:Connect(function()
    for owner in pairs(State.noclipRequests) do
        State.noclipRequests[owner] = true
    end
end)

LocalPlayer.CharacterAdded:Connect(function(character)
    character:WaitForChild("HumanoidRootPart")
    refreshNoclip()
end)

notify("Utility Menu ready")