--[[
    Star Rivals Linoria Pro - Full Expanded
    Massive feature set | Mobile | No key binds for core
    Match Detect | Skin Changer | Full ESP suite | Combat | Movement | Visuals
]]

local Library = loadstring(game:HttpGet("https://raw.githubusercontent.com/violin-suzutsuki/LinoriaLib/main/Library.lua"))()
local ThemeManager = loadstring(game:HttpGet("https://raw.githubusercontent.com/violin-suzutsuki/LinoriaLib/main/addons/ThemeManager.lua"))()
local SaveManager = loadstring(game:HttpGet("https://raw.githubusercontent.com/violin-suzutsuki/LinoriaLib/main/addons/SaveManager.lua"))()

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Lighting = game:GetService("Lighting")
local VirtualUser = game:GetService("VirtualUser")
local HttpService = game:GetService("HttpService")
local TeleportService = game:GetService("TeleportService")
local Debris = game:GetService("Debris")
local LocalPlayer = Players.LocalPlayer
local Camera = workspace.CurrentCamera
local Mouse = LocalPlayer:GetMouse()

-- ====================== FULL CONFIG ======================
local Config = {
    Combat = {
        SilentAim = false,
        Ragebot = false,
        Triggerbot = false,
        TeamCheck = true,
        VisibleCheck = false,
        FOV = 220,
        ShowFOV = true,
        FOVColor = Color3.fromRGB(255, 255, 255),
        Smoothness = 0.06,
        Prediction = 0.16,
        HitChance = 100,
        HeadshotChance = 92,
        TargetPart = "Head",
        StickyTarget = true,
        MaxTargets = 1,
        RageFOV = 700,
        SilentFOV = 180
    },
    AutoNade = {
        Enabled = false,
        CookTime = 2.5,
        BoostPower = 95,
        AutoShoot = true,
        AutoOnMatchStart = false
    },
    ESP = {
        Enabled = true,
        Boxes = true,
        BoxType = "Full", -- Full / Corner
        Names = true,
        Distance = true,
        Health = true,
        HealthBar = true,
        Tracers = true,
        TracerOrigin = "Bottom", -- Bottom / Center / Mouse
        Chams = true,
        ChamsFill = 0.45,
        Skeleton = false,
        Weapon = true,
        HeadDot = true,
        TeamCheck = true,
        MaxDistance = 3500,
        BoxColor = Color3.fromRGB(255, 40, 40),
        NameColor = Color3.fromRGB(255, 255, 255),
        TracerColor = Color3.fromRGB(255, 60, 60),
        ChamsColor = Color3.fromRGB(255, 30, 70),
        SkeletonColor = Color3.fromRGB(0, 255, 150),
        HeadDotSize = 4,
        TextSize = 13,
        BoxThickness = 1.5,
        TracerThickness = 1.2
    },
    Movement = {
        Speed = false,
        WalkSpeed = 32,
        Jump = false,
        JumpPower = 80,
        InfJump = false,
        Fly = false,
        FlySpeed = 70,
        Noclip = false,
        BunnyHop = false,
        NoClipSpeed = 50
    },
    Visual = {
        Fullbright = false,
        NoFog = true,
        FOV = 90,
        Ambient = Color3.fromRGB(170, 170, 170),
        NoShadows = false,
        CustomTime = false,
        Time = 14
    },
    Skin = {
        Enabled = false,
        SelectedSkin = "Default"
    },
    Match = {
        AutoDetect = true,
        InMatch = false,
        NotifyOnStart = true
    },
    Misc = {
        AntiAFK = true,
        Humanize = true,
        FPSBoost = false,
        AutoRejoin = false
    }
}

-- ====================== STATE ======================
local ESPObjects = {}
local ChamsObjects = {}
local SkeletonObjects = {}
local Flying = false
local BodyVelocity, BodyGyro
local FOVCircle
local CurrentTarget = nil
local StickyTarget = nil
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
    if not Config.Combat.TeamCheck and not Config.ESP.TeamCheck then return false end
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

local function WorldToScreen(pos)
    local sp, on = Camera:WorldToViewportPoint(pos)
    return Vector2.new(sp.X, sp.Y), on, sp.Z
end

-- ====================== MATCH DETECTION ======================
local function DetectMatchStart()
    for _, gui in pairs(LocalPlayer.PlayerGui:GetDescendants()) do
        if gui:IsA("TextLabel") or gui:IsA("TextButton") then
            local t = string.lower(gui.Text or "")
            if t:find("round") or t:find("eliminations") or t:find("1:3") or t:find("0 - 0") or t:find("kills") then
                return true
            end
        end
    end
    if workspace:FindFirstChild("Map") or workspace:FindFirstChild("Arena") then
        return true
    end
    local root = GetRoot(LocalPlayer)
    if root and root.Position.Y > 8 then return true end
    return false
end

task.spawn(function()
    while true do
        task.wait(1.2)
        if Config.Match.AutoDetect then
            local was = MatchStarted
            MatchStarted = DetectMatchStart()
            Config.Match.InMatch = MatchStarted
            if MatchStarted and not was and Config.Match.NotifyOnStart then
                Library:Notify("Match Started - All systems ready", 4)
                if Config.AutoNade.AutoOnMatchStart then
                    Config.AutoNade.Enabled = true
                end
            end
        end
    end
end)

-- ====================== SKIN CHANGER ======================
local SkinList = {"Default", "Gold", "Diamond", "Neon", "Galaxy", "Fire", "Ice", "Shadow", "Royal", "Cyber", "Blood", "Void", "Hologram"}

local function ApplySkin(skin)
    if not Config.Skin.Enabled then return end
    local function recolor(obj)
        if not (obj:IsA("MeshPart") or obj:IsA("Part")) then return end
        if skin == "Gold" then obj.Color = Color3.fromRGB(255,215,0) obj.Material = Enum.Material.Metal
        elseif skin == "Diamond" then obj.Color = Color3.fromRGB(185,242,255) obj.Material = Enum.Material.Glass
        elseif skin == "Neon" then obj.Color = Color3.fromRGB(0,255,200) obj.Material = Enum.Material.Neon
        elseif skin == "Galaxy" then obj.Color = Color3.fromRGB(90,0,160) obj.Material = Enum.Material.Neon
        elseif skin == "Fire" then obj.Color = Color3.fromRGB(255,70,0) obj.Material = Enum.Material.Neon
        elseif skin == "Ice" then obj.Color = Color3.fromRGB(160,230,255) obj.Material = Enum.Material.Glass
        elseif skin == "Shadow" then obj.Color = Color3.fromRGB(15,15,25) obj.Material = Enum.Material.SmoothPlastic
        elseif skin == "Royal" then obj.Color = Color3.fromRGB(160,0,220) obj.Material = Enum.Material.Metal
        elseif skin == "Cyber" then obj.Color = Color3.fromRGB(0,255,120) obj.Material = Enum.Material.Neon
        elseif skin == "Blood" then obj.Color = Color3.fromRGB(180,0,30) obj.Material = Enum.Material.Neon
        elseif skin == "Void" then obj.Color = Color3.fromRGB(10,0,30) obj.Material = Enum.Material.SmoothPlastic
        elseif skin == "Hologram" then obj.Color = Color3.fromRGB(0,200,255) obj.Material = Enum.Material.ForceField
        end
    end
    local char = LocalPlayer.Character
    if char then
        for _, o in pairs(char:GetDescendants()) do recolor(o) end
    end
    for _, tool in pairs(LocalPlayer.Backpack:GetChildren()) do
        if tool:IsA("Tool") then
            for _, o in pairs(tool:GetDescendants()) do recolor(o) end
        end
    end
end

-- ====================== ESP SYSTEM (EXPANDED) ======================
local function ClearESP(p)
    if ESPObjects[p] then
        for _, v in pairs(ESPObjects[p]) do pcall(function() if v.Remove then v:Remove() end end) end
        ESPObjects[p] = nil
    end
    if ChamsObjects[p] then
        for _, v in pairs(ChamsObjects[p]) do pcall(function() v:Destroy() end) end
        ChamsObjects[p] = nil
    end
    if SkeletonObjects[p] then
        for _, v in pairs(SkeletonObjects[p]) do pcall(function() if v.Remove then v:Remove() end end) end
        SkeletonObjects[p] = nil
    end
end

local function CreateESP(p)
    if p == LocalPlayer then return end
    ClearESP(p)
    ESPObjects[p] = {
        Box = CreateDrawing("Square", {Thickness = Config.ESP.BoxThickness, Filled = false, Color = Config.ESP.BoxColor, Visible = false}),
        BoxOutline = CreateDrawing("Square", {Thickness = Config.ESP.BoxThickness + 1.5, Filled = false, Color = Color3.new(0,0,0), Visible = false}),
        -- Corner boxes
        TL1 = CreateDrawing("Line", {Thickness = 1.5, Color = Config.ESP.BoxColor, Visible = false}),
        TL2 = CreateDrawing("Line", {Thickness = 1.5, Color = Config.ESP.BoxColor, Visible = false}),
        TR1 = CreateDrawing("Line", {Thickness = 1.5, Color = Config.ESP.BoxColor, Visible = false}),
        TR2 = CreateDrawing("Line", {Thickness = 1.5, Color = Config.ESP.BoxColor, Visible = false}),
        BL1 = CreateDrawing("Line", {Thickness = 1.5, Color = Config.ESP.BoxColor, Visible = false}),
        BL2 = CreateDrawing("Line", {Thickness = 1.5, Color = Config.ESP.BoxColor, Visible = false}),
        BR1 = CreateDrawing("Line", {Thickness = 1.5, Color = Config.ESP.BoxColor, Visible = false}),
        BR2 = CreateDrawing("Line", {Thickness = 1.5, Color = Config.ESP.BoxColor, Visible = false}),
        Name = CreateDrawing("Text", {Size = Config.ESP.TextSize, Center = true, Outline = true, Color = Config.ESP.NameColor, Visible = false}),
        Dist = CreateDrawing("Text", {Size = Config.ESP.TextSize - 2, Center = true, Outline = true, Color = Color3.fromRGB(200,200,200), Visible = false}),
        HealthText = CreateDrawing("Text", {Size = Config.ESP.TextSize - 2, Center = true, Outline = true, Color = Color3.fromRGB(0,255,100), Visible = false}),
        Weapon = CreateDrawing("Text", {Size = Config.ESP.TextSize - 2, Center = true, Outline = true, Color = Color3.fromRGB(255,200,50), Visible = false}),
        Tracer = CreateDrawing("Line", {Thickness = Config.ESP.TracerThickness, Color = Config.ESP.TracerColor, Visible = false}),
        HealthBarBG = CreateDrawing("Square", {Thickness = 1, Filled = true, Color = Color3.fromRGB(15,15,15), Visible = false}),
        HealthBar = CreateDrawing("Square", {Thickness = 1, Filled = true, Color = Color3.fromRGB(0,255,80), Visible = false}),
        HeadDot = CreateDrawing("Circle", {Thickness = 1, Filled = true, Color = Color3.fromRGB(255,50,50), Visible = false, NumSides = 12})
    }
end

local function UpdateChams(p)
    if not Config.ESP.Chams or not IsAlive(p) or (Config.ESP.TeamCheck and IsTeammate(p)) then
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
                hl.Transparency = Config.ESP.ChamsFill
                hl.Color3 = Config.ESP.ChamsColor
                hl.Parent = part
                table.insert(ChamsObjects[p], hl)
            end
        end
    else
        for _, hl in pairs(ChamsObjects[p]) do
            if hl and hl.Parent then
                hl.Transparency = Config.ESP.ChamsFill
                hl.Color3 = Config.ESP.ChamsColor
            end
        end
    end
end

local function UpdateSkeleton(p)
    if not Config.ESP.Skeleton or not IsAlive(p) then
        if SkeletonObjects[p] then
            for _, v in pairs(SkeletonObjects[p]) do v.Visible = false end
        end
        return
    end
    local c = p.Character
    if not c then return end
    if not SkeletonObjects[p] then
        SkeletonObjects[p] = {}
        for i = 1, 14 do
            SkeletonObjects[p][i] = CreateDrawing("Line", {Thickness = 1.4, Color = Config.ESP.SkeletonColor, Visible = false})
        end
    end
    local function getPos(name)
        local part = c:FindFirstChild(name)
        if part then
            local sp, on = WorldToScreen(part.Position)
            return sp, on
        end
        return nil, false
    end
    local joints = {
        {"Head", "UpperTorso"}, {"UpperTorso", "LowerTorso"},
        {"UpperTorso", "LeftUpperArm"}, {"LeftUpperArm", "LeftLowerArm"}, {"LeftLowerArm", "LeftHand"},
        {"UpperTorso", "RightUpperArm"}, {"RightUpperArm", "RightLowerArm"}, {"RightLowerArm", "RightHand"},
        {"LowerTorso", "LeftUpperLeg"}, {"LeftUpperLeg", "LeftLowerLeg"}, {"LeftLowerLeg", "LeftFoot"},
        {"LowerTorso", "RightUpperLeg"}, {"RightUpperLeg", "RightLowerLeg"}, {"RightLowerLeg", "RightFoot"}
    }
    for i, pair in ipairs(joints) do
        local a, onA = getPos(pair[1])
        local b, onB = getPos(pair[2])
        if a and b and onA and onB then
            SkeletonObjects[p][i].From = a
            SkeletonObjects[p][i].To = b
            SkeletonObjects[p][i].Color = Config.ESP.SkeletonColor
            SkeletonObjects[p][i].Visible = true
        else
            SkeletonObjects[p][i].Visible = false
        end
    end
end

local function GetWeaponName(p)
    local c = p.Character
    if not c then return "" end
    for _, tool in pairs(c:GetChildren()) do
        if tool:IsA("Tool") then return tool.Name end
    end
    return ""
end

local function UpdateESP()
    if not Config.ESP.Enabled then
        for _, d in pairs(ESPObjects) do for _, v in pairs(d) do v.Visible = false end end
        return
    end
    for p, d in pairs(ESPObjects) do
        if not IsAlive(p) or (Config.ESP.TeamCheck and IsTeammate(p)) then
            for _, v in pairs(d) do v.Visible = false end
            continue
        end
        local root = GetRoot(p)
        if not root then
            for _, v in pairs(d) do v.Visible = false end
            continue
        end
        local pos, onScreen, depth = WorldToScreen(root.Position)
        local dist = (root.Position - Camera.CFrame.Position).Magnitude
        if not onScreen or dist > Config.ESP.MaxDistance then
            for _, v in pairs(d) do v.Visible = false end
            continue
        end
        local size = Vector2.new(2200 / depth, 3200 / depth)
        local tl = Vector2.new(pos.X - size.X / 2, pos.Y - size.Y / 2)
        local tr = Vector2.new(pos.X + size.X / 2, pos.Y - size.Y / 2)
        local bl = Vector2.new(pos.X - size.X / 2, pos.Y + size.Y / 2)
        local br = Vector2.new(pos.X + size.X / 2, pos.Y + size.Y / 2)
        local cornerLen = size.X * 0.25

        -- Boxes
        if Config.ESP.Boxes then
            if Config.ESP.BoxType == "Full" then
                d.Box.Size = size
                d.Box.Position = tl
                d.Box.Color = Config.ESP.BoxColor
                d.Box.Thickness = Config.ESP.BoxThickness
                d.Box.Visible = true
                d.BoxOutline.Size = size
                d.BoxOutline.Position = tl
                d.BoxOutline.Visible = true
                for _, c in pairs({"TL1","TL2","TR1","TR2","BL1","BL2","BR1","BR2"}) do d[c].Visible = false end
            else -- Corner
                d.Box.Visible = false
                d.BoxOutline.Visible = false
                d.TL1.From = tl; d.TL1.To = Vector2.new(tl.X + cornerLen, tl.Y); d.TL1.Color = Config.ESP.BoxColor; d.TL1.Visible = true
                d.TL2.From = tl; d.TL2.To = Vector2.new(tl.X, tl.Y + cornerLen); d.TL2.Color = Config.ESP.BoxColor; d.TL2.Visible = true
                d.TR1.From = tr; d.TR1.To = Vector2.new(tr.X - cornerLen, tr.Y); d.TR1.Color = Config.ESP.BoxColor; d.TR1.Visible = true
                d.TR2.From = tr; d.TR2.To = Vector2.new(tr.X, tr.Y + cornerLen); d.TR2.Color = Config.ESP.BoxColor; d.TR2.Visible = true
                d.BL1.From = bl; d.BL1.To = Vector2.new(bl.X + cornerLen, bl.Y); d.BL1.Color = Config.ESP.BoxColor; d.BL1.Visible = true
                d.BL2.From = bl; d.BL2.To = Vector2.new(bl.X, bl.Y - cornerLen); d.BL2.Color = Config.ESP.BoxColor; d.BL2.Visible = true
                d.BR1.From = br; d.BR1.To = Vector2.new(br.X - cornerLen, br.Y); d.BR1.Color = Config.ESP.BoxColor; d.BR1.Visible = true
                d.BR2.From = br; d.BR2.To = Vector2.new(br.X, br.Y - cornerLen); d.BR2.Color = Config.ESP.BoxColor; d.BR2.Visible = true
            end
        else
            d.Box.Visible = false; d.BoxOutline.Visible = false
            for _, c in pairs({"TL1","TL2","TR1","TR2","BL1","BL2","BR1","BR2"}) do d[c].Visible = false end
        end

        -- Name
        if Config.ESP.Names then
            d.Name.Text = p.DisplayName or p.Name
            d.Name.Size = Config.ESP.TextSize
            d.Name.Color = Config.ESP.NameColor
            d.Name.Position = Vector2.new(pos.X, tl.Y - 16)
            d.Name.Visible = true
        else d.Name.Visible = false end

        -- Distance
        if Config.ESP.Distance then
            d.Dist.Text = math.floor(dist) .. "m"
            d.Dist.Position = Vector2.new(pos.X, bl.Y + 3)
            d.Dist.Visible = true
        else d.Dist.Visible = false end

        -- Health
        local hum = p.Character:FindFirstChildOfClass("Humanoid")
        if Config.ESP.Health and hum then
            d.HealthText.Text = math.floor(hum.Health) .. " HP"
            d.HealthText.Position = Vector2.new(pos.X, bl.Y + 16)
            d.HealthText.Visible = true
        else d.HealthText.Visible = false end

        if Config.ESP.HealthBar and hum then
            local pct = math.clamp(hum.Health / hum.MaxHealth, 0, 1)
            d.HealthBarBG.Size = Vector2.new(3, size.Y)
            d.HealthBarBG.Position = Vector2.new(tl.X - 7, tl.Y)
            d.HealthBarBG.Visible = true
            d.HealthBar.Size = Vector2.new(3, size.Y * pct)
            d.HealthBar.Position = Vector2.new(tl.X - 7, tl.Y + size.Y * (1 - pct))
            d.HealthBar.Color = Color3.fromRGB(255 * (1 - pct), 255 * pct, 40)
            d.HealthBar.Visible = true
        else
            d.HealthBarBG.Visible = false
            d.HealthBar.Visible = false
        end

        -- Weapon
        if Config.ESP.Weapon then
            local w = GetWeaponName(p)
            d.Weapon.Text = w
            d.Weapon.Position = Vector2.new(pos.X, bl.Y + (Config.ESP.Health and 28 or 16))
            d.Weapon.Visible = w ~= ""
        else d.Weapon.Visible = false end

        -- Tracers
        if Config.ESP.Tracers then
            local from
            if Config.ESP.TracerOrigin == "Bottom" then
                from = Vector2.new(Camera.ViewportSize.X / 2, Camera.ViewportSize.Y)
            elseif Config.ESP.TracerOrigin == "Center" then
                from = Vector2.new(Camera.ViewportSize.X / 2, Camera.ViewportSize.Y / 2)
            else
                from = Vector2.new(Mouse.X, Mouse.Y + 36)
            end
            d.Tracer.From = from
            d.Tracer.To = Vector2.new(pos.X, pos.Y)
            d.Tracer.Color = Config.ESP.TracerColor
            d.Tracer.Thickness = Config.ESP.TracerThickness
            d.Tracer.Visible = true
        else d.Tracer.Visible = false end

        -- Head Dot
        if Config.ESP.HeadDot then
            local head = GetPart(p, "Head")
            if head then
                local hp, hon = WorldToScreen(head.Position)
                if hon then
                    d.HeadDot.Position = hp
                    d.HeadDot.Radius = Config.ESP.HeadDotSize
                    d.HeadDot.Visible = true
                else d.HeadDot.Visible = false end
            else d.HeadDot.Visible = false end
        else d.HeadDot.Visible = false end

        UpdateChams(p)
        UpdateSkeleton(p)
    end
end

-- ====================== COMBAT ======================
local function GetBestTarget(useFOV)
    if Config.Combat.StickyTarget and StickyTarget and IsAlive(StickyTarget) and not (Config.Combat.TeamCheck and IsTeammate(StickyTarget)) then
        local part = GetPart(StickyTarget, Config.Combat.TargetPart)
        if part then return part end
    end
    local best, bestDist = nil, useFOV and (Config.Combat.Ragebot and Config.Combat.RageFOV or Config.Combat.SilentFOV) or math.huge
    local mousePos = Vector2.new(Mouse.X, Mouse.Y)
    for _, p in ipairs(Players:GetPlayers()) do
        if p == LocalPlayer or not IsAlive(p) or (Config.Combat.TeamCheck and IsTeammate(p)) then continue end
        local partName = Config.Combat.TargetPart
        if math.random(1, 100) > Config.Combat.HeadshotChance then partName = "HumanoidRootPart" end
        local part = GetPart(p, partName)
        if not part then continue end
        local sp, on = WorldToScreen(part.Position)
        if not on then continue end
        local d = (sp - mousePos).Magnitude
        if d < bestDist then
            bestDist = d
            best = part
            CurrentTarget = p
            if Config.Combat.StickyTarget then StickyTarget = p end
        end
    end
    return best
end

local function ForceLook(pos, hard)
    local goal = CFrame.new(Camera.CFrame.Position, pos)
    if hard then
        Camera.CFrame = goal
    else
        Camera.CFrame = Camera.CFrame:Lerp(goal, math.clamp(Humanize(Config.Combat.Smoothness, 0.015), 0.02, 1))
    end
end

local function DoCombat()
    if not (Config.Combat.SilentAim or Config.Combat.Ragebot) then return end
    local target = GetBestTarget(true)
    if not target then return end
    if math.random(1, 100) > Config.Combat.HitChance then return end
    local tPos = target.Position
    local vel = target.AssemblyLinearVelocity or Vector3.zero
    tPos = tPos + vel * Humanize(Config.Combat.Prediction, 0.02)
    ForceLook(tPos, Config.Combat.Ragebot)
end

local lastTrigger = 0
local function DoTrigger()
    if not Config.Combat.Triggerbot then return end
    local target = GetBestTarget(true)
    if not target then return end
    local sp = WorldToScreen(target.Position)
    local d = (sp - Vector2.new(Mouse.X, Mouse.Y)).Magnitude
    if d < 30 and (tick() - lastTrigger) > 0.025 then
        lastTrigger = tick()
        pcall(function() mouse1click() end)
    end
end

local function UpdateFOV()
    if not FOVCircle then
        FOVCircle = CreateDrawing("Circle", {Thickness = 1.5, NumSides = 64, Radius = Config.Combat.FOV, Filled = false, Color = Config.Combat.FOVColor, Visible = false})
    end
    FOVCircle.Position = Vector2.new(Mouse.X, Mouse.Y + 36)
    FOVCircle.Radius = Config.Combat.Ragebot and Config.Combat.RageFOV or Config.Combat.SilentFOV
    FOVCircle.Color = Config.Combat.FOVColor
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
    task.wait(0.2)
    if root and root.Parent then
        local boost = Instance.new("BodyVelocity")
        boost.MaxForce = Vector3.new(1e5, 1e5, 1e5)
        boost.Velocity = (Camera.CFrame.LookVector * Config.AutoNade.BoostPower) + Vector3.new(0, 42, 0)
        boost.Parent = root
        Debris:AddItem(boost, 0.45)
    end
    if Config.AutoNade.AutoShoot then
        task.spawn(function()
            for i = 1, 15 do
                pcall(function() mouse1click() end)
                task.wait(0.065)
            end
        end)
    end
    task.wait(0.85)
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
        BodyVelocity.MaxForce = Vector3.new(9e9, 9e9, 9e9)
        BodyVelocity.Velocity = Vector3.zero
        BodyVelocity.Parent = root
        BodyGyro = Instance.new("BodyGyro")
        BodyGyro.MaxTorque = Vector3.new(9e9, 9e9, 9e9)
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
    if UserInputService:IsKeyDown(Enum.KeyCode.Space) then move = move + Vector3.new(0, 1, 0) end
    if UserInputService:IsKeyDown(Enum.KeyCode.LeftControl) then move = move - Vector3.new(0, 1, 0) end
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
        Lighting.Brightness = 2.2
        Lighting.ClockTime = 14
        Lighting.FogEnd = 1e6
        Lighting.GlobalShadows = false
        Lighting.Ambient = Config.Visual.Ambient
    else
        Lighting.Brightness = OriginalLighting.Brightness
        Lighting.ClockTime = OriginalLighting.ClockTime
        Lighting.FogEnd = OriginalLighting.FogEnd
        Lighting.GlobalShadows = OriginalLighting.GlobalShadows
        Lighting.Ambient = OriginalLighting.Ambient
    end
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

-- ====================== UI ======================
local Window = Library:CreateWindow({
    Title = "Star Rivals Pro | Expanded",
    Center = true,
    AutoShow = true,
    TabPadding = 8
})

local Tabs = {
    Combat = Window:AddTab("Combat"),
    ESP = Window:AddTab("ESP"),
    Movement = Window:AddTab("Movement"),
    Visual = Window:AddTab("Visual"),
    Skin = Window:AddTab("Skin"),
    Misc = Window:AddTab("Misc")
}

-- ===== COMBAT =====
local CLeft = Tabs.Combat:AddLeftGroupbox("Aimbot / Rage")
CLeft:AddToggle("SilentAim", {Text = "Silent Aim", Default = false, Callback = function(v) Config.Combat.SilentAim = v end})
CLeft:AddToggle("Ragebot", {Text = "Ragebot (Always On)", Default = false, Callback = function(v) Config.Combat.Ragebot = v end})
CLeft:AddToggle("Triggerbot", {Text = "Triggerbot", Default = false, Callback = function(v) Config.Combat.Triggerbot = v end})
CLeft:AddToggle("Sticky", {Text = "Sticky Target", Default = true, Callback = function(v) Config.Combat.StickyTarget = v end})
CLeft:AddToggle("ShowFOV", {Text = "Show FOV Circle", Default = true, Callback = function(v) Config.Combat.ShowFOV = v end})
CLeft:AddSlider("SilentFOV", {Text = "Silent FOV", Default = 180, Min = 40, Max = 400, Rounding = 0, Callback = function(v) Config.Combat.SilentFOV = v end})
CLeft:AddSlider("RageFOV", {Text = "Rage FOV", Default = 700, Min = 100, Max = 1000, Rounding = 0, Callback = function(v) Config.Combat.RageFOV = v end})
CLeft:AddSlider("Smooth", {Text = "Smoothness", Default = 0.06, Min = 0.01, Max = 1, Rounding = 2, Callback = function(v) Config.Combat.Smoothness = v end})
CLeft:AddSlider("Pred", {Text = "Prediction", Default = 0.16, Min = 0, Max = 0.35, Rounding = 2, Callback = function(v) Config.Combat.Prediction = v end})
CLeft:AddSlider("HitChance", {Text = "Hit Chance %", Default = 100, Min = 40, Max = 100, Rounding = 0, Callback = function(v) Config.Combat.HitChance = v end})
CLeft:AddSlider("HSChance", {Text = "Headshot Chance %", Default = 92, Min = 40, Max = 100, Rounding = 0, Callback = function(v) Config.Combat.HeadshotChance = v end})
CLeft:AddDropdown("TargetPart", {Values = {"Head", "HumanoidRootPart", "UpperTorso"}, Default = 1, Text = "Target Part", Callback = function(v) Config.Combat.TargetPart = v end})
CLeft:AddToggle("TeamCheckC", {Text = "Team Check", Default = true, Callback = function(v) Config.Combat.TeamCheck = v end})

local CRight = Tabs.Combat:AddRightGroupbox("Auto Nade Tech")
CRight:AddToggle("AutoNade", {Text = "Auto Nade Jump", Default = false, Callback = function(v) Config.AutoNade.Enabled = v end})
CRight:AddToggle("NadeMatch", {Text = "Auto Enable On Match Start", Default = false, Callback = function(v) Config.AutoNade.AutoOnMatchStart = v end})
CRight:AddSlider("Cook", {Text = "Cook Time", Default = 2.5, Min = 1.2, Max = 3.8, Rounding = 1, Callback = function(v) Config.AutoNade.CookTime = v end})
CRight:AddSlider("Boost", {Text = "Boost Power", Default = 95, Min = 40, Max = 160, Rounding = 0, Callback = function(v) Config.AutoNade.BoostPower = v end})
CRight:AddToggle("NadeShoot", {Text = "Auto Shoot Mid-Air", Default = true, Callback = function(v) Config.AutoNade.AutoShoot = v end})
CRight:AddButton("Execute Nade Now", function() task.spawn(DoAutoNade) end)

-- ===== ESP (HEAVILY EXPANDED) =====
local ELeft = Tabs.ESP:AddLeftGroupbox("ESP Core")
ELeft:AddToggle("ESPMaster", {Text = "ESP Master", Default = true, Callback = function(v) Config.ESP.Enabled = v end})
ELeft:AddToggle("Boxes", {Text = "Boxes", Default = true, Callback = function(v) Config.ESP.Boxes = v end})
ELeft:AddDropdown("BoxType", {Values = {"Full", "Corner"}, Default = 1, Text = "Box Type", Callback = function(v) Config.ESP.BoxType = v end})
ELeft:AddToggle("Names", {Text = "Names", Default = true, Callback = function(v) Config.ESP.Names = v end})
ELeft:AddToggle("Distance", {Text = "Distance", Default = true, Callback = function(v) Config.ESP.Distance = v end})
ELeft:AddToggle("Health", {Text = "Health Text", Default = true, Callback = function(v) Config.ESP.Health = v end})
ELeft:AddToggle("HealthBar", {Text = "Health Bar", Default = true, Callback = function(v) Config.ESP.HealthBar = v end})
ELeft:AddToggle("Tracers", {Text = "Tracers", Default = true, Callback = function(v) Config.ESP.Tracers = v end})
ELeft:AddDropdown("TracerOrigin", {Values = {"Bottom", "Center", "Mouse"}, Default = 1, Text = "Tracer Origin", Callback = function(v) Config.ESP.TracerOrigin = v end})
ELeft:AddToggle("Chams", {Text = "Chams", Default = true, Callback = function(v) Config.ESP.Chams = v end})
ELeft:AddToggle("Skeleton", {Text = "Skeleton", Default = false, Callback = function(v) Config.ESP.Skeleton = v end})
ELeft:AddToggle("Weapon", {Text = "Weapon ESP", Default = true, Callback = function(v) Config.ESP.Weapon = v end})
ELeft:AddToggle("HeadDot", {Text = "Head Dot", Default = true, Callback = function(v) Config.ESP.HeadDot = v end})
ELeft:AddToggle("TeamCheckE", {Text = "Team Check", Default = true, Callback = function(v) Config.ESP.TeamCheck = v end})

local ERight = Tabs.ESP:AddRightGroupbox("ESP Sliders & Colors")
ERight:AddSlider("MaxDist", {Text = "Max Distance", Default = 3500, Min = 500, Max = 6000, Rounding = 0, Callback = function(v) Config.ESP.MaxDistance = v end})
ERight:AddSlider("TextSize", {Text = "Text Size", Default = 13, Min = 10, Max = 20, Rounding = 0, Callback = function(v) Config.ESP.TextSize = v end})
ERight:AddSlider("BoxThick", {Text = "Box Thickness", Default = 1.5, Min = 1, Max = 4, Rounding = 1, Callback = function(v) Config.ESP.BoxThickness = v end})
ERight:AddSlider("TracerThick", {Text = "Tracer Thickness", Default = 1.2, Min = 1, Max = 4, Rounding = 1, Callback = function(v) Config.ESP.TracerThickness = v end})
ERight:AddSlider("ChamsFill", {Text = "Chams Transparency", Default = 0.45, Min = 0.1, Max = 0.9, Rounding = 2, Callback = function(v) Config.ESP.ChamsFill = v end})
ERight:AddSlider("HeadDotSize", {Text = "Head Dot Size", Default = 4, Min = 2, Max = 12, Rounding = 0, Callback = function(v) Config.ESP.HeadDotSize = v end})
ERight:AddLabel("Colors use Accent - change theme for global color")

-- ===== MOVEMENT =====
local MBox = Tabs.Movement:AddLeftGroupbox("Movement")
MBox:AddToggle("Fly", {Text = "Fly", Default = false, Callback = function(v) Config.Movement.Fly = v ToggleFly(v) end})
MBox:AddSlider("FlySpeed", {Text = "Fly Speed", Default = 70, Min = 20, Max = 250, Rounding = 0, Callback = function(v) Config.Movement.FlySpeed = v end})
MBox:AddToggle("Speed", {Text = "Speed Hack", Default = false, Callback = function(v) Config.Movement.Speed = v end})
MBox:AddSlider("WalkSpeed", {Text = "Walk Speed", Default = 32, Min = 16, Max = 180, Rounding = 0, Callback = function(v) Config.Movement.WalkSpeed = v end})
MBox:AddToggle("Jump", {Text = "Jump Power", Default = false, Callback = function(v) Config.Movement.Jump = v end})
MBox:AddSlider("JumpPower", {Text = "Jump Height", Default = 80, Min = 50, Max = 250, Rounding = 0, Callback = function(v) Config.Movement.JumpPower = v end})
MBox:AddToggle("InfJump", {Text = "Infinite Jump", Default = false, Callback = function(v) Config.Movement.InfJump = v end})
MBox:AddToggle("Noclip", {Text = "Noclip", Default = false, Callback = function(v) Config.Movement.Noclip = v end})

-- ===== VISUAL =====
local VBox = Tabs.Visual:AddLeftGroupbox("Visuals")
VBox:AddToggle("Fullbright", {Text = "Fullbright", Default = false, Callback = function(v) Config.Visual.Fullbright = v ApplyFullbright(v) end})
VBox:AddToggle("NoFog", {Text = "No Fog", Default = true, Callback = function(v) Config.Visual.NoFog = v Lighting.FogEnd = v and 1e6 or OriginalLighting.FogEnd end})
VBox:AddToggle("NoShadows", {Text = "No Shadows", Default = false, Callback = function(v) Config.Visual.NoShadows = v Lighting.GlobalShadows = not v end})
VBox:AddSlider("CamFOV", {Text = "Camera FOV", Default = 90, Min = 50, Max = 120, Rounding = 0, Callback = function(v) Config.Visual.FOV = v Camera.FieldOfView = v end})
VBox:AddSlider("Time", {Text = "Clock Time", Default = 14, Min = 0, Max = 24, Rounding = 0, Callback = function(v) Config.Visual.Time = v if Config.Visual.CustomTime then Lighting.ClockTime = v end end})
VBox:AddToggle("CustomTime", {Text = "Custom Time", Default = false, Callback = function(v) Config.Visual.CustomTime = v if v then Lighting.ClockTime = Config.Visual.Time end end})

-- ===== SKIN =====
local SBox = Tabs.Skin:AddLeftGroupbox("Skin Changer")
SBox:AddToggle("SkinEnable", {Text = "Enable Skin Changer", Default = false, Callback = function(v) Config.Skin.Enabled = v if v then ApplySkin(Config.Skin.SelectedSkin) end end})
SBox:AddDropdown("SkinSelect", {Values = SkinList, Default = 1, Text = "Select Skin", Callback = function(v) Config.Skin.SelectedSkin = v if Config.Skin.Enabled then ApplySkin(v) end end})
SBox:AddButton("Apply Skin Now", function() ApplySkin(Config.Skin.SelectedSkin) Library:Notify("Skin: " .. Config.Skin.SelectedSkin, 2) end)

-- ===== MISC =====
local MiscBox = Tabs.Misc:AddLeftGroupbox("Misc")
MiscBox:AddToggle("AntiAFK", {Text = "Anti AFK", Default = true, Callback = function(v) Config.Misc.AntiAFK = v end})
MiscBox:AddToggle("Humanize", {Text = "Humanize (Anti Detect)", Default = true, Callback = function(v) Config.Misc.Humanize = v end})
MiscBox:AddToggle("MatchDetect", {Text = "Match Start Detect", Default = true, Callback = function(v) Config.Match.AutoDetect = v end})
MiscBox:AddToggle("MatchNotify", {Text = "Notify On Match Start", Default = true, Callback = function(v) Config.Match.NotifyOnStart = v end})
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

LocalPlayer.Idled:Connect(function()
    if Config.Misc.AntiAFK then
        VirtualUser:CaptureController()
        VirtualUser:ClickButton2(Vector2.new())
    end
end)

Lighting.FogEnd = 1e6
Library:Notify("Star Rivals Pro Expanded loaded", 5)
print("[Star] Rivals Pro Expanded | Full ESP + Combat + Match + Skin")
