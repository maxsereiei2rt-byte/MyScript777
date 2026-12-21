local CATCH_WAIT_TIME = 5
local Players = game:GetService("Players")
local VirtualInputManager = game:GetService("VirtualInputManager")
local UserInputService = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

-- ลบ GUI เก่า
local old = playerGui:FindFirstChild("FishingMonitor")
if old then old:Destroy() end

-- SETTINGS
local CAST_TIME = 2
local REEL_TIME = 0.1
local UPDATE_RATE = 0.03
local LOOK_AHEAD = 0.15
local SMOOTHING = 0.25
local DEAD_ZONE = 0.18
local NEXT_CAST_DELAY = 0.7

-- STATE
local castLocked = false
local fishingCycle = false
local enabled = false
local running = true
local mouseHeld = false
local phase = "OFF"
local forceInput
local equipFishingRod
local setInfo

local previousFishX
local previousZoneX
local previousTime
local smoothFishSpeed = 0
local smoothZoneSpeed = 0
local previousProgress

local function lockFishing()
    castLocked = true
    fishingCycle = true
end

local function unlockFishing()
    castLocked = false
    fishingCycle = false
end

-- MOUSE CONTROL
local function setMouseHeld(hold)
    if mouseHeld == hold then return true end

    local success, err = pcall(function()
        VirtualInputManager:SendMouseButtonEvent(
            0, 0, 0, hold, game, 0
        )
    end)

    if success then
        mouseHeld = hold
        return true
    else
        warn("Mouse input failed:", err)
        return false
    end
end

local function resetTracking()
    previousFishX = nil
    previousZoneX = nil
    previousTime = nil
    previousProgress = nil
    smoothFishSpeed = 0
    smoothZoneSpeed = 0
end

local function isActive()
    return enabled and running
end

-- FIND BITE MESSAGE
local function findBiteMessage()
    for _, obj in ipairs(playerGui:GetDescendants()) do
        if (obj:IsA("TextLabel") or obj:IsA("TextButton"))
            and string.find(obj.Text, "ปลากินแล้ว", 1, true) then
            return true
        end
    end
    return false
end

-- FIND MINIGAME UI
local function findFishingUI()
    local fish, zone, fill

    for _, obj in ipairs(playerGui:GetDescendants()) do
        local name = obj.Name:lower()

        if name == "fish" then
            fish = obj
        elseif name == "zone" then
            zone = obj
        elseif name == "fill" then
            if obj.Parent and obj.Parent.Name == "Progress" then
                fill = obj
            end
        end
    end

    if fish and zone and fill then
        return fish, zone, fill
    end

    return nil
end



-- AUTO MANAGE FULL BOAT FISH

-- AUTO MANAGE FULL BOAT FISH
local function handleFullBoatFish()
    local pg = player:WaitForChild("PlayerGui")

    local swapGui = pg:FindFirstChild("NS_HoldFullSwap")
    local releaseGui = pg:FindFirstChild("NS_ReleaseFish")

    if not swapGui or not releaseGui then
        return false
    end

    local swapRoot = swapGui:FindFirstChild("Root")
    local releaseRoot = releaseGui:FindFirstChild("Root")

    if not swapRoot or not releaseRoot then
        return false
    end

    if not swapRoot.Visible or not releaseRoot.Visible then
        return false
    end

    local sign = swapRoot:FindFirstChild("NS_HoldFullSwapSign")
    local texts = sign and sign:FindFirstChild("Texts")
    local why = texts and texts:FindFirstChild("Why")

    local isNoCheaper =
        why and string.find(why.Text, "ไม่มีตัวถูกกว่า", 1, true)

    local button
    local holdTime

    if isNoCheaper then
        button = releaseRoot:FindFirstChild("NS_ReleaseFishHit")
        holdTime = 5
        setInfo("FULL BOAT\nReleasing fish...")
    else
        button = swapRoot:FindFirstChild("NS_HoldFullSwapHit")
        holdTime = 0.15
        setInfo("FULL BOAT\nSwapping fish...")
    end

    if not button or not button:IsA("GuiButton") then
        return false
    end

    if not button.Visible then
        return false
    end

    local pos = button.AbsolutePosition
    local size = button.AbsoluteSize

    if size.X <= 0 or size.Y <= 0 then
        return false
    end

    local inset = game:GetService("GuiService"):GetGuiInset()
    local x = pos.X + size.X / 2
    local y = pos.Y + size.Y / 2 + inset.Y

    local pressed = false

    local success = pcall(function()
        VirtualInputManager:SendMouseButtonEvent(
            x, y, 0, true, game, 0
        )
        pressed = true

        task.wait(holdTime)
    end)

    if pressed then
        pcall(function()
            VirtualInputManager:SendMouseButtonEvent(
                x, y, 0, false, game, 0
            )
        end)
    end

    if not success then
        return false
    end

    task.wait(0.5)
    return true
end




-- FIND FISH FORCE

local function findFishForce()
    for _, obj in ipairs(playerGui:GetDescendants()) do
        if obj:IsA("TextLabel") or obj:IsA("TextButton") then
            local raw = string.match(
                obj.Text,
                "แรงปลา%s*~?%s*([%d%.]+)%s*กก"
            )

            if raw then
                local force = tonumber(raw)

                if force then
                    return force
                end
            end
        end
    end

    return nil
end

-- WAIT FOR FISH FORCE

local function waitForFishForce(timeout)
    local startTime = os.clock()

    while isActive() and os.clock() - startTime < timeout do
        local force = findFishForce()

        if force ~= nil then
            return force
        end

        task.wait(0.1)
    end

    return nil
end



local function getMinimumForce()
    if not forceInput then
        return nil
    end

    local value = tonumber(forceInput.Text)

    if not value or value < 0 then
        return nil
    end

    return value
end



-- RESET FISHING ROD

local function resetFishingRod()
    local character = player.Character
    local humanoid = character
        and character:FindFirstChildOfClass("Humanoid")

    if not humanoid then
        return false
    end

    setMouseHeld(false)
    resetTracking()

    -- ยกเลิกการถือเบ็ด
    humanoid:UnequipTools()

    setInfo("REJECTING FISH\nWaiting for minigame to close...")

    -- รอ UI หาย สูงสุด 3 วินาที
    local startTime = os.clock()
    local uiClosed = false

    while isActive() and os.clock() - startTime < 3 do
        local fish, zone, fill = findFishingUI()

        if not (fish and zone and fill) then
            uiClosed = true
            break
        end

        task.wait(0.05)
    end

    if not isActive() then
        return false
    end

    if not uiClosed then
        -- UI ยังไม่หาย ไม่ฝืนเริ่มรอบใหม่
        setInfo("REJECT FAILED\nMinigame UI still visible")
        return false
    end

    task.wait(0.3)

    -- ใส่เบ็ดกลับ
    return equipFishingRod()
end



local ROD_NAME = "Red reel rod"

equipFishingRod = function()
    while isActive() do
        local character = player.Character
        local backpack = player:FindFirstChildOfClass("Backpack")
        local humanoid = character and character:FindFirstChildOfClass("Humanoid")

        if character and humanoid then
            -- ตรวจว่าถือเบ็ดอยู่แล้วหรือไม่
            local equippedRod = character:FindFirstChild(ROD_NAME)

            if equippedRod and equippedRod:IsA("Tool") then
                return true
            end

            -- ค้นหาเบ็ดใน Backpack
            local rod = backpack and backpack:FindFirstChild(ROD_NAME)

            if rod and rod:IsA("Tool") then
                local success, err = pcall(function()
                    humanoid:EquipTool(rod)
                end)

                if success then
                    task.wait(0.3)

                    if character:FindFirstChild(ROD_NAME) then
                        return true
                    end
                else
                    warn("Equip rod failed:", err)
                end
            end
        end

        setInfo(
            "Status: ON\n" ..
            "Mode: SEARCHING ROD\n" ..
            "Looking for: " .. ROD_NAME
        )

        task.wait(0.5)
    end

    return false
end



-- GUI
local gui = Instance.new("ScreenGui")
gui.Name = "FishingMonitor"
gui.ResetOnSpawn = false
gui.DisplayOrder = 999
gui.Parent = playerGui


local panel = Instance.new("Frame")
panel.Name = "MainPanel"
panel.AnchorPoint = Vector2.new(0.5, 0.5)
panel.Size = UDim2.fromOffset(360, 330)
panel.Position = UDim2.new(0.5, 0, 0.5, 0)
panel.BackgroundColor3 = Color3.fromRGB(15, 25, 40)
panel.BorderSizePixel = 0
panel.Parent = gui

-- จำกัดขนาดให้เหมาะกับมือถือและคอม
local sizeLimit = Instance.new("UISizeConstraint")
sizeLimit.MinSize = Vector2.new(0, 0)
sizeLimit.MaxSize = Vector2.new(420, 360)
sizeLimit.Parent = panel

-- มุมโค้ง
local panelCorner = Instance.new("UICorner")
panelCorner.CornerRadius = UDim.new(0, 14)
panelCorner.Parent = panel

-- เส้นขอบสีฟ้า
local panelStroke = Instance.new("UIStroke")
panelStroke.Color = Color3.fromRGB(65, 170, 220)
panelStroke.Thickness = 1.3
panelStroke.Transparency = 0.25
panelStroke.Parent = panel

-- ไล่เฉดสีพื้นหลัง
local panelGradient = Instance.new("UIGradient")
panelGradient.Color = ColorSequence.new({
    ColorSequenceKeypoint.new(0, Color3.fromRGB(23, 39, 59)),
    ColorSequenceKeypoint.new(1, Color3.fromRGB(12, 21, 34))
})
panelGradient.Rotation = 90
panelGradient.Parent = panel


local title = Instance.new("TextLabel")
title.Size = UDim2.new(1, -40, 0, 38)
title.Position = UDim2.fromOffset(10, 0)
title.BackgroundTransparency = 1
title.Text = "AUTO FISHING V3"
title.TextColor3 = Color3.new(1, 1, 1)
title.Font = Enum.Font.GothamBold
title.TextSize = 17
title.Parent = panel

local close = Instance.new("TextButton")
close.Size = UDim2.fromOffset(30, 30)
close.Position = UDim2.new(1, -35, 0, 4)
close.Text = "X"
close.TextColor3 = Color3.new(1, 1, 1)
close.BackgroundColor3 = Color3.fromRGB(190, 50, 50)
close.Parent = panel


-- MINIMIZE BUTTON

local minimize = Instance.new("TextButton")
minimize.Name = "Minimize"
minimize.Size = UDim2.fromOffset(30, 30)
minimize.Position = UDim2.new(1, -70, 0, 4)
minimize.Text = "-"
minimize.TextSize = 24
minimize.Font = Enum.Font.GothamBold
minimize.TextColor3 = Color3.new(1, 1, 1)
minimize.BackgroundColor3 = Color3.fromRGB(75, 85, 110)
minimize.Parent = panel

local minimizeCorner = Instance.new("UICorner")
minimizeCorner.CornerRadius = UDim.new(0, 8)
minimizeCorner.Parent = minimize


-- AUTO FISHING SWITCH

local switchButton = Instance.new("TextButton")
switchButton.Name = "FishingSwitch"
switchButton.Size = UDim2.fromOffset(116, 44)
switchButton.Position = UDim2.fromOffset(15, 42)
switchButton.BackgroundColor3 = Color3.fromRGB(65, 75, 90)
switchButton.Text = ""
switchButton.AutoButtonColor = false
switchButton.Parent = panel

local switchCorner = Instance.new("UICorner")
switchCorner.CornerRadius = UDim.new(1, 0)
switchCorner.Parent = switchButton

local switchStroke = Instance.new("UIStroke")
switchStroke.Color = Color3.fromRGB(110, 140, 165)
switchStroke.Thickness = 1
switchStroke.Parent = switchButton

-- ข้อความ ON / OFF
local switchText = Instance.new("TextLabel")
switchText.Size = UDim2.fromScale(1, 1)
switchText.BackgroundTransparency = 1
switchText.Text = "OFF"
switchText.TextColor3 = Color3.fromRGB(230, 235, 245)
switchText.Font = Enum.Font.GothamBold
switchText.TextSize = 13
switchText.Parent = switchButton

-- ปุ่มวงกลมที่เลื่อน
local switchKnob = Instance.new("Frame")
switchKnob.Size = UDim2.fromOffset(36, 36)
switchKnob.Position = UDim2.fromOffset(4, 4)
switchKnob.BackgroundColor3 = Color3.fromRGB(245, 248, 255)
switchKnob.BorderSizePixel = 0
switchKnob.ZIndex = 2
switchKnob.Parent = switchButton

local knobCorner = Instance.new("UICorner")
knobCorner.CornerRadius = UDim.new(1, 0)
knobCorner.Parent = switchKnob

local knobStroke = Instance.new("UIStroke")
knobStroke.Color = Color3.fromRGB(190, 205, 220)
knobStroke.Thickness = 1
knobStroke.Parent = switchKnob


local function updateSwitch(state)
    local knobPosition
    local trackColor
    local text

    if state then
        knobPosition = UDim2.fromOffset(76, 4)
        trackColor = Color3.fromRGB(20, 170, 125)
        text = "ON"
    else
        knobPosition = UDim2.fromOffset(4, 4)
        trackColor = Color3.fromRGB(65, 75, 90)
        text = "OFF"
    end

    switchText.Text = text

    TweenService:Create(
        switchKnob,
        TweenInfo.new(0.22, Enum.EasingStyle.Quint, Enum.EasingDirection.Out),
        {Position = knobPosition}
    ):Play()

    TweenService:Create(
        switchButton,
        TweenInfo.new(0.22),
        {BackgroundColor3 = trackColor}
    ):Play()
end



-- FISH FORCE FILTER INPUT

local forceLabel = Instance.new("TextLabel")
forceLabel.Size = UDim2.fromOffset(160, 28)
forceLabel.Position = UDim2.fromOffset(15, 82)
forceLabel.BackgroundTransparency = 1
forceLabel.Text = "MIN FISH FORCE (KG)"
forceLabel.TextColor3 = Color3.new(1, 1, 1)
forceLabel.Font = Enum.Font.GothamBold
forceLabel.TextSize = 12
forceLabel.Parent = panel

forceInput = Instance.new("TextBox")
forceInput.Size = UDim2.fromOffset(100, 28)
forceInput.Position = UDim2.fromOffset(190, 82)
forceInput.BackgroundColor3 = Color3.fromRGB(55, 55, 65)
forceInput.TextColor3 = Color3.new(1, 1, 1)
forceInput.PlaceholderText = "10"
forceInput.Text = "10"
forceInput.TextColor3 = Color3.new(1, 1, 1)
forceInput.Font = Enum.Font.GothamBold
forceInput.TextSize = 14
forceInput.ClearTextOnFocus = false
forceInput.Parent = panel

Instance.new("UICorner", forceInput).CornerRadius =
    UDim.new(0, 5)


local info = Instance.new("TextLabel")
info.Position = UDim2.fromOffset(10, 120)
info.Size = UDim2.new(1, -20, 0, 260)
info.BackgroundTransparency = 1
info.TextColor3 = Color3.new(1, 1, 1)
info.TextSize = 13
info.Font = Enum.Font.Gotham
info.TextXAlignment = Enum.TextXAlignment.Left
info.TextYAlignment = Enum.TextYAlignment.Top
info.Text = "Status: OFF"
info.Parent = panel
local infoCorner = Instance.new("UICorner")
infoCorner.CornerRadius = UDim.new(0, 10)
infoCorner.Parent = info


-- SET INFO

setInfo = function(message)
    if info and info.Parent then
        info.Text = message
    end
end


-- MINIMIZE / RESTORE SYSTEM

local minimized = false

local normalSize = panel.Size
local miniSize = UDim2.fromOffset(52, 52)

local function setMinimized(state)
    minimized = state

    if minimized then
        panel.Size = miniSize

        title.Visible = false
        close.Visible = false
        switchButton.Visible = false
        forceLabel.Visible = false
        forceInput.Visible = false
        info.Visible = false

        minimize.Visible = true
        
minimize.Size = UDim2.fromOffset(46, 46)
minimize.Position = UDim2.fromOffset(3, 3)
minimize.Text = "N"
minimize.TextSize = 27
minimize.Font = Enum.Font.GothamBlack
minimize.TextColor3 = Color3.fromRGB(15, 115, 195)
minimize.BackgroundColor3 = Color3.fromRGB(220, 245, 255)

panel.BackgroundColor3 = Color3.fromRGB(20, 145, 210)
panelStroke.Color = Color3.fromRGB(80, 205, 255)
minimizeCorner.CornerRadius = UDim.new(1, 0)


        panelCorner.CornerRadius = UDim.new(1, 0)

    else
        panel.Size = normalSize

        title.Visible = true
        close.Visible = true
        switchButton.Visible = true
        forceLabel.Visible = true
        forceInput.Visible = true
        info.Visible = true

        minimize.Visible = true
        minimize.Size = UDim2.fromOffset(30, 30)
        minimize.Position = UDim2.new(1, -70, 0, 4)
        minimize.Text = "-"
        minimize.TextSize = 24
        minimize.BackgroundColor3 = Color3.fromRGB(75, 85, 110)
        minimizeCorner.CornerRadius = UDim.new(0, 8)
panelStroke.Color = Color3.fromRGB(65, 170, 220)

        panelCorner.CornerRadius = UDim.new(0, 14)
    end
end



-- MINIMIZE BUTTON CLICK + DRAG FIX

local dragging = false
local dragInput
local dragStart
local startPosition
local wasDragged = false

title.Active = true
minimize.Active = true

local function startDrag(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1
    or input.UserInputType == Enum.UserInputType.Touch then

        dragging = true
        wasDragged = false
        dragStart = input.Position
        startPosition = panel.Position
    end
end

title.InputBegan:Connect(function(input)
    if not minimized then
        startDrag(input)
    end
end)

minimize.InputBegan:Connect(function(input)
    if minimized then
        startDrag(input)
    end
end)

title.InputChanged:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseMovement
    or input.UserInputType == Enum.UserInputType.Touch then
        dragInput = input
    end
end)

minimize.InputChanged:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseMovement
    or input.UserInputType == Enum.UserInputType.Touch then
        dragInput = input
    end
end)

UserInputService.InputChanged:Connect(function(input)
    if dragging and (
        input == dragInput
        or input.UserInputType == Enum.UserInputType.MouseMovement
    ) then

        local delta = input.Position - dragStart

        if delta.Magnitude > 6 then
            wasDragged = true
        end

        panel.Position = UDim2.new(
            startPosition.X.Scale,
            startPosition.X.Offset + delta.X,
            startPosition.Y.Scale,
            startPosition.Y.Offset + delta.Y
        )
    end
end)

UserInputService.InputEnded:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1
    or input.UserInputType == Enum.UserInputType.Touch then
        dragging = false
    end
end)

minimize.MouseButton1Click:Connect(function()
    if wasDragged then
        wasDragged = false
        return
    end

    setMinimized(not minimized)
end)


-- DRAG MINIMIZED BUTTON
minimize.Active = true

minimize.InputBegan:Connect(function(input)
    if not minimized then return end

    if input.UserInputType == Enum.UserInputType.MouseButton1
    or input.UserInputType == Enum.UserInputType.Touch then
        dragging = true
        dragStart = input.Position
        startPosition = panel.Position

        input.Changed:Connect(function()
            if input.UserInputState == Enum.UserInputState.End then
                dragging = false
            end
        end)
    end
end)

minimize.InputChanged:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseMovement
    or input.UserInputType == Enum.UserInputType.Touch then
        dragInput = input
    end
end)



UserInputService.InputChanged:Connect(function(input)
    if dragging and (
        input == dragInput
        or input.UserInputType == Enum.UserInputType.MouseMovement
    ) then

        local delta = input.Position - dragStart

        panel.Position = UDim2.new(
            startPosition.X.Scale,
            startPosition.X.Offset + delta.X,
            startPosition.Y.Scale,
            startPosition.Y.Offset + delta.Y
        )
    end
end)


local function setPhase(newPhase)
    phase = newPhase
end

-- MINIGAME CONTROLLER
local function controlMinigame(fish, zone, fill)
    local now = os.clock()

    local fishX =
        fish.AbsolutePosition.X + fish.AbsoluteSize.X / 2

    local zoneLeft = zone.AbsolutePosition.X
    local zoneWidth = zone.AbsoluteSize.X
    local zoneRight = zoneLeft + zoneWidth
    local zoneCenter = zoneLeft + zoneWidth / 2

    local dt = 0

    if previousTime then
        dt = now - previousTime
    end

    if previousFishX and dt > 0.001 and dt < 0.5 then
        local rawFishSpeed = (fishX - previousFishX) / dt
        local rawZoneSpeed = (zoneLeft - previousZoneX) / dt

        smoothFishSpeed =
            smoothFishSpeed
            + (rawFishSpeed - smoothFishSpeed) * SMOOTHING

        smoothZoneSpeed =
            smoothZoneSpeed
            + (rawZoneSpeed - smoothZoneSpeed) * SMOOTHING
    else
        smoothFishSpeed = 0
        smoothZoneSpeed = 0
    end

    previousFishX = fishX
    previousZoneX = zoneLeft
    previousTime = now

    local relativeSpeed = smoothFishSpeed - smoothZoneSpeed
    local currentOffset = fishX - zoneCenter

    local predictedOffset =
        currentOffset + relativeSpeed * LOOK_AHEAD

    local predictedFish = fishX + smoothFishSpeed * LOOK_AHEAD
    local predictedZone = zoneCenter + smoothZoneSpeed * LOOK_AHEAD

    local insideZone =
        fishX >= zoneLeft and fishX <= zoneRight

    local predictedInside =
        predictedFish >= predictedZone - zoneWidth / 2
        and predictedFish <= predictedZone + zoneWidth / 2

    local progressMax = fill.Parent.AbsoluteSize.X
    local progressNow = fill.AbsoluteSize.X
    local percent = 0

    if progressMax > 0 then
        percent = math.clamp(
            progressNow / progressMax * 100,
            0,
            100
        )
    end

    local progressChange = 0

    if previousProgress then
        progressChange = percent - previousProgress
    end

    previousProgress = percent

    local deadBand = zoneWidth * DEAD_ZONE
    local action

    if predictedOffset > deadBand then
        action = "HOLD  ->"
    elseif predictedOffset < -deadBand then
        action = "RELEASE  <-"
    else
        action = "CENTERED  OK"
    end

    if action == "HOLD  ->" then
        setMouseHeld(true)
    elseif action == "RELEASE  <-" then
        setMouseHeld(false)
    end

    setInfo(string.format(
        "Status: ON\n" ..
        "Mode: MINIGAME\n" ..
        "Fish X: %.1f\n" ..
        "Zone Center: %.1f\n" ..
        "Fish Speed: %.1f px/s\n" ..
        "Zone Speed: %.1f px/s\n" ..
        "Relative Speed: %.1f px/s\n" ..
        "Predicted Offset: %.1f\n" ..
        "Fish In Zone: %s\n" ..
        "Predicted In Zone: %s\n" ..
        "Progress: %.1f%% (%+.2f)\n" ..
        "----------------------\n" ..
        "ACTION: %s\n" ..
        "AUTO MOUSE: %s",
        fishX,
        zoneCenter,
        smoothFishSpeed,
        smoothZoneSpeed,
        relativeSpeed,
        predictedOffset,
        tostring(insideZone),
        tostring(predictedInside),
        percent,
        progressChange,
        action,
        mouseHeld and "HOLDING" or "RELEASED"
    ))
end


-- AUTO FISHING LOOP

local BITE_TIMEOUT = 30
local MINIGAME_TIMEOUT = 15

local function autoFishingLoop()
    
    while isActive() and gui.Parent do

        if fishingCycle then
            task.wait(0.1)
            continue
        end

        lockFishing()

        -- 1. CHECK AND EQUIP ROD
        setPhase("CHECKING ROD")
        setInfo("Status: ON\nChecking fishing rod...")

        if not equipFishingRod() then
            unlockFishing()
            break
        end

        if not isActive() then
            unlockFishing()
            break
        end

        -- 2. CAST
        setPhase("CASTING")
        resetTracking()
        setInfo("Status: ON\nMode: CASTING")

        if not setMouseHeld(true) then
            unlockFishing()
            break
        end

        local castStart = os.clock()

        while isActive() and os.clock() - castStart < CAST_TIME do
            task.wait(0.05)
        end

        setMouseHeld(false)

        if not isActive() then
            unlockFishing()
            break
        end

        -- 3. WAIT FOR BITE
        setPhase("WAITING FOR BITE")
        setInfo("Status: ON\nMode: WAITING FOR BITE")

        local biteStart = os.clock()
        local biteDetected = false

        while isActive()
            and os.clock() - biteStart < BITE_TIMEOUT do

            if findBiteMessage() then
                biteDetected = true
                break
            end

            task.wait(0.1)
        end

        if not isActive() then
            unlockFishing()
            break
        end

        if not biteDetected then
            setInfo("Status: ON\nBite timeout - retrying...")
            unlockFishing()
            task.wait(NEXT_CAST_DELAY)
            continue
        end

        -- 4. REEL
        setPhase("REELING")
        setInfo("Status: ON\nMode: REELING")

        if not setMouseHeld(true) then
            unlockFishing()
            break
        end

        local reelStart = os.clock()

        while isActive() and os.clock() - reelStart < REEL_TIME do
            task.wait(0.02)
        end

        setMouseHeld(false)

        if not isActive() then
            unlockFishing()
            break
        end

        -- 5. WAIT FOR MINIGAME UI
        setPhase("WAITING FOR MINIGAME")
        resetTracking()
        setInfo("Status: ON\nMode: WAITING FOR MINIGAME")

        local fish, zone, fill
        local minigameStart = os.clock()

        while isActive()
            and os.clock() - minigameStart < MINIGAME_TIMEOUT do

            fish, zone, fill = findFishingUI()

            if fish and zone and fill then
                break
            end

            task.wait(0.05)
        end

        if not isActive() then
            unlockFishing()
            break
        end

        if not (fish and zone and fill) then
            setInfo("Status: ON\nMinigame timeout - retrying...")
            setMouseHeld(false)
            resetTracking()
            unlockFishing()
            task.wait(NEXT_CAST_DELAY)
            continue
        end


-- 6. CHECK FISH FORCE

setPhase("CHECKING FISH FORCE")
setInfo("Reading fish force...")
resetTracking()

local minimumForce = getMinimumForce()

if minimumForce == nil then
    setInfo("Invalid minimum force!\nPlease enter a valid number.")
    setMouseHeld(false)
    unlockFishing()
    break
end

local fishForce = waitForFishForce(2)

if not isActive() then
    setMouseHeld(false)
    unlockFishing()
    break
end

if fishForce == nil then
    -- อ่านค่าไม่ได้ ให้เล่นมินิเกมตามปกติ
    setInfo("Force unreadable\nPlaying minigame safely...")
    task.wait(0.2)

elseif fishForce < minimumForce then

    -- ปฏิเสธปลาที่แรงต่ำกว่าเกณฑ์
    setPhase("REJECTING FISH")

    setInfo(string.format(
        "REJECTING FISH\nForce: %.2f KG\nMinimum: %.2f KG",
        fishForce,
        minimumForce
    ))

    local resetSuccess = resetFishingRod()

    if not resetSuccess then
        setMouseHeld(false)
        resetTracking()
        unlockFishing()

        if isActive() then
            task.wait(1)
        end

        continue
    end

    setMouseHeld(false)
    resetTracking()
    unlockFishing()

    task.wait(NEXT_CAST_DELAY)
    continue

else
    setInfo(string.format(
        "ACCEPT FISH\nForce: %.2f KG\nMinimum: %.2f KG",
        fishForce,
        minimumForce
    ))

    task.wait(0.2)
end

-- 7. CONTROL MINIGAME
setPhase("MINIGAME")
resetTracking()

        while isActive() do
            fish, zone, fill = findFishingUI()

            if not (fish and zone and fill) then
                break
            end

            controlMinigame(fish, zone, fill)
            task.wait(UPDATE_RATE)
        end

        setMouseHeld(false)
        resetTracking()

        if not isActive() then
            unlockFishing()
            break
        end

        -- 7. COLLECT FISH
        setPhase("COLLECTING FISH")

        setInfo(
            "Status: ON\n" ..
            "Mode: COLLECTING FISH\n" ..
            "Waiting " .. CATCH_WAIT_TIME .. " seconds..."
        )

        local collectStart = os.clock()

        while isActive()
            and os.clock() - collectStart < CATCH_WAIT_TIME do

            task.wait(0.05)
        end

        if not isActive() then
            unlockFishing()
            break
        end

        -- 7.5. MANAGE FULL BOAT FISH

if isActive() then
    local swapGui = playerGui:FindFirstChild("NS_HoldFullSwap")
    local releaseGui = playerGui:FindFirstChild("NS_ReleaseFish")

    if swapGui and releaseGui
        and swapGui.Enabled
        and releaseGui.Enabled then

        setPhase("MANAGING BOAT FISH")

        local success = handleFullBoatFish()

        if not success then
            setInfo("Fish management failed")
            setMouseHeld(false)
            unlockFishing()
            task.wait(1)
            continue
        end

        task.wait(0.5)
    end
end

        -- 8. NEXT CAST
        setPhase("NEXT CAST")
        setMouseHeld(false)
        resetTracking()
        unlockFishing()

        task.wait(NEXT_CAST_DELAY)
    end

    setMouseHeld(false)
    resetTracking()
    
    unlockFishing()

    if running and gui.Parent then
        enabled = false
        setPhase("OFF")
        setInfo("Status: OFF")
    end
end

-- BUTTONS

-- SWITCH BUTTON

switchButton.MouseButton1Click:Connect(function()

    enabled = not enabled

    updateSwitch(enabled)

    if enabled then
        setPhase("STARTING")
        resetTracking()

        task.spawn(autoFishingLoop)

    else
        setMouseHeld(false)
        resetTracking()
        setPhase("OFF")
        setInfo("Status: OFF\nMonitor paused")
    end

end)


close.MouseButton1Click:Connect(function()
    enabled = false
    running = false
    setMouseHeld(false)
    resetTracking()
    gui:Destroy()
end)
