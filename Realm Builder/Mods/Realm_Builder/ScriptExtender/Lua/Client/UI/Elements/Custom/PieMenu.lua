--- @param a vec2
--- @param b vec2
--- @return number
local dot = function (a, b)
    return a[1] * b[1] + a[2] * b[2]
end

--- @param a vec2
--- @param b vec2
--- @return vec2
local sub = function (a, b)
    return {a[1] - b[1], a[2] - b[2]}
end

--- @param a vec2
--- @param b vec2
--- @return vec2
local function  vectorLerp(a, b, t)
    return {a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t}
end

--- @class PieMenuOption
--- @field Text string
--- @field Icon string
--- @field Callback fun(self: PieMenuOption, menu: PieMenu)

--- @class PieMenuOptionWindowUserData
--- @field Pos vec2
--- @field Animated boolean
--- @field Animation RunningAnimation

--- @class PieMenuOptionWindow : ExtuiWindow
--- @field UserData PieMenuOptionWindowUserData

--- @class PieMenu
--- @field options PieMenuOption[]
--- @field windows PieMenuOptionWindow[]
--- @field circleWindow ExtuiWindow
--- @field isPicking boolean
--- @field pickingTimer any
--- @field startPos vec2
--- @field segmentAngle number
--- @field majorRadius number
--- @field uuid string
--- @field AddOption fun(self: PieMenu, option: PieMenuOption)
--- @field AddOptions fun(self: PieMenu, options: PieMenuOption[])
--- @field Start fun(self: PieMenu)
--- @field End fun(self: PieMenu)
--- @field IsPicking fun(self: PieMenu): boolean
--- @field new fun(): PieMenu
local PieMenu = {}

--- @return vec2
local function getMousePos()
    local picker = Ext.ClientUI.GetPickingHelper(1)
    if not picker then
        return {0, 0}
    end
    local pos = picker.WindowCursorPos
    return {pos[1], pos[2]}
end


--- @param self PieMenu
--- @return integer
local function getSelectedIndex(self)
    local mousePos = getMousePos()

    local dx = mousePos[1] - self.startPos[1]
    local dy = mousePos[2] - self.startPos[2]

    if dx * dx + dy * dy < self.majorRadius * self.majorRadius then
        return -1
    end

    local rawAngle = -Ext.Math.Atan2(dy, dx)
    self.lastAngle = rawAngle
    local angle = rawAngle + self.segmentAngle / 2
    if angle < 0 then
        angle = angle + 2 * math.pi
    end
    local numOptions = #self.options
    if numOptions == 0 then
        return -1
    end
    local index = math.floor(angle / self.segmentAngle)
    return index % numOptions + 1
end

--- @param self PieMenu
--- @param index integer
--- @param radius number
--- @return vec2
local function calcWindowPosition(self, index, radius)
    local angle = (index - 1) * self.segmentAngle
    local x = self.startPos[1] + radius * math.cos(angle)
    local y = self.startPos[2] + radius * math.sin(-angle) * math.cos(math.pi / 4)
    return {x, y}
end

--- @param pos vec2
--- @param size vec2
--- @return vec2
local function calcWindowCenteredPosition(pos, size)
    return {pos[1] - size[1] / 2, pos[2] - size[2] / 2}
end

--- @param sign string
--- @return ExtuiWindow
local function propWindow(sign)
    local window = Ext.IMGUI.NewWindow(sign)
    window.NoTitleBar = true
    window.NoResize = true
    window.NoMove = true
    window.NoNavFocus = true
    window.AlwaysAutoResize = true
    window.NoDecoration = true
    window.NoMouseInputs = true
    return window
end

--- @param self PieMenu
--- @param option PieMenuOption
--- @param index integer
local function createOptionFloatingButton(self, option, index)
    local window = propWindow("PieMenuOption_" .. option.Text .. "_" .. self.uuid)
    --window.Disabled = true
    local pos = calcWindowPosition(self, index, 500 * SCALE_FACTOR)
    window:SetPos(self.startPos)
    window:SetStyle("Alpha", 0)
    if option.Icon then
        window:AddImage(option.Icon, IMAGESIZE.FRAME)
    end
    local tt = window:AddText(option.Text)
    tt:SetColor("Text", {1, 1, 1, 1})
    tt.SameLine = option.Icon ~= nil
    window.UserData = {
        Pos = pos,
        Animated = false,
    }
    window:AddSpacing().SameLine = true
    local t = window:AddText(tostring(index))
    t:SetColor("Text", ColorUtils.HexToRGBA("FF787878"))
    t.SameLine = true

    WindowManager.ApplyGuiParams(window)
    table.insert(self.windows, window)
end

local function createFloatingTitle(self)
    local titleWindow = propWindow("PieMenuTitle_" .. self.uuid)
    titleWindow.NoBackground = true
    titleWindow.AlwaysAutoResize = false
    local t = titleWindow:AddText(self.title)
    t:SetColor("Text", {1, 1, 1, 1})
    t.Font = "Small"
    return titleWindow
end

local eml = Ext.Math

local mul = function(a, b)
    return {a[1] * b, a[2] * b}
end

local add = function(a, b)
    return {a[1] + b[1], a[2] + b[2]}
end

--- @param self PieMenu
local function drawRing(self)
    local scale = self.scale or 1
    local minorR = self.minorRadius
    local majorR = self.majorRadius
    local majorD = majorR * 2
    local startPos = self.startPos
    local center = {majorR, majorR}

    local window = propWindow("PieMenuRing_" .. self.uuid)
    window.NoBackground = true
    window.NoCollapse = true
    window.NoFocusOnAppearing = true
    window.NoDecoration = true
    window.AlwaysAutoResize = true

    StyleHelpers.SetAllPaddingToZero(window)

    local padding = mul({4, 4}, SCALE_FACTOR)
    local outter = add(mul(padding, 2), {majorD, majorD})

    local draw = window:AddCustomDraw(outter)
    local drawList = draw:CreateDrawList()
    
    local drawScale = function(v)
        return {v[1] / scale, v[2] / scale}
    end

    local realCenter = add(center, padding)
    local scaledRealCenter = drawScale(realCenter)

    window:SetPos(sub(startPos, realCenter))
    window:SetSize(outter)
    drawList:SetColor(WindowManager.GetGuiColor("Border") or ColorUtils.HexToRGBA("FF262626"))
    drawList:Circle(scaledRealCenter, majorR / scale)
    drawList:Circle(scaledRealCenter, minorR / scale)

    drawList:SetColor(WindowManager.GetGuiColor("WindowBg") or ColorUtils.HexToRGBA("FF323232"))
    drawList:SetThickness((majorR - minorR) / scale)
    drawList:Circle(scaledRealCenter, (majorR) / scale)

    return window
end

--- @param self PieMenu
local function drawRingSegment(self)
    local segmentAngle = self.segmentAngle
    local scale = self.scale or 1
    local minorR = self.minorRadius
    local majorR = self.majorRadius
    local majorD = self.majorRadius * 2
    local pointerAngle = self.lastAngle

    local padding = mul({4, 4}, SCALE_FACTOR)
    local outter = add(mul(padding, 2), {majorD, majorD})

    if self.segmentDraw then
        self.segmentDraw:Destroy()
        self.segmentDraw = nil
    end

    if self.lastSelectedIndex <= 0 then return end
    if not self.circleWindow.AddCustomDraw then return end
    if not pointerAngle then return end

    local draw = self.circleWindow:AddCustomDraw(outter)
    self.segmentDraw = draw
    draw.PositionOffset = {0, -majorD - padding[2] * 2}
    local drawList = draw:CreateDrawList()

    local angleStart = pointerAngle + segmentAngle / 2
    local angleEnd = angleStart - segmentAngle
    local thickness = majorR - minorR

    local function drawscale(v)
        return {v[1] / scale, v[2] / scale}
    end

    local realCenter = drawscale(add({majorR, majorR}, padding))

    drawList:SetThickness(thickness / scale)
    drawList:SetColor(WindowManager.GetGuiColor("ButtonHovered") or ColorUtils.HexToRGBA("FFCB8605"))
    drawList:Arc(realCenter, (minorR + thickness / 2) / scale, -angleStart, -angleEnd)
end

--- @param self PieMenu
--- @param manualInput integer|nil
local function endPicking(self, manualInput)
    self.isPicking = false
    if self.pickingTimer then
        Timer:Cancel(self.pickingTimer)
        self.pickingTimer = nil
    end

    for _, window in ipairs(self.windows) do
        if window.UserData and window.UserData.Animation then
            window.UserData.Animation:Stop()
        end
        window:Destroy()
    end

    self.circleWindow = nil
    self.segmentDraw = nil

    self.windows = {}

    local selectedIndex = manualInput or getSelectedIndex(self)
    if selectedIndex >= 0 and self.options[selectedIndex] then
        local option = self.options[selectedIndex]
        option.Callback(option, self)
    end
end

--- @param self PieMenu
local function startPicking(self)
    self.isPicking = true

    for i, option in ipairs(self.options) do
        createOptionFloatingButton(self, option, i)
    end

    self.circleWindow = drawRing(self)
    table.insert(self.windows, self.circleWindow)
    local titleWindow = createFloatingTitle(self)
    table.insert(self.windows, titleWindow)

    local button = WindowManager.GetGuiColor("Button") or ColorUtils.HexToRGBA("FF6B532F")
    local buttonHovered = WindowManager.GetGuiColor("ButtonHovered") or ColorUtils.HexToRGBA("FFCB8605")

    self.pickingTimer = Timer:EveryFrame(function ()
        if not self.isPicking then return end
        local selectedIndex = getSelectedIndex(self)
        self.lastSelectedIndex = selectedIndex
        drawRingSegment(self)
        self.lastSelectedIndex = nil
        self.lastAngle = nil

        for i, option in ipairs(self.options) do
            local window = self.windows[i]
            if not window.UserData.Animated and window.LastSize and window.LastSize[1] > 0 and window.LastSize[2] > 0 then
                window.UserData.Animated = true
                window.UserData.Animation = AnimateValue(90, self.startPos, calcWindowCenteredPosition(window.UserData.Pos, window.LastSize), 60, AnimationEasing.Linear,
                    function()
                        window:SetPos(calcWindowCenteredPosition(window.UserData.Pos, window.LastSize))
                        window:SetStyle("Alpha", 1)
                    end,
                    function (_, eased)
                        window:SetStyle("Alpha", eased)
                        window:SetPos(vectorLerp(self.startPos, calcWindowCenteredPosition(window.UserData.Pos, window.LastSize), eased))
                    end)
            end
            if i == selectedIndex then
                window:SetColor("WindowBg", buttonHovered)
            else
                window:SetColor("WindowBg", button)
            end
        end
        titleWindow:SetPos({
            self.circleWindow.LastPosition[1] - titleWindow.LastSize[1] / 2 + self.circleWindow.LastSize[1] / 2,
            self.circleWindow.LastPosition[2] - titleWindow.LastSize[2]
        })
    end)
end

--- @return PieMenu
function PieMenu.new(title)
    --- @type PieMenu
    local self = {
        title = title or "Pie Menu",
        options = {},
        windows = {},
        isPicking = false,
        pickingTimer = nil,
        startPos = {0, 0},
        segmentAngle = 0,
        majorRadius = 30 * SCALE_FACTOR,
        minorRadius = 20 * SCALE_FACTOR,
        uuid = RBUtils.Uuid_v4(),
        scale = (Ext.IMGUI.GetViewportSize()[2] / 1610)
    }

    --- @param option PieMenuOption
    function self.AddOption(_, option)
        table.insert(self.options, option)
        self.segmentAngle = 2 * math.pi / #self.options
    end

    --- @param options PieMenuOption[]
    function self.AddOptions(_, options)
        for _, option in pairs(options) do
            table.insert(self.options, option)
        end
        self.segmentAngle = 2 * math.pi / #self.options
    end

    function self.Start(_)
        if self.isPicking then return end
        self.startPos = getMousePos()
        startPicking(self)
    end

    function self.End(_)
        if not self.isPicking then return end
        endPicking(self, self.manualInput)
    end

    --- @return boolean
    function self.IsPicking(_)
        return self.isPicking
    end

    return self
end

return PieMenu