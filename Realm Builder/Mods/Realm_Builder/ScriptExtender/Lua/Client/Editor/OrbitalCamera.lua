local eml = Ext.Math

local pi  = math.pi
local tau = pi * 2
local eps = EPSILON
local hpi = pi / 2

local x_axis = {1, 0, 0}
local y_axis = {0, 1, 0}
local z_axis = {0, 0, 1}

local identity = {0, 0, 0, 1}

local lerp = eml.Lerp
local slerp = eml.QuatSlerp
local axisAngle = function(axis, angle)
    return eml.QuatRotateAxisAngle({0, 0, 0, 1}, axis, angle)
end

local quatDot = eml.QuatDot
local quatNormalize = eml.QuatNormalize

--- @param a vec3
--- @param b vec3
--- @param t number
--- @return vec3
local lerpVec3 = function(a, b, t)
    return {
        eml.Lerp(a[1], b[1], t),
        eml.Lerp(a[2], b[2], t),
        eml.Lerp(a[3], b[3], t)
    }
end

local damp = function(sharpness, dt)
    return 1 - math.exp(-sharpness * dt)
end

local function calcNDC(x, y)
    local screenWH = Ext.IMGUI.GetViewportSize()
    return (2.0 * x) / screenWH[1] - 1.0,
           1.0 - (2.0 * y) / screenWH[2]
end

local function getNDC()
    local picker = Ext.ClientUI.GetPickingHelper(1)
    if not picker then return 0,0 end

    local mX, mY = picker.WindowCursorPos[1], picker.WindowCursorPos[2]

    return calcNDC(mX, mY)
end

local function yawPitch(q)
    local f = eml.QuatRotate(q, z_axis)
    return math.atan(f[1], f[3]), -math.asin(eml.Clamp(f[2], -1, 1)) -- theta, phi
end

local function withTilt(q, tiltDeg)
    if tiltDeg == 0 then return q end
    return eml.QuatMul(q, axisAngle(z_axis, math.rad(tiltDeg)))
end

local deepCopy = RBUtils.DeepCopy

--- @class OrbitalCamera
--- @field camera CameraProxy
--- @field target Vec3
--- @field tTarget Vec3
--- @field tilt number
--- @field tTilt number
--- @field sharpness number
--- @field smoothTimer integer
--- @field lastTime integer
--- @field distance number
--- @field rotateSpeedX number
--- @field rotateSpeedY number
--- @field zoomSpeed number
--- @field moveSpeed number
--- @field minDistance number
--- @field maxDistance number
--- @field enableCollide boolean
--- @field collideCullingRadius number -- target radius for collision culling, default 0.5
--- @field collideRaidus number -- radius used for collision detection, default 1
--- @field IgnoreEntity string -- Guid of entity to ignore for collision
--- @field subs RBSubscription[]
--- @field OnReset fun(self:OrbitalCamera)
--- @field OnTransformChanged fun(self:OrbitalCamera, transform:Transform)
local OrbitalCamera = {}

function OrbitalCamera.new(cam)
    local o = setmetatable({}, {__index = OrbitalCamera})

    o.camera = cam or CameraProxy.new()
    
    o.target, o.distance = {0,0,0}, 10
    o.rot, o.tilt = deepCopy(identity), 0

    o.tTarget, o.tDistance = deepCopy(o.target), o.distance
    o.tRot, o.tTilt = deepCopy(o.rot), 0

    o.sharpness = 14

    o.rotateSpeedX = 2
    o.rotateSpeedY = 1.5
    o.zoomSpeed = 0.9
    o.moveSpeed = 10.0

    o.minDistance = 1.0
    o.maxDistance = 100.0

    o.enableCollide = false
    o.collideCullingRadius = 0.5
    o.collideRaidus = 1

    o.IgnoreEntity = nil -- Guid of entity to ignore for collision, usually the player character

    return o
end

local allInclude = 0
local PhysicsGroupFlags = Ext.Enums.PhysicsGroupFlags
local PhysicsType = Ext.Enums.PhysicsType

for _, flag in pairs(PhysicsGroupFlags) do
    allInclude = allInclude | flag
end

local allPhyType = PhysicsType.Dynamic | PhysicsType.Static

--- @param transform Transform
function OrbitalCamera:SetCameraTransform(transform)
    if self.enableCollide then
        local sub = eml.Sub
        local mul = eml.Mul
        local add = eml.Add
        local length = eml.Length
        local targetPos = self.target
        local rayOrigin = targetPos
        local dirVec = sub(transform.Translate, targetPos)
        --- @diagnostic disable-next-line
        local rayDir = eml.Normalize(dirVec)
        local rayLength = self.distance or eml.Length(dirVec)
        local cullingRadius = self.collideCullingRadius or 0.5
        local colliderRadius = self.collideRadius or 1

        local startPoint = add(rayOrigin, mul(rayDir, cullingRadius)) -- Start a bit away from the target to prevent immediate collision
        local endPoint = transform.Translate

        local excludeFlag = 0
        if EntityHelpers.IsCharacter(self.IgnoreEntity) then
            excludeFlag = PhysicsGroupFlags.Group08 -- softbody
        end

        local hits = Ext.Level.RaycastAll(
            --- @diagnostic disable-next-line
            startPoint,
            endPoint,
            --- @diagnostic disable-next-line
            allPhyType,
            allInclude, -- includeFlags
            --- @diagnostic disable-next-line
            excludeFlag,
            -1  -- context
        )
        for i, pos in pairs(hits.Positions or {}) do
            local entity = hits.Shapes[i].PhysicsObject.Entity
            if entity and entity.Uuid and entity.Uuid.EntityUuid == self.IgnoreEntity then
                goto continue
            end

            local dis = length(sub(hits.Positions[i], targetPos))
            if dis < rayLength then
                --- @diagnostic disable-next-line
                transform.Translate = add(pos, mul(rayDir, -colliderRadius)) -- Pull back a bit to prevent clipping
                break
            end

            ::continue::
        end
    end

    self.camera:SetTransform(transform)

    self:OnTransformChanged(transform)
end

local function calculateCameraTransform(target, distance, rot)
    local dir = eml.QuatRotate(rot, {0, 0, -distance})
    local pos = eml.Add(target, dir)

    return {
        Translate = pos,
        RotationQuat = rot,
        Scale = {1, 1, 1}
    }
end

function OrbitalCamera:Kick()
    if self.smoothTimer then return end
    self.lastTime = Ext.Utils.MonotonicTime()

    self.smoothTimer = Timer:EveryFrame(function()
        local now = Ext.Utils.MonotonicTime()
        local dt = math.min((now - self.lastTime) / 1000, 0.1)
        self.lastTime = now

        if self:Step(dt) then
            Timer:Cancel(self.smoothTimer)
            self.smoothTimer = nil
        end
    end)

end

function OrbitalCamera:Step(dt)
    local a = damp(self.sharpness, dt)

    self.rot      = slerp(self.rot, self.tRot, a)
    self.tilt     = lerp(self.tilt, self.tTilt, a)
    self.distance = lerp(self.distance, self.tDistance, a)
    self.target   = lerpVec3(self.target, self.tTarget, a)

    local settled =
        1 - math.abs(quatDot(self.rot, self.tRot)) < EPSILON and
        math.abs(self.tTilt - self.tilt) < EPSILON and
        math.abs(self.tDistance - self.distance) < EPSILON and
        eml.Length(eml.Sub(self.tTarget, self.target)) < EPSILON

    if settled then
        self.rot, self.tilt = self.tRot, self.tTilt
        self.distance = self.tDistance
        self.target = deepCopy(self.tTarget)
    end

    self:SetCameraTransform(calculateCameraTransform(self.target, self.distance, withTilt(self.rot, self.tilt)))
    return settled

end

function OrbitalCamera:Rotate(deltaX, deltaY)
    local yaw   = axisAngle(y_axis, deltaX * self.rotateSpeedX)   -- world up, pre-multiply
    local pitch = axisAngle(x_axis, -deltaY * self.rotateSpeedY)  -- local right, post-multiply
    local q = quatNormalize(eml.QuatMul(eml.QuatMul(yaw, self.tRot), pitch))

    self.tRot = q
    self:Kick()
end

function OrbitalCamera:SetRotation(rot)
    self.tRot = rot
    self:Kick()
end

function OrbitalCamera:Move(deltaX, deltaY)
    local rot   = withTilt(self.tRot, self.tTilt)
    local right = eml.QuatRotate(rot, {1, 0, 0})
    local up    = eml.QuatRotate(rot, {0, 1, 0})
    for i = 1, 3 do
        right[i] = right[i] * deltaX * self.moveSpeed
        up[i]    = up[i]    * deltaY * self.moveSpeed
    end
    self.tTarget = eml.Add(self.tTarget, eml.Add(right, up))
    self:Kick()
end

function OrbitalCamera:Zoom(deltaZoom)
    local ratio = deltaZoom >= 0 and self.zoomSpeed or 1 / self.zoomSpeed
    self.tDistance = eml.Clamp(self.tDistance * ratio, self.minDistance, self.maxDistance)
    self:Kick()
end

function OrbitalCamera:SetTilt(deg)
    self.tTilt = -eml.Clamp(deg, -180, 180)
    self:Kick()
end

function OrbitalCamera:SetTarget(target)
    self.tTarget = deepCopy(target)
    self:Kick()
end

function OrbitalCamera:SetCamera(camera)
    self.camera = camera
end

function OrbitalCamera:Subscribe()
    local mouseLastPos = nil
    local currentAction = nil
    
    local timer = nil

    local function launchInputTimer(actionType)
        if timer then return end
        currentAction = actionType

        timer = Timer:EveryFrame(function()
            if not mouseLastPos then
                Timer:Cancel(timer)
                timer = nil
                currentAction = nil
                return
            end

            local mouseX, mouseY = getNDC()
            local deltaX = mouseX - mouseLastPos[1]
            local deltaY = mouseY - mouseLastPos[2]

            if currentAction == "rotate" then
                self:Rotate(deltaX, deltaY)
            elseif currentAction == "move" then
                self:Move(deltaX, deltaY)
            end

            mouseLastPos = {mouseX, mouseY}
        end, true)
    end

    local subs = {

        InputEvents.SubscribeMouseInput({}, function (e)
            if e.Button ~= 3 then return end
            if InputEvents.GetGlobalInputStatesRef().Shift then return end

            if e.Pressed then
                mouseLastPos = {PickingUtils.GetNDC()}
                launchInputTimer("rotate")
            elseif currentAction == "rotate" then
                mouseLastPos = nil
            end
        end),

        InputEvents.SubscribeMouseWheel({}, function(e)
            if e.CanPreventAction then
                e:PreventAction()
            end
            self:Zoom(e.ScrollY)
        end),

        InputEvents.SubscribeKeyInput({}, function(e)
            local factor = e.Key == "PAGEUP" and 1 or (e.Key == "PAGEDOWN" and -1 or 0)
            if factor == 0 then return end
            self:Zoom(factor)
        end),

        InputEvents.SubscribeMouseInput({}, function (e)
            if e.Button ~= 3 then return end

            if e.Pressed and InputEvents.GetGlobalInputStatesRef().Shift then
                mouseLastPos = {PickingUtils.GetNDC()}
                launchInputTimer("move")
            elseif currentAction == "move" then
                mouseLastPos = nil
            end
        end),

        InputEvents.SubscribeKeyInput({}, function (e)
            if e.Key ~= "KP_PERIOD" then return end

            if e.Pressed then
                self:Reset()
            end
        end)
    }

    self.subs = subs
end

function OrbitalCamera:Reset()
    self.tDistance = 5
    self:Kick()
    if self.OnReset then self:OnReset() end
end

function OrbitalCamera:IsActive()
    return next(self.subs or {}) ~= nil
end

function OrbitalCamera:EnableControls()
    self.subs = self.subs or {}

    for _, sub in pairs(self.subs) do
        sub:Unsubscribe()
    end
    self.subs = {}

    self:Subscribe()
end

function OrbitalCamera:DisableControls()
    self.subs = self.subs or {}

    for _, sub in pairs(self.subs) do
        sub:Unsubscribe()
    end
    self.subs = {}
end

function OrbitalCamera:OnTransformChanged(transform)
    -- Override this method to handle transform changes
end

--- @class OrbitalCameraState
--- @field target Vec3
--- @field distance number
--- @field theta number
--- @field phi number
--- @field tilt number

--- @class OrbitalCameraUI
--- @field controller OrbitalCamera
--- @field Run fun(self: OrbitalCameraUI)
--- @field Stop fun(self: OrbitalCameraUI)
--- @field IsRunning fun(self: OrbitalCameraUI): boolean
--- @field RenderConfigTable fun(self: OrbitalCameraUI, parent: ExtuiTreeParent):AlignedTable
--- @field Serialize fun(self: OrbitalCameraUI): OrbitalCameraState?
--- @field Unserialize fun(self: OrbitalCameraUI, data: OrbitalCameraState)
OrbitalCameraUI = {}

function OrbitalCameraUI.new(camProxy)
    local o = setmetatable({}, {__index = OrbitalCameraUI})

    local cam = camProxy or CameraProxy.new()
    local orbCam = OrbitalCamera.new(cam)

    o.controller = orbCam

    return o
end

--- @param target Vec3
function OrbitalCameraUI:SetTarget(target)
    self.controller:SetTarget(target)
end

function OrbitalCamera:InitFromTransform(t)
    self.camera:SetTransform(deepCopy(t))
    local rot = deepCopy(t.RotationQuat)

    -- place the pivot in front of the camera so there's no jump on enter
    local d = eml.Clamp(self.distance, self.minDistance, self.maxDistance)
    local pivot = eml.Add(t.Translate, eml.QuatRotate(rot, {0, 0, d}))

    self.rot, self.tRot = rot, deepCopy(rot)
    self.tilt, self.tTilt = 0, 0
    self.distance, self.tDistance = d, d
    self.target, self.tTarget = pivot, deepCopy(pivot)
end

function OrbitalCameraUI:Run()
    local ct = self.controller
    ct:InitFromTransform(RBGetCamera().Transform.Transform)
    ct:EnableControls()

    self:RenderViewGizmo()
end

function OrbitalCameraUI:IsRunning()
    return self.controller:IsActive()
end

function OrbitalCameraUI:Stop()
    if self.controller then
        self.controller:DisableControls()
    end
    self:DestroyGizmo()
end

--- @param parent ExtuiTreeParent
function OrbitalCameraUI:RenderConfigTable(parent)
    local aT = ImguiElements.AddAlignedTable(parent)

    aT:AddCheckbox("Enable Collision", self.controller.enableCollide or false).OnChange = function (s)
        self.controller.enableCollide = s.Checked
    end

    local titlSlider = aT:AddSliderWithStep("Camera Tilt", 0, -180, 180, 15, false)
    titlSlider.OnChange = function (s)
        self.controller:SetTilt(s.Value[1])
    end

    self.tiltSliders = self.tiltSliders or {}
    table.insert(self.tiltSliders, titlSlider)
    self.controller.OnReset = function ()
        if self.tiltSliders then
            for _, slider in pairs(self.tiltSliders) do
                slider.Value = {0, 0, 0, 0}
            end
        end
    end

    local fields = {
        {name = "Damping Sharpness", var = "sharpness", type = "number", minValue = 1, maxValue = 20, step = 0.1},
        {name = "Rotate Speed X", var = "rotateSpeedX", type = "number", minValue = 0.1, maxValue = 10, step = 0.1},
        {name = "Rotate Speed Y", var = "rotateSpeedY", type = "number", minValue = 0.1, maxValue = 10, step = 0.1},
        {name = "Zoom Ratio", var = "zoomSpeed", type = "number", minValue = 0.1, maxValue = 1, step = 0.01},
        {name = "Move Speed", var = "moveSpeed", type = "number", minValue = 0.1, maxValue = 20, step = 0.1},
        {name = "Min Distance", var = "minDistance", type = "number", minValue = 0.1, maxValue = 50, step = 0.1},
        {name = "Max Distance", var = "maxDistance", type = "number", minValue = 1, maxValue = 200, step = 1},
        {name = "Collision Culling Radius", var = "collideCullingRadius", type = "number", minValue = 0.1, maxValue = 5, step = 0.1},
        {name = "Collision Pullback Radius", var = "collideRadius", type = "number", minValue = 0.1, maxValue = 5, step = 0.1},
    }

    for _, field in pairs(fields) do
        aT:AddSliderWithStep(field.name, self.controller[field.var], field.minValue, field.maxValue, field.step, false).OnChange = function (s)
            local setValue = s.Value[1]
            if setValue < field.minValue then setValue = field.minValue end
            if setValue > field.maxValue then setValue = field.maxValue end
            self.controller[field.var] = setValue
        end
    end

    return aT
end

local function shiftColor(col, dl, ds, da)
    return ColorUtils.AdjustColor(col, dl, ds, da)
end

--- @class ViewGizmoSphereButton
--- @field pos vec2
--- @field v vec3
--- @field radius number
--- @field l string
--- @field onClick fun()
--- @field onHoverEnter fun()
--- @field onHoverLeave fun()

local hardcode_axis_quat = {
    ["X"]  = axisAngle(y_axis, -hpi),
    ["-X"] = axisAngle(y_axis, hpi),
    ["Y"]  = axisAngle(x_axis, hpi),
    ["-Y"] = axisAngle(x_axis, -hpi),
    ["Z"]  = axisAngle(y_axis, -pi),
    ["-Z"] = deepCopy(identity),
}

-- Glyphs in a [-1,1] box, y up. Each entry is a polyline (list of points).
local glyphs = {
    X = {
        {{-1,  1}, { 1, -1}},
        {{-1, -1}, { 1,  1}},
    },
    Y = {
        {{-1,  1}, { 0,  0}, { 1,  1}},
        {{ 0,  0}, { 0, -1}},
    },
    Z = {
        {{-1,  1}, { 1,  1}, {-1, -1}, { 1, -1}},
    },
}
local minusGlyph = {{{-1, 0}, {1, 0}}}

--- Draws an axis letter (optionally with a leading minus) inside a circle.
--- @param draw ExtuiDrawList
--- @param center number[]
--- @param radius number
--- @param label "X"|"Y"|"Z"|"-X"|"-Y"|"-Z"
--- @param color number[]
--- @param toScreen fun(v:number[]):number[]
--- @param thickness number
local function drawXYZInCircle(draw, center, radius, label, color, toScreen, thickness)
    local isNeg = label:sub(1, 1) == "-"
    local letter = glyphs[isNeg and label:sub(2) or label]
    if not letter then return end

    local unit = radius * 0.5

    local function drawGlyph(strokes, sx, sy, ox, oy)
        for _, poly in ipairs(strokes) do
            local pts = {}
            for i, p in ipairs(poly) do
                pts[i] = toScreen({
                    center[1] + (p[1] * sx + ox) * unit,
                    center[2] - (p[2] * sy + oy) * unit,
                })
            end
            draw:Polyline(pts)
        end
    end

    draw:SetColor(color)
    draw:SetThickness(thickness)

    if isNeg then
        drawGlyph(minusGlyph, 0.4, 0.8, -0.78, 0)
        drawGlyph(letter, 0.65, 1, 0.3, 0)
    else
        drawGlyph(letter, 0.65, 1, 0, 0)
    end
end

local emptyFn = function () end
function OrbitalCameraUI:RenderViewGizmo()
    if self.DestroyGizmo then
        self.DestroyGizmo()
    end
    local size = 200 * SCALE_FACTOR

    local win = Ext.IMGUI.NewWindow("Camera Gizmo")
    win.NoDecoration = true
    win.NoMouseInputs = true
    win:SetColor("WindowBg", {0.3, 0.3, 0.3, 1})

    local tooltip = Ext.IMGUI.NewWindow("Camera Gizmo Tooltip")
    tooltip.AlwaysAutoResize = true
    tooltip.NoDecoration = true
    tooltip.NoMouseInputs = true
    tooltip:SetColor("WindowBg", {0.1, 0.1, 0.1, 0.8})
    tooltip.Visible = false

    local function replaceTooltipText(text, mousePos)
        if text and text ~= "" then
            if tooltip.Children and #tooltip.Children > 0 then
                tooltip.Children[1]:Destroy()
            end
            local label = tooltip:AddText(text)
            label:SetColor("Text", {1, 1, 1, 1})
        end
        mousePos = mousePos or {PickingUtils.GetCursorPos()}
        tooltip:SetPos({
            win.LastPosition[1] + size / 2 - tooltip.LastSize[1] / 2,
            win.LastPosition[2] + size
        })
    end
    
    StyleHelpers.SetAllPaddingToZero(win)
    local screenWH = Ext.IMGUI.GetViewportSize()
    
    win:SetStyle("WindowRounding", size / 2, size / 2)

    local winPosOffset = {0, 0}

    win:SetSize({size, size})    

    local resetWindowPos = function ()
        screenWH = Ext.IMGUI.GetViewportSize()
        win:SetPos({screenWH[1] - size - 20 + winPosOffset[1], screenWH[2] - size - 20 + winPosOffset[2]})
    end

    resetWindowPos()

    local axes = {
        {name = "X", color = {1, 0.3, 0.3, 0.8}, dir = {1, 0, 0}},
        {name = "Y", color = {0.3, 1, 0.3, 0.8}, dir = {0, 1, 0}},
        {name = "Z", color = {0.3, 0.3, 1, 0.8}, dir = {0, 0, 1}},
    }
    local sphereRadiusRate = 0.2
    --- @type ViewGizmoSphereButton[]
    local sphereBtns = {}
    local hoverState = {}

    local defaultTextColor = {0.1, 0.1, 0.1, 1}
    local negTextColor = {0, 0, 0, 0}
    local highlightTextColor = {1, 1, 1, 1}

    --- @param camTransform Transform
    local function render(camTransform)
        local drawScale = screenWH[2] / 1610
        local function scale(v)
            return {v[1] / drawScale, v[2] / drawScale}
        end

        if win.Children and #win.Children > 0 then
            win.Children[1]:Destroy()
        end
        sphereBtns = {}

        local customDraw = win:AddCustomDraw({size, size})
        local draw = customDraw:CreateDrawList()

        local radius = size / 2
        local aRadius = radius * (1 - sphereRadiusRate * 2) -- line radius for axis lines
        local sphereRadius = sphereRadiusRate * radius -- radius for the clickable spheres
        local lineThickness = radius * 0.06 / drawScale

        local center = {size/2, size/2}

        local rot = eml.QuatInverse(camTransform.RotationQuat)

        --- @type {v: number[], c: number[], l: "X"|"Y"|"Z"|"-X"|"-Y"|"-Z"}[]
        local items = {}
        for _, axis in pairs(axes) do
           table.insert(items, {
                v = eml.QuatRotate(rot, axis.dir),
                c = axis.color,
                l = axis.name,
            })
            table.insert(items, {
                --- @diagnostic disable-next-line
                v = eml.QuatRotate(rot, eml.Mul(axis.dir, -1)),
                c = shiftColor(axis.color, -0.1, -0.1, 0),
                l = "-" .. axis.name,
            })
        end

        table.sort(items, function(a, b)
            return a.v[3] > b.v[3]
        end)

        
        for _, item in pairs(items) do
            local v = item.v
            local c = item.c
            local l = item.l

            local function forward(a, b)
                return {a[1] + b * v[1], a[2] - b * v[2]}
            end

            local axisEnd = forward({center[1], center[2]}, aRadius)

            local isNeg = l:sub(1, 1) == "-"
            local sphereCenter = forward(axisEnd, sphereRadius)
            local textColor = hoverState[l] and highlightTextColor or (isNeg and negTextColor or defaultTextColor)

            if isNeg then
            
            else
                draw:SetColor(c)
                draw:SetThickness(lineThickness)
                draw:Line(scale(center), scale(axisEnd))
            end

            if l then
                draw:SetColor((isNeg and shiftColor(c, -0.1, -0.1, -0.5) or c))
                draw:Circle(scale(sphereCenter), sphereRadius / drawScale, nil, true)
                if isNeg then
                    draw:SetColor(c)
                    draw:SetThickness(lineThickness)
                    draw:Circle(scale(sphereCenter), sphereRadius / drawScale, nil, false)
                end
                if hoverState[l] or not isNeg then
                    drawXYZInCircle(draw, sphereCenter, sphereRadius, l, textColor, scale, lineThickness)
                end

                sphereBtns[l] = {
                    pos = sphereCenter,
                    v = v,
                    radius = sphereRadius,
                    l = l,
                    onClick = function ()
                        self.controller:SetRotation(hardcode_axis_quat[l])
                    end,
                    desc = "Rotate camera to face " .. l .. " axis",
                }
            end
        end
    end

    --- @return ViewGizmoSphereButton? bestBtn
    --- @return boolean inBox
    local function hitTest()
        local lp = win.LastPosition
        if not lp then return nil, false end

        local mouseX, mouseY = PickingUtils.GetCursorPos()
        local relX, relY = mouseX - lp[1], mouseY - lp[2]
        local center = {size/2, size/2}
        local relR = {relX - center[1], relY - center[2]}

        if relR[1] * relR[1] + relR[2] * relR[2] > (size / 2) * (size / 2) then
            return nil, false
        end

        local bestZ = math.huge
        local bestBtn = nil
        for _, btn in pairs(sphereBtns) do
            local dx, dy = relX - btn.pos[1], relY - btn.pos[2]
            if dx * dx + dy * dy <= btn.radius * btn.radius and btn.v[3] < bestZ then
                bestZ = btn.v[3]
                bestBtn = btn
            end
        end

        return bestBtn, true
    end

    local lastMouse = nil
    local mouseSub = InputEvents.SubscribeMouseInput({}, function (e)
        if not e.Pressed then
            if lastMouse then
                lastMouse = nil
            end
            return
        end

        local bestBtn, inBox = hitTest()

        if bestBtn and bestBtn.onClick then
            bestBtn.onClick()
            return
        end
        
        if not inBox then return end

        if e.Button == 1 then
            lastMouse = {PickingUtils.GetCursorPos()}
        elseif e.Button == 3 then
            self:DestroyGizmo()
        end
    end)

    local hoverTimer = Timer:EveryFrame(function()
        if not IsInPhotoMode() then self:DestroyGizmo() return end
        if lastMouse then
            local mouseX, mouseY = PickingUtils.GetCursorPos()
            local deltaX, deltaY = mouseX - lastMouse[1], mouseY - lastMouse[2]
            lastMouse = {mouseX, mouseY}

            winPosOffset = {winPosOffset[1] + deltaX, winPosOffset[2] + deltaY}
            resetWindowPos()
        end

        local bestBtn, inBox = hitTest()

        if inBox then
            win:SetBgAlpha(0.8)
        else
            win:SetBgAlpha(0.3)
        end

        local hoverChanged = false
        for l, hovered in pairs(hoverState) do
            if hovered and (not bestBtn or bestBtn.l ~= l) then
                local btn = sphereBtns[l]
                if btn and btn.onHoverLeave then
                    btn.onHoverLeave()
                end
                hoverState[l] = false
                hoverChanged = true
            end
        end

        if bestBtn and not hoverState[bestBtn.l] then
            if bestBtn.onHoverEnter then
                bestBtn.onHoverEnter()
            end
            hoverState[bestBtn.l] = true
            hoverChanged = true
            replaceTooltipText(bestBtn.desc)
            tooltip.Visible = true
        elseif inBox and not bestBtn then
            replaceTooltipText(" Drag to move the gizmo\n Right click to close\n Create again by camera tool window\n (Check keybinds)")
            tooltip.Visible = true
        elseif inBox then
            replaceTooltipText()
            tooltip.Visible = true
        elseif not inBox then
            tooltip.Visible = false
        end

        if hoverChanged then
            render(self.controller.camera:GetTransform())
        end
    end)

    self.controller.OnTransformChanged = function (self, transform)
        render(transform)
    end

    self.DestroyGizmo = function ()
        win:Destroy()
        tooltip:Destroy()
        self.controller.OnTransformChanged = emptyFn
        mouseSub:Unsubscribe()
        Timer:Cancel(hoverTimer)
        self.DestroyGizmo = emptyFn
    end

    render(self.controller.camera:GetTransform())
end

function OrbitalCameraUI:Serialize()
    local ct = self.controller
    if not ct:IsActive() then return end
    return {
        target = deepCopy(ct.target),
        distance = ct.distance,
        rot = deepCopy(ct.rot),
        tilt = ct.tilt
    }
end

function OrbitalCameraUI:Unserialize(data)
    local ct = self.controller
    ct.tTarget = deepCopy(data.target)
    ct.tDistance = data.distance
    ct.rot = data.rot
    ct.tTilt = data.tilt
    ct:Kick()
end

return OrbitalCameraUI