local mul = Ext.Math.Mul
local div = Ext.Math.Div
local deepCopy = RBUtils.DeepCopy

--- @param p vec3
--- @param mvp mat4
--- @param screenWH vec2
--- @return vec2?, vec4?
local function project(p, mvp, screenWH)
    local p4 = {p[1], p[2], p[3], 1}
    local clipPos = Ext.Math.Mul(mvp, p4) --[[@as vec4]]

    if clipPos[4] <= 0 then
        return nil
    end

    local ndcPos = Ext.Math.Div(clipPos, clipPos[4])

    local screenX = ((ndcPos[1] + 1) / 2) * screenWH[1]
    local screenY = ((1 - ndcPos[2]) / 2) * screenWH[2]

    return {screenX, screenY}, clipPos
end

local translate = Ext.Math.BuildTranslation
local rotate = Ext.Math.QuatToMat4
local scale = Ext.Math.BuildScale

--- @param transform Transform
--- @return mat4
local function buildModelMatrix(transform)
    return mul(translate(transform.Translate), mul(rotate(transform.RotationQuat), scale(transform.Scale))) --[[@as mat4]]
end

--- @class Draw3D
--- @field win ExtuiWindow
--- @field lastView mat4
--- @field lastProj mat4
--- @field viewProj mat4
--- @field primitives Draw3D.Primitive[]
--- @field AddPrimitive fun(self:Draw3D, primitive:Draw3D.Primitive)
--- @field RemovePrimitive fun(self:Draw3D, primitive:Draw3D.Primitive)
--- @field RemovePrimitivesByName fun(self:Draw3D, name:string)
--- @field ClearPrimitives fun(self:Draw3D)
--- @field UpdatePrimitives fun(self:Draw3D)
--- @field Render fun(self:Draw3D)
--- @field Resize fun(self:Draw3D)
--- @field HasCameraChanged fun(self:Draw3D):boolean
--- @field Clear fun(self:Draw3D)
--- @field new fun(label:string):Draw3D
local Draw3D = {}
Draw3D.__index = Draw3D

--- @class Draw3D.Primitive
--- @field Vertices vec3[]
--- @field Color vec4
--- @field Transform Transform
--- @field Type Draw3D.Primitive.Type
--- @field Visible boolean
--- @field Filled? boolean
--- @field Radius? number
--- @field Thickness? number
--- @field OutlineThickness? number
--- @field Outline? boolean
--- @field OutlineColor? vec4
--- cached
--- @field screenVertices vec2[]
--- @field screenRadius number
--- @field avgZ number

--- @enum Draw3D.Primitive.Type
local PrimitiveType = {
    Quad = "Quad",
    Sphere = "Sphere",
}
local draw3DInstances = {}

--- @type table<Draw3D.Primitive.Type, fun(drawList:ExtuiDrawList, primitive:Draw3D.Primitive)>
local drawHandler = {}

--- @param primitiveType Draw3D.Primitive.Type
--- @param handler fun(drawList:ExtuiDrawList, primitive:Draw3D.Primitive)
local function setHandler(primitiveType, handler)
    drawHandler[primitiveType] = handler
end

setHandler(PrimitiveType.Quad, function (drawList, primitive)
    local screenVertices = primitive.screenVertices
    if #screenVertices < 4 then return end

    if primitive.Color then
        drawList:SetColor(primitive.Color)
    end
    if primitive.Thickness then
        drawList:SetThickness(primitive.Thickness)
    end

    drawList:Quad(screenVertices[1], screenVertices[2], screenVertices[3], screenVertices[4], primitive.Filled)

    if primitive.Outline then
        if primitive.OutlineThickness then
            drawList:SetThickness(primitive.OutlineThickness)
        end
        if primitive.OutlineColor then
            drawList:SetColor(primitive.OutlineColor)
        end
        local pts = {table.unpack(screenVertices)}
        pts[#pts+1] = screenVertices[1]
        drawList:Polyline(pts)
    end
end)

setHandler(PrimitiveType.Sphere, function (drawList, primitive)
    local screenVertices = primitive.screenVertices
    if #screenVertices < 1 then return end

    if primitive.Color then
        drawList:SetColor(primitive.Color)
    end
    if primitive.Thickness then
        drawList:SetThickness(primitive.Thickness)
    end

    drawList:Circle(screenVertices[1], primitive.screenRadius, nil, primitive.Filled)
end)

function Draw3D.new(label)
    if draw3DInstances[label] then
        return draw3DInstances[label]
    end

    --- @type Draw3D
    local o = setmetatable({}, Draw3D)

    local win = Ext.IMGUI.NewWindow("Draw3D_" .. label)
    win:SetPos({0, 0})
    win:SetSize(Ext.IMGUI.GetViewportSize())
    win.NoBackground = true
    win.NoMouseInputs = true
    win.NoDecoration = true

    StyleHelpers.SetAllPaddingToZero(win)

    o.win = win

    o.primitives = {}

    draw3DInstances[label] = o
    return o
end

function Draw3D:Resize()
    local screenWH = Ext.IMGUI.GetViewportSize()

    self.win:SetSize(screenWH)
end

function Draw3D:Unique()
    local seen = {}
    local toRemove = {}

    for i, primitive in ipairs(self.primitives) do
        if primitive.Name then
            if seen[primitive.Name] then
                table.insert(toRemove, i)
            else
                seen[primitive.Name] = true
            end
        end
    end

    table.sort(toRemove, function(a, b) return a > b end)
    for _, i in ipairs(toRemove) do
        table.remove(self.primitives, i)
    end
end

function Draw3D:AddPrimitive(primitive)
    self.primitives = self.primitives or {}
    table.insert(self.primitives, primitive)
    if primitive.Thickness then
        primitive.Thickness = primitive.Thickness * SCALE_FACTOR
    end
    if primitive.OutlineThickness then
        primitive.OutlineThickness = primitive.OutlineThickness * SCALE_FACTOR
    end
    self.dirty = true
    
    self:Unique()
    self:OnPrimitiveChanged()
end

function Draw3D:RemovePrimitive(primitive)
    if not self.primitives then return end

    for i, p in ipairs(self.primitives) do
        if p == primitive then
            table.remove(self.primitives, i)
            self.dirty = true
            self:OnPrimitiveChanged()
            return
        end
    end
end

function Draw3D:RemovePrimitivesByName(name)
    if not self.primitives then return end

    local removed = false
    for i = #self.primitives, 1, -1 do
        local p = self.primitives[i]
        if p.Name and p.Name == name then
            table.remove(self.primitives, i)
            removed = true
        end
    end

    if removed then
        self.dirty = true
        self:OnPrimitiveChanged()
    end
end

function Draw3D:ClearPrimitives()
    self.primitives = {}
    self.dirty = true
    self:OnPrimitiveChanged()
end

--- approximate screen radius of a world-space sphere, assumes the sphere center is near the view axis
function Draw3D:ComputeScreenRadius(worldRadius, viewDepth, s, screenWH, drawScale)
    local worldR = worldRadius * math.max(math.abs(s[1]), math.abs(s[2]), math.abs(s[3]))

    local d = viewDepth
    if d <= worldR then
        return 0.5 * screenWH[2] / drawScale
    end

    local proj = self.lastProj
    local fy = proj[6] * 0.5 * screenWH[2] / drawScale

    return fy * worldR / math.sqrt(d * d - worldR * worldR)
end

function Draw3D:UpdatePrimitives()
    if not self.primitives then return end

    local vp = self.viewProj
    local screenWH = Ext.IMGUI.GetViewportSize()
    local drawScale = screenWH[2] / 1610

    --- @type table<Transform, mat4>
    local transformToMVP = {}

    for _, primitive in ipairs(self.primitives) do
        if transformToMVP[primitive.Transform] then
            goto continue
        end
        local mvp = mul(vp, buildModelMatrix(primitive.Transform)) --[[@as mat4]]
        transformToMVP[primitive.Transform] = mvp
        ::continue::
    end

    for _, primitive in ipairs(self.primitives) do
        local mvp = transformToMVP[primitive.Transform]
        primitive.screenVertices = {}
        local avgZ = 0
        for _, vertex in ipairs(primitive.Vertices) do
            local screenPos, clipPos = project(vertex, mvp, screenWH)
            if not screenPos or not clipPos then break end -- If any vertex is behind the camera, skip this primitive
            avgZ = avgZ + clipPos[3] / clipPos[4]
            table.insert(primitive.screenVertices, {screenPos[1] / drawScale, screenPos[2] / drawScale})

            if primitive.Type == PrimitiveType.Sphere then
               primitive.screenRadius = self:ComputeScreenRadius(primitive.Radius, clipPos[4], primitive.Transform.Scale, screenWH, drawScale)
            end
        end
        primitive.avgZ = avgZ / #primitive.Vertices
    end

    -- cheap z-sorting
    table.sort(self.primitives, function(a, b)
        return a.avgZ < b.avgZ
    end)

    self.dirty = false
end

function Draw3D:Render()
    local win = self.win
    if not win then return end

    if win.Children and #win.Children > 0 then
        win.Children[1]:Destroy()
    end

    if self:HasCameraChanged() then self.dirty = true end
    if self.dirty then
        self:UpdatePrimitives()
    end

    local customDraw = win:AddCustomDraw()
    local drawList = customDraw:CreateDrawList()

    for _, primitive in ipairs(self.primitives) do
        if primitive.Visible then
            local handler = drawHandler[primitive.Type]
            if handler then
                handler(drawList, primitive)
            end
        end
    end
end

function Draw3D:Clear()
    local win = self.win
    if win.Children and #win.Children > 0 then
        win.Children[1]:Destroy()
    end
end

function Draw3D:HasCameraChanged()
    local camera = RBGetCamera()

    if not camera or not camera.Camera then return false end

    local view = camera.Camera.Controller.Camera.ViewMatrix
    local proj = camera.Camera.Controller.Camera.ProjectionMatrix

    local viewDirty = Matrix.__eq(view, self.lastView or {}, 0) == false
    local projDirty = Matrix.__eq(proj, self.lastProj or {}, 0) == false

    if viewDirty or projDirty then
        self.lastView = view
        self.lastProj = proj
        self.viewProj = mul(proj, view) --[[@as mat4]]
        return true
    end

    return false
end

function Draw3D:OnPrimitiveChanged()

end

function Draw3D:MarkDirty()
    self.dirty = true
end

local g_draw3D = Draw3D.new("GlobalDraw3D")

RB_GLOBALS.Draw3D = g_draw3D

RegisterConsoleCommand("rb_draw3d_inspect", function()
    _D(RB_GLOBALS.Draw3D.primitives)
end, " Inspects the Draw3D primitives.")

local drawTimer = nil

function g_draw3D:OnPrimitiveChanged()
    if #self.primitives > 0 then
        if not drawTimer then
            drawTimer = Timer:EveryFrame(function()
                self:Render()
            end)
        end
    else
        if drawTimer then
            Timer:Cancel(drawTimer)
            drawTimer = nil
        end
    end
end