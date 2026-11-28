-- ====================================================================
-- GATE MA BAO MAT + KEO DI CHUYEN + THU NHO
-- ====================================================================
local ACCESS_CODE = "039940"

local function makeDraggable(frame, handle)
    handle = handle or frame
    local isDragging, dragInputObj, startMousePos, startFramePos

    local function update(input)
        local delta = input.Position - startMousePos
        frame.Position = UDim2.new(
            startFramePos.X.Scale, startFramePos.X.Offset + delta.X,
            startFramePos.Y.Scale, startFramePos.Y.Offset + delta.Y
        )
    end

    on(handle.InputBegan, function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
            isDragging = true
            startMousePos = input.Position
            startFramePos = frame.Position
            input.Changed:Connect(function()
                if input.UserInputState == Enum.UserInputState.End then isDragging = false end
            end)
        end
    end)

    on(handle.InputChanged, function(input)
        if input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch then
            dragInputObj = input
        end
    end)

    on(UserInputService.InputChanged, function(input)
        if input == dragInputObj and isDragging then update(input) end
    end)
end

local function createGate(screenGui, onUnlock)
    local gate = Instance.new("Frame")
    gate.Name = "SecurityGate"
    gate.Size = UDim2.fromOffset(260, 140)
    gate.Position = UDim2.new(0.5, -130, 0.5, -70)
    gate.BackgroundColor3 = Color3.fromRGB(28, 28, 34)
    gate.BorderSizePixel = 0
    gate.ZIndex = 1000
    gate.Parent = screenGui
    Instance.new("UICorner", gate).CornerRadius = UDim.new(0, 10)
    makeDraggable(gate)

    local title = Instance.new("TextLabel")
    title.Size = UDim2.new(1, -20, 0, 24)
    title.Position = UDim2.fromOffset(10, 10)
    title.BackgroundTransparency = 1
    title.Text = "NHẬP MÃ ĐỂ MỞ"
    title.TextColor3 = Color3.fromRGB(230, 230, 235)
    title.Font = Enum.Font.GothamBold
    title.TextSize = 14
    title.TextXAlignment = Enum.TextXAlignment.Left
    title.Parent = gate

    local box = Instance.new("TextBox")
    box.Size = UDim2.new(1, -20, 0, 32)
    box.Position = UDim2.fromOffset(10, 46)
    box.PlaceholderText = "Mã bảo mật"
    box.Text = ""
    box.ClearTextOnFocus = false
    box.BackgroundColor3 = Color3.fromRGB(44, 44, 52)
    box.TextColor3 = Color3.fromRGB(240, 240, 245)
    box.Font = Enum.Font.Gotham
    box.TextSize = 14
    box.Parent = gate
    Instance.new("UICorner", box).CornerRadius = UDim.new(0, 6)

    local errLabel = Instance.new("TextLabel")
    errLabel.Size = UDim2.new(1, -20, 0, 16)
    errLabel.Position = UDim2.fromOffset(10, 118)
    errLabel.BackgroundTransparency = 1
    errLabel.Text = ""
    errLabel.TextColor3 = Color3.fromRGB(255, 110, 110)
    errLabel.Font = Enum.Font.Gotham
    errLabel.TextSize = 11
    errLabel.TextXAlignment = Enum.TextXAlignment.Left
    errLabel.Parent = gate

    local confirmBtn = Instance.new("TextButton")
    confirmBtn.Size = UDim2.new(1, -20, 0, 28)
    confirmBtn.Position = UDim2.fromOffset(10, 84)
    confirmBtn.Text = "MỞ KHÓA"
    confirmBtn.BackgroundColor3 = Color3.fromRGB(46, 125, 86)
    confirmBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
    confirmBtn.Font = Enum.Font.GothamBold
    confirmBtn.TextSize = 13
    confirmBtn.Parent = gate
    Instance.new("UICorner", confirmBtn).CornerRadius = UDim.new(0, 6)

    local function tryUnlock()
        if box.Text == ACCESS_CODE then
            gate:Destroy()
            if onUnlock then onUnlock() end
        else
            errLabel.Text = "Sai mã, thử lại."
            box.Text = ""
        end
    end

    on(confirmBtn.MouseButton1Click, tryUnlock)
    on(box.FocusLost, function(enterPressed)
        if enterPressed then tryUnlock() end
    end)

    return gate
end

local function makeMinimizable(frame, parentGui)
    local minBtn = Instance.new("TextButton")
    minBtn.Name = "MinimizeBtn"
    minBtn.Size = UDim2.fromOffset(30, 30)
    minBtn.Position = UDim2.new(1, -82, 0, 16)
    minBtn.Text = "—"
    minBtn.Font = Enum.Font.GothamBold
    minBtn.TextSize = 16
    minBtn.BackgroundColor3 = PALETTE.subpanel
    minBtn.TextColor3 = PALETTE.text
    minBtn.BorderSizePixel = 0
    minBtn.ZIndex = (frame.ZIndex or 1) + 5
    minBtn.Parent = header
    Instance.new("UICorner", minBtn).CornerRadius = UDim.new(0, 6)

    local restoreIcon = Instance.new("TextButton")
    restoreIcon.Name = "RestoreIcon"
    restoreIcon.Size = UDim2.fromOffset(44, 44)
    restoreIcon.Position = UDim2.fromOffset(8, 8)
    restoreIcon.Text = "RUM"
    restoreIcon.Font = Enum.Font.GothamBold
    restoreIcon.TextSize = 12
    restoreIcon.BackgroundColor3 = Color3.fromRGB(46, 125, 86)
    restoreIcon.TextColor3 = Color3.fromRGB(255, 255, 255)
    restoreIcon.Visible = false
    restoreIcon.Parent = parentGui
    Instance.new("UICorner", restoreIcon).CornerRadius = UDim.new(1, 0)
    makeDraggable(restoreIcon)

    on(minBtn.MouseButton1Click, function()
        if closed then return end
        frame.Visible = false
        restoreIcon.Visible = true
    end)
    on(restoreIcon.MouseButton1Click, function()
        if closed then return end
        frame.Visible = true
        restoreIcon.Visible = false
        fitWindow()
    end)

    return minBtn, restoreIcon
end

-- Kich hoat Gate + Keo di chuyen + Thu nho
main.Visible = false
createGate(screen, function()
    main.Visible = true
    fitWindow()
end)
makeDraggable(main, header)
makeMinimizable(main, screen)

