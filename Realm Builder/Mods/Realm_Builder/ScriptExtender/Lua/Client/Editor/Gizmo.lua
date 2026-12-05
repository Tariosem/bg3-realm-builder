--- @alias TransformGizmo.PrimitiveName "XQuad" | "YQuad" | "ZQuad" | "CenterCircle" | "BoundingCircle"

--- @alias AxesSet table<TransformAxis, boolean>

--- @class TransformGizmo.DragState
--- @field TimerID integer -- emitter timer for drag events
--- @field Axes table<TransformAxis, boolean>
--- @field Mode TransformEditorMode
--- @field StartHit Hit
--- @field CameraForward Vec3
--- @field RotationAxis Vec3
--- @field SlowRaw number
--- @field SlowAccum number
--- @field RotLastAngle number
--- @field RotAccum number
--- @field StartTransform Transform

--- @class TransformGizmo.HoverState
--- @field Axes table<TransformAxis, boolean>
--- @field Mode TransformEditorMode

--- @class TransformGizmo
--- @field Editor TransformEditor
--- @field Mode TransformEditorMode
--- @field Drag TransformGizmo.DragState
--- @field Hover TransformGizmo.HoverState
--- @field InputStates GlobalInputStates
--- @field Transform Transform
--- @field Step number -- multiplier for delta steps
--- @field ModeToGizmo table<TransformEditorMode, GUIDSTRING> -- guids of saved gizmos for each mode
--- @field Primitives table<TransformGizmo.PrimitiveName, Draw3D.Primitive> -- cached primitives for drawing gizmo
--- @field Picker GizmoPicker
--- @field Visualizer GizmoVisualizer
--- @field Subscriptions table<string, RBSubscription>
--- @field Timers table<string, TimerID>
--- @field new fun(): TransformGizmo
--- @field OnDragStart fun(self: TransformGizmo)
--- @field OnDragTranslate fun(self: TransformGizmo, delta: Vec3)
--- @field OnDragRotate fun(self: TransformGizmo, delta: QuatInfo)
--- @field OnDragScale fun(self: TransformGizmo, delta: Vec3)
--- @field OnDragEnd fun(self: TransformGizmo)
--- @field OnAction fun(self: TransformGizmo, action: string)
TransformGizmo = _Class("Gizmo")

local modeEnum = Enums.TransformEditorMode
local AxisIndexMap = AxisIndexMap

local all_axes = { X = true, Y = true, Z = true }
local axis_names = { "X", "Y", "Z" }

local countMap = RBTableUtils.CountMap
local deepCopy = RBUtils.DeepCopy

local function normalizeAxesSet(mode, axesSet)
    axesSet = axesSet or all_axes
    if mode == "Rotate" and RBTableUtils.CountMap(axesSet) == 2 then
        return { [next(axesSet)] = true }
    end
    return axesSet
end

--- @type table<TransformEditorMode, table<TransformGizmo.PrimitiveName, boolean>>
local modeToPrimitives = {
    Translate = {
        XQuad = true,
        YQuad = true,
        ZQuad = true,
        CenterCircle = true,
    },
    Rotate = {
        BoundingCircle = true
    },
    Scale = {
        XQuad = true,
        YQuad = true,
        ZQuad = true,
        BoundingCircle = true
    },
    Transform = {
        XQuad = true,
        YQuad = true,
        ZQuad = true,
        BoundingCircle = true
    }
}

--- instead of returning a quat for rotation delta,
--- this make orientation of quat more intuitive to work with (At least for me orz)
--- just rotate the first three components as an axis
--- @alias QuatInfo Vec4 -- { AxisX, AxisY, AxisZ, AngleInRadians }

function TransformGizmo:__init()
    self.Transform = {
        Translate = {0, 0, 0},
        RotationQuat = {0, 0, 0, 1},
        Scale = {1, 1, 1}
    }
    self.Mode = "Translate"
    self.Guid = nil
    self.ModeToGizmo = {}
    
    self.Picker = GizmoPicker.new(self)
    self.Visualizer = GizmoVisualizer.new()
    self.Operator = TransformOperator.new(self)

    self.Subscriptions = {}
    self.Timers = {}
    

    self.Step = 1.0

    self.InputStates = {}

    local inputStateRef = InputEvents.GetGlobalInputStatesRef()
    self.InputStates = inputStateRef

    self:BuildPrimitives()

    Ext.Events.Shutdown:Subscribe(function()
        self:Disable()
        self:DeleteItem()
    end)
end

--- @return TransformEditorMode
function TransformGizmo:GetActiveMode()
    if self.Drag then return self.Drag.Mode end
    if self.Mode ~= "Transform" then return self.Mode end
    return self.LastHoverMode or "Translate"
end

function TransformGizmo:BuildPrimitives()
    self.Primitives = {}

    local picker_constants = self.Picker.PICKER_CONSTANTS

    local quad = picker_constants.TRANSLATE_QUAD

    local min = quad.Min
    local max = quad.Max - 0.1

    local quadVertices = {
        X = {
            {0, min, min},
            {0, max, min},
            {0, max, max},
            {0, min, max}
        },
        Y = {
            {min, 0, min},
            {max, 0, min},
            {max, 0, max},
            {min, 0, max}
        },
        Z = {
            {min, min, 0},
            {max, min, 0},
            {max, max, 0},
            {min, max, 0}
        }
    }

    --- @type Draw3D.Primitive[]
    local primitives = {
    }

    for axisName, vertices in pairs(quadVertices) do
        --- @type Draw3D.Primitive
        local prim = {
            Type = "Quad",
            Vertices = vertices,
            Color = self.Visualizer:GetDefaultColor(axisName),
            Thickness = 1.0,
            Visible = false,
            Transform = self.Transform,
            Filled = true,
            Name = axisName .. "Quad",
            Outline = true,
            OutlineColor = self.Visualizer:GetHoveredColor(axisName),
            OutlineThickness = 5
        }

        self.Primitives[axisName .. "Quad"] = prim
    end

    primitives[#primitives+1] = {
        Type = "Sphere",
        Vertices = { {0, 0, 0} },
        Radius = picker_constants.CENTER_SPHERE.Radius,
        Color = {0.7, 0.7, 0.7, 0.7},
        Transform = self.Transform,
        Thickness = 3,
    }

    self.Primitives["CenterCircle"] = primitives[#primitives]

    primitives[#primitives+1] = {
        Type = "Sphere",
        Vertices = { {0, 0, 0} },
        Radius = picker_constants.BOUNDING_SPHERE.Radius,
        Color = {0.7, 0.7, 0.7, 0.7},
        Transform = self.Transform,
        Thickness = 5,
    }

    self.Primitives["BoundingCircle"] = primitives[#primitives]
end

--- emit a zero-delta drag event
function TransformGizmo:EmptyDrag()
    local d = self.Drag
    if not d then return end
    d.SlowRaw, d.SlowAccum = nil, nil
    if d.Mode == "Rotate" then
        self:ApplyDelta(Vec4.new { 0, 0, 0, 0 })
    elseif d.Mode == "Translate" then
        self:ApplyDelta(Vec3.new { 0, 0, 0 })
    else
        self:ApplyDelta(Vec3.new { 1, 1, 1 })
    end
end

--- Start a drag, or restart the current one with a different mode/axes.
--- @param ray Ray|nil
--- @param mode TransformEditorMode
--- @param axes AxesSet|nil  nil = all three
function TransformGizmo:BeginDrag(ray, mode, axes)
    ray = ray or ScreenToWorldRay()
    if not ray then
        Warning("Gizmo:BeginDrag: Failed to get mouse ray")
        return
    end

    local restarting = self.Drag ~= nil
    if restarting then
        -- since Transform is refered elsewhere, dont replace it
        self.Transform.Translate = deepCopy(self.Drag.StartTransform.Translate)
        self.Transform.RotationQuat = deepCopy(self.Drag.StartTransform.RotationQuat)
        self.Transform.Scale = deepCopy(self.Drag.StartTransform.Scale)
        self:StopWithoutCallbacks()
        self:Hide()
    end

    local d = {
        Mode = mode,
        Axes = normalizeAxesSet(mode, axes or (self.Drag and self.Drag.Axes)),
        CameraForward = CameraHelpers.GetCameraForward(),
        RotAccum = 0,
        StartTransform = deepCopy(self.Transform)
    }
    self.Drag = d
    self.Hover = nil

    if mode == "Rotate" then
        d.RotationAxis = self:PickRotationAxis(d)
    end
    d.StartHit = self:GetHit(ray)

    if not restarting then self:OnDragStart() end
    self:SetupDragging()
    self:DragVisualize()
end

--- @param cancelled boolean
function TransformGizmo:EndDrag(cancelled)
    if not self.Drag then return end
    self:StopWithoutCallbacks()          -- mostly timer / visuals
    if cancelled then self:EmptyDrag() end
    self:OnDragEnd(cancelled)            -- callbacks can still read self.Drag
    self.Drag = nil
    self:SyncVisibility()
end

-- backward compatibilities
function TransformGizmo:StopDragging() self:EndDrag(false) end
function TransformGizmo:CancelDragging() self:EndDrag(true) end
function TransformGizmo:StartDragging(mouseRay, hit)
    if self.Drag then return end
    mouseRay = mouseRay or ScreenToWorldRay()
    if not mouseRay then
        Warning("Gizmo:StartDragging: Failed to get mouse ray")
        return
    end
    hit = hit or self.Picker:Hit(mouseRay)
    self:BeginDrag(mouseRay, (hit and hit.HitMode) or self:GetActiveMode(), hit and hit.Axis)
end
function TransformGizmo:RestartDragging(mouseRay, axes)
    local d = self.Drag
    if not d then return end
    self:BeginDrag(mouseRay, d.Mode, axes or d.Axes)
end

--- Stops timers and visuals.
function TransformGizmo:StopWithoutCallbacks()
    local d = self.Drag
    if d and d.TimerID then
        Timer:Cancel(d.TimerID)
        d.TimerID = nil
    end
    self.Visualizer.ScaleMultiplier = { 1.0, 1.0, 1.0 }
    if self.circleWindow then
        self.circleWindow.Open = false
    end
    RB_GLOBALS.Draw3D:MarkDirty()
end

function TransformGizmo:SetScale(scale)
    self.Visualizer.GizmoScale = scale
end

function TransformGizmo:GetTransform()
    return self.Transform.Translate, self.Transform.RotationQuat, self.Transform.Scale
end

function TransformGizmo:SetupListeners()
    self:StopListeners()

    self:SetupActionSubscriptions()
    self:SetupIdleTimers()
end

function TransformGizmo:SetupActionSubscriptions()
    self.Subscriptions["LockAxis"] = InputEvents.SubscribeKeyInput({}, function(e)
        local d = self.Drag
        if not d then return end
        if self.Operator.IsInputting then return end
        if e.Event ~= "KeyDown" or not e.Pressed or e.Repeat then return end

        local mouseRay = ScreenToWorldRay()
        if not mouseRay then
            Warning("Gizmo:LockAxis: Failed to get mouse ray")
            return
        end

        if not GLOBAL_COORDINATE[e.Key] then return end
        d.Axes = d.Axes or {}

        local axisToLock = tostring(e.Key):sub(1, 1):upper()

        local curCnt = countMap(d.Axes)
        if self:GetActiveMode() == "Rotate" then
            if d.Axes and d.Axes[axisToLock] and curCnt == 1 then return end
            self:RestartDragging(mouseRay, { [axisToLock] = true })
            return
        end

        local axes = { X = true, Y = true, Z = true }
        if d.Axes and d.Axes[axisToLock] and curCnt == 1 then
            -- do nothing
        elseif e.Modifiers == "LShift" or e.Modifiers == "RShift" then
            axes[axisToLock] = nil
        else
            axes = { [axisToLock] = true }
        end

        local newCnt = countMap(axes)
        local changed = curCnt ~= newCnt
        for a, _ in pairs(axes) do
            if changed then break end
            if not self.Drag.Axes[a] then
                changed = true
            end
        end

        if not changed then return end
        self:RestartDragging(mouseRay, axes)
    end)

    --[[
    self.Subscriptions["MMBLockAxis"] = SubscribeMouseInput({}, function(e)
        if not self.Drag then return end
        if not e.Pressed or tonumber(e.Button) ~= 2 then return end

        local mouseRay = ScreenToWorldRay()
        if not mouseRay then
            Warning("Gizmo:MMBLockAxis: Failed to get mouse ray")
            return
        end

        local axisToLock = self.Picker:ClosestPlane(mouseRay)

        if self.Drag.Axes and self.Drag.Axes[axisToLock] and CountMap(self.Drag.Axes) == 1 then return end
        local axes = { [axisToLock] = true }

        self:RestartDragging(mouseRay, axes)
    end)
    ]]

    self.Subscriptions["DragStart"] = InputEvents.SubscribeMouseInput({}, function(e)
        if e.Button == 1 and e.Pressed and self.Picker and not self.Drag then
            local mouseRay = ScreenToWorldRay()
            if not mouseRay then
                Warning("Gizmo:DragStart: Failed to get mouse ray")
                return
            end
            local hit = self.Picker:Hit(mouseRay)
            if not hit or not hit.Axis then return end
            self:BeginDrag(mouseRay, hit.HitMode or self:GetActiveMode(), hit.Axis)
        end
    end)

    local keyEnums = Enums.SimplifiedInputCode

    local cancelKeys = {
        [keyEnums.ESCAPE] = true,
        [keyEnums.RMB] = true,
    }

    self.Subscriptions["DragCancel"] = InputEvents.SubscribeKeyAndMouse(function(e)
        if not self.Drag then return end
        if e.Pressed and cancelKeys[e.Key] then
            self:EndDrag(true)
        end
    end)


    --- @as table<SimplifiedInputCode, boolean>
    local confirmKeys = {
        [keyEnums.RETURN] = true,
    }

    self.Subscriptions["DragEnd"] = InputEvents.SubscribeKeyAndMouse(function (e)
        if not self.Drag then return end
        if (not e.Pressed and e.Key == "LMB") or (e.Pressed and confirmKeys[e.Key]) then
            self:EndDrag(false)
        end
    end)
end

function TransformGizmo:SetupIdleTimers()
    local lastRay = nil
    self.Timers["DetectHover"] = Timer:EveryFrame(function(timerID)
        if self.Drag then return end
        local mouseRay = ScreenToWorldRay()
        if not mouseRay then return end
        if lastRay and mouseRay == lastRay then return end
        lastRay = mouseRay

        local hit = self.Picker:Hit(mouseRay)
        if hit and hit.Axis then
            local mode = hit.HitMode or self:GetActiveMode()
            self.Hover = { Axes = hit.Axis, Mode = mode }
            self.LastHoverMode = mode
        else
            self.Hover = nil
        end

        self:Visualize()
    end)

    self.Timers["Stick"] = Timer:EveryFrame(function(timerID)
        if self.Drag then return end

        local pos, rot = self:GetPivot()
        self.Transform.Translate = pos
        self.Transform.RotationQuat = rot
        local scale = self.Visualizer:UpdateScale(pos)
        self.Transform.Scale = { scale, scale, scale }
        local allGuids = {}
        for _, guid in pairs(self.ModeToGizmo) do
            table.insert(allGuids, guid)
        end

        self.Picker:MarkTransformDirty()
        RB_GLOBALS.Draw3D:MarkDirty()

        local transforms = {}
        for _, guid in ipairs(allGuids) do
            transforms[guid] = {
                Translate = pos,
                RotationQuat = rot,
            }
        end
        NetChannel.SetTransform:SendToServer({
            Guid = allGuids,
            Transforms = transforms
        })
    end)
end

--- @return Vec3, Quat
function TransformGizmo:GetPivot()
    return Vec3.new({ 0, 0, 0 }), Quat.new({ 0, 0, 0, 1 })
end

function TransformGizmo:DeleteItem()
    local guidlist = {}
    for _, guid in pairs(self.ModeToGizmo) do
        table.insert(guidlist, guid)
    end
    self:StopListeners()
    NetChannel.Delete:SendToServer({ Guid = guidlist })
    self.ModeToGizmo = {}
end

function TransformGizmo:CreateItem()
    if not self.PrimitivesSubmitted then
        local draw = RB_GLOBALS.Draw3D
        for primName, prim in pairs(self.Primitives) do
            draw:AddPrimitive(prim)
        end
        self.PrimitivesSubmitted = true
    end

    for _, mode in ipairs({ "Translate", "Rotate", "Scale" }) do
        self:CreateModeItem(mode)
    end
end

function TransformGizmo:CreateModeItem(mode)
    if not EntityHelpers.EntityExists(self.ModeToGizmo[mode]) then
        NetChannel.Delete:SendToServer({ Guid = self.ModeToGizmo[mode] })
        self.ModeToGizmo[mode] = nil
    elseif self.ModeToGizmo[mode] then
        return
    end

    NetChannel.ManageGizmo:RequestToServer({
        GizmoType = mode,
        Position = self.Transform.Translate or { 0, 0, 0 }
    }, function(response)
        if not response or not response.Guid then
            Warning("Gizmo:CreateModeItem: Failed to create gizmo of mode '" .. tostring(mode) .. "'")
            return
        end
        self.ModeToGizmo[mode] = response.Guid

        RBUtils.WaitUntil(function()
            return VisualHelpers.GetEntityVisual(self.ModeToGizmo[mode]) ~= nil
        end, function()
            self:SyncVisibility()
        end)
    end)
end

function TransformGizmo:CycleMode()
    local modes = { "Translate", "Rotate", "Scale", "Transform" }
    local currentIndex = 1
    for i, mode in ipairs(modes) do
        if mode == self.Mode then
            currentIndex = i
            break
        end
    end
    local nextIndex = currentIndex % #modes + 1
    self:SetMode(modes[nextIndex])
end

local function visibleModes(mode)
    if mode == "Transform" then
        return { "Translate", "Rotate", "Scale" }
    else
        return { mode }
    end
end

function TransformGizmo:SyncVisibility()
    local show, hide = {}, {}
    local mode = self.Drag and self:GetActiveMode() or self.Mode
    local shown = {}
    for _, m in ipairs(visibleModes(mode)) do shown[m] = true end

    for m, guid in pairs(self.ModeToGizmo) do
        table.insert(shown[m] and show or hide, guid)
    end
    if #show > 0 then NetChannel.SetAttributes:SendToServer({ Guid = show, Attributes = { Visible = true } }) end
    if #hide > 0 then NetChannel.SetAttributes:SendToServer({ Guid = hide, Attributes = { Visible = false } }) end
end

function TransformGizmo:SetMode(mode)
    if not Enums.TransformEditorMode[mode] then
        Warning("Gizmo:SetMode: Invalid mode '" .. tostring(mode) .. "'")
        return
    end
    if mode and mode ~= self.Mode then
        local ifRestart = self.Drag
        if self.Drag then
            self:EmptyDrag()
        end

        self.Mode = mode
        self:CreateItem()
        self:SyncVisibility()
        if ifRestart then
            self:RestartDragging()
        end
    end
end

--#region math

--- @param d TransformGizmo.DragState
--- @return Vec3
function TransformGizmo:PickRotationAxis(d)
    if countMap(d.Axes) >= 3 then
        return d.CameraForward
    end
    return self.Picker:GetAxes()[next(d.Axes)]
end

--- @param ray Ray
--- @return Hit
function TransformGizmo:GetHit(ray)
    local function fallback(msg)
        Warning("Gizmo:GetHit: No hit detected, falling back to gizmo origin. " .. (msg or ""))
        return Hit.new(self.Transform.Translate, nil, 0, nil)
    end

    local d = self.Drag
    if not d then return fallback("Drag state not found") end

    local cnt = countMap(d.Axes)
    if cnt == 0 then
        return fallback("No Axis")
    end

    local hit
    if d.Mode == "Rotate" then
        hit = self.Picker:HitPlaneByNormal(ray, d.RotationAxis)
        if not hit then
            hit = Hit.new(self.Picker:ProjectPointOnPlanePerpToAxis(ray.Origin, next(d.Axes) or "X"), nil, 0, nil)
        end
    elseif cnt == 1 then
        -- https://underdisc.net/blog/6_gizmos/index.html
        local p = self.Picker:ClosestPointOnAxis(ray, next(d.Axes) or "X")
        hit = Hit.new(p, nil, (p - ray.Origin):Length(), nil)
    elseif cnt == 2 then
        hit = self.Picker:HitPlaneByAxes(ray, d.Axes)
    else
        if d.StartHit then
            hit = ray:IntersectPlane(d.StartHit.Position, d.CameraForward, true)
        else
            hit = self.Picker:HitPlaneByNormal(ray, d.CameraForward)
        end
    end

    if not hit or not hit.Position then return fallback("Failed to get hit position") end
    return hit
end

--- @param startDir Vec3
--- @param dir Vec3
--- @param axis Vec3
--- @return number radians
local function signedAngleBetween(startDir, dir, axis)
    local angle = Ext.Math.Angle(startDir, dir)

    local cross = startDir:Cross(dir)
    if cross:Dot(axis) < 0 then
        angle = -angle
    end

    return angle
end

--- @param startHit Hit
--- @param hit Hit
--- @param selectedAxes table<TransformAxis, boolean>
--- @param origin Vec3
--- @return number
local function calcScaleChange(startHit, hit, selectedAxes, axes, origin)
    local sV = startHit.Position - origin
    local eV = hit.Position - origin
    local cnt = RBTableUtils.CountMap(selectedAxes or {})
    local eps = EPSILON
    if cnt == 0 then return 1.0 end

    return (eV:Length() + eps) / (sV:Length() + eps)
end

--- @param ray Ray
--- @return Vec3|QuatInfo|nil
function TransformGizmo:GetDelta(ray)
    local d = self.Drag
    if not d then
        Warning("Gizmo:GetDelta: No drag state found")
        return nil 
    end

    local hit = self:GetHit(ray)
    if not hit or not hit.Position then
        Warning("Gizmo:GetDelta: Failed to get hit")
        return nil
    end

    local startHit = d.StartHit
    if not startHit then
        Warning("Gizmo:GetDelta: No start hit recorded")
        return nil
    end

    local axes = self.Picker:GetAxes()
    local origin = Vec3.new(self.Transform.Translate)
    local mode = d.Mode
    if mode == "Translate" then
        return (hit.Position - startHit.Position)
    elseif mode == "Rotate" then
        local startDir = (startHit.Position - origin):Normalize()
        local dir = (hit.Position - origin):Normalize()
        local axisVec = d.RotationAxis

        local curAngle = signedAngleBetween(startDir, dir, axisVec)
        d.RotLastAngle = d.RotLastAngle or curAngle

        -- unwrap into (-pi, pi] so crossing the +-pi seam doesn't jump
        local diff = curAngle - d.RotLastAngle
        if diff > math.pi then
            diff = diff - 2 * math.pi
        elseif diff <= -math.pi then
            diff = diff + 2 * math.pi
        end

        d.RotAccum = d.RotAccum + diff
        d.RotLastAngle = curAngle

        return { axisVec[1], axisVec[2], axisVec[3], d.RotAccum } -- QuatInfo
    elseif mode == "Scale" then
        local scaleValue = calcScaleChange(startHit, hit, d.Axes, axes, origin)
        local scaleVec = Vec3.new { 1, 1, 1 }
        for axisName, _ in pairs(d.Axes or {}) do
            local idx = AxisIndexMap[axisName]
            if idx then
                scaleVec[idx] = scaleValue
            end
        end

        return scaleVec
    end

    Warning("Gizmo:GetDelta: Unknown mode '" .. tostring(mode) .. "'")
    return nil
end

--#endregion math

--#region rotation visualizations

local tau = math.pi * 2

--- @param p Vec4
--- @param mvp Matrix
--- @param screenWH Vec2
--- @return Vec2
local function project(p, mvp, screenWH)
    local clipPos = Ext.Math.Mul(mvp, p)

    if clipPos[4] == 0 then
        return {0, 0}
    end

    local ndcPos = Ext.Math.Div(clipPos, clipPos[4])

    local screenX = ((ndcPos[1] + 1) / 2) * screenWH[1]
    local screenY = ((1 - ndcPos[2]) / 2) * screenWH[2]

    return {screenX, screenY}
end

local function pointOnCircle(radius, rad)
    return {
        radius * math.cos(-rad),
        0,
        radius * math.sin(-rad),
        1
    }
end

local function isEqualMat(a, b, eps)
    if #a ~= #b then return false end
    local abs = math.abs
    for i, ai in ipairs(a) do
        if abs(ai - b[i]) > eps then return false end
    end
    return true
end

local baseCircleColor = ColorUtils.HexToRGBA("67989898")
local colorOffset = {0, 0, 0.01}
local radius = 0.6

function TransformGizmo:BuildRotatePointer(cameraHandle)
    local win = self.circleWindow
    if not win then
        win = Ext.IMGUI.NewWindow("GizmoCircleWindow" .. (self.Guid or RBUtils.Uuid_v4()))
        win.NoBackground = true
        win.NoMouseInputs = true
        win.NoDecoration = true
        win:SetPos({0, 0})
        win:SetSize(Ext.IMGUI.GetViewportSize())
        StyleHelpers.SetAllPaddingToZero(win)
        self.circleWindow = win
    end

    local segments = math.max(8, math.floor(64 / self.Visualizer.Scale[1] * SCALE_FACTOR))

    local mul = Ext.Math.Mul
    self._circleSegments = segments
    self._circleModel = mul(self._circleTR, Ext.Math.BuildScale(self.Visualizer.Scale))

    local model = self._circleModel --[[@as Matrix]]
    local camera = cameraHandle.Camera --[[@as CameraComponent]]
    local controller = camera.Controller

    local view = controller.Camera.ViewMatrix
    local proj = controller.Camera.ProjectionMatrix
    local mvp = mul(proj, mul(view, model)) --[[@as Matrix]]
    local screenWH = Ext.IMGUI.GetViewportSize()
    local angleStep

    self._circleCenter, self._circlePoints = (function ()
        local center = {0, 0, 0, 1}
        local points = {}

        angleStep = tau / segments
        local a = self._startOffsetFromX -- index start from

        points[1] = project(pointOnCircle(radius, a), mvp, screenWH)
        for i=2,segments do
            a = a + angleStep
            points[i] = project(pointOnCircle(radius, a), mvp, screenWH)
        end
        points[segments + 1] = {points[1][1], points[1][2]}

        return project(center, mvp, screenWH), points
    end)()

    self._lastMvp = mvp
    self._circleAngleStep = angleStep
end

local colorLookup = {}
--- @param o TransformGizmo
--- @param selectedAxis AxesSet
--- @return vec4 activeLineColor, vec4 startLineColor
local function getActiveLineColorAndStartLineColor(o, selectedAxis)
    local selectedAxisName = selectedAxis and next(selectedAxis)

    if colorLookup[selectedAxisName] then
        return colorLookup[selectedAxisName][1], colorLookup[selectedAxisName][2]
    end

    for axisName in pairs(selectedAxis) do
        selectedAxisName = axisName
        break
    end

    colorLookup[selectedAxisName] = {o.Visualizer:GetHighlightColor(selectedAxisName), ColorUtils.AdjustColor(o.Visualizer:GetDefaultColor(selectedAxisName), 0, -0.1)}

    return colorLookup[selectedAxisName][1], colorLookup[selectedAxisName][2]
end

--- @param angle number
function TransformGizmo:VisualizeRotatePointer(angle)
    local camera = RBGetCamera()
    if not camera then return end

    local view = camera.Camera.Controller.Camera.ViewMatrix
    if not isEqualMat(view, self._lastView or {}, 0) then
        self:BuildRotatePointer(camera)
    end
    self._lastView = view

    local mvp = self._lastMvp
    local angleStep = self._circleAngleStep
    local segements = self._circleSegments
    local screenWH = Ext.IMGUI.GetViewportSize()
    local sign = Ext.Math.Sign(angle)
    local absAngle = math.abs(angle)
    local rounds = math.floor(absAngle / (math.pi * 2))
    local startAng = self._startOffsetFromX
    local offset = sign * (absAngle - rounds * math.pi * 2)
    local curAngle = startAng + offset
    local endIdx = (offset < 0 and offset + tau or offset) / angleStep + 1

    local da = 0.1
    local trailColor = rounds == 0 and {0, 0, 0, 0} or ColorUtils.AdjustColor(baseCircleColor, 0, 0, da * rounds)
    local activeColor = ColorUtils.AdjustColor(baseCircleColor, 0, 0, da * (rounds + 1))

    local activeLineColor, startLineColor = getActiveLineColorAndStartLineColor(self, self.Drag.Axes)

    --_P("Start Ang  :" .. math.deg(startAng))
    --_P("Offset Ang :" .. math.deg(offset))
    --_P("Comp Ang   :" .. math.deg(offset < 0 and offset + tau or offset))

    --_P("Start Idx  :" .. 1)
    --_P("End   Idx  :" .. endIdx)

    local circleStart = self._circlePoints[1]
    local circleEnd = project(pointOnCircle(radius, curAngle), mvp, screenWH)
    local circlePoints = self._circlePoints
    local circleCenter = self._circleCenter  

    local k = math.floor(endIdx + EPSILON)
    k = math.max(0, math.min(segements, k))

    local incArc = {}
    for i = 1, k do incArc[#incArc+1] = circlePoints[i] end
    incArc[#incArc+1] = circleEnd

    --_P("Inc arc")
    --local out = ""
    --for i = 1, k do
    --    out = out .. i .. " "
    --end
    --_P(out)
    --out = ""

    local compArc = { circleEnd }
    for i = k + 1, segements + 1 do compArc[#compArc+1] = circlePoints[i] end

    --_P("Comp arc")
    --for i = k + 1, segements + 1 do
    --    out = out .. i .. " "
    --end
    --_P(out)

    local activeArc, trailArc
    if sign >= 0 then -- clockwise
        activeArc = incArc
        trailArc  = compArc
    else
        activeArc = compArc
        trailArc  = incArc
    end

    local win = self.circleWindow

    if win.Children and #win.Children > 0 then
        ImguiHelpers.DestroyAllChildren(win)
    end

    local customDraw = win:AddCustomDraw(Ext.IMGUI.GetViewportSize())

    local draw = customDraw:CreateDrawList()

    local function div(v, d)
        return {v[1] / d, v[2] / d}
    end

    local activeVertices = { circleCenter, table.unpack(activeArc) }
    local trailVertices = { circleCenter, table.unpack(trailArc) }

    local scale = screenWH[2] / 1610
    circleCenter = div(circleCenter, scale)
    circleStart  = div(circleStart, scale)
    circleEnd    = div(circleEnd, scale)
    for i,vec in pairs(activeVertices) do
        activeVertices[i] = div(vec, scale)
    end
    for i,vec in pairs(trailVertices) do
        trailVertices[i] = div(vec, scale)
    end

    --activeColor = {1, 0, 0, 1}
    --trailColor  = {0, 1, 0, 1}

    draw:SetColor(activeColor)

    draw:Polyline(activeVertices, true)

    if rounds > 0 then
        draw:SetColor(trailColor)

        draw:Polyline(trailVertices, true)
    end

    draw:SetColor(startLineColor)
    
    draw:Line(circleCenter, circleStart)

    draw:SetColor(activeLineColor)
    draw:SetThickness(5 * SCALE_FACTOR)

    draw:Line(circleCenter, circleEnd)

    --draw:SetColor({1, 1, 1, 1})

    --draw:Line(circleCenter, div(project({1, 0, 0, 1}, self._lastMvp, screenWH),scale))
    --draw:Line(circleCenter, div(project({0, 1, 0, 1}, self._lastMvp, screenWH),scale))
    --draw:Line(circleCenter, div(project({0, 0, 1, 1}, self._lastMvp, screenWH),scale))
end

--#endregion rotation visualizations

function TransformGizmo:SetupDragging()
    local d = self.Drag
    if not d then
        Warning("Gizmo: Trying to setup dragging without a drag state")    
        return
    end
    
    if d.Mode == "Rotate" and countMap(d.Axes) < 3 then
        local pickerPos = Vec3.new(self.Transform.Translate)
        local pickerRot = Quat.new(self.Transform.RotationQuat)
        local quatFrom = Ext.Math.QuatRotateAxisAngle
        if d.Axes.X then
            pickerRot = Quat.new(quatFrom(pickerRot, {0, 0, 1}, -math.pi / 2))
        elseif d.Axes.Y then
            -- do nothing
        elseif d.Axes.Z then
            pickerRot = Quat.new(quatFrom(pickerRot, {1, 0, 0}, math.pi / 2))
        end
        local mul = Ext.Math.Mul
        local translate = Ext.Math.BuildTranslation
        local rotation = Ext.Math.QuatToMat4
        self._circleTR = mul(translate(pickerPos), rotation(pickerRot))
        self._startOffsetFromX = signedAngleBetween(pickerRot:Rotate(Vec3.new(1, 0, 0)), (d.StartHit.Position - pickerPos):Normalize(), d.RotationAxis)
        if self._startOffsetFromX < 0 then self._startOffsetFromX = self._startOffsetFromX + math.pi * 2 end
        self:BuildRotatePointer(RBGetCamera())
        self.circleWindow.Open = true
    else
        
    end

    self:SyncVisibility()

    d.TimerID = Timer:EveryFrame(function(timerID)
        if not self.Drag then
            Warning("Gizmo: Stopped dragging due to invalid state")
            return UNSUBSCRIBE_SYMBOL
        end

        if self.Operator and self.Operator.IsInputting then
            self:Visualize()
            return
        end

        local mouseRay = ScreenToWorldRay()
        if not mouseRay then
            Warning("Gizmo: Failed to get mouse ray")
            return
        end

        local delta = self:GetDelta(mouseRay)
        if not delta then
            Warning("Gizmo: Failed to get delta")
            return
        end

        delta = self:StepDelta(delta)

        delta = self:LerpDelta(delta) --[[@as Vec3|QuatInfo ]]
        if not delta then return end -- may return nil to skip this frame

        self:ApplyDelta(delta)

        self:Visualize()
    end)
end

function TransformGizmo:ApplyDelta(delta)
    local d = self.Drag
    local mode = d.Mode

    if mode == "Rotate" then
        if d.Axes and countMap(d.Axes) < 3 then
            self:VisualizeRotatePointer(delta[4], Vec3.new(delta[1], delta[2], delta[3]))
        end
        self:OnDragRotate(delta)
    elseif mode == "Translate" then
        self:OnDragTranslate(delta)
        local guid = self.ModeToGizmo.Translate
        if guid == nil then
        else
            local start = Vec3.new(d.StartTransform.Translate)
            self.Transform.Translate = start + delta
            NetChannel.SetTransform:SendToServer({
                Guid = guid,
                Transforms = {
                    [guid] = {
                        Translate = self.Transform.Translate
                    }
                }
            })
            RB_GLOBALS.Draw3D:MarkDirty()
        end
    elseif mode == "Scale" then
        self.Visualizer.ScaleMultiplier = delta
        self:OnDragScale(delta)
    end
    self:OnAction(self.Operator:ToStirng(delta))
end

--- @param delta Vec3|QuatInfo
--- @return Vec3|QuatInfo
function TransformGizmo:StepDelta(delta)
    local mode = self.Drag.Mode
    if mode == "Translate" then
        delta = delta * self.Step
    elseif mode == "Rotate" then
        delta[4] = delta[4] * self.Step
    elseif mode == "Scale" then
        local scaleVec = Vec3.new { 1, 1, 1 }
        delta = scaleVec + (delta - scaleVec) * self.Step
    end
    return delta
end

local lerpFactor = 0.1

-- delta is formatted differently
local slowOps = {
    Translate = {
        read     = function(delta) return delta end,
        write    = function(_, v) return v end,
        identity = function() return Vec3.new { 0, 0, 0 } end,
        combine  = function(a, b) return a + b end,
    },
    Rotate = {
        read     = function(delta) return delta[4] end,
        write    = function(delta, v) return { delta[1], delta[2], delta[3], v } end,
        identity = function() return 0 end,
        combine  = function(a, b) return a + b end,
    },
    Scale = {
        read     = function(delta) return delta end,
        write    = function(_, v) return v end,
        identity = function() return Vec3.new { 1, 1, 1 } end,
        combine  = function(a, b) return a * b end,
    },
}

--- @param delta Vec3|QuatInfo
--- @return Vec3|QuatInfo|nil  nil = skip this frame
function TransformGizmo:LerpDelta(delta)
    local d = self.Drag
    local ops = slowOps[d.Mode]
    if not ops then return delta end

    local v = ops.read(delta)

    if self.InputStates.Shift then
        if d.SlowRaw == nil then
            d.SlowRaw = v
        else
            v = (v - d.SlowRaw) * lerpFactor + d.SlowRaw
        end
    elseif d.SlowRaw ~= nil then
        v = (v - d.SlowRaw) * lerpFactor + d.SlowRaw
        d.SlowAccum = ops.combine(d.SlowAccum or ops.identity(), v)
        d.SlowRaw = nil
        self:RegetStartHit()
        return nil
    end

    if d.SlowAccum ~= nil then
        v = ops.combine(d.SlowAccum, v)
    end
    return ops.write(delta, v)
end

function TransformGizmo:RegetStartHit()
    local d = self.Drag
    if not d then
        Warning("Gizmo:RegetStartHit: Not dragging")
        return
    end
    local mouseRay = ScreenToWorldRay()
    if not mouseRay then
        Warning("Gizmo:RegetStartHit: Failed to get mouse ray")
        return
    end
    d.StartHit = self:GetHit(mouseRay)
    d.RotLastAngle = nil
    d.RotAccum = 0
end

function TransformGizmo:OnDragStart() end

function TransformGizmo:OnDragTranslate(delta) end

function TransformGizmo:OnDragRotate(delta) end

function TransformGizmo:OnDragScale(delta) end

function TransformGizmo:OnDragEnd(isCancelled) end

function TransformGizmo:DragVisualize() end

function TransformGizmo:StopListeners()
    for k, v in pairs(self.Subscriptions) do
        if v then
            v:Unsubscribe()
            self.Subscriptions[k] = nil
        end
    end
    for k, v in pairs(self.Timers) do
        if v then
            Timer:Cancel(v)
            self.Timers[k] = nil
        end
    end
end

function TransformGizmo:_resetPrimColors()
    self.Primitives.XQuad.Color = self.Visualizer:GetDefaultColor("X")
    self.Primitives.YQuad.Color = self.Visualizer:GetDefaultColor("Y")
    self.Primitives.ZQuad.Color = self.Visualizer:GetDefaultColor("Z")
    self.Primitives.BoundingCircle.Color[4] = 0.5
    self.Primitives.CenterCircle.Color[4] = 0.5
end

function TransformGizmo:_hideAllPrimitives()
    for _, v in pairs(self.Primitives) do
        v.Visible = false
    end
end

--- this function current manage primitives' visibility
function TransformGizmo:Visualize(guid)
    local mode = self:GetActiveMode()
    guid = guid or self.ModeToGizmo[mode]
    if not EntityHelpers.EntityExists(guid) then return end

    self:_hideAllPrimitives()
    self:_resetPrimColors()
    for _, other in pairs(self.ModeToGizmo) do
        self.Visualizer:ResetGizmo(other)
    end

    local d = self.Drag
    if d then
        local axes = d.Axes
        local cnt = countMap(axes)


        for axis, _ in pairs(axes or {}) do
            self.Visualizer:HighLightGizmoAxis(axis, guid)
        end
        
        if cnt == 1 then
            for _, axis in pairs({ "X", "Y", "Z" }) do
                if not (axes and axes[axis]) then
                    if mode == "Translate" then
                        self.Visualizer:ResetGizmoAxis(axis, guid)
                    else
                        self.Visualizer:HideGizmoAxis(axis, guid)
                    end
                end
            end

            for _, other in pairs(self.ModeToGizmo) do
                if other ~= guid then
                    self.Visualizer:HideGizmo(other)
                end
            end

        elseif cnt == 2 then
            for _, axis in pairs({ "X", "Y", "Z" }) do
                if not (axes and axes[axis]) then
                    self.Primitives[axis .. "Quad"].Visible = true
                    self.Primitives[axis .. "Quad"].Color = self.Visualizer:GetHighlightColor(axis)
                else
                    self.Primitives[axis .. "Quad"].Visible = false
                end
            end

        elseif cnt == 3 then
            if mode == "Rotate" then
                self.Visualizer:HideGizmo(guid)
            else
            end
        end

        return -- early return
    end


    local h = self.Hover
    if h then
        local axes = self.Hover.Axes
        local cnt = countMap(axes or {})

        if cnt == 1 then
            for axis, _ in pairs(axes or {}) do
                self.Visualizer:HoverGizmoAxis(axis, guid)
            end
        elseif cnt == 2 then
            for _, axis in pairs(axis_names) do
                if not axes[axis] then
                    self.Primitives[axis .. "Quad"].Color = self.Visualizer:GetHoveredColor(axis)
                end
            end

        elseif cnt == 3 then
            self.Primitives.BoundingCircle.Color[4] = 0.8
            self.Primitives.CenterCircle.Color[4] = 0.8
        end

        for _, axis in pairs({ "X", "Y", "Z" }) do
            if not (axes and axes[axis]) then
                self.Visualizer:ResetGizmoAxis(axis, guid)
            end
        end

        for oMode, other in pairs(self.ModeToGizmo) do
            if oMode ~= mode then
                self.Visualizer:ResetGizmo(other)
            end
        end

        for primName, _ in pairs(modeToPrimitives[self.Mode]) do
            self.Primitives[primName].Visible = true
        end

        return
    end

    for primName, _ in pairs(modeToPrimitives[self.Mode]) do
        self.Primitives[primName].Visible = true
    end
end

function TransformGizmo:Hide()
    for _, guid in pairs(self.ModeToGizmo) do
        NetChannel.SetAttributes:SendToServer({
            Guid = guid,
            Attributes = {
                Visible = false,
            }
        })
        self.Visualizer:HideGizmo(guid)
    end
    self:_hideAllPrimitives()
    RB_GLOBALS.Draw3D:Clear()
end

function TransformGizmo:Disable()
    if self.Drag then
        self:EmptyDrag()
        self:EndDrag(false)
    end

    self:StopListeners()
    self.Operator:StopListening()
    self:Hide()
end

function TransformGizmo:Enable()
    self:CreateItem()
    self:SetupListeners()
    self.Operator:StartListening()
end
