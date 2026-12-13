--[[
    AUTO PLAYER v2 (rhythm lanes)
    yellow circle  -> D
    red diamond    -> F
    blue square    -> J
    purple hexagon -> K

    Presses the key when a shape reaches its letter.
    Holds the key while a long (hold) note is over the letter.

    RightShift = toggle on/off
]]

local SETTINGS = {
    Keys        = { "D", "F", "J", "K" },
    HitWindow   = 0.5,   -- press when the note is this close (x marker size). bigger = earlier
    LaneWidth   = 0.6,   -- how far off the lane centre a note can be (x marker size)
    PressTime   = 0.06,  -- seconds a tap is held
    UseKeypress = false, -- set true if keys don't register (uses executor keypress instead)
    ToggleKey   = Enum.KeyCode.RightShift,
    Debug       = false, -- prints hits in console (F9)
}

local function showError(msg)
    warn("[AutoPlayer] ERROR: " .. tostring(msg))
    local g = Instance.new("ScreenGui")
    g.ResetOnSpawn = false
    local t = Instance.new("TextLabel")
    t.Size = UDim2.fromOffset(500, 60)
    t.Position = UDim2.new(0, 10, 1, -80)
    t.BackgroundColor3 = Color3.fromRGB(60, 0, 0)
    t.TextColor3 = Color3.new(1, 1, 1)
    t.TextWrapped = true
    t.TextSize = 14
    t.Text = "AutoPlayer error: " .. tostring(msg)
    t.Parent = g
    g.Parent = game:GetService("Players").LocalPlayer:WaitForChild("PlayerGui")
    task.delay(20, function() g:Destroy() end)
end

local okMain, errMain = pcall(function()

if getgenv and getgenv().AutoPlayerStop then
    pcall(getgenv().AutoPlayerStop)
end

local Players    = game:GetService("Players")
local RunService = game:GetService("RunService")
local UIS        = game:GetService("UserInputService")
local VIM
pcall(function() VIM = game:GetService("VirtualInputManager") end)
if not VIM then SETTINGS.UseKeypress = true end

local player    = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

local enabled, running = true, true
local receptors = {}   -- key -> GuiObject
local markerCount = 0
local candidates = {}
local tapping  = {}    -- key -> true while a tap is down
local holding  = {}    -- key -> true while a hold is down
local hitNotes = setmetatable({}, { __mode = "k" })
local lastDist = setmetatable({}, { __mode = "k" })

---------------------------------------------------------------- input
local VK = { D = 0x44, F = 0x46, J = 0x4A, K = 0x4B }

local function keyDown(k)
    if SETTINGS.UseKeypress and keypress then
        keypress(VK[k])
    else
        VIM:SendKeyEvent(true, Enum.KeyCode[k], false, game)
    end
end
local function keyUp(k)
    if SETTINGS.UseKeypress and keyrelease then
        keyrelease(VK[k])
    else
        VIM:SendKeyEvent(false, Enum.KeyCode[k], false, game)
    end
end

---------------------------------------------------------------- helpers
local function center(g)
    return g.AbsolutePosition + g.AbsoluteSize / 2
end

local function log(...)
    if SETTINGS.Debug then print("[AutoPlayer]", ...) end
end

local function isMarkerPart(obj)
    for _, r in pairs(receptors) do
        if obj == r or obj:IsDescendantOf(r) or r:IsDescendantOf(obj) then
            return true
        end
    end
    return false
end

local function looksDrawn(o)
    -- something you can actually see (not an invisible container frame)
    if o:IsA("ImageLabel") or o:IsA("ImageButton") then
        if o.ImageTransparency < 1 and o.Image ~= "" then return true end
    end
    return o.BackgroundTransparency < 1
end

---------------------------------------------------------------- scanning
local function scan()
    local found, n = {}, 0
    for _, obj in ipairs(playerGui:GetDescendants()) do
        if (obj:IsA("TextLabel") or obj:IsA("TextButton")) and obj.Visible then
            local txt = obj.Text:gsub("%s", ""):upper()
            if table.find(SETTINGS.Keys, txt) and not found[txt] then
                local target = obj
                local p = obj.Parent
                if p and p:IsA("GuiObject") then
                    local ps, ls = p.AbsoluteSize, obj.AbsoluteSize
                    if ps.X > 4 and ps.X < ls.X * 3 and ps.Y < ls.Y * 3 then
                        target = p
                    end
                end
                found[txt] = target
                n += 1
            end
        end
    end
    receptors, markerCount = found, n

    table.clear(candidates)
    if n > 0 then
        for _, obj in ipairs(playerGui:GetDescendants()) do
            if obj:IsA("GuiObject") and not isMarkerPart(obj) then
                table.insert(candidates, obj)
            end
        end
    end
end

local addConn = playerGui.DescendantAdded:Connect(function(obj)
    if markerCount > 0 and obj:IsA("GuiObject") and not isMarkerPart(obj) then
        table.insert(candidates, obj)
    end
end)

local function lanesVertical()
    local minX, maxX, minY, maxY = math.huge, -math.huge, math.huge, -math.huge
    for _, r in pairs(receptors) do
        local c = center(r)
        minX, maxX = math.min(minX, c.X), math.max(maxX, c.X)
        minY, maxY = math.min(minY, c.Y), math.max(maxY, c.Y)
    end
    -- markers side by side -> notes fall up/down
    return (maxX - minX) >= (maxY - minY)
end

---------------------------------------------------------------- per lane check
-- returns: tapNote (or nil), holdActive (bool)
local function checkLane(key, vertical)
    local r = receptors[key]
    if not r or not r.Parent then return nil, false end
    local rc, rs = center(r), r.AbsoluteSize
    local size = math.max(rs.X, rs.Y)
    local tap, hold = nil, false

    for _, n in ipairs(candidates) do
        if n.Parent and n.Visible and looksDrawn(n) then
            local ns = n.AbsoluteSize
            local nc = center(n)
            local across = vertical and math.abs(nc.X - rc.X) or math.abs(nc.Y - rc.Y)
            if across <= size * SETTINGS.LaneWidth then
                local width  = vertical and ns.X or ns.Y
                local length = vertical and ns.Y or ns.X
                local d      = vertical and (nc.Y - rc.Y) or (nc.X - rc.X)

                if width > size * 0.4 and width < size * 2.2 and length < size * 2.2 then
                    -- normal note head
                    local prev = lastDist[n]
                    lastDist[n] = d
                    if math.abs(d) > size * 3 then
                        hitNotes[n] = nil -- reused/pooled note, allow hitting again
                    elseif not hitNotes[n] then
                        local inWindow = math.abs(d) <= size * SETTINGS.HitWindow
                        local crossed  = prev ~= nil and (prev > 0) ~= (d > 0) and math.abs(prev) < size * 3
                        if inWindow or crossed then
                            tap = n
                        end
                    end
                elseif width > size * 0.2 and width < size * 1.2 and length >= size * 1.5 then
                    -- long hold bar: hold while it covers the marker
                    local half = length / 2
                    local pos  = vertical and rc.Y or rc.X
                    local mid  = vertical and nc.Y or nc.X
                    if pos >= mid - half and pos <= mid + half then
                        hold = true
                    end
                end
            end
        end
    end
    return tap, hold
end

---------------------------------------------------------------- main loop
local lastScan = 0
local vertical = true

local conn = RunService.RenderStepped:Connect(function()
    if not running then return end

    if os.clock() - lastScan > 1 then
        lastScan = os.clock()
        scan()
        if markerCount > 0 then vertical = lanesVertical() end
    end
    if not enabled or markerCount == 0 then return end

    for _, k in ipairs(SETTINGS.Keys) do
        local tap, hold = checkLane(k, vertical)

        if tap then
            hitNotes[tap] = true
            if not holding[k] and not tapping[k] then
                tapping[k] = true
                keyDown(k)
                log("tap", k)
                task.delay(SETTINGS.PressTime, function()
                    tapping[k] = false
                    if not holding[k] then keyUp(k) end
                end)
            end
        end

        if hold and not holding[k] then
            holding[k] = true
            if not tapping[k] then keyDown(k) end
            log("hold start", k)
        elseif not hold and holding[k] then
            holding[k] = false
            if not tapping[k] then keyUp(k) end
            log("hold end", k)
        end
    end
end)

---------------------------------------------------------------- status label
local sg = Instance.new("ScreenGui")
sg.Name = "AutoPlayerUI"
sg.ResetOnSpawn = false
pcall(function() sg.Parent = gethui and gethui() or game:GetService("CoreGui") end)
if not sg.Parent then sg.Parent = playerGui end

local lbl = Instance.new("TextLabel")
lbl.Size = UDim2.fromOffset(230, 26)
lbl.Position = UDim2.new(0, 10, 1, -40)
lbl.BackgroundColor3 = Color3.fromRGB(20, 20, 20)
lbl.BackgroundTransparency = 0.25
lbl.Font = Enum.Font.GothamBold
lbl.TextSize = 14
lbl.Parent = sg
Instance.new("UICorner", lbl).CornerRadius = UDim.new(0, 6)

task.spawn(function()
    while running do
        lbl.Text = ("Auto Player: %s | Letters: %d/4"):format(enabled and "ON" or "OFF", markerCount)
        lbl.TextColor3 = enabled and Color3.fromRGB(120, 255, 140) or Color3.fromRGB(255, 110, 110)
        task.wait(0.25)
    end
end)

local inputConn = UIS.InputBegan:Connect(function(input)
    if input.KeyCode == SETTINGS.ToggleKey then
        enabled = not enabled
        if not enabled then
            for _, k in ipairs(SETTINGS.Keys) do
                holding[k] = false
                pcall(keyUp, k)
            end
        end
    end
end)

---------------------------------------------------------------- cleanup
local function stop()
    running = false
    conn:Disconnect()
    inputConn:Disconnect()
    addConn:Disconnect()
    for _, k in ipairs(SETTINGS.Keys) do pcall(keyUp, k) end
    sg:Destroy()
end

if getgenv then
    getgenv().AutoPlayerStop = stop
end

print("[AutoPlayer v2] loaded - RightShift to toggle")

end)

if not okMain then showError(errMain) end
