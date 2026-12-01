--- @param a vec2
--- @param b vec2
--- @return number
local dot = function (a, b)
    return a[1] * b[1] + a[2] * b[2]
end

--- @param a vec2
--- @param b vec2
--- @return vec2
local add = function (a, b)
    return {a[1] + b[1], a[2] + b[2]}
end

--- @param v vec2
--- @return number
local length = function (v)
    return math.sqrt(dot(v, v))
end
--- @param v vec2
--- @return vec2
local normalize = function (v)
    local len = length(v)
    if len == 0 then
        return {0, 0}
    end
    return {v[1] / len, v[2] / len}
end

local nearZero = function (a)
    return math.abs(a) < EPSILON
end

--- @param a vec2
--- @param b vec2
--- @return number
local function signedAngleBetween(a, b)
    local cross = a[1] * b[2] - a[2] * b[1]
    local dotProd = dot(a, b)
    return Ext.Math.Atan2(cross, dotProd)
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
--- @field optionWindows PieMenuOptionWindow[]
--- @field circleWindow ExtuiWindow
--- @field isPicking boolean
--- @field pickingTimer any
--- @field startPos vec2
--- @field segmentAngle number
--- @field innerRadius number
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
--- @return number
local function getAngle(self, mousePos)
    mousePos = mousePos or getMousePos()
    local diff = {mousePos[1] - self.startPos[1], mousePos[2] - self.startPos[2]}
    return signedAngleBetween({1, 0}, normalize(diff))
end

--- @param self PieMenu
--- @return integer
local function getSelectedIndex(self)
    local mousePos = getMousePos()

    if math.abs(mousePos[1] - self.startPos[1]) <= self.innerRadius and math.abs(mousePos[2] - self.startPos[2]) <= self.innerRadius then
        return -1
    end

    local rawAngle = -getAngle(self, mousePos)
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

--- @param center vec2
--- @param radius number 
--- @param angle number
--- @return vec2
local function calcRadiusPosition(center, radius, angle)
    return {
        center[1] + radius * math.cos(angle),
        center[2] + radius * math.sin(-angle)
    }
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
    table.insert(self.optionWindows, window)
end

--- @param self PieMenu
local function drawRing(self)
    local window = propWindow("PieMenuRing_" .. self.uuid)
    window.NoBackground = true
    window.NoCollapse = true
    window.NoFocusOnAppearing = true
    window.NoDecoration = true
    local draw = window:AddCustomDraw()
    local drawList = draw:CreateDrawList()
    local minorR = self.innerRadius * 0.8
    local majorR = self.innerRadius
    local startPos = self.startPos
    draw.Size = {majorR * 2, majorR * 2}

    window:SetPos({startPos[1] - majorR, startPos[2] - majorR})
    --window:SetSize({majorR * 2, majorR * 2})
    drawList:Circle({majorR * 2, majorR * 2}, minorR * 2, 0)
    drawList:Circle({majorR * 2, majorR * 2}, majorR * 2, 0)

    window.NoMouseInputs = true

    return window
end

--- @param self PieMenu
local function drawRingSegment(self)
    local segmentAngle = self.segmentAngle
    local minorR = self.innerRadius * 0.8
    local majorR = self.innerRadius

    if self.segmentDraw then
        self.segmentDraw:Destroy()
        self.segmentDraw = nil
    end

    if self.lastSelectedIndex <= 0 then return end

    local draw = self.circleWindow:AddCustomDraw()
    self.segmentDraw = draw
    draw.PositionOffset = {0, -majorR * 2}
    local drawList = draw:CreateDrawList()

    local segments = math.ceil(8 * SCALE_FACTOR)
    local angleStart = (self.lastAngle or -getAngle(self)) + segmentAngle / 2
    local angleEnd = angleStart - segmentAngle
    local angleStep = (angleEnd - angleStart) / segments

    local center = {majorR * 2, majorR * 2}
    
    local angle = angleStart

    local points = {
        calcRadiusPosition(center, minorR * 2, angle),
        calcRadiusPosition(center, majorR * 2, angle)
    }
    local indices = {}

    for _ = 1, segments do
        angle = angle + angleStep

        table.insert(points, calcRadiusPosition(center, minorR * 2, angle))
        table.insert(points, calcRadiusPosition(center, majorR * 2, angle))

        for _, index in ipairs({0, 1, 3, 2}) do
            table.insert(indices, #points - index)
        end
    end

    drawList:SetColor(WindowManager.GetGuiColor("ButtonHovered") or ColorUtils.HexToRGBA("FFCB8605"))
    for i=1,#indices,4 do
       drawList:Quad(points[indices[i]], points[indices[i + 1]], points[indices[i + 2]], points[indices[i + 3]], true)
    end
end

--- @param self PieMenu
--- @param manualInput integer|nil
local function endPicking(self, manualInput)
    self.isPicking = false
    if self.pickingTimer then
        Timer:Cancel(self.pickingTimer)
        self.pickingTimer = nil
    end

    local selectedIndex = manualInput or getSelectedIndex(self)
    if selectedIndex >= 0 and self.options[selectedIndex] then
        local option = self.options[selectedIndex]
        option.Callback(option, self)
    end

    for _, window in ipairs(self.optionWindows) do
        if window.UserData.Animation then
            window.UserData.Animation:Stop()
        end
        window:Destroy()
    end

    if self.circleWindow then
        self.circleWindow:Destroy()
        self.circleWindow = nil
        self.segmentDraw = nil
    end

    self.optionWindows = {}
end

--- @param self PieMenu
local function startPicking(self)
    self.isPicking = true

    for i, option in ipairs(self.options) do
        createOptionFloatingButton(self, option, i)
    end

    self.circleWindow = drawRing(self)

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
            local window = self.optionWindows[i]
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

        
    end)
end

--- @return PieMenu
function PieMenu.new(title)
    local self = {
        title = title or "Pie Menu",
        options = {},
        optionWindows = {},
        isPicking = false,
        pickingTimer = nil,
        startPos = {0, 0},
        segmentAngle = 0,
        innerRadius = 100 * SCALE_FACTOR,
        uuid = RBUtils.Uuid_v4(),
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