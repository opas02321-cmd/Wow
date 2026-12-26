--[[
    Star Rivals - Linoria Mobile
    UI: Linoria Library (provided)
    Mobile ready | No keybinds needed for core features
    Match Start Detection | Skin Changer | Rage + Silent + Auto Nade
]]

-- ====================== LOAD LIBRARY ======================
-- Library is expected to be available. If you have the file, load it first.
-- For standalone, paste the full Library.lua content above this line or use:
local Library = loadstring(game:HttpGet("https://raw.githubusercontent.com/violin-suzutsuki/LinoriaLib/main/Library.lua"))() -- fallback
-- If the attached Library works better, replace the loadstring with the full Library code.

local ThemeManager = loadstring(game:HttpGet("https://raw.githubusercontent.com/violin-suzutsuki/LinoriaLib/main/addons/ThemeManager.lua"))()
local SaveManager = loadstring(game:HttpGet("https://raw.githubusercontent.com/violin-suzutsuki/LinoriaLib/main/addons/SaveManager.lua"))()

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Lighting = game:GetService("Lighting")
local VirtualUser = game:GetService("VirtualUser")
local HttpService = game:GetService("HttpService")
local TeleportService = game:GetService("TeleportService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local LocalPlayer = Players.LocalPlayer
local Camera = workspace.CurrentCamera
local Mouse = LocalPlayer:GetMouse()

-- ====================== CONFIG ======================
local Config = {
    Combat = {
        SilentAim = false,
        Ragebot = false,
        Triggerbot = false,
        TeamCheck = true,
        VisibleCheck = false,
        FOV = 200,
        ShowFOV = true,
        Smoothness = 0.07,
        Prediction = 0.15,
        HitChance = 100,
        HeadshotChance = 90,
        TargetPart = "Head"
    },
    AutoNade = {
        Enabled = false,
        CookTime = 2.5,
        BoostPower = 90,
        AutoShoot = true
    },
    ESP = {
        Enabled = true,
        Boxes = true,
        Names = true,
        Distance = true,
        Health = true,
        Tracers = true,
        Chams = true,
        TeamCheck = true,
        MaxDistance = 3000
    },
    Movement = {
        Speed = false,
        WalkSpeed = 32,
        Jump = false,
        JumpPower = 80,
        InfJump = false,
        Fly = false,
        FlySpeed = 65,
        Noclip = false
    },
    Visual = {
        Fullbright = false,
        NoFog = true,
        FOV = 90
    },
    Skin = {
        Enabled = false,
        SelectedSkin = "Default"
    },
    Match = {
        AutoDetect = true,
        InMatch = false
    },
    Misc = {
        AntiAFK = true,
        Humanize = true
    }
}

-- ====================== STATE ======================
local ESPObjects = {}
local ChamsObjects = {}
local Flying = false
local BodyVelocity, BodyGyro
local FOVCircle
local Connections = {}
local CurrentTarget = nil
local Nading = false
local MatchStarted = false

local OriginalLighting = {
    Brightness = Lighting.Brightness,
    ClockTime = Lighting.ClockTime,
    FogEnd = Lighting.FogEnd,
    GlobalShadows = Lighting.GlobalShadows,
    Ambient = Lighting.Ambient
}

-- ====================== UTILS ======================
local function IsAlive(p)
    local c = p.Character
    local h = c and c:FindFirstChildOfClass("Humanoid")
    return c and h and h.Health > 0
end

local function GetRoot(p)
    local c = p.Character
    return c and (c:FindFirstChild("HumanoidRootPart") or c:FindFirstChild("UpperTorso") or c:FindFirstChild("Torso"))
end

local function GetPart(p, name)
    local c = p.Character
    if not c then return nil end
    return c:FindFirstChild(name) or GetRoot(p)
end

local function IsTeammate(p)
    if not Config.Combat.TeamCheck then return false end
    if not p.Team or not LocalPlayer.Team then return false end
    return p.Team == LocalPlayer.Team
end

local function CreateDrawing(class, props)
    local o = Drawing.new(class)
    for k, v in pairs(props) do o[k] = v end
    return o
end

local function Humanize(base, range)
    if not Config.Misc.Humanize then return base end
    return base + (math.random() - 0.5) * range
end

-- ====================== MATCH DETECTION ======================
local function DetectMatchStart()
    -- Common Rivals match indicators
    local indicators = {
        workspace:FindFirstChild("Map"),
        workspace:FindFirstChild("Arena"),
        LocalPlayer.PlayerGui:FindFirstChild("HUD"),
        LocalPlayer.PlayerGui:FindFirstChild("Main"),
    }

    -- Check for round timer or score UI
    for _, gui in pairs(LocalPlayer.PlayerGui:GetDescendants()) do
        if gui:IsA("TextLabel") or gui:IsA("TextButton") then
            local text = string.lower(gui.Text or "")
            if text:find("1:30") or text:find("round") or text:find("eliminations") or text:find("0 - 0") then
                return true
            end
        end
    end

    -- Character in match area
    local root = GetRoot(LocalPlayer)
    if root and root.Position.Y > 10 then -- rough height check
        return true
    end

    return false
end

task.spawn(function()
    while true do
        task.wait(1)
        if Config.Match.AutoDetect then
            local wasInMatch = MatchStarted
            MatchStarted = DetectMatchStart()
            Config.Match.InMatch = MatchStarted

            if MatchStarted and not wasInMatch then
                -- Auto enable some features on match start if desired
                Library:Notify("Match detected - features ready", 3)
            end
        end
    end
end)

-- ====================== SKIN CHANGER ======================
local SkinList = {
    "Default", "Gold", "Diamond", "Neon", "Galaxy", "Fire", "Ice", "Shadow", "Royal", "Cyber"
}

local function ApplySkin(skinName)
    if not Config.Skin.Enabled then return end
    local char = LocalPlayer.Character
    if not char then return end

    -- Try to find weapon models and recolor / change texture
    for _, obj in pairs(char:GetDescendants()) do
        if obj:IsA("MeshPart") or obj:IsA("Part") then
            if obj.Name:lower():find("gun") or obj.Name:lower():find("weapon") or obj.Name:lower():find("blade") or obj.Parent and obj.Parent.Name:lower():find("weapon") then
                if skinName == "Gold" then
                    obj.Color = Color3.fromRGB(255, 215, 0)
                    obj.Material = Enum.Material.Metal
                elseif skinName == "Diamond" then
                    obj.Color = Color3.fromRGB(185, 242, 255)
                    obj.Material = Enum.Material.Glass
                elseif skinName == "Neon" then
                    obj.Color = Color3.fromRGB(0, 255, 200)
                    obj.Material = Enum.Material.Neon
                elseif skinName == "Galaxy" then
                    obj.Color = Color3.fromRGB(80, 0, 150)
                    obj.Material = Enum.Material.Neon
                elseif skinName == "Fire" then
                    obj.Color = Color3.fromRGB(255, 80, 0)
                    obj.Material = Enum.Material.Neon
                elseif skinName == "Ice" then
                    obj.Color = Color3.fromRGB(150, 220, 255)
                    obj.Material = Enum.Material.Glass
                elseif skinName == "Shadow" then
                    obj.Color = Color3.fromRGB(20, 20, 30)
                    obj.Material = Enum.Material.SmoothPlastic
                elseif skinName == "Royal" then
                    obj.Color = Color3.fromRGB(150, 0, 200)
                    obj.Material = Enum.Material.Metal
                elseif skinName == "Cyber" then
                    obj.Color = Color3.fromRGB(0, 255, 100)
                    obj.Material = Enum.Material.Neon
                end
            end
        end
    end

    -- Also try backpack tools
    for _, tool in pairs(LocalPlayer.Backpack:GetChildren()) do
        if tool:IsA("Tool") then
            for _, obj in pairs(tool:GetDescendants()) do
                if obj:IsA("MeshPart") or obj:IsA("Part") then
                    if skinName == "Gold" then obj.Color = Color3.fromRGB(255, 215, 0)
                    elseif skinName == "Neon" then obj.Color = Color3.fromRGB(0, 255, 200) obj.Material = Enum.Material.Neon
                    elseif skinName == "Fire" then obj.Color = Color3.fromRGB(255, 80, 0) obj.Material = Enum.Material.Neon
                    end
                end
            end
        end
    end
end

-- ====================== ESP ======================
local function ClearESP(p)
    if ESPObjects[p] then
        for _, v in pairs(ESPObjects[p]) do pcall(function() if v.Remove then v:Remove() end end) end
        ESPObjects[p] = nil
    end
    if ChamsObjects[p] then
        for _, v in pairs(ChamsObjects[p]) do pcall(function() v:Destroy() end) end
        ChamsObjects[p] = nil
    end
end

local function CreateESP(p)
    if p == LocalPlayer then return end
    ClearESP(p)
    ESPObjects[p] = {
        Box = CreateDrawing("Square", {Thickness = 1.5, Filled = false, Color = Color3.fromRGB(255, 40, 40), Visible = false}),
        Name = CreateDrawing("Text", {Size = 13, Center = true, Outline = true, Color = Color3.fromRGB(255,255,255), Visible = false}),
        Dist = CreateDrawing("Text", {Size = 11, Center = true, Outline = true, Color = Color3.fromRGB(200,200,200), Visible = false}),
        Health = CreateDrawing("Text", {Size = 11, Center = true, Outline = true, Color = Color3.fromRGB(0,255,100), Visible = false}),
        Tracer = CreateDrawing("Line", {Thickness = 1.2, Color = Color3.fromRGB(255, 40, 40), Visible = false}),
        HealthBarBG = CreateDrawing("Square", {Thickness = 1, Filled = true, Color = Color3.fromRGB(20,20,20), Visible = false}),
        HealthBar = CreateDrawing("Square", {Thickness = 1, Filled = true, Color = Color3.fromRGB(0,255,80), Visible = false})
    }
end

local function UpdateChams(p)
    if not Config.ESP.Chams or not IsAlive(p) or IsTeammate(p) then
        if ChamsObjects[p] then
            for _, v in pairs(ChamsObjects[p]) do pcall(function() v:Destroy() end) end
            ChamsObjects[p] = nil
        end
        return
    end
    local c = p.Character
    if not ChamsObjects[p] then
        ChamsObjects[p] = {}
        for _, part in pairs(c:GetDescendants()) do
            if part:IsA("BasePart") and part.Name ~= "HumanoidRootPart" then
                local hl = Instance.new("BoxHandleAdornment")
                hl.Adornee = part
                hl.AlwaysOnTop = true
                hl.ZIndex = 10
                hl.Size = part.Size
                hl.Transparency = 0.4
                hl.Color3 = Color3.fromRGB(255, 20, 60)
                hl.Parent = part
                table.insert(ChamsObjects[p], hl)
            end
        end
    end
end

local function UpdateESP()
    if not Config.ESP.Enabled then
        for _, d in pairs(ESPObjects) do for _, v in pairs(d) do v.Visible = false end end
        return
    end
    for p, drawings in pairs(ESPObjects) do
        if not IsAlive(p) or IsTeammate(p) then
            for _, v in pairs(drawings) do v.Visible = false end
            continue
        end
        local root = GetRoot(p)
        if not root then
            for _, v in pairs(drawings) do v.Visible = false end
            continue
        end
        local pos, onScreen = Camera:WorldToViewportPoint(root.Position)
        local dist = (root.Position - Camera.CFrame.Position).Magnitude
        if not onScreen or dist > Config.ESP.MaxDistance then
            for _, v in pairs(drawings) do v.Visible = false end
            continue
        end
        local size = Vector2.new(2100/pos.Z, 3100/pos.Z)
        local tl = Vector2.new(pos.X - size.X/2, pos.Y - size.Y/2)

        if Config.ESP.Boxes then
            drawings.Box.Size = size
            drawings.Box.Position = tl
            drawings.Box.Visible = true
        else drawings.Box.Visible = false end

        if Config.ESP.Names then
            drawings.Name.Text = p.DisplayName or p.Name
            drawings.Name.Position = Vector2.new(pos.X, tl.Y - 15)
            drawings.Name.Visible = true
        else drawings.Name.Visible = false end

        if Config.ESP.Distance then
            drawings.Dist.Text = math.floor(dist).."m"
            drawings.Dist.Position = Vector2.new(pos.X, tl.Y + size.Y + 2)
            drawings.Dist.Visible = true
        else drawings.Dist.Visible = false end

        local hum = p.Character:FindFirstChildOfClass("Humanoid")
        if Config.ESP.Health and hum then
            drawings.Health.Text = math.floor(hum.Health).." HP"
            drawings.Health.Position = Vector2.new(pos.X, tl.Y + size.Y + 14)
            drawings.Health.Visible = true
            local pct = math.clamp(hum.Health/hum.MaxHealth, 0, 1)
            drawings.HealthBarBG.Size = Vector2.new(3, size.Y)
            drawings.HealthBarBG.Position = Vector2.new(tl.X - 6, tl.Y)
            drawings.HealthBarBG.Visible = true
            drawings.HealthBar.Size = Vector2.new(3, size.Y * pct)
            drawings.HealthBar.Position = Vector2.new(tl.X - 6, tl.Y + size.Y*(1-pct))
            drawings.HealthBar.Color = Color3.fromRGB(255*(1-pct), 255*pct, 40)
            drawings.HealthBar.Visible = true
        else
            drawings.Health.Visible = false
            drawings.HealthBarBG.Visible = false
            drawings.HealthBar.Visible = false
        end

        if Config.ESP.Tracers then
            drawings.Tracer.From = Vector2.new(Camera.ViewportSize.X/2, Camera.ViewportSize.Y)
            drawings.Tracer.To = Vector2.new(pos.X, pos.Y)
            drawings.Tracer.Visible = true
        else drawings.Tracer.Visible = false end

        UpdateChams(p)
    end
end

-- ====================== COMBAT ======================
local function GetBestTarget(useFOV)
    local best, bestDist = nil, useFOV and Config.Combat.FOV or math.huge
    local mousePos = Vector2.new(Mouse.X, Mouse.Y)
    local camPos = Camera.CFrame.Position

    for _, p in ipairs(Players:GetPlayers()) do
        if p == LocalPlayer or not IsAlive(p) or IsTeammate(p) then continue end
        local partName = Config.Combat.TargetPart
        if math.random(1,100) > Config.Combat.HeadshotChance then partName = "HumanoidRootPart" end
        local part = GetPart(p, partName)
        if not part then continue end
        local sp, on = Camera:WorldToViewportPoint(part.Position)
        if not on then continue end
        local d = (Vector2.new(sp.X, sp.Y) - mousePos).Magnitude
        if d < bestDist then
            bestDist = d
            best = part
            CurrentTarget = p
        end
    end
    return best
end

local function ForceLook(pos, hard)
    local goal = CFrame.new(Camera.CFrame.Position, pos)
    if hard then
        Camera.CFrame = goal
    else
        Camera.CFrame = Camera.CFrame:Lerp(goal, math.clamp(Humanize(Config.Combat.Smoothness, 0.02), 0.03, 1))
    end
end

local function DoCombat()
    if not (Config.Combat.SilentAim or Config.Combat.Ragebot) then return end
    -- No key hold required - always active when toggled
    local target = GetBestTarget(not Config.Combat.Ragebot)
    if not target then return end
    if math.random(1,100) > Config.Combat.HitChance then return end

    local tPos = target.Position
    local vel = target.AssemblyLinearVelocity or Vector3.zero
    tPos = tPos + vel * Humanize(Config.Combat.Prediction, 0.02)
    ForceLook(tPos, Config.Combat.Ragebot or Config.Combat.SilentAim)
end

local lastTrigger = 0
local function DoTrigger()
    if not Config.Combat.Triggerbot then return end
    local target = GetBestTarget(true)
    if not target then return end
    local sp = Camera:WorldToViewportPoint(target.Position)
    local d = (Vector2.new(sp.X, sp.Y) - Vector2.new(Mouse.X, Mouse.Y)).Magnitude
    if d < 28 and (tick() - lastTrigger) > 0.03 then
        lastTrigger = tick()
        pcall(function() mouse1click() end)
    end
end

local function UpdateFOV()
    if not FOVCircle then
        FOVCircle = CreateDrawing("Circle", {Thickness = 1.5, NumSides = 64, Radius = Config.Combat.FOV, Filled = false, Color = Color3.fromRGB(255,255,255), Visible = false})
    end
    FOVCircle.Position = Vector2.new(Mouse.X, Mouse.Y + 36)
    FOVCircle.Radius = Config.Combat.FOV
    FOVCircle.Visible = Config.Combat.ShowFOV and (Config.Combat.SilentAim or Config.Combat.Ragebot)
end

-- ====================== AUTO NADE ======================
local function DoAutoNade()
    if Nading or not Config.AutoNade.Enabled then return end
    Nading = true
    local root = GetRoot(LocalPlayer)
    local hum = LocalPlayer.Character and LocalPlayer.Character:FindFirstChildOfClass("Humanoid")
    if not (root and hum) then Nading = false return end

    pcall(function() keypress(0x34) task.wait(0.08) keyrelease(0x34) end)
    task.wait(0.12)
    pcall(function() mouse1press() end)
    task.wait(Config.AutoNade.CookTime)
    pcall(function() mouse1release() end)
    task.wait(0.05)
    hum.Jump = true
    task.wait(0.22)
    if root and root.Parent then
        local boost = Instance.new("BodyVelocity")
        boost.MaxForce = Vector3.new(1e5, 1e5, 1e5)
        boost.Velocity = (Camera.CFrame.LookVector * Config.AutoNade.BoostPower) + Vector3.new(0, 40, 0)
        boost.Parent = root
        game:GetService("Debris"):AddItem(boost, 0.4)
    end
    if Config.AutoNade.AutoShoot then
        task.spawn(function()
            for i = 1, 14 do
                pcall(function() mouse1click() end)
                task.wait(0.07)
            end
        end)
    end
    task.wait(0.9)
    Nading = false
end

-- ====================== MOVEMENT ======================
local function ToggleFly(state)
    Flying = state
    local root = GetRoot(LocalPlayer)
    local hum = LocalPlayer.Character and LocalPlayer.Character:FindFirstChildOfClass("Humanoid")
    if not (root and hum) then return end
    if Flying then
        hum.PlatformStand = true
        BodyVelocity = Instance.new("BodyVelocity")
        BodyVelocity.MaxForce = Vector3.new(9e9,9e9,9e9)
        BodyVelocity.Velocity = Vector3.zero
        BodyVelocity.Parent = root
        BodyGyro = Instance.new("BodyGyro")
        BodyGyro.MaxTorque = Vector3.new(9e9,9e9,9e9)
        BodyGyro.P = 9999
        BodyGyro.Parent = root
    else
        hum.PlatformStand = false
        if BodyVelocity then BodyVelocity:Destroy() BodyVelocity = nil end
        if BodyGyro then BodyGyro:Destroy() BodyGyro = nil end
    end
end

local function UpdateFly()
    if not Flying or not BodyVelocity then return end
    local cam = Camera.CFrame
    local move = Vector3.zero
    if UserInputService:IsKeyDown(Enum.KeyCode.W) then move = move + cam.LookVector end
    if UserInputService:IsKeyDown(Enum.KeyCode.S) then move = move - cam.LookVector end
    if UserInputService:IsKeyDown(Enum.KeyCode.A) then move = move - cam.RightVector end
    if UserInputService:IsKeyDown(Enum.KeyCode.D) then move = move + cam.RightVector end
    if UserInputService:IsKeyDown(Enum.KeyCode.Space) then move = move + Vector3.new(0,1,0) end
    if UserInputService:IsKeyDown(Enum.KeyCode.LeftControl) then move = move - Vector3.new(0,1,0) end
    if move.Magnitude > 0 then move = move.Unit * Config.Movement.FlySpeed end
    BodyVelocity.Velocity = move
    if BodyGyro then BodyGyro.CFrame = cam end
end

local function UpdateSpeed()
    local hum = LocalPlayer.Character and LocalPlayer.Character:FindFirstChildOfClass("Humanoid")
    if not hum then return end
    if Config.Movement.Speed then hum.WalkSpeed = Config.Movement.WalkSpeed end
    if Config.Movement.Jump then hum.JumpPower = Config.Movement.JumpPower hum.UseJumpPower = true end
end

local function UpdateNoclip()
    local char = LocalPlayer.Character
    if not char then return end
    for _, part in pairs(char:GetDescendants()) do
        if part:IsA("BasePart") then part.CanCollide = not Config.Movement.Noclip end
    end
end

UserInputService.JumpRequest:Connect(function()
    if Config.Movement.InfJump then
        local hum = LocalPlayer.Character and LocalPlayer.Character:FindFirstChildOfClass("Humanoid")
        if hum then hum:ChangeState(Enum.HumanoidStateType.Jumping) end
    end
end)

-- ====================== VISUAL ======================
local function ApplyFullbright(s)
    if s then
        Lighting.Brightness = 2
        Lighting.ClockTime = 14
        Lighting.FogEnd = 1e5
        Lighting.GlobalShadows = false
        Lighting.Ambient = Color3.fromRGB(170,170,170)
    else
        Lighting.Brightness = OriginalLighting.Brightness
        Lighting.ClockTime = OriginalLighting.ClockTime
        Lighting.FogEnd = OriginalLighting.FogEnd
        Lighting.GlobalShadows = OriginalLighting.GlobalShadows
        Lighting.Ambient = OriginalLighting.Ambient
    end
end

local function ApplyNoFog(s)
    Lighting.FogEnd = s and 1e5 or OriginalLighting.FogEnd
end

-- ====================== SETUP ======================
for _, p in ipairs(Players:GetPlayers()) do
    CreateESP(p)
    p.CharacterAdded:Connect(function() task.wait(0.5) CreateESP(p) end)
end
Players.PlayerAdded:Connect(function(p)
    CreateESP(p)
    p.CharacterAdded:Connect(function() task.wait(0.5) CreateESP(p) end)
end)
Players.PlayerRemoving:Connect(ClearESP)

LocalPlayer.CharacterAdded:Connect(function()
    task.wait(1)
    if Config.Movement.Fly then ToggleFly(true) end
    if Config.Skin.Enabled then ApplySkin(Config.Skin.SelectedSkin) end
end)

RunService.RenderStepped:Connect(function()
    UpdateESP()
    DoCombat()
    DoTrigger()
    UpdateFOV()
    UpdateFly()
    UpdateSpeed()
    if Config.Movement.Noclip then UpdateNoclip() end
end)

-- ====================== LINORIA UI ======================
local Window = Library:CreateWindow({
    Title = "Star Rivals | Mobile",
    Center = true,
    AutoShow = true,
    TabPadding = 8,
    MenuFadeTime = 0.2
})

local Tabs = {
    Combat = Window:AddTab("Combat"),
    ESP = Window:AddTab("ESP"),
    Movement = Window:AddTab("Movement"),
    Visual = Window:AddTab("Visual"),
    Skin = Window:AddTab("Skin"),
    Misc = Window:AddTab("Misc")
}

-- Combat Tab
local CombatLeft = Tabs.Combat:AddLeftGroupbox("Rage / Silent")
CombatLeft:AddToggle("SilentAim", {Text = "Silent Aim", Default = false, Callback = function(v) Config.Combat.SilentAim = v end})
CombatLeft:AddToggle("Ragebot", {Text = "Ragebot (No Key)", Default = false, Callback = function(v) Config.Combat.Ragebot = v end})
CombatLeft:AddToggle("Triggerbot", {Text = "Triggerbot", Default = false, Callback = function(v) Config.Combat.Triggerbot = v end})
CombatLeft:AddToggle("ShowFOV", {Text = "Show FOV", Default = true, Callback = function(v) Config.Combat.ShowFOV = v end})
CombatLeft:AddSlider("FOV", {Text = "FOV Size", Default = 200, Min = 50, Max = 700, Rounding = 0, Callback = function(v) Config.Combat.FOV = v end})
CombatLeft:AddSlider("Smooth", {Text = "Smoothness", Default = 0.07, Min = 0.02, Max = 1, Rounding = 2, Callback = function(v) Config.Combat.Smoothness = v end})
CombatLeft:AddSlider("Pred", {Text = "Prediction", Default = 0.15, Min = 0, Max = 0.3, Rounding = 2, Callback = function(v) Config.Combat.Prediction = v end})
CombatLeft:AddSlider("HitChance", {Text = "Hit Chance %", Default = 100, Min = 50, Max = 100, Rounding = 0, Callback = function(v) Config.Combat.HitChance = v end})
CombatLeft:AddSlider("HSChance", {Text = "Headshot %", Default = 90, Min = 50, Max = 100, Rounding = 0, Callback = function(v) Config.Combat.HeadshotChance = v end})
CombatLeft:AddDropdown("TargetPart", {Values = {"Head", "HumanoidRootPart", "UpperTorso"}, Default = 1, Multi = false, Text = "Target Part", Callback = function(v) Config.Combat.TargetPart = v end})
CombatLeft:AddToggle("TeamCheck", {Text = "Team Check", Default = true, Callback = function(v) Config.Combat.TeamCheck = v end})

local CombatRight = Tabs.Combat:AddRightGroupbox("Auto Nade Tech")
CombatRight:AddToggle("AutoNade", {Text = "Auto Nade Jump", Default = false, Callback = function(v) Config.AutoNade.Enabled = v end})
CombatRight:AddSlider("CookTime", {Text = "Cook Time", Default = 2.5, Min = 1.5, Max = 3.5, Rounding = 1, Callback = function(v) Config.AutoNade.CookTime = v end})
CombatRight:AddSlider("Boost", {Text = "Boost Power", Default = 90, Min = 40, Max = 150, Rounding = 0, Callback = function(v) Config.AutoNade.BoostPower = v end})
CombatRight:AddToggle("NadeShoot", {Text = "Auto Shoot While Flying", Default = true, Callback = function(v) Config.AutoNade.AutoShoot = v end})
CombatRight:AddButton("Execute Nade Now", function()
    if Config.AutoNade.Enabled then
        task.spawn(DoAutoNade)
    else
        Library:Notify("Turn on Auto Nade Jump first", 3)
    end
end)

-- ESP Tab
local ESPBox = Tabs.ESP:AddLeftGroupbox("ESP")
ESPBox:AddToggle("ESPMaster", {Text = "ESP Master", Default = true, Callback = function(v) Config.ESP.Enabled = v end})
ESPBox:AddToggle("Boxes", {Text = "Boxes", Default = true, Callback = function(v) Config.ESP.Boxes = v end})
ESPBox:AddToggle("Names", {Text = "Names", Default = true, Callback = function(v) Config.ESP.Names = v end})
ESPBox:AddToggle("Distance", {Text = "Distance", Default = true, Callback = function(v) Config.ESP.Distance = v end})
ESPBox:AddToggle("Health", {Text = "Health", Default = true, Callback = function(v) Config.ESP.Health = v end})
ESPBox:AddToggle("Tracers", {Text = "Tracers", Default = true, Callback = function(v) Config.ESP.Tracers = v end})
ESPBox:AddToggle("Chams", {Text = "Chams", Default = true, Callback = function(v) Config.ESP.Chams = v end})
ESPBox:AddToggle("ESPTeam", {Text = "Team Check", Default = true, Callback = function(v) Config.ESP.TeamCheck = v end})
ESPBox:AddSlider("MaxDist", {Text = "Max Distance", Default = 3000, Min = 500, Max = 5000, Rounding = 0, Callback = function(v) Config.ESP.MaxDistance = v end})

-- Movement
local MoveBox = Tabs.Movement:AddLeftGroupbox("Movement")
MoveBox:AddToggle("Fly", {Text = "Fly", Default = false, Callback = function(v) Config.Movement.Fly = v ToggleFly(v) end})
MoveBox:AddSlider("FlySpeed", {Text = "Fly Speed", Default = 65, Min = 20, Max = 200, Rounding = 0, Callback = function(v) Config.Movement.FlySpeed = v end})
MoveBox:AddToggle("Speed", {Text = "Speed Hack", Default = false, Callback = function(v) Config.Movement.Speed = v end})
MoveBox:AddSlider("WalkSpeed", {Text = "Walk Speed", Default = 32, Min = 16, Max = 150, Rounding = 0, Callback = function(v) Config.Movement.WalkSpeed = v end})
MoveBox:AddToggle("Jump", {Text = "Jump Power", Default = false, Callback = function(v) Config.Movement.Jump = v end})
MoveBox:AddSlider("JumpPower", {Text = "Jump Height", Default = 80, Min = 50, Max = 200, Rounding = 0, Callback = function(v) Config.Movement.JumpPower = v end})
MoveBox:AddToggle("InfJump", {Text = "Infinite Jump", Default = false, Callback = function(v) Config.Movement.InfJump = v end})
MoveBox:AddToggle("Noclip", {Text = "Noclip", Default = false, Callback = function(v) Config.Movement.Noclip = v end})

-- Visual
local VisBox = Tabs.Visual:AddLeftGroupbox("Visual")
VisBox:AddToggle("Fullbright", {Text = "Fullbright", Default = false, Callback = function(v) Config.Visual.Fullbright = v ApplyFullbright(v) end})
VisBox:AddToggle("NoFog", {Text = "No Fog", Default = true, Callback = function(v) Config.Visual.NoFog = v ApplyNoFog(v) end})
VisBox:AddSlider("CamFOV", {Text = "Camera FOV", Default = 90, Min = 60, Max = 120, Rounding = 0, Callback = function(v) Config.Visual.FOV = v Camera.FieldOfView = v end})

-- Skin Tab
local SkinBox = Tabs.Skin:AddLeftGroupbox("Skin Changer")
SkinBox:AddToggle("SkinEnable", {Text = "Enable Skin Changer", Default = false, Callback = function(v) Config.Skin.Enabled = v if v then ApplySkin(Config.Skin.SelectedSkin) end end})
SkinBox:AddDropdown("SkinSelect", {Values = SkinList, Default = 1, Multi = false, Text = "Select Skin", Callback = function(v)
    Config.Skin.SelectedSkin = v
    if Config.Skin.Enabled then ApplySkin(v) end
end})
SkinBox:AddButton("Apply Skin Now", function()
    ApplySkin(Config.Skin.SelectedSkin)
    Library:Notify("Skin applied: " .. Config.Skin.SelectedSkin, 2)
end)

-- Misc
local MiscBox = Tabs.Misc:AddLeftGroupbox("Misc")
MiscBox:AddToggle("AntiAFK", {Text = "Anti AFK", Default = true, Callback = function(v) Config.Misc.AntiAFK = v end})
MiscBox:AddToggle("Humanize", {Text = "Humanize (Anti-Detect)", Default = true, Callback = function(v) Config.Misc.Humanize = v end})
MiscBox:AddToggle("MatchDetect", {Text = "Auto Match Detect", Default = true, Callback = function(v) Config.Match.AutoDetect = v end})
MiscBox:AddButton("Rejoin", function() TeleportService:Teleport(game.PlaceId, LocalPlayer) end)
MiscBox:AddButton("Server Hop", function()
    local ok, data = pcall(function() return HttpService:JSONDecode(game:HttpGet("https://games.roblox.com/v1/games/"..game.PlaceId.."/servers/Public?sortOrder=Asc&limit=100")) end)
    if ok and data and data.data then
        for _, s in ipairs(data.data) do
            if s.playing < s.maxPlayers and s.id ~= game.JobId then
                TeleportService:TeleportToPlaceInstance(game.PlaceId, s.id, LocalPlayer)
                break
            end
        end
    end
end)

-- Anti AFK
LocalPlayer.Idled:Connect(function()
    if Config.Misc.AntiAFK then
        VirtualUser:CaptureController()
        VirtualUser:ClickButton2(Vector2.new())
    end
end)

ApplyNoFog(true)

Library:Notify("Star Rivals Linoria Mobile loaded | Match detect + Skin ready", 5)
print("[Star] Rivals Linoria Mobile | Match + Skin + Rage loaded")
