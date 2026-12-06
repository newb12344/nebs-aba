-- ABA v36 | Potassium
-- Lock On (Aimbot) + Auto Timing | Auto Parry REMOVED
-- Performance: no Workspace:GetDescendants() per frame

---------- CLEANUP ----------
if _G.ABA_Script then
    pcall(function() if _G.ABA_Cleanup then _G.ABA_Cleanup() end end)
end
_G.ABA_Script = (_G.ABA_Script or 0) + 1
local THIS = _G.ABA_Script

---------- SERVICES ----------
local Players    = game:GetService("Players")
local RS         = game:GetService("RunService")
local UIS        = game:GetService("UserInputService")
local WS         = game:GetService("Workspace")
local LP         = Players.LocalPlayer
local Camera     = WS.CurrentCamera

---------- CONFIG ----------
local Config = {
    LockKey    = Enum.KeyCode.R,
    TimingKey  = Enum.KeyCode.F7,
    GUIKey     = Enum.KeyCode.RightShift,
    LockDist   = 120,
    Smoothing  = 0.15,
    Sensitivity = 0.5,
    TargetPart = "HumanoidRootPart",
}

local PARTS  = {"Head", "UpperTorso", "LowerTorso", "LeftUpperLeg", "RightUpperLeg", "HumanoidRootPart"}
local LABELS = {"Head", "Up Torso",  "Low Torso",  "L Leg",        "R Leg",         "HRP"}
local partIdx = 6

---------- STATE ----------
local lockOn       = false
local timingOn     = false
local guiVisible   = true
local lockTarget   = nil
local lastTimingT  = 0
local timingHits   = 0
local conns        = {}
local debugTick    = 0

-- cached enemy list (refreshed every 0.5s, NOT per frame)
local cachedEnemies = {}
local lastScanTime  = 0

---------- CLEANUP ----------
local gui, mainFrame
local function cleanup()
    for _, c in ipairs(conns) do pcall(function() c:Disconnect() end) end
    conns = {}; lockOn = false; timingOn = false; lockTarget = nil
    pcall(function() if gui then gui:Destroy(); gui = nil end end)
    -- kill circle
    for _, p in ipairs(Players:GetPlayers()) do
        if p.Character then
            local c = p.Character:FindFirstChild("ABA_Circle", true)
            if c then pcall(function() c:Destroy() end) end
        end
    end
    for _, d in ipairs(WS:GetChildren()) do
        local c = d:FindFirstChild("ABA_Circle", true)
        if c then pcall(function() c:Destroy() end) end
    end
end
_G.ABA_Cleanup = cleanup

---------- UTILS ----------
local function alive()
    local c = LP.Character
    if not c then return false end
    local h = c:FindFirstChildOfClass("Humanoid")
    return h and h.Health > 0
end

local function myRoot()
    local c = LP.Character; return c and c:FindFirstChild("HumanoidRootPart")
end

local R6_FALLBACK = {
    LeftUpperLeg  = "Left Leg",
    RightUpperLeg = "Right Leg",
    LeftLowerLeg  = "Left Leg",
    RightLowerLeg = "Right Leg",
    UpperTorso    = "Torso",
    LowerTorso    = "Torso",
}

local function getPart(char)
    -- try exact R15 name
    local p = char:FindFirstChild(Config.TargetPart)
    if p and p:IsA("BasePart") then return p end
    -- try R6 fallback name
    local fb = R6_FALLBACK[Config.TargetPart]
    if fb then
        local f = char:FindFirstChild(fb)
        if f and f:IsA("BasePart") then return f end
    end
    -- ultimate fallback
    local hrp = char:FindFirstChild("HumanoidRootPart")
    if hrp then return hrp end
    return char:FindFirstChild("Head")
end

local function charAlive(char)
    if not char then return false end
    local h = char:FindFirstChildOfClass("Humanoid")
    return h and h.Health > 0
end

---------- ENEMY SCAN (cached, runs every 0.5s in background) ----------
local function scanEnemies()
    local root = myRoot()
    if not root then cachedEnemies = {}; return end

    local results = {}

    -- players
    for _, p in ipairs(Players:GetPlayers()) do
        if p ~= LP and p.Character and charAlive(p.Character) then
            local r = p.Character:FindFirstChild("HumanoidRootPart")
            if r then
                local d = (r.Position - root.Position).Magnitude
                if d <= Config.LockDist then
                    results[#results+1] = {char = p.Character, dist = d}
                end
            end
        end
    end

    -- NPCs/dummies (GetDescendants is fine here — runs every 0.5s, NOT per frame)
    local playerChars = {}
    for _, p in ipairs(Players:GetPlayers()) do
        if p.Character then playerChars[p.Character] = true end
    end

    for _, desc in ipairs(WS:GetDescendants()) do
        if desc:IsA("Humanoid") and desc.Health > 0 then
            local char = desc.Parent
            if char and char ~= LP.Character and not playerChars[char] then
                local r = char:FindFirstChild("HumanoidRootPart")
                if r then
                    local d = (r.Position - root.Position).Magnitude
                    if d <= Config.LockDist then
                        results[#results+1] = {char = char, dist = d}
                    end
                end
            end
        end
    end

    table.sort(results, function(a, b) return a.dist < b.dist end)
    cachedEnemies = results
end

---------- LOCK CIRCLE ----------
local circleGui = nil

local function makeCircle()
    if circleGui then pcall(function() circleGui:Destroy() end) end
    local bb = Instance.new("BillboardGui")
    bb.Name = "ABA_Circle"; bb.Size = UDim2.new(7, 0, 7, 0)
    bb.AlwaysOnTop = true; bb.MaxDistance = 300

    local fr = Instance.new("Frame", bb)
    fr.Size = UDim2.new(1, 0, 1, 0)
    fr.BackgroundColor3 = Color3.fromRGB(255, 20, 20)
    fr.BackgroundTransparency = 0.92

    Instance.new("UICorner", fr).CornerRadius = UDim.new(1, 0)
    local st = Instance.new("UIStroke", fr)
    st.Color = Color3.fromRGB(255, 20, 20); st.Thickness = 3.5; st.Transparency = 0.1

    circleGui = bb
end

local function killCircle()
    if circleGui then pcall(function() circleGui:Destroy() end); circleGui = nil end
end

local function attachCircle()
    if not circleGui or not lockTarget then return end
    local part = getPart(lockTarget)
    if part then circleGui.Adornee = part; circleGui.Parent = part end
end

---------- AIMBOT (external method) ----------
local lastTargetPos = nil

local function updateLock()
    if not lockOn or not lockTarget then return end
    local part = getPart(lockTarget)
    if not part then return end

    -- DEBUG: print what part we're ACTUALLY targeting (every 60 frames)
    debugTick = debugTick + 1
    if debugTick % 60 == 0 then
        local head = lockTarget:FindFirstChild("Head")
        local hrp = lockTarget:FindFirstChild("HumanoidRootPart")
        print(string.format(
            "[ABA DEBUG] Part: %s (Y=%.1f) | Head Y=%.1f | HRP Y=%.1f | Config: %s",
            part.Name,
            part.Position.Y,
            head and head.Position.Y or -1,
            hrp and hrp.Position.Y or -1,
            Config.TargetPart
        ))
    end

    -- viewport center method (same as external)
    local vp = Camera:WorldToViewportPoint(part.Position)
    if vp.Z < 0 then return end -- only skip if target is BEHIND camera

    local vs = Camera.ViewportSize
    -- smoothing: lower value = snappier (less smooth), higher = more gradual
    -- invert so slider 0.03 = fast snap, 1.0 = very slow/smooth
    local speed = 1 - Config.Smoothing + 0.05 -- 0.03 → 1.02, 0.15 → 0.90, 1.0 → 0.05
    local dx = (vp.X - vs.X / 2) * Config.Sensitivity * speed
    local dy = (vp.Y - vs.Y / 2) * Config.Sensitivity * speed

    pcall(function() mousemoverel(dx, dy) end)
end

---------- AUTO TIMING ----------
local function fireBlock(on)
    pcall(function()
        local bp = LP:FindFirstChild("Backpack")
        local inp = bp and bp:FindFirstChild("Input")
        if inp then inp:FireServer(on and "BlockOn" or "BlockOff") end
    end)
end

local function checkTiming()
    if not timingOn or not alive() then return end
    if tick() - lastTimingT < 0.3 then return end
    local root = myRoot()
    if not root then return end

    -- use cached enemies (already scanned)
    for _, e in ipairs(cachedEnemies) do
        if not charAlive(e.char) then continue end
        if e.dist > Config.LockDist then continue end

        local hum = e.char:FindFirstChildOfClass("Humanoid")
        if not hum then continue end
        local anim = hum:FindFirstChildOfClass("Animator")
        if not anim then continue end

        for _, track in ipairs(anim:GetPlayingAnimationTracks()) do
            if track.IsPlaying and track.Length > 0 then
                local prog = track.TimePosition / track.Length
                if prog >= 0.70 and prog <= 0.85 then
                    lastTimingT = tick()
                    timingHits = timingHits + 1
                    fireBlock(true)
                    pcall(function() keypress(0x46) end)
                    task.delay(0.010, function() pcall(function() keyrelease(0x46) end) end)
                    task.delay(0.15, function() fireBlock(false) end)
                    return
                end
            end
        end
    end
end

---------- GUI ----------
local C = {
    bg = Color3.fromRGB(18, 18, 24), bar = Color3.fromRGB(25, 25, 35),
    accent = Color3.fromRGB(130, 80, 220), text = Color3.fromRGB(220, 220, 230),
    on = Color3.fromRGB(80, 220, 120), off = Color3.fromRGB(220, 60, 60),
    slider = Color3.fromRGB(35, 35, 50),
}

local lockStatus, timingStatus, statsLabel

local function buildGUI()
    pcall(function() local o = game:GetService("CoreGui"):FindFirstChild("ABA_GUI"); if o then o:Destroy() end end)

    gui = Instance.new("ScreenGui")
    gui.Name = "ABA_GUI"; gui.ResetOnSpawn = false
    gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
    pcall(function() gui.Parent = game:GetService("CoreGui") end)
    if not gui.Parent then gui.Parent = LP:WaitForChild("PlayerGui") end

    mainFrame = Instance.new("Frame", gui)
    mainFrame.Name = "M"; mainFrame.BackgroundColor3 = C.bg; mainFrame.BorderSizePixel = 0
    mainFrame.Size = UDim2.new(0, 270, 0, 100); mainFrame.Position = UDim2.new(0, 20, 0.5, -200)
    Instance.new("UICorner", mainFrame).CornerRadius = UDim.new(0, 8)
    local ms = Instance.new("UIStroke", mainFrame); ms.Color = C.accent; ms.Thickness = 1.5; ms.Transparency = 0.5

    -- title
    local bar = Instance.new("Frame", mainFrame)
    bar.Size = UDim2.new(1, 0, 0, 30); bar.BackgroundColor3 = C.bar; bar.BorderSizePixel = 0
    Instance.new("UICorner", bar).CornerRadius = UDim.new(0, 8)
    local fix = Instance.new("Frame", bar)
    fix.Size = UDim2.new(1, 0, 0, 10); fix.Position = UDim2.new(0, 0, 1, -10)
    fix.BackgroundColor3 = C.bar; fix.BorderSizePixel = 0

    local tt = Instance.new("TextLabel", bar)
    tt.Size = UDim2.new(1, -36, 1, 0); tt.Position = UDim2.new(0, 10, 0, 0)
    tt.BackgroundTransparency = 1; tt.Text = "ABA v36"
    tt.TextColor3 = C.accent; tt.TextSize = 15; tt.Font = Enum.Font.GothamBold
    tt.TextXAlignment = Enum.TextXAlignment.Left

    local xb = Instance.new("TextButton", bar)
    xb.Size = UDim2.new(0, 24, 0, 24); xb.Position = UDim2.new(1, -28, 0, 3)
    xb.BackgroundColor3 = Color3.fromRGB(220, 50, 50); xb.Text = "X"
    xb.TextColor3 = Color3.new(1,1,1); xb.TextSize = 13; xb.Font = Enum.Font.GothamBold; xb.BorderSizePixel = 0
    Instance.new("UICorner", xb).CornerRadius = UDim.new(0, 6)
    xb.MouseButton1Click:Connect(function() _G.ABA_Cleanup() end)

    -- drag
    local dragging, dragS, startP
    bar.InputBegan:Connect(function(i)
        if i.UserInputType == Enum.UserInputType.MouseButton1 then
            dragging = true; dragS = i.Position; startP = mainFrame.Position
        end
    end)
    bar.InputEnded:Connect(function(i)
        if i.UserInputType == Enum.UserInputType.MouseButton1 then dragging = false end
    end)
    conns[#conns+1] = UIS.InputChanged:Connect(function(i)
        if dragging and i.UserInputType == Enum.UserInputType.MouseMovement then
            local d = i.Position - dragS
            mainFrame.Position = UDim2.new(startP.X.Scale, startP.X.Offset+d.X, startP.Y.Scale, startP.Y.Offset+d.Y)
        end
    end)

    local y = 36

    -- feature row helper
    local function fRow(name, keyName)
        local f = Instance.new("Frame", mainFrame)
        f.Size = UDim2.new(1, -16, 0, 24); f.Position = UDim2.new(0, 8, 0, y)
        f.BackgroundTransparency = 1

        local lbl = Instance.new("TextLabel", f)
        lbl.Size = UDim2.new(0, 100, 1, 0); lbl.BackgroundTransparency = 1
        lbl.Text = name; lbl.TextColor3 = C.text; lbl.TextSize = 13
        lbl.Font = Enum.Font.Gotham; lbl.TextXAlignment = Enum.TextXAlignment.Left

        local kl = Instance.new("TextLabel", f)
        kl.Size = UDim2.new(0, 50, 0, 20); kl.Position = UDim2.new(0, 105, 0, 2)
        kl.BackgroundColor3 = C.slider; kl.TextColor3 = C.accent; kl.TextSize = 11
        kl.Font = Enum.Font.GothamBold; kl.BorderSizePixel = 0; kl.Text = "[" .. keyName .. "]"
        Instance.new("UICorner", kl).CornerRadius = UDim.new(0, 4)

        local st = Instance.new("TextLabel", f)
        st.Name = "S"; st.Size = UDim2.new(0, 40, 1, 0); st.Position = UDim2.new(1, -40, 0, 0)
        st.BackgroundTransparency = 1; st.Text = "OFF"; st.TextColor3 = C.off
        st.TextSize = 13; st.Font = Enum.Font.GothamBold; st.TextXAlignment = Enum.TextXAlignment.Right

        y = y + 26
        return st
    end

    lockStatus   = fRow("Lock On",     "R")
    timingStatus = fRow("Auto Timing", "F7")

    -- gui toggle label
    do
        local f = Instance.new("Frame", mainFrame)
        f.Size = UDim2.new(1, -16, 0, 24); f.Position = UDim2.new(0, 8, 0, y)
        f.BackgroundTransparency = 1
        local lbl = Instance.new("TextLabel", f)
        lbl.Size = UDim2.new(0, 100, 1, 0); lbl.BackgroundTransparency = 1
        lbl.Text = "Toggle GUI"; lbl.TextColor3 = C.text; lbl.TextSize = 13
        lbl.Font = Enum.Font.Gotham; lbl.TextXAlignment = Enum.TextXAlignment.Left
        local kl = Instance.new("TextLabel", f)
        kl.Size = UDim2.new(0, 50, 0, 20); kl.Position = UDim2.new(0, 105, 0, 2)
        kl.BackgroundColor3 = C.slider; kl.TextColor3 = C.accent; kl.TextSize = 11
        kl.Font = Enum.Font.GothamBold; kl.BorderSizePixel = 0; kl.Text = "[RShift]"
        Instance.new("UICorner", kl).CornerRadius = UDim.new(0, 4)
        y = y + 30
    end

    -- separator
    local sep = Instance.new("Frame", mainFrame)
    sep.Size = UDim2.new(1, -16, 0, 1); sep.Position = UDim2.new(0, 8, 0, y)
    sep.BackgroundColor3 = C.accent; sep.BackgroundTransparency = 0.7; sep.BorderSizePixel = 0
    y = y + 6

    -- body part buttons
    local ptl = Instance.new("TextLabel", mainFrame)
    ptl.Size = UDim2.new(1, -16, 0, 16); ptl.Position = UDim2.new(0, 8, 0, y)
    ptl.BackgroundTransparency = 1; ptl.Text = "Target Part"
    ptl.TextColor3 = C.text; ptl.TextSize = 12; ptl.Font = Enum.Font.GothamBold
    ptl.TextXAlignment = Enum.TextXAlignment.Left
    y = y + 20

    local partBtns = {}
    local bw = 78
    local perRow = 3
    for i, label in ipairs(LABELS) do
        local row = math.floor((i-1) / perRow)
        local col = (i-1) % perRow
        local b = Instance.new("TextButton", mainFrame)
        b.Size = UDim2.new(0, bw, 0, 22)
        b.Position = UDim2.new(0, 8 + col * (bw + 4), 0, y + row * 26)
        b.BackgroundColor3 = i == partIdx and C.accent or C.slider
        b.Text = label; b.TextColor3 = Color3.new(1,1,1); b.TextSize = 11
        b.Font = Enum.Font.GothamBold; b.BorderSizePixel = 0
        Instance.new("UICorner", b).CornerRadius = UDim.new(0, 4)
        partBtns[i] = b

        b.MouseButton1Click:Connect(function()
            partIdx = i; Config.TargetPart = PARTS[i]
            for j, btn in ipairs(partBtns) do
                btn.BackgroundColor3 = j == i and C.accent or C.slider
            end
            if lockTarget then attachCircle() end
            print("[ABA] Target part changed to: " .. PARTS[i])
        end)
    end
    local totalRows = math.ceil(#LABELS / perRow)
    y = y + totalRows * 26 + 4

    -- separator
    local sep2 = Instance.new("Frame", mainFrame)
    sep2.Size = UDim2.new(1, -16, 0, 1); sep2.Position = UDim2.new(0, 8, 0, y)
    sep2.BackgroundColor3 = C.accent; sep2.BackgroundTransparency = 0.7; sep2.BorderSizePixel = 0
    y = y + 6

    -- slider helper
    local function mkSlider(name, min, max, default, key, fmt)
        local sf = Instance.new("Frame", mainFrame)
        sf.Size = UDim2.new(1, -16, 0, 34); sf.Position = UDim2.new(0, 8, 0, y)
        sf.BackgroundTransparency = 1

        local sl = Instance.new("TextLabel", sf)
        sl.Size = UDim2.new(0, 130, 0, 14); sl.BackgroundTransparency = 1
        sl.Text = name; sl.TextColor3 = C.text; sl.TextSize = 11
        sl.Font = Enum.Font.Gotham; sl.TextXAlignment = Enum.TextXAlignment.Left

        local vb = Instance.new("TextBox", sf)
        vb.Size = UDim2.new(0, 45, 0, 14); vb.Position = UDim2.new(1, -45, 0, 0)
        vb.BackgroundColor3 = C.slider; vb.TextColor3 = C.accent; vb.TextSize = 11
        vb.Font = Enum.Font.GothamBold; vb.BorderSizePixel = 0
        vb.Text = string.format(fmt, default); vb.ClearTextOnFocus = false
        Instance.new("UICorner", vb).CornerRadius = UDim.new(0, 4)

        local tr = Instance.new("Frame", sf)
        tr.Size = UDim2.new(1, 0, 0, 6); tr.Position = UDim2.new(0, 0, 0, 20)
        tr.BackgroundColor3 = C.slider; tr.BorderSizePixel = 0
        Instance.new("UICorner", tr).CornerRadius = UDim.new(0, 3)

        local fl = Instance.new("Frame", tr)
        fl.Size = UDim2.new((default-min)/(max-min), 0, 1, 0)
        fl.BackgroundColor3 = C.accent; fl.BorderSizePixel = 0
        Instance.new("UICorner", fl).CornerRadius = UDim.new(0, 3)

        local th = Instance.new("Frame", tr)
        th.Size = UDim2.new(0, 12, 0, 12)
        th.Position = UDim2.new((default-min)/(max-min), -6, 0.5, -6)
        th.BackgroundColor3 = Color3.new(1,1,1); th.BorderSizePixel = 0; th.ZIndex = 2
        Instance.new("UICorner", th).CornerRadius = UDim.new(1, 0)

        local sliding = false
        local function set(r)
            r = math.clamp(r, 0, 1)
            Config[key] = min + (max-min)*r
            fl.Size = UDim2.new(r, 0, 1, 0)
            th.Position = UDim2.new(r, -6, 0.5, -6)
            vb.Text = string.format(fmt, Config[key])
        end

        tr.InputBegan:Connect(function(i) if i.UserInputType == Enum.UserInputType.MouseButton1 then
            sliding = true; set(math.clamp((i.Position.X-tr.AbsolutePosition.X)/tr.AbsoluteSize.X,0,1))
        end end)
        th.InputBegan:Connect(function(i) if i.UserInputType == Enum.UserInputType.MouseButton1 then sliding = true end end)
        conns[#conns+1] = UIS.InputChanged:Connect(function(i) if sliding and i.UserInputType == Enum.UserInputType.MouseMovement then
            set(math.clamp((i.Position.X-tr.AbsolutePosition.X)/tr.AbsoluteSize.X,0,1))
        end end)
        conns[#conns+1] = UIS.InputEnded:Connect(function(i) if i.UserInputType == Enum.UserInputType.MouseButton1 then sliding = false end end)

        vb.FocusLost:Connect(function()
            local n = tonumber(vb.Text)
            if n then n = math.clamp(n, min, max); Config[key] = n; set((n-min)/(max-min))
            else vb.Text = string.format(fmt, Config[key]) end
        end)

        y = y + 36
    end

    mkSlider("Lock Distance", 20, 300, Config.LockDist, "LockDist", "%.0f")
    mkSlider("Smoothing", 0.01, 1.0, Config.Smoothing, "Smoothing", "%.2f")
    mkSlider("Sensitivity", 0.1, 2.0, Config.Sensitivity, "Sensitivity", "%.2f")

    -- stats
    y = y + 2
    statsLabel = Instance.new("TextLabel", mainFrame)
    statsLabel.Size = UDim2.new(1, -16, 0, 16); statsLabel.Position = UDim2.new(0, 8, 0, y)
    statsLabel.BackgroundTransparency = 1; statsLabel.TextColor3 = Color3.fromRGB(150,150,160)
    statsLabel.TextSize = 11; statsLabel.Font = Enum.Font.Gotham
    statsLabel.TextXAlignment = Enum.TextXAlignment.Left
    statsLabel.Text = "Timing: 0"

    mainFrame.Size = UDim2.new(0, 270, 0, y + 22)
end

---------- BOOT ----------
buildGUI()

-- background enemy scan (every 0.5s, NOT per frame)
task.spawn(function()
    while _G.ABA_Script == THIS do
        scanEnemies()
        task.wait(0.5)
    end
end)

-- render loop (LEAN — no scanning here)
conns[#conns+1] = RS.RenderStepped:Connect(function()
    if _G.ABA_Script ~= THIS then return end

    if lockOn then
        -- check target still alive
        if lockTarget and not charAlive(lockTarget) then
            lockTarget = nil; killCircle()
        end
        -- grab nearest from cache if no target
        if not lockTarget and #cachedEnemies > 0 then
            lockTarget = cachedEnemies[1].char
            makeCircle(); attachCircle()
        end
        updateLock()
    end

    -- gui update (cheap)
    if lockStatus then
        lockStatus.Text = lockOn and "ON" or "OFF"
        lockStatus.TextColor3 = lockOn and C.on or C.off
    end
    if timingStatus then
        timingStatus.Text = timingOn and "ON" or "OFF"
        timingStatus.TextColor3 = timingOn and C.on or C.off
    end
    if statsLabel then
        statsLabel.Text = "Timing: " .. timingHits
    end
end)

-- timing thread
task.spawn(function()
    while _G.ABA_Script == THIS do
        if timingOn then pcall(checkTiming); task.wait(0.05)
        else task.wait(0.2) end
    end
end)

-- keybinds
conns[#conns+1] = UIS.InputBegan:Connect(function(input, gpe)
    if gpe then return end
    if _G.ABA_Script ~= THIS then return end

    if input.KeyCode == Config.LockKey then
        lockOn = not lockOn
        if lockOn then
            scanEnemies() -- fresh scan on toggle
            if #cachedEnemies > 0 then
                lockTarget = cachedEnemies[1].char
                makeCircle(); attachCircle()
            end
            print("[ABA] Lock ON → Part: " .. Config.TargetPart)
        else
            lockTarget = nil; killCircle()
            print("[ABA] Lock OFF")
        end

    elseif input.KeyCode == Config.TimingKey then
        timingOn = not timingOn
        print("[ABA] Timing " .. (timingOn and "ON" or "OFF"))

    elseif input.KeyCode == Config.GUIKey then
        guiVisible = not guiVisible
        mainFrame.Visible = guiVisible
    end
end)

print("[ABA v36] Loaded | R=Lock  F7=Timing  RShift=GUI")
print("[ABA v36] Auto Parry REMOVED | Check output log for debug")
