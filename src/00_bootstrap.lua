local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local CollectionService = game:GetService("CollectionService")
local LocalPlayer = Players.LocalPlayer
if not LocalPlayer then
    warn("[RUM Scanner] Chi chay duoc tren Roblox client.")
    return
end
local playerGui = LocalPlayer:WaitForChild("PlayerGui", 15)
if not playerGui then
    warn("[RUM Scanner] Khong the truy cap PlayerGui.")
    return
end

local previousCleanup
pcall(function()
    if type(getgenv) == "function" then
        local env = getgenv()
        previousCleanup = env.RUMScannerOneFileClose
        if type(previousCleanup) == "function" then pcall(previousCleanup) end
        if type(env.RUMScannerV3Close) == "function" then pcall(env.RUMScannerV3Close) end
        if type(env.RUMScannerV2Close) == "function" then pcall(env.RUMScannerV2Close) end
    end
end)
for _, name in ipairs({"RUM_GameScanner_V2", "RUM_GameScanner_V3", "RUM_GameScanner_OneFile"}) do
    local old = playerGui:FindFirstChild(name)
    if old then pcall(function() old:Destroy() end) end
end

