--- @class TransformGizmo
--- @field Editor TransformEditor
--- @field Mode TransformEditorMode
--- @field ActiveMode TransformEditorMode
--- @field SelectedAxis table<TransformAxis, boolean> | nil
--- @field HoveredAxis table<TransformAxis, boolean> | nil
--- @field StartHit Hit | nil
--- @field DraggingTimer TimerID|nil -- emit drag events every frame while dragging
--- @field IsDragging boolean
--- @field InputStates { SlowDown: boolean }
--- @field PivotPosition Vec3 -- current pivot position
--- @field PivotRotation Quat -- current pivot rotation
--- @field Step number -- multiplier for delta steps
--- @field SavedGizmos table<TransformEditorMode, GUIDSTRING> -- guids of saved gizmos for each mode
--- @field RotatePointer GUIDSTRING[] -- guids of rotate pointer visualizations
--- @field Picker GizmoPicker
--- @field Visualizer GizmoVisualizer
--- @field Subscriptions table<string, RBSubscription>
--- @field Timers table<string, TimerID>
--- @field cachedCameraForward Vec3|nil -- cached camera forward for rotation with 3-axis selected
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

--- instead of returning a quat for rotation delta,
--- this make orientation of quat more intuitive to work with (At least for me orz)
--- just rotate the first three components as an axis
--- @alias QuatInfo Vec4 -- { AxisX, AxisY, AxisZ, AngleInRadians }

function TransformGizmo:__init()
    self.Mode = "Translate"
    self.ActiveMode = "Translate"
    self.SelectedAxis = nil
    self.HoveredAxis = nil
    self.DisableHover = false
    self.StartHit = nil
    self.Guid = nil
    self.SavedGizmos = {}
    self.Picker = GizmoPicker.new(self)
    self.Visualizer = GizmoVisualizer.new()
    self.Operator = TransformOperator.new(self)
    self.Subscriptions = {}
    self.Timers = {}

    self.Step = 1.0

    self.InputStates = {}

    local inputStateRef = InputEvents.GetGlobalInputStatesRef()
    setmetatable(self.InputStates, {
        __index = function(t, k)
            if k == "SlowDown" then
                return inputStateRef.Shift
            end
            return nil
        end
    })

    Ext.Events.Shutdown:Subscribe(function()
        self:Disable()
        self:DeleteItem()
    end)
end

--- emit a zero-delta drag event
function TransformGizmo:EmptyDrag()
    self._delta = nil
    self._accuDelta = nil
    if self.ActiveMode == "Rotate" then
        self:OnDragRotate(Vec4.new { 0, 0, 0, 0 })
    elseif self.ActiveMode == "Translate" then
        self:OnDragTranslate(Vec3.new { 0, 0, 0 })
    else
        self:OnDragScale(Vec3.new { 1, 1, 1 })
    end
    self:OnAction("")
end

function TransformGizmo:SetScale(scale)
    self.Visualizer.GizmoScale = scale
end

function TransformGizmo:UpdatePicker()
    if not self.PivotPosition or not self.PivotRotation then return end
    if not #self.PivotPosition == 3 then return end

    local scale = self.Visualizer:UpdateScale(self.PivotPosition)
    self.Picker:SetTransform(self.PivotPosition, self.PivotRotation, scale)
end

function TransformGizmo:GetPickerTransform()
    return self.Picker.Position, self.Picker.Rotation, self.Picker.Scale
end

function TransformGizmo:StartDragging(mouseRay, hit)
    if self.IsDragging then return end
    mouseRay = mouseRay or ScreenToWorldRay()
    if not mouseRay then
        Warning("Gizmo:DragStart: Failed to get mouse ray")
        return
    end
    hit = hit or self.Picker:Hit(mouseRay)
    self.IsDragging = true
    if hit and hit.Axis then
        self.SelectedAxis = hit.Axis
        --self.ActiveMode = hit.HitMode or self.ActiveMode
    else
        self.SelectedAxis = { X = true, Y = true, Z = true }
    end
    if self.ActiveMode == "Rotate" and RBTableUtils.CountMap(self.SelectedAxis) == 2 then
        -- only rotate around one axis
        local firstAxis = next(self.SelectedAxis)
        self.SelectedAxis = { [firstAxis] = true }
    end
    self.HoveredAxis = nil
    self.StartHit = self:GetHit(mouseRay)

    self:OnDragStart()
    self:SetupDragging()
    self:DragVisualize()
end

function TransformGizmo:RestartDragging(mouseRay, axes)
    mouseRay = mouseRay or ScreenToWorldRay()
    local toAxes = self.SelectedAxis or { X = true, Y = true, Z = true }
    if axes then
        toAxes = axes
    end

    if self.ActiveMode == Enums.TransformEditorMode.Rotate and RBTableUtils.CountMap(axes) == 2 then
        axes = { [next(axes)] = true }
    end

    self:StopWithoutCallbacks()
    self:Hide()

    self.SelectedAxis = toAxes
    self.HoveredAxis = nil
    self.IsDragging = true
    self.StartHit = self:GetHit(mouseRay)
    self:SetupDragging()
    self:DragVisualize()
end

function TransformGizmo:CancelDragging()
    self:StopWithoutCallbacks()
    self:EmptyDrag()
    self.IsDragging = false
    self:OnDragEnd(true)

    self:HideGizmosByMode()
    self:ShowGizmosByMode()
end

function TransformGizmo:SetupListeners()
    self:StopListeners()

    self:SetupActionSubscriptions()
    self:SetupIdleTimers()
end

function TransformGizmo:SetupActionSubscriptions()
    self.Subscriptions["LockAxis"] = InputEvents.SubscribeKeyInput({}, function(e)
        if not self.IsDragging then return end
        if self.Operator.IsInputting then return end
        if e.Event ~= "KeyDown" or not e.Pressed or e.Repeat then return end

        local mouseRay = ScreenToWorldRay()
        if not mouseRay then
            Warning("Gizmo:LockAxis: Failed to get mouse ray")
            return
        end

        if not GLOBAL_COORDINATE[e.Key] then return end
        self.SelectedAxis = self.SelectedAxis or {}

        local axisToLock = tostring(e.Key):sub(1, 1):upper()

        local curCnt = RBTableUtils.CountMap(self.SelectedAxis)
        if self.ActiveMode == "Rotate" then
            if self.SelectedAxis and self.SelectedAxis[axisToLock] and curCnt == 1 then return end
            self:RestartDragging(mouseRay, { [axisToLock] = true })
            return
        end

        local axes = { X = true, Y = true, Z = true }
        if self.SelectedAxis and self.SelectedAxis[axisToLock] and curCnt == 1 then
            -- do nothing
        elseif e.Modifiers == "LShift" or e.Modifiers == "RShift" then
            axes[axisToLock] = nil
        else
            axes = { [axisToLock] = true }
        end

        local newCnt = RBTableUtils.CountMap(axes)
        local changed = curCnt ~= newCnt
        for a, _ in pairs(axes) do
            if changed then break end
            if not self.SelectedAxis[a] then
                changed = true
            end
        end

        if not changed then return end
        self:RestartDragging(mouseRay, axes)
    end)

    --[[
    self.Subscriptions["MMBLockAxis"] = SubscribeMouseInput({}, function(e)
        if not self.IsDragging then return end
        if not e.Pressed or tonumber(e.Button) ~= 2 then return end

        local mouseRay = ScreenToWorldRay()
        if not mouseRay then
            Warning("Gizmo:MMBLockAxis: Failed to get mouse ray")
            return
        end

        local axisToLock = self.Picker:ClosestPlane(mouseRay)

        if self.SelectedAxis and self.SelectedAxis[axisToLock] and CountMap(self.SelectedAxis) == 1 then return end
        local axes = { [axisToLock] = true }

        self:RestartDragging(mouseRay, axes)
    end)
    ]]

    self.Subscriptions["DragStart"] = InputEvents.SubscribeMouseInput({}, function(e)
        if e.Button == 1 and e.Pressed and self.Picker and not self.IsDragging then
            local mouseRay = ScreenToWorldRay()
            if not mouseRay then
                Warning("Gizmo:DragStart: Failed to get mouse ray")
                return
            end
            local hit = self.Picker:Hit(mouseRay)
            if not hit or not hit.Axis then return end
            self.ActiveMode = hit.HitMode or self.ActiveMode
            self:StartDragging(mouseRay, hit)
        end
    end)

    local keyEnums = Enums.SimplifiedInputCode

    local cancelKeys = {
        [keyEnums.ESCAPE] = true,
        [keyEnums.RMB] = true,
    } 

    self.Subscriptions["DragCancel"] = InputEvents.SubscribeKeyAndMouse(function(e)
        if not self.IsDragging then return end
        if e.Pressed and cancelKeys[e.Key] then
            self:CancelDragging()
        end
    end)


    --- @as table<SimplifiedInputCode, boolean>
    local confirmKeys = {
        [keyEnums.RETURN] = true,
    }

    self.Subscriptions["DragEnd"] = InputEvents.SubscribeKeyAndMouse(function (e)
        if not self.IsDragging then return end
        if (not e.Pressed and e.Key == "LMB") or (e.Pressed and confirmKeys[e.Key]) then
            self:StopDragging()
        end
    end)
end

function TransformGizmo:SetupIdleTimers()
    local lastRay = nil

    self.Timers["DetectHover"] = Timer:EveryFrame(function(timerID)
        if self.IsDragging or not self.Picker then return end
        local mouseRay = ScreenToWorldRay()
        if not mouseRay then return end
        if lastRay and mouseRay == lastRay then return end
        lastRay = mouseRay

        local hit = self.Picker:Hit(mouseRay)
        if hit and hit.Axis then
            self.HoveredAxis = hit.Axis
            self.ActiveMode = hit.HitMode or self.ActiveMode
        else
            self.HoveredAxis = nil
        end
        self:Visualize()
    end)

    self.Timers["Stick"] = Timer:EveryFrame(function(timerID)
        if self.IsDragging then return end

        local pos, rot = self:GetPivot()
        local allGuids = {}
        for _, guid in pairs(self.SavedGizmos) do
            table.insert(allGuids, guid)
        end

        self.PivotPosition = pos
        self.PivotRotation = rot
        self:UpdatePicker()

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
    for _, guid in pairs(self.SavedGizmos) do
        table.insert(guidlist, guid)
    end
    self:StopListeners()
    NetChannel.Delete:SendToServer({ Guid = guidlist })
    self.SavedGizmos = {}
end

function TransformGizmo:CreateItem()
    if self.Mode == "Transform" then
        for _, mode in ipairs({ "Translate", "Rotate", "Scale" }) do
            self:CreateModeItem(mode)
        end
        return
    end
    self:CreateModeItem(self.Mode)
end

function TransformGizmo:CreateModeItem(mode)
    if self.SavedGizmos[mode] and EntityHelpers.EntityExists(self.SavedGizmos[mode]) then
        NetChannel.SetAttributes:SendToServer({
            Guid = self.SavedGizmos[mode],
            Attributes = {
                Visible = true,
            }
        })
        return
    elseif self.SavedGizmos[mode] then
        -- make sure it's dead
        NetChannel.Delete:SendToServer({ Guid = self.SavedGizmos[mode] })
        self.SavedGizmos[mode] = nil
    end

    NetChannel.ManageGizmo:RequestToServer({
        GizmoType = mode,
        Position = self.PivotPosition or { 0, 0, 0 }
    }, function(response)
        if not response or not response.Guid then
            Warning("Gizmo:CreateModeItem: Failed to create gizmo of mode '" .. tostring(mode) .. "'")
            return
        end
        self.SavedGizmos[mode] = response.Guid

        RBUtils.WaitUntil(function()
            return VisualHelpers.GetEntityVisual(self.SavedGizmos[mode]) ~= nil
        end, function()
            NetChannel.SetAttributes:SendToServer({
                Guid = self.SavedGizmos[mode],
                Attributes = {
                    Visible = true,
                }
            })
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

function TransformGizmo:HideGizmosByActiveMode()
    local gizmos = {}
    for mode, guid in pairs(self.SavedGizmos) do
        if mode ~= self.ActiveMode then
            table.insert(gizmos, guid)
        end
    end
    NetChannel.SetAttributes:SendToServer({
        Guid = gizmos,
        Attributes = {
            Visible = false,
        }
    })
end

function TransformGizmo:ShowGizmosByActiveMode()
    local gizmos = {}
    for mode, guid in pairs(self.SavedGizmos) do
        if mode == self.ActiveMode then
            table.insert(gizmos, guid)
        end
    end
    NetChannel.SetAttributes:SendToServer({
        Guid = gizmos,
        Attributes = {
            Visible = true,
        }
    })
end

function TransformGizmo:HideGizmosByMode()
    local gizmos = {}
    if self.Mode == "Transform" then return end
    for mode, guid in pairs(self.SavedGizmos) do
        if mode ~= self.Mode then
            table.insert(gizmos, guid)
        end
    end
    NetChannel.SetAttributes:SendToServer({
        Guid = gizmos,
        Attributes = {
            Visible = false,
        }
    })
end

function TransformGizmo:ShowGizmosByMode()
    local gizmos = {}
    for mode, guid in pairs(self.SavedGizmos) do
        if self.Mode == "Transform" or mode == self.Mode then
            table.insert(gizmos, guid)
        end
    end
    NetChannel.SetAttributes:SendToServer({
        Guid = gizmos,
        Attributes = {
            Visible = true,
        }
    })
end

function TransformGizmo:SetMode(mode)
    if not Enums.TransformEditorMode[mode] then
        Warning("Gizmo:SetMode: Invalid mode '" .. tostring(mode) .. "'")
        return
    end
    if mode and mode ~= self.Mode then
        local ifRestart = self.IsDragging
        if self.IsDragging then
            self:EmptyDrag()
            --self:StopWithoutCallbacks()
        end

        self.Mode = mode
        if mode ~= "Transform" then
            self.ActiveMode = mode
        end
        self:CreateItem()
        self:HideGizmosByMode()
        if ifRestart then
            self:RestartDragging()
        end
    end
end

function TransformGizmo:SetActiveMode(mode)
    if not Enums.TransformEditorMode[mode] then
        Warning("Gizmo:SetActiveMode: Invalid mode '" .. tostring(mode) .. "'")
        return
    end
    if mode == "Transform" then
        Warning("Gizmo:SetActiveMode: Cannot set active mode to 'Transform'")
        return
    end
    if mode and mode ~= self.ActiveMode then
        local ifRestart = self.IsDragging
        if self.IsDragging then
            self:EmptyDrag()
            --self:StopWithoutCallbacks()
        end

        self.ActiveMode = mode
        self:CreateModeItem(mode)
        self:HideGizmosByActiveMode()
        if ifRestart then
            self:RestartDragging()
        end
    end
end

--#region math

local lastDraw = 0

function TransformGizmo:PickRotationAxis(cnt, pickerAxes)
    cnt = cnt or RBTableUtils.CountMap(self.SelectedAxis)
    pickerAxes = pickerAxes or self.Picker:GetAxes()
    local axis = Vec3.new({0, 0, 0})
    if cnt == 1 or cnt == 2 then
        for a, _ in pairs(self.SelectedAxis) do
            axis = pickerAxes[a]
            break
        end
    elseif cnt == 3 then
        axis = self.cachedCameraForward or CameraHelpers.GetCameraForward()
    else
        Warning("Gizmo:GetHit: Invalid axis count for rotation: " .. tostring(cnt))
    end
    self.cachedRotationAxis = axis
    return axis
end

--- @param ray Ray
--- @return Hit
function TransformGizmo:GetHit(ray)
    local cnt = RBTableUtils.CountMap(self.SelectedAxis or {})
    if cnt == 0 then
        Debug("Gizm:GetHit: No Axis ")
        return Hit.new(self.Picker.Position, nil, 0, nil)
    end

    local hit = nil
    local pickerAxes = self.Picker:GetAxes()
    local axis = nil
    if self.ActiveMode == "Rotate" then
        axis = self:PickRotationAxis(cnt, pickerAxes)        

        hit = self.Picker:HitPlaneByNormal(ray, axis)
        --- @diagnostic disable-next-line
        if not hit then hit = Hit.new(self.Picker:ProjectPointOnPlanePerpToAxis(ray.Origin, next(self.SelectedAxis)), nil,
        0, nil) end
    else
        if cnt == 1 then
            local axisName = nil
            for a, _ in pairs(self.SelectedAxis) do
                axisName = a
                break
            end
            -- https://underdisc.net/blog/6_gizmos/index.html
            local p = self.Picker:ClosestPointOnAxis(ray, axisName)
            hit = Hit.new(p, nil, (p - ray.Origin):Length(), nil)
            axis = pickerAxes[axisName]
        elseif cnt == 2 then
            hit = self.Picker:HitPlaneByAxes(ray, self.SelectedAxis)
        elseif cnt == 3 then
            local normal = self.cachedCameraForward or CameraHelpers.GetCameraForward()
            if self.StartHit then
                hit = ray:IntersectPlane(self.StartHit.Position, normal, true)
            else
                hit = self.Picker:HitPlaneByNormal(ray, normal)
            end
        else
            Warning("Gizmo:GetHit: Invalid axis count for translation/scale: " .. tostring(cnt))
            return Hit.new(self.Picker.Position, nil, 0, nil)
        end
    end

    if false and hit and Ext.Timer.MonotonicTime() - lastDraw > 1000 then
        NetChannel.Visualize:RequestToServer({
            Type = "Point",
            Position = hit.Position,
            Duration = 1000
        }, function(response)
        end)
        lastDraw = Ext.Timer.MonotonicTime()
        --Debug("Gizmo:GetHit: Hit at ", hit.Position and tostring(hit.Position) or "nil")
    end

    if not hit or not hit.Position then
        return Hit.new(self.Picker.Position, nil, 0, nil)
    end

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
local function CalcScaleChange(startHit, hit, selectedAxes, axes, origin)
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
    local hit = self:GetHit(ray)
    if not hit or not hit.Position then return nil end
    local startHit = self.StartHit
    if not startHit then
        Warning("Gizmo:GetDelta: No start hit recorded")
        return nil
    end

    local axes = self.Picker:GetAxes()
    local gizmoOrigin = Vec3.new(self.Picker.Position)
    local delta = nil
    if self.ActiveMode == "Translate" then
        delta = hit.Position - startHit.Position
    elseif self.ActiveMode == "Rotate" then
        local startDir = (startHit.Position - gizmoOrigin):Normalize()
        local dir = (hit.Position - gizmoOrigin):Normalize()

        local axisVec = self.cachedRotationAxis or self:PickRotationAxis()

        -- current signed angle (radians) between startDir and dir around axisVec
        local curAngle = signedAngleBetween(startDir, dir, axisVec)

        self._rotLastAngle = self._rotLastAngle or curAngle
        self._rotAccum = self._rotAccum or 0

        local diff = curAngle - self._rotLastAngle

        -- Unwrap the diff to be within (-pi, pi] to handle wrap-around
        if diff > math.pi then
            diff = diff - 2 * math.pi
        elseif diff <= -math.pi then
            diff = diff + 2 * math.pi
        end

        self._rotAccum = self._rotAccum + diff

        self._rotLastAngle = curAngle

        delta = { axisVec[1], axisVec[2], axisVec[3], self._rotAccum } -- as QuatInfo
    elseif self.ActiveMode == "Scale" then
        delta = Vec3.new { 1, 1, 1 }
        local scaleValue = CalcScaleChange(startHit, hit, self.SelectedAxis, axes, gizmoOrigin)

        local scaleVec = Vec3.new { 1, 1, 1 }
        for axisName, _ in pairs(self.SelectedAxis or {}) do
            local idx = AxisIndexMap[axisName]
            if idx then
                scaleVec[idx] = scaleValue
            end
        end

        delta = scaleVec
    end

    return delta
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

--- @param o TransformGizmo
--- @param selectedAxis table<TransformAxis, boolean>
--- @return vec4 activeLineColor, vec4 startLineColor
local function getActiveLineColorAndStartLineColor(o, selectedAxis)
    local selectedAxisName = "X"

    for axisName in pairs(selectedAxis) do
        selectedAxisName = axisName
        break
    end

    return o.Visualizer:GetHighlightColor(selectedAxisName), ColorUtils.AdjustColor(o.Visualizer:GetDefaultColor(selectedAxisName), 0, -0.1)
end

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

    local activeLineColor, startLineColor = getActiveLineColorAndStartLineColor(self, self.SelectedAxis)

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
    self._accuDelta = nil
    self.cachedCameraForward = CameraHelpers.GetCameraForward()
    
    if self.ActiveMode == "Rotate" and RBTableUtils.CountMap(self.SelectedAxis) < 3 then
        self.cachedRotationAxis = self:PickRotationAxis()
        local pickerPos = Vec3.new(self.Picker.Position)
        local pickerRot = Quat.new(self.Picker.Rotation)
        local quatFrom = Ext.Math.QuatRotateAxisAngle
        if self.SelectedAxis.X then
            pickerRot = Quat.new(quatFrom(pickerRot, {0, 0, 1}, -math.pi / 2))
        elseif self.SelectedAxis.Y then
            -- do nothing
        elseif self.SelectedAxis.Z then
            pickerRot = Quat.new(quatFrom(pickerRot, {1, 0, 0}, math.pi / 2))
        end
        local mul = Ext.Math.Mul
        local translate = Ext.Math.BuildTranslation
        local rotation = Ext.Math.QuatToMat4
        self._circleTR = mul(translate(pickerPos), rotation(pickerRot))
        self._startOffsetFromX = signedAngleBetween(pickerRot:Rotate(Vec3.new(1, 0, 0)), (self.StartHit.Position - pickerPos):Normalize(), self.cachedRotationAxis)
        if self._startOffsetFromX < 0 then self._startOffsetFromX = self._startOffsetFromX + math.pi * 2 end
        self:BuildRotatePointer(RBGetCamera())
        self.circleWindow.Open = true
    else
        
    end

    self:HideGizmosByActiveMode()
    self:ShowGizmosByActiveMode()

    self.DraggingTimer = Timer:EveryFrame(function(timerID)
        if not self.IsDragging or not self.Picker or not self.StartHit or not self.SelectedAxis then
            self:StopDragging()
            Debug("Gizmo: Stopped dragging due to invalid state")
            return UNSUBSCRIBE_SYMBOL
        end

        if self.Operator and self.Operator.IsInputting then
            self:Visualize()
            return
        end

        local mouseRay = ScreenToWorldRay()
        if not mouseRay then
            Warning("Gizmo:SetupDragging: Failed to get mouse ray")
            return
        end

        local delta = self:GetDelta(mouseRay)
        if not delta then return end

        delta = self:StepDelta(delta)

        delta = self:LerpDelta(delta) --[[@as Vec3|QuatInfo ]]
        if not delta then return end -- may return nil to skip this frame

        self:ApplyDelta(delta)

        self:Visualize()
    end)
end

function TransformGizmo:ApplyDelta(delta)
    local pickerPos = self.Picker.Position
    local pickerRot = self.Picker.Rotation
    if self.ActiveMode == "Rotate" then
        delta = delta --[[@as QuatInfo ]]
        if self.SelectedAxis and RBTableUtils.CountMap(self.SelectedAxis) < 3 then
            self:VisualizeRotatePointer(delta[4], Vec3.new(delta[1], delta[2], delta[3]))
        end
        self:OnDragRotate(delta)
    elseif self.ActiveMode == "Translate" then
        delta = delta --[[@as Vec3 ]]
        self:OnDragTranslate(delta)
        if self.SavedGizmos.Translate == nil then
            Warning("Gizmo:SetupDragging: No saved gizmo for Translate")
        else
            NetChannel.SetTransform:SendToServer({
                Guid = self.SavedGizmos.Translate,
                Transforms = {
                    [self.SavedGizmos.Translate] = {
                        Translate = pickerPos + delta,
                        RotationQuat = pickerRot,
                    }
                }
            })
        end
    elseif self.ActiveMode == "Scale" then
        delta = delta --[[@as Vec3 ]]
        self.Visualizer.ScaleMultiplier = delta
        self:OnDragScale(delta)
    end
    self:OnAction(self.Operator:ToStirng(delta))
end

--- @param delta Vec3|QuatInfo
--- @return Vec3|QuatInfo
function TransformGizmo:StepDelta(delta)
    if self.ActiveMode == "Translate" then
        delta = delta * self.Step
    elseif self.ActiveMode == "Rotate" then
        delta[4] = delta[4] * self.Step
    elseif self.ActiveMode == "Scale" then
        local scaleVec = Vec3.new { 1, 1, 1 }
        delta = scaleVec + (delta - scaleVec) * self.Step
    end
    return delta
end

local lerpFactor = 0.1

--- @type table<TransformEditorMode, fun(o: TransformGizmo, delta: Vec3|number|QuatInfo): (Vec3|number|QuatInfo|nil)>
local slowDownhandlers = {
    --- @param o TransformGizmo
    --- @param delta Vec3
    --- @return Vec3|nil
    Translate = function(o, delta)
        if o.InputStates.SlowDown and not o._delta then
            o._delta = delta
        elseif o.InputStates.SlowDown and o._delta then
            delta = (delta - o._delta) * lerpFactor + o._delta
        elseif o._delta and not o.InputStates.SlowDown then
            o:RegetStartHit()
            delta = (delta - o._delta) * lerpFactor + o._delta
            o._accuDelta = (o._accuDelta or Vec3.new { 0, 0, 0 }) + delta
            o._delta = nil
            return
        end

        if o._accuDelta then
            delta = o._accuDelta + delta
        end
        return delta
    end,

    --- @param o TransformGizmo
    --- @param delta QuatInfo
    --- @return QuatInfo|nil
    Rotate = function(o, delta)
        local deltaAngle = delta[4]
        if o.InputStates.SlowDown and not o._delta then
            o._delta = deltaAngle
        elseif o.InputStates.SlowDown and o._delta then
            deltaAngle = (deltaAngle - o._delta) * lerpFactor + o._delta
        elseif o._delta and not o.InputStates.SlowDown then
            o:RegetStartHit()
            deltaAngle = (deltaAngle - o._delta) * lerpFactor + o._delta
            o._accuDelta = (o._accuDelta or 0) + deltaAngle
            o._delta = nil
            return
        end

        delta[4] = deltaAngle
        if o._accuDelta then
            return { delta[1], delta[2], delta[3], o._accuDelta + deltaAngle }
        end
        return delta
    end,

    --- @param o TransformGizmo
    --- @param delta Vec3
    --- @return Vec3|nil
    Scale = function(o, delta)
        if o.InputStates.SlowDown and not o._delta then
            o._delta = delta
        elseif o.InputStates.SlowDown and o._delta then
            delta = (delta - o._delta) * lerpFactor + o._delta
        elseif o._delta and not o.InputStates.SlowDown then
            o:RegetStartHit()
            delta = (delta - o._delta) * 0.1 + o._delta
            o._accuDelta = (o._accuDelta or Vec3.new { 1, 1, 1 }) * delta
            o._delta = nil
            return
        end

        if o._accuDelta then
            delta = o._accuDelta * delta
        end
        return delta
    end,
}

--- @param delta Vec3|number|QuatInfo
--- @return Vec3|number|QuatInfo|nil
function TransformGizmo:LerpDelta(delta)
    local handler = slowDownhandlers[self.ActiveMode]
    if handler then
        return handler(self, delta)
    end
    return delta
end

function TransformGizmo:RegetStartHit()
    if not self.IsDragging then
        Warning("Gizmo:RegetStartHit: Not dragging")
        return
    end
    local mouseRay = ScreenToWorldRay()
    if not mouseRay then
        Warning("Gizmo:RegetStartHit: Failed to get mouse ray")
        return
    end
    self.StartHit = self:GetHit(mouseRay)
    self._rotLastAngle = nil
    self._rotAccum = 0
end

function TransformGizmo:StopDragging()
    self:StopWithoutCallbacks()
    self:OnDragEnd()
    self.IsDragging = false

    self:HideGizmosByMode()
    self:ShowGizmosByMode()
end

function TransformGizmo:StopWithoutCallbacks()
    Timer:Cancel(self.DraggingTimer)
    self.DraggingTimer = nil
    self.SelectedAxis = nil
    self.StartHit = nil
    self._rotLastAngle = nil
    self._rotAccum = nil
    self._accuDelta = nil
    self._delta = nil
    self.Visualizer.ScaleMultiplier = { 1.0, 1.0, 1.0 }
    self.circleWindow.Open = false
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

function TransformGizmo:Visualize(guid)
    guid = guid or self.SavedGizmos[self.ActiveMode]
    if not EntityHelpers.EntityExists(guid) then return end
    local pos = { RBGetPosition(guid) }
    if #pos == 3 then
        self.Visualizer:UpdateScale(pos)
    end

    local selectedAxis = RBUtils.DeepCopy(self.SelectedAxis)
    if RBTableUtils.CountMap(selectedAxis) > 2 and self.ActiveMode == "Rotate" then
        --- treat as single-axis rotation on closest axis
        selectedAxis = {}
    end

    if self.SelectedAxis then
        for axis, _ in pairs(selectedAxis or {}) do
            self.Visualizer:HighLightGizmoAxis(axis, guid)
        end
        for _, axis in pairs({ "X", "Y", "Z" }) do
            if not (selectedAxis and selectedAxis[axis]) then
                if self.ActiveMode == "Translate" then
                    self.Visualizer:ResetGizmoAxis(axis, guid)
                else
                    self.Visualizer:HideGizmoAxis(axis, guid)
                end
            end
        end

        for _, other in pairs(self.SavedGizmos) do
            if other ~= guid then
                self.Visualizer:HideGizmo(other)
            end
        end
        return
    end

    for axis, _ in pairs(self.HoveredAxis or {}) do
        self.Visualizer:HoverGizmoAxis(axis, guid)
    end

    for _, axis in pairs({ "X", "Y", "Z" }) do
        if not (self.HoveredAxis and self.HoveredAxis[axis]) then
            self.Visualizer:ResetGizmoAxis(axis, guid)
        end
    end

    for mode, other in pairs(self.SavedGizmos) do
        if mode ~= self.ActiveMode then
            self.Visualizer:ResetGizmo(other)
        end
    end
end

function TransformGizmo:Hide()
    for _, guid in pairs(self.SavedGizmos) do
        NetChannel.SetAttributes:SendToServer({
            Guid = guid,
            Attributes = {
                Visible = false,
            }
        })
        self.Visualizer:HideGizmo(guid)
    end
end

function TransformGizmo:Disable()
    if self.IsDragging then
        self:EmptyDrag()
        self:StopDragging()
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
