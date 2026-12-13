--[[
    AUTO PLAYER (rhythm lanes)
    yellow circle  -> D
    red diamond    -> F
    blue square    -> J
    purple hexagon -> K

    It finds the D / F / J / K hit markers on screen, watches each lane,
    and presses the key when a note lands on its marker.

    RightShift = toggle on/off
    Tweak SETTINGS below if it hits too early / late.
]]

local SETTINGS = {
    Keys        = { "D", "F", "J", "K" },
    HitWindow   = 0.35,  -- how close (x marker size) a note must be to press. bigger = earlier
    LaneWidth   = 0.6,   -- how far off the lane centre a note can be (x marker size)
    PressTime   = 0.05,  -- seconds a tap is held
    ToggleKey   = Enum.KeyCode.RightShift,
    Debug       = false, -- prints what it finds in the console (F9)
}

if getgenv and getgenv().AutoPlayerLoaded then
    getgenv().AutoPlayerStop()
end

local Players   = game:GetService("Players")
local RunService = game:GetService("RunService")
local UIS       = game:GetService("UserInputService")
local VIM       = game:GetService("VirtualInputManager")

local player    = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

local enabled   = true
local running   = true
local receptors = {}   -- key -> GuiObject
local laneDown  = {}   -- key -> bool
local laneNote  = {}   -- key -> note being held for
local hitNotes  = setmetatable({}, { __mode = "k" }) -- notes already pressed

---------------------------------------------------------------- input
local function keyDown(k)
    VIM:SendKeyEvent(true, Enum.KeyCode[k], false, game)
end
local function keyUp(k)
    VIM:SendKeyEvent(false, Enum.KeyCode[k], false, game)
end

---------------------------------------------------------------- helpers
local function center(g)
    return g.AbsolutePosition + g.AbsoluteSize / 2
end

local function isShown(g)
    if not g.Visible then return false end
    local p = g.Parent
    while p and p ~= playerGui do
        if p:IsA("GuiObject") and not p.Visible then return false end
        if p:IsA("ScreenGui") and not p.Enabled then return false end
        p = p.Parent
    end
    return true
end

local function log(...)
    if SETTINGS.Debug then print("[AutoPlayer]", ...) end
end

---------------------------------------------------------------- find hit markers
local function findReceptors()
    local found = {}
    for _, obj in ipairs(playerGui:GetDescendants()) do
        if (obj:IsA("TextLabel") or obj:IsA("TextButton")) and isShown(obj) then
            local txt = obj.Text:gsub("%s", ""):upper()
            for _, k in ipairs(SETTINGS.Keys) do
                if txt == k then
                    -- use the shape behind the letter if it's about the same size
                    local target = obj
                    local p = obj.Parent
                    if p and p:IsA("GuiObject") then
                        local ps, ls = p.AbsoluteSize, obj.AbsoluteSize
                        if ps.X < ls.X * 3 and ps.Y < ls.Y * 3 and ps.X > 4 then
                            target = p
                        end
                    end
                    found[k] = target
                end
            end
        end
    end
    receptors = found
    local n = 0
    for k, r in pairs(found) do
        n += 1
        log("marker", k, "=", r:GetFullName())
    end
    return n
end

-- lanes run horizontally if the markers are stacked vertically, else vertically
local function laneIsHorizontal()
    local minX, maxX, minY, maxY = math.huge, -math.huge, math.huge, -math.huge
    for _, r in pairs(receptors) do
        local c = center(r)
        minX, maxX = math.min(minX, c.X), math.max(maxX, c.X)
        minY, maxY = math.min(minY, c.Y), math.max(maxY, c.Y)
    end
    return (maxY - minY) > (maxX - minX)
end

local function isPartOfMarker(obj)
    for _, r in pairs(receptors) do
        if obj == r or obj:IsDescendantOf(r) or r:IsDescendantOf(obj) then
            return true
        end
    end
    return false
end

---------------------------------------------------------------- note scan
local candidates = {}

local function rebuildCandidates()
    table.clear(candidates)
    local anyR = next(receptors) and receptors[next(receptors)]
    if not anyR then return end
    local gui = anyR:FindFirstAncestorWhichIsA("ScreenGui") or playerGui
    for _, obj in ipairs(gui:GetDescendants()) do
        if obj:IsA("GuiObject") and not isPartOfMarker(obj) then
            table.insert(candidates, obj)
        end
    end
end

local function noteInWindow(key, horizontal)
    local r = receptors[key]
    if not r or not r.Parent then return nil end
    local rc, rs = center(r), r.AbsoluteSize
    local size = math.max(rs.X, rs.Y)

    for _, n in ipairs(candidates) do
        if n.Parent and n.Visible and n.BackgroundTransparency + (n:IsA("ImageLabel") and n.ImageTransparency or 0) < 2 then
            local ns = n.AbsoluteSize
            -- notes are about the same size as the marker (skips lane lines / backgrounds)
            if ns.X > size * 0.4 and ns.X < size * 2.2 and ns.Y > size * 0.4 and ns.Y < size * 2.2 then
                local nc = center(n)
                local along  = horizontal and math.abs(nc.X - rc.X) or math.abs(nc.Y - rc.Y)
                local across = horizontal and math.abs(nc.Y - rc.Y) or math.abs(nc.X - rc.X)
                if across <= size * SETTINGS.LaneWidth and along <= size * SETTINGS.HitWindow then
                    return n
                end
            end
        end
    end
    return nil
end

---------------------------------------------------------------- main loop
local lastScan = 0
local horizontal = true

local conn = RunService.RenderStepped:Connect(function()
    if not running then return end

    if os.clock() - lastScan > 1 then
        lastScan = os.clock()
        if findReceptors() > 0 then
            horizontal = laneIsHorizontal()
            rebuildCandidates()
        end
    end
    if not enabled then return end

    for _, k in ipairs(SETTINGS.Keys) do
        local note = noteInWindow(k, horizontal)
        if note and not hitNotes[note] and not laneDown[k] then
            hitNotes[note] = true
            laneDown[k] = true
            laneNote[k] = note
            keyDown(k)
            log("hit", k, note:GetFullName())
            task.delay(SETTINGS.PressTime, function()
                keyUp(k)
                laneDown[k] = false
            end)
        end
    end
end)

-- pick up notes that spawn between scans
local addConn
task.spawn(function()
    while running do
        local anyKey = next(receptors)
        local r = anyKey and receptors[anyKey]
        local gui = r and r:FindFirstAncestorWhichIsA("ScreenGui")
        if gui then
            addConn = gui.DescendantAdded:Connect(function(obj)
                if obj:IsA("GuiObject") and not isPartOfMarker(obj) then
                    table.insert(candidates, obj)
                end
            end)
            gui.AncestryChanged:Wait()
            if addConn then addConn:Disconnect() end
        else
            task.wait(1)
        end
    end
end)

---------------------------------------------------------------- toggle + label
local sg = Instance.new("ScreenGui")
sg.Name = "AutoPlayerUI"
sg.ResetOnSpawn = false
pcall(function() sg.Parent = gethui and gethui() or game:GetService("CoreGui") end)
if not sg.Parent then sg.Parent = playerGui end

local lbl = Instance.new("TextLabel")
lbl.Size = UDim2.fromOffset(170, 26)
lbl.Position = UDim2.new(0, 10, 1, -40)
lbl.BackgroundColor3 = Color3.fromRGB(20, 20, 20)
lbl.BackgroundTransparency = 0.25
lbl.TextColor3 = Color3.new(1, 1, 1)
lbl.Font = Enum.Font.GothamBold
lbl.TextSize = 14
lbl.Parent = sg
Instance.new("UICorner", lbl).CornerRadius = UDim.new(0, 6)

local function refresh()
    lbl.Text = "Auto Player: " .. (enabled and "ON" or "OFF") .. "  [RShift]"
    lbl.TextColor3 = enabled and Color3.fromRGB(120, 255, 140) or Color3.fromRGB(255, 110, 110)
end
refresh()

local inputConn = UIS.InputBegan:Connect(function(input, gpe)
    if input.KeyCode == SETTINGS.ToggleKey then
        enabled = not enabled
        refresh()
    end
end)

---------------------------------------------------------------- cleanup
local function stop()
    running = false
    conn:Disconnect()
    inputConn:Disconnect()
    if addConn then addConn:Disconnect() end
    for _, k in ipairs(SETTINGS.Keys) do pcall(keyUp, k) end
    sg:Destroy()
end

if getgenv then
    getgenv().AutoPlayerLoaded = true
    getgenv().AutoPlayerStop = stop
end

print("[AutoPlayer] loaded - RightShift to toggle")
