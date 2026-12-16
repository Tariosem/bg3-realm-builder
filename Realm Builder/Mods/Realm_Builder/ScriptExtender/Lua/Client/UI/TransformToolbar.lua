--- @class TransformToolbar
--- @field parent ExtuiTabBar
--- @field EventsToKeybinds table<string, SDLScanCode|string>
--- @field new fun(): TransformToolbar
TransformToolbar = _Class("TransformToolbar")

local INIT_WINDOW_POS = 0.1
local cursorMaxDistance = 100

--- @param entity EntityHandle
local function registerScenery(entity)
    if not entity or not entity.Scenery then
        return
    end

    local guid = entity.Scenery.Uuid
    
    if NearbyMap.GetRegisteredScenery(guid) then return end
    NearbyMap.RegisterScenery(entity)
end

--- @generic T
--- @param keys T[]
--- @return table<T, integer>
local function buildLookupTable(keys)
    local lookup = {}
    for i, key in ipairs(keys) do
        lookup[key] = i
    end
    return lookup
end

function TransformToolbar:__init()
    self.Subscriptions = {}
    self.Selecting = {}
    self.BindPopupCache = {}
    self.BindPopupRenderer = {}
    self.Ignore = {
        Character = false,
        Scenery = false,
    }

    local inputStateLookup = {
        MultiSelecting = "Ctrl",
    }
    local ref = InputEvents.GetGlobalInputStatesRef()
    self.InputStates = setmetatable({}, {
        __index = function(t, k)
            local stateKey = inputStateLookup[k]
            if stateKey and ref[stateKey] ~= nil then
                return ref[stateKey]
            end
            return nil
        end
    })

    self:RegisterKeyInputEvents()

end

local pieMenu = Ext.Require("Client/UI/Elements/Custom/PieMenu.lua").new("Snap") --[[@as PieMenu]]
function TransformToolbar:RegisterKeyInputEvents()
    if self.Registered then return end
    self.Registered = true

    local function singleSelect()
        local cameraRay = ScreenToWorldRay()
        if not cameraRay then
            Warning("Can't get camera ray.")
            return
        end

        local hits = cameraRay:IntersectAll(cursorMaxDistance)
        local guid = nil

        for cnt, hit in pairs(hits) do
            local entity = hit.Target
            if not entity then goto continue end
            guid = entity and entity.Uuid and entity.Uuid.EntityUuid

            if not guid and entity and entity.Scenery and entity.Scenery.Uuid then
                guid = entity.Scenery.Uuid
                registerScenery(entity)
            end

            if EntityHelpers.IsCharacter(guid) and self.Ignore["Character"] then
                guid = nil
                goto continue
            end

            if NearbyMap.GetRegisteredScenery(guid) and self.Ignore["Scenery"] then
                guid = nil
                goto continue
            end

            if guid and not MovableProxy.CreateByGuid(guid) then
                guid = nil
                goto continue
            end

            if guid then
                break
            end

            ::continue::
        end

        if guid and guid ~= "" then
            if self.InputStates.MultiSelecting then
                local proxies = {}
                local selectingLookUp = buildLookupTable(self.Selecting)
                if selectingLookUp[guid] then
                    table.remove(self.Selecting, selectingLookUp[guid])
                else
                    table.insert(self.Selecting, guid)
                end

                for _, selGuid in pairs(self.Selecting) do
                    local proxy = MovableProxy.CreateByGuid(selGuid)
                    if proxy then
                        table.insert(proxies, proxy)
                    end
                    ::continue::
                end

                RB_GLOBALS.TransformEditor:Select(proxies)
            else
                self.Selecting = {}
                local proxy = MovableProxy.CreateByGuid(guid)
                if RB_GLOBALS.TransformEditor.Target and #RB_GLOBALS.TransformEditor.Target == 1 and RB_GLOBALS.TransformEditor.Target[1] == proxy then
                    RB_GLOBALS.TransformEditor:Select({})
                else
                    RB_GLOBALS.TransformEditor:Select({proxy})
                end
            end
        else
        end
    end

    local restrainOpening = function(e)
        return self.TopToolBar and self.TopToolBar.Open
    end
    local restrainInCharacterCreation = function(e)
        return not IsInCharacterCreationMirror()
    end

    local restrains = {
        restrainOpening,
        restrainInCharacterCreation,
    }

    local ttMod = KeybindManager:CreateModule("TransformToolbar")
    local buMod = KeybindManager:CreateModule("BindUtility")

    self.KeybindModule = ttMod
    self.BindUtilityModule = buMod
    self:RegisterTransformEditorEvents()

    for _, restrain in ipairs(restrains) do
        ttMod:AddModuleCondition(restrain)
        buMod:AddModuleCondition(restrain)
    end

    local realSelectSub = InputEvents.SubscribeKeyAndMouse(function (e)
        if e.Event ~= "KeyDown" or e.Repeat then return end
        for _, restrain in ipairs(restrains) do
            if not restrain(e) then
                return
            end
        end
        local modEvent = ttMod:GetKeyByEvent("Select")

        if not modEvent then
            return
        end
        if e.Key ~= modEvent.Key then return end

        singleSelect()
    end)

    ttMod:RegisterEvent("Select", function(e)
        --if e.Event ~= "KeyDown" or e.Repeat then return end
        --singleSelect()
    end, "Ignore Modifiers")


    ttMod:RegisterEvent("ClearSelection", function(e)
        if e.Event ~= "KeyDown" then return end
        RB_GLOBALS.TransformEditor:Clear()
        self.Selecting = {}
    end)

    ttMod:RegisterEvent("Duplicate", function(e)
        if e.Event ~= "KeyDown" then return end
        if not RB_GLOBALS.TransformEditor.Target or #RB_GLOBALS.TransformEditor.Target == 0 then return end

        local targets = {}
        for _, proxy in pairs(RB_GLOBALS.TransformEditor.Target) do
            if proxy.Guid then
                table.insert(targets, proxy.Guid)
            end
        end

        Commands.DuplicateCommand(targets)
    end)

    ttMod:RegisterEvent("DeleteSelection", function(e)
        if e.Event ~= "KeyDown" then return end
        if not RB_GLOBALS.TransformEditor.Target or #RB_GLOBALS.TransformEditor.Target == 0 then return end
        local targets = {}
        for _, proxy in pairs(RB_GLOBALS.TransformEditor.Target) do
            if proxy.Guid then
                table.insert(targets, proxy.Guid)
            end
        end
        if #targets == 0 then return end

        Commands.DeleteCommand(targets)
    end)


    ttMod:RegisterEvent("OpenNearbyPopup", function(e)
        if e.Event ~= "KeyDown" then return end
        self:CreateNearbyPopup()
    end, GetLoca("Select entities that are behind others."))

    ttMod:RegisterEvent("Move3DCursor", function(e)
        if e.Event ~= "KeyDown" then return end
        if not self.Cursor then
            self:CreateCursor()
            return
        end
        self:MoveCursor()
    end, GetLoca("Move the 3D cursor to the picking position."))

    --- @return RB_MovableProxy[]
    local function getSelection()
        return RB_GLOBALS.TransformEditor.Target or {}
    end

    --- @return boolean
    local function itemCursorExist()
        return self.Cursor and EntityHelpers.EntityExists(self.Cursor)
    end

    --- @return RB_MovableProxy?
    local function getCursor()
        if not self.Cursor then
            local c = _C()
            local mP = MovableProxy.CreateByGuid(c.Uuid.EntityUuid)
            return mP
        elseif Ext.Entity.Get(self.Cursor) then
            return MovableProxy.CreateByGuid(self.Cursor)
        end
    end

    local div = Ext.Math.Div
    local add = Ext.Math.Add
    local sub = Ext.Math.Sub

    --- @type PieMenuOption[]
    local pies = {
        {
            Text = "Cursor to Selected",
            Callback = function (self, menu)
                if not itemCursorExist() then return end
                local cursor = getCursor()
                if not cursor then return end
                local selection = getSelection()
                if #selection == 0 then return end

                --- @type number[]|number
                local center = {0, 0, 0}
                for _, proxy in pairs(selection) do
                    local pos = proxy:GetWorldTranslate()
                    center = add(center, pos)
                end
                center = div(center, #selection)
                
                Commands.SetTransform({cursor}, {Translate = selection[#selection]:GetWorldTranslate()})
            end
        },
        {
            Text = "Cursor to Active",
            Callback = function (self, menu)
                if not itemCursorExist() then return end
                local cursor = getCursor()
                if not cursor then return end
                local selection = getSelection()
                if #selection == 0 then return end

                Commands.SetTransform({cursor}, {Translate = selection[#selection]:GetWorldTranslate()})
            end
        },
        {
            Text = "Cursor to Controlled",
            Callback = function (self, menu)
                if not itemCursorExist() then return end
                local cursor = getCursor()
                if not cursor then return end
                local controlled = _C()
                local controlledProxy = MovableProxy.CreateByGuid(controlled.Uuid.EntityUuid)
                if not controlledProxy then return end

                Commands.SetTransform({cursor}, {Translate = controlledProxy:GetWorldTranslate()})
            end
        },
        {
            Text = "Selection to Cursor",
            Callback = function (self, menu)
                local cursor = getCursor()
                if not cursor then return end
                local selection = getSelection()
                local cursorPos = cursor:GetWorldTranslate()

                Commands.SetTransform(selection, { Translate = cursorPos })
            end
        },
        {
            Text = "Selection to Cursor (Keep Offset)",
            Callback =function (self, menu)
                local cursor = getCursor()
                if not cursor then return end
                local selection = getSelection()
                local center = {0, 0, 0} --[[@as number[] ]]

                --- @type table<RB_MovableProxy, vec3>
                local selectionPos = {}
                local offsets = {}
                for _, proxy in pairs(selection) do
                    local pos = proxy:GetWorldTranslate()
                    selectionPos[proxy] = pos
                    center = add(center, pos) --[[@as number[] ]]
                end

                center = div(center, #selection) --[[@as number[] ]]

                for proxy, pos in pairs(selectionPos) do
                    offsets[proxy] = sub(pos, center)
                end

                local cursorPos = cursor:GetWorldTranslate()

                local setTransformCommands = {}
                for proxy, offset in pairs(offsets) do
                    local newPos = add(cursorPos, offset)
                    setTransformCommands[proxy] = { Translate = newPos }
                end

                Commands.SetTransformSeparate(selection, setTransformCommands)
            end
        },
        {
            Text = "Selection to Active",
            Callback = function (self, menu)
                local selection = getSelection()
                if #selection == 0 then return end
                local active = selection[#selection]
                local activePos = active:GetWorldTranslate()

                Commands.SetTransform(selection, { Translate = activePos })
            end
        }
    }

    pieMenu:AddOptions(pies)

    ttMod:RegisterEvent("SnapPieMenu", function (e)
        if e.PreventAction then e:PreventAction() end
        if e.Repeat then return end
        if pieMenu:IsPicking() then
            pieMenu:End()
        elseif e.Event == "KeyDown" then
            pieMenu:Start()
        end
    end, "Open the snap pie menu.")

    --- in case user release the modifier key while pie menu is open
    InputEvents.SubscribeKeyInput({}, function(e)
        if e.Event ~= "KeyUp" then return end
        if not pieMenu:IsPicking() then return end
        if tostring(e.Key) == tostring(ttMod:GetKeyByEvent("SnapPieMenu").Key) then
            if e.PreventAction then e:PreventAction() end
            pieMenu:End()
        end
    end)

    ttMod:RegisterEvent("SnapToGround", function (e)
        if e.Event ~= "KeyDown" then return end
        if not RB_GLOBALS.TransformEditor.Target or #RB_GLOBALS.TransformEditor.Target == 0 then return end

        local targets = {}

        for _, proxy in pairs(RB_GLOBALS.TransformEditor.Target or {}) do
            if proxy.Guid then
                table.insert(targets, proxy)
            end
        end

        Commands.SnapToGround(targets)
    end)

    buMod:RegisterEvent("BindTo", function(e)
        if e.Event ~= "KeyDown" then return end
        if not RB_GLOBALS.TransformEditor.Target or #RB_GLOBALS.TransformEditor.Target == 0 then return end
        local parent = PickingUtils.GetPickingGuid()
        if not parent or parent == "" then
            Debug("No valid target to bind to")
            return
        end
        local targets = {}

        for _, proxy in pairs(RB_GLOBALS.TransformEditor.Target) do
            if proxy.Guid then
                table.insert(targets, proxy.Guid)
            end
        end

        Commands.Bind(targets, parent)
    end)

    buMod:RegisterEvent("Unbind", function(e)
        if e.Event ~= "KeyDown" then return end
        if not RB_GLOBALS.TransformEditor.Target or #RB_GLOBALS.TransformEditor.Target == 0 then return end

        local targets = {}
        for _, proxy in pairs(RB_GLOBALS.TransformEditor.Target) do
            if proxy.Guid then
                table.insert(targets, proxy.Guid)
            end
        end

        Commands.Unbind(targets)
    end)

    buMod:RegisterEvent("BindPopup", function(e)
        if e.Event ~= "KeyDown" then return end
        local targets = {}


        for _, proxy in pairs(RB_GLOBALS.TransformEditor.Target or {}) do
            if proxy.Guid then
                table.insert(targets, proxy.Guid)
            end
        end

        if #targets == 0 then
            targets = { PickingUtils.GetPickingGuid() }
        end

        for guid, popup in pairs(self.BindPopupCache or {}) do
            popup:Dismiss()
        end

        for _, guid in ipairs(targets) do
            self:CreateBindPopup(guid, true)
        end
    end)

    local function registerToggleEvent(eventName, field, mod)
        local channel = NetChannel.SetAttributes

        mod:RegisterEvent(eventName, function(e)
            if e.Event ~= "KeyDown" then return end
            if not RB_GLOBALS.TransformEditor.Target or #RB_GLOBALS.TransformEditor.Target == 0 then return end
            local targets = {}
            for _, proxy in pairs(RB_GLOBALS.TransformEditor.Target) do
                if proxy.Guid then
                    table.insert(targets, proxy.Guid)
                end
            end
            local params = { Guid = targets, Attributes = {}, Type = "SetAttributes" }
            params.Attributes[field] = "Flip"
            channel:SendToServer(params)

            HistoryManager:PushCommand({
                Undo = function() channel:SendToServer(params) end,
                Redo = function() channel:SendToServer(params) end,
                Description = "Toggle " .. field,
            })
        end)
    end
    
    registerToggleEvent("ToggleVisibility", "Visible", ttMod)
    registerToggleEvent("ToggleGravity", "Gravity", ttMod)

    ttMod:RegisterEvent("Undo", function(e)
        if e.Event ~= "KeyDown" then return end
        HistoryManager:Undo()
    end)

    ttMod:RegisterEvent("Redo", function(e)
        if e.Event ~= "KeyDown" then return end
        HistoryManager:Redo()
    end)

    self:SetupBoxSelect()
end

function TransformToolbar:RegisterTransformEditorEvents()
    local globalEditor = RB_GLOBALS.TransformEditor
    local teMod = KeybindManager:CreateModule("TransformEditor")

    globalEditor.OnAction = function(sel, action)
        if not self.OperatorInput then return end
        self.OperatorInput.Text = action or ""
    end

    teMod:AddModuleCondition(function(e)
        return globalEditor.Disabled ~= true
    end)
    teMod:AddModuleCondition(function(e)
        return globalEditor.Target and #globalEditor.Target > 0 or false
    end)

    teMod:RegisterEvent("Rotate", function(e)
        if e.Event == "KeyDown" then
            globalEditor:SetMode("Rotate")
        end
    end)

    teMod:RegisterEvent("Grab", function(e)
        if e.Event == "KeyDown" then
            globalEditor:SetMode("Translate")
        end
    end)

    teMod:RegisterEvent("Scale", function(e)
        if e.Event == "KeyDown" then
            globalEditor:SetMode("Scale")
        end
    end)

    teMod:RegisterEvent("CycleMode", function(e)
        if e.Event == "KeyDown" then
            globalEditor:CycleMode()
        end
    end)

    self.Subscriptions["ResetTransform"] = InputEvents.SubscribeKeyInput({}, function(e)
        if not globalEditor.Target or #globalEditor.Target == 0 then return end
        if globalEditor.GizmoDragging then return end
        if e.Event ~= "KeyDown" then return end

        if not (e.Modifiers and e.Modifiers == "LAlt") then return end

        local resetTransform = {}
        if e.Key == teMod:GetKeyByEvent("Rotate").Key then resetTransform.RotationQuat = { 0, 0, 0, 1 } end
        if e.Key == teMod:GetKeyByEvent("Grab").Key then
            resetTransform.Translate = { RBGetPosition(
                RBGetHostCharacter()) }
        end
        if e.Key == teMod:GetKeyByEvent("Scale").Key then resetTransform.Scale = { 1, 1, 1 } end

        Commands.SetTransform(globalEditor.Target or {}, resetTransform)
    end)
end

local bruteForceBlacklist = {
    [RB_BEAM_ITEM_FX] = true,
}
for _, id in pairs(GIZMO_ITEM_IDS) do
    bruteForceBlacklist[id] = true
end

local boxSelector = Ext.Require("Client/Editor/BoxSelector.lua") --[[@as BoxSelector]]
function TransformToolbar:SetupBoxSelect()
    boxSelector:Init()
    local function onSelectEnd() end
    

    self.KeybindModule:RegisterEvent("BoxSelect", function(e)
        if e.Repeat then return end

        if e.Event == "KeyDown" then
            boxSelector:Start()
        else
            onSelectEnd()
        end
    end)

    function onSelectEnd()
        if not boxSelector then return end
        local returnEntities = boxSelector:End() or {}
        local proxies = {}

        local guids = {}
        
        for _, entity in pairs(returnEntities) do
            local guid = entity.Uuid and entity.Uuid.EntityUuid
            if guid and not RB_FlagHelpers.HasFlag(guid, "IsGizmo") then

                if entity.GameObjectVisual then
                    local rootTemplate = entity.GameObjectVisual.RootTemplateId
                    if bruteForceBlacklist[rootTemplate] then
                        goto continue
                    end
                end
                table.insert(guids, guid)
            elseif entity.Scenery then
                local sceneryGuid = entity.Scenery.Uuid
                if sceneryGuid then
                    registerScenery(entity)
                    table.insert(guids, sceneryGuid)
                end
            end

            ::continue::
        end

        if not self.InputStates.MultiSelecting then self.Selecting = {} end
        local selectingLookUp = buildLookupTable(self.Selecting)

        for _, guid in pairs(guids) do
            if selectingLookUp[guid] then
                table.remove(self.Selecting, selectingLookUp[guid])
            else
                table.insert(self.Selecting, guid)
            end
        end

        for _, selGuid in ipairs(self.Selecting) do
            if self.Ignore["Character"] and EntityHelpers.IsCharacter(selGuid) then
                goto continue
            end
            if self.Ignore["Scenery"] and NearbyMap.GetRegisteredScenery(selGuid)  then
                goto continue
            end
            if self.Ignore["NonSpawned"] and not EntityStore.IsSpawned(selGuid) then
                goto continue
            end

            local proxy = MovableProxy.CreateByGuid(selGuid)
            if proxy then
                table.insert(proxies, proxy)
            end
            ::continue::
        end

        RB_GLOBALS.TransformEditor:Select(proxies)
    end

    local antiModifier = InputEvents.SubscribeKeyAndMouse(function(e)
        local boxSelectKeybinding = self.KeybindModule:GetKeyByEvent("BoxSelect")
        if not boxSelectKeybinding then return end
        if not boxSelector:IsSelecting() then return end
        if e.Key == boxSelectKeybinding.Key and e.Event == "KeyUp" then
            onSelectEnd()
        end
    end)
end

function TransformToolbar:Render()
    self:RenderTopBar()
    self:RenderConfigMenu()
end

function TransformToolbar:RenderTopBar()
    local screenWidth, screenHeight = UIHelpers.GetScreenSize()
    local windowSize = { screenWidth * 0.6, 80 * SCALE_FACTOR }
    local windowPos = { screenWidth * INIT_WINDOW_POS, 0 }
    local panel = WindowManager.RegisterWindow("generic", "RB Transform ToolBar", windowPos, windowSize)
    self.TopToolBar = panel
    self.panel = panel

    panel.OnClose = function()
        RB_GLOBALS.TransformEditor:Clear()
        self.Selecting = {}
        self.KeybindConfigWindow.Open = false
        self.BindManagerWindow.Open = false
        self:ClearSubscriptions()
    end

    panel.NoResize = true
    panel.NoMove = true
    panel.NoTitleBar = true

    local topAlignedTable = ImguiElements.AddCenterAlignTable(panel, "TopBar")
    topAlignedTable.ColumnDefs[3] = { WidthFixed = true }

    local row = topAlignedTable:AddRow()
    local leftCell = row:AddCell()
    local centerCell = row:AddCell()
    local rightCell = row:AddCell()

    local closeButton = rightCell:AddImageButton("CloseTransformToolbar", RB_ICONS.X_Square, IMAGESIZE.FRAME)
    closeButton.OnClick = function()
        self:Toggle()
    end
    closeButton.Tint = { 1, 1, 1, 0.8 }
    closeButton:SetColor("Button", ColorUtils.HexToRGBA("C24B0000"))
    closeButton:SetColor("ButtonHovered", ColorUtils.HexToRGBA("96920000"))
    closeButton:SetColor("ButtonActive", ColorUtils.HexToRGBA("C24B0000"))

    local openKeybindConfig = leftCell:AddButton("Configs")
    openKeybindConfig.OnClick = function()
        if self.KeybindConfigWindow then
            self.KeybindConfigWindow.Open = true
        end
    end

    local operatorInput = leftCell:AddInputText("Numeric Input")
    operatorInput.ReadOnly = true
    operatorInput.Disabled = true
    operatorInput.SameLine = true
    operatorInput.IDContext = "TransformOperatorInput"
    local hintText = GetLoca("Input any number key when dragging gizmo to start")
    operatorInput.Hint = hintText
    local inputTooltip = operatorInput:Tooltip()
    inputTooltip:AddSeparatorText("Numeric Input"):SetStyle("SeparatorTextAlign", 0.5, 0)
    inputTooltip:AddBulletText("G/R/L: ")
    inputTooltip:AddText("Switch to Move/Rotate/Scale mode")
    inputTooltip:AddBulletText("X/Y/Z: ")
    inputTooltip:AddText("Constrain to X/Y/Z axis")
    inputTooltip:AddBulletText("Shift + '-' :")
    inputTooltip:AddText("Toggle negative number input")
    inputTooltip:AddBulletText("Enter | LMB :")
    inputTooltip:AddText("Confirm the operation")
    inputTooltip:AddBulletText("Esc | RMB :")
    inputTooltip:AddText("Cancel the operation")

    self.OperatorInput = operatorInput

    local spaceCombo = centerCell:AddCombo("Orientation")
    spaceCombo.ItemWidth = 300 * SCALE_FACTOR
    local indexToMode = {
        "World",
        "Local",
        "View",
        "Parent",
        "Cursor",
        "Active",
    }
    local localizedMode = {
        GetLoca("Global"),
        GetLoca("Local"),
        GetLoca("View"),
        GetLoca("Parent"),
        GetLoca("3D Cursor"),
        GetLoca("Active Element"),
    }
    centerCell:AddDummy(30 * SCALE_FACTOR, 1).SameLine = true
    local pivotCombo = centerCell:AddCombo("Pivot")
    pivotCombo.ItemWidth = 300 * SCALE_FACTOR
    local indexToPivot = {
        "Individual",
        "Median",
        "Cursor",
        "Active",
    }
    local localizedPivot = {
        GetLoca("Individual Origins"),
        GetLoca("Median Point"),
        GetLoca("3D Cursor"),
        GetLoca("Active Element"),
    }
    pivotCombo.Options = localizedPivot
    pivotCombo.SelectedIndex = table.find(indexToPivot, RB_GLOBALS.TransformEditor.PivotMode) - 1
    pivotCombo.SameLine = true
    pivotCombo.OnChange = function(e)
        local mode = indexToPivot[e.SelectedIndex + 1]
        RB_GLOBALS.TransformEditor:SetPivotMode(mode)
    end
    self.pivotCombo = pivotCombo

    spaceCombo.Options = localizedMode
    spaceCombo.SelectedIndex = table.find(indexToMode, RB_GLOBALS.TransformEditor.Space) - 1
    spaceCombo.OnChange = function(e)
        local mode = indexToMode[e.SelectedIndex + 1]
        RB_GLOBALS.TransformEditor:SetSpace(mode)
    end
    self.spaceCombo = spaceCombo
    self.GetCurrentSpace = function()
        return indexToMode[spaceCombo.SelectedIndex + 1]
    end


end

function TransformToolbar:RenderConfigMenu()
    local panel = WindowManager.RegisterWindow("generic", "Key Bind", { 0, 0 }, { 0, 0 })
    self.KeybindConfigWindow = panel

    panel.Open = false

    panel.AlwaysAutoResize = true
    panel.Closeable = true
    panel.NoTitleBar = true

    local closeSel = panel:AddSelectable("Transform Tool Configs")
    closeSel.Selected = true
    closeSel:SetColor("HeaderHovered", ColorUtils.HexToRGBA("96920000"))
    closeSel:SetColor("Header", ColorUtils.HexToRGBA("C24B0000"))
    closeSel.OnClick = function()
        panel.Open = false
        closeSel.Selected = true
    end

    local aligned = ImguiElements.AddAlignedTable(panel)

    local barPos = aligned:AddSliderWithStep("Toolbar Position", 0.5, 0, 1, 0.01, false)
    barPos.OnChange = function(e)
        local toolbarBar = self.TopToolBar
        local screenWidth, screenHeight = UIHelpers.GetScreenSize()
        local windowSize = toolbarBar.LastSize[1]
        local freeSpace = screenWidth - windowSize
        local u = e.Value[1]
        local pos = MathUtils.Clamp(u, 0, 1)
        local actuallPos = freeSpace * pos
        local windowPos = { actuallPos, 0 }
        if self.TopToolBar then
            self.TopToolBar:SetPos(windowPos)
        end
    end

    local boxSelectFarSlider = aligned:AddSliderWithStep("Box Select Far Plane",  20, 10, 100, 1, false)
    boxSelectFarSlider.OnChange = function ()
        boxSelector.Far = boxSelectFarSlider.Value[1]
    end

    local boxSelectDebug = aligned:AddCheckbox("Box Select Debug")
    boxSelectDebug.OnChange = function ()
        boxSelectDebug.Checked = boxSelector:ToggleDebug()
    end
    boxSelectDebug.Visible = false

    local onlySpawnedCheck = aligned:AddCheckbox("Only Select Spawned When Box Selecting")
    onlySpawnedCheck.Checked = self.OnlySelectSpawned or false
    onlySpawnedCheck.OnChange = function(e)
        self.Ignore["NonSpawned"] = e.Checked
    end

    local ignoreScenerySel = aligned:AddCheckbox("Ignore Scenery When Selecting")
    ignoreScenerySel.Checked = self.Ignore["Scenery"] or false
    ignoreScenerySel.OnChange = function(e)
        self.Ignore["Scenery"] = e.Checked
    end

    local ignoreCharacterSel = aligned:AddCheckbox("Ignore Characters When Selecting")
    ignoreCharacterSel.Checked = self.Ignore["Character"] or false
    ignoreCharacterSel.OnChange = function(e)
        self.Ignore["Character"] = e.Checked
    end

    self:RenderOtherConfigOptions(panel)
end

--- @param panel ExtuiWindow
function TransformToolbar:RenderOtherConfigOptions(panel)
    local sep = panel:AddSeparatorText("Other Options")

    local leftA = panel:AddTable("LeftAlign", 2)
    leftA.ColumnDefs[1] = { WidthFixed = true }
    leftA.ColumnDefs[2] = { WidthStretch = true }

    local row1 = leftA:AddRow()
    local row2 = leftA:AddRow()

    row1:AddCell():AddText("Move Step")
    local stepSlider = ImguiElements.AddSliderWithStep(row1:AddCell(), "Step", 1, 0.1, 3, 0.05)
    stepSlider.OnChange = function(e)
        if not RB_GLOBALS.TransformEditor.Gizmo then return end
        RB_GLOBALS.TransformEditor.Gizmo.Step = e.Value[1]
    end

    row2:AddCell():AddText("Gizmo Size")
    local gizmoSizeSlider = ImguiElements.AddSliderWithStep(row2:AddCell(), "Gizmo Size", 0.1, 0.01, 2, 0.01)
    gizmoSizeSlider.OnChange = function(e)
        local editor = RB_GLOBALS.TransformEditor
        if editor.Gizmo then
            editor.Gizmo:SetScale(e.Value[1])
            editor.Gizmo:Visualize()
        end
    end
end

function TransformToolbar:CreateBindPopup(guid, showImmediately)
    local notif = self.BindPopupCache[guid] or Notification.new(RBGetName(guid))

    local screenWidth, screenHeight = UIHelpers.GetScreenSize()
    local camera = RBGetCamera()
    local pivot = WorldToScreenPoint({ RBGetPosition(guid) }, camera, screenWidth, screenHeight)

    if not self.BindPopupCache[guid] then
        self.BindPopupCache[guid] = notif
    else
        if showImmediately then
            notif:Show(notif.name, self.BindPopupRenderer[guid])
        end
        return self.BindPopupRenderer[guid]
    end
    
    if not pivot then pivot = { screenWidth / 2, screenHeight / 2 } end
    pivot = { pivot[1] / screenWidth, pivot[2] / screenHeight }
    notif.NoAnimation = true
    notif.AutoFadeOut = false
    notif.Pivot = pivot
    notif.Moveable = true

    ---@param panel ExtuiTreeParent
    local function render(panel)
        local tab = panel:AddTable("BindPopup", 2)
        tab.ColumnDefs[1] = { WidthFixed = true }
        tab.ColumnDefs[2] = { WidthStretch = true }
        local row1 = tab:AddRow()
        local left = row1:AddCell()

        left:AddText("Bind To:")

        local info = EntityStore:GetBindInfo(guid) or {}
        local curParent = info and info.BindParent or nil
        local image = left:AddImage(RBGetIcon(curParent), IMAGESIZE.SMALL)
        image.SameLine = true

        local right = row1:AddCell()
        local nearByCombo = NearbyCombo.new(right)
        nearByCombo.HideImage = true
        local excludeEntites = {
            [guid] = true,
        }
        nearByCombo.ExcludeEntries = excludeEntites
        nearByCombo:SetSelected(curParent)
        nearByCombo.OnChange = function(sel, selectedGuid, displayName)
            if not selectedGuid or selectedGuid == "" then return end
            Commands.Bind({ guid }, selectedGuid)
        end

        local snapButton = right:AddButton("Snap To Parent")
        snapButton.SameLine = true
        snapButton.OnClick = function()
            local proxy = MovableProxy.CreateByGuid(guid)
            if not proxy then return end
            Commands.SnapToParent({ proxy }, false, true)
        end
        snapButton.OnRightClick = function()
            local proxy = MovableProxy.CreateByGuid(guid)
            if not proxy then return end
            Commands.SnapToParent({ proxy }, true, false)
        end
        snapButton:Tooltip():AddText("Left Click: Snap Position\nRight Click: Snap Rotation")


        local unbindButton = panel:AddButton("Unbind")
        unbindButton.OnClick = function()
            Commands.Unbind({ guid })
            nearByCombo.SelectedIndex = -1
            image:Destroy()
            image = left:AddImage(RBGetIcon(), IMAGESIZE.SMALL)
            image.SameLine = true
        end

        local function addBindCheckbox(label, field)
            local checked = info[field]
            local checkbox = panel:AddCheckbox(label, checked)
            checkbox.OnChange = function(e)
                local newValue = e.Checked
                local attr = { [field] = newValue }
                NetChannel.Bind:SendToServer({ Type = "SetAttributes", Guid = { guid }, Attributes = attr })
                info[field] = newValue
                HistoryManager:PushCommand({
                    Undo = function()
                        local undoValue = not e.Checked
                        NetChannel.Bind:SendToServer({ Type = "SetAttributes", Guid = { guid }, Attributes = { [field] = undoValue } })
                        info[field] = undoValue
                    end,
                    Redo = function()
                        NetChannel.Bind:SendToServer({ Type = "SetAttributes", Guid = { guid }, Attributes = attr })
                        info[field] = newValue
                    end,
                    Description = "Set Bind " .. field,
                })
            end
            checkbox.SameLine = true
            return checkbox
        end


        local lookAtCheck = addBindCheckbox("Keep Looking At", "KeepLookingAt")
        local followCheck = addBindCheckbox("Follow Parent", "FollowParent")

        local markerSelector = panel:AddPopup("Select Marker")

        local selectMarkerTable = markerSelector:AddTable("MarkerSelect", 1)
        selectMarkerTable.BordersInnerH = true
        local markerRow = selectMarkerTable:AddRow()

        local makerMarker = function(mType)
            Commands.AddMarker(guid, mType)
        end
        local allType = {
            "SpotLight",
            "PointLight",
        }

        for _, mType in ipairs(allType) do
            local markerBtn = markerRow:AddCell():AddButton(mType)
            markerBtn.OnClick = function()
                makerMarker(mType)
            end
            markerBtn.SameLine = true
        end

        local addMarkerBtn = panel:AddButton("Add Marker")
        addMarkerBtn.OnClick = function()
            markerSelector:Open()
        end

        local listener
        listener = EntityStore:SubscribeToBindChanges(guid, function(data)
            local ok, err = pcall(function() return lookAtCheck.Checked, followCheck.Checked end)
            if not ok then
                if listener then
                    listener:Unsubscribe()
                    listener = nil
                end
                return
            end
            local d = data
            info = d
            curParent = d.BindParent
            lookAtCheck.Checked = d.KeepLookingAt == true or false
            followCheck.Checked = d.FollowParent == true or false
            nearByCombo:SetSelected(d.BindParent)
            if d.BindParent then
                image:Destroy()
                image = left:AddImage(RBGetIcon(d.BindParent), IMAGESIZE.SMALL)
                image.SameLine = true
            else
                image:Destroy()
                image = left:AddImage(RBGetIcon(), IMAGESIZE.SMALL)
                image.SameLine = true
            end
        end)

        notif.OnDismiss = function()
            if listener then
                listener:Unsubscribe()
                listener = nil
            end
        end
    end

    if showImmediately then
        notif:Show(notif.name, render)
    end

    self.BindPopupRenderer[guid] = render
    return render
end

local function safeGetSceneryName(entity)
    local vres = entity.Visual and entity.Visual.Visual and entity.Visual.Visual.VisualResource
    local displayName = vres and RBStringUtils.GetLastPath(vres.SourceFile) or "Unknown_Scenery"
    return displayName
end

function TransformToolbar:CreateNearbyPopup()
    local nearbyNotif = self.NearbyNotif or Notification.new("Depth Selection")
    self.NearbyNotif = nearbyNotif

    nearbyNotif.InstantDismiss = true
    nearbyNotif.NoAnimation = true
    nearbyNotif.AutoFadeOut = false
    nearbyNotif.Pivot = Vec2.new(PickingUtils.GetCursorPos()) / Vec2.new(UIHelpers.GetScreenSize())
    nearbyNotif.Moveable = true

    NearbyMap.UpdateNearbyMap()

    local hits = ScreenToWorldRay():IntersectAll(cursorMaxDistance) or {}
    --- @type string?
    local selected = nil
    local simpleUnique = {}

    local tempSubs = {}
    ---@param panel ExtuiWindow
    local function render(panel)
        local contextPopup = panel:AddPopup("NearbyEntitiesContextMenu")
        local contextMenu = ImguiElements.AddContextMenu(contextPopup)
        
        --- @type table<string, ExtuiSelectable>
        local guidToNameBtn = {}

        --- @param parent ExtuiTreeParent
        --- @param hit Hit
        local function renderHit(parent, hit)
            local ent = hit.Target
            if not ent then return end

            local guid = ent.Uuid and ent.Uuid.EntityUuid or nil
            local sceneryComp = ent.Scenery

            if not guid then
                if not sceneryComp then return end

                if not ent.Visual or not ent.Visual.Visual then return end

                NearbyMap.RegisterScenery(ent)

                guid = sceneryComp.Uuid
            end

            if simpleUnique[guid] then return end
            simpleUnique[guid] = true

            local icon = RBGetIcon(guid)
            local name = "Unknown"
            if sceneryComp then
                name = safeGetSceneryName(ent)
            else
                name = RBGetName(guid)
            end


            local group = parent:AddGroup(name .. "##" .. guid)
            local iconBtn = group:AddImageButton("Icon##" .. guid, icon, IMAGESIZE.SMALL)
            local nameBtn = group:AddSelectable(name .. "##" .. guid)
            guidToNameBtn[guid] = nameBtn

            nameBtn.SpanAllColumns = false

            local distanceText = GetLoca("Distance") .. ": %.2f"
            local distanceLabel = group:AddText(distanceText:format(hit.Distance))
            distanceLabel:SetColor("Text", ColorUtils.HexToRGBA("C4B5B5B5"))
            distanceLabel.Font = "Tiny"

            iconBtn.OnClick = function()
                local proxy = MovableProxy.CreateByGuid(guid)
                if not proxy then return end
                RB_GLOBALS.TransformEditor:Select({ proxy })
            end

            nameBtn.OnClick = function ()
                selected = guid
                nameBtn.Selected = false
                contextPopup:Open()
                selected = guid
            end

            local onHoverEnter = function ()
                selected = guid
            end

            iconBtn.OnHoverEnter = onHoverEnter
            nameBtn.OnHoverEnter = onHoverEnter

            nameBtn.SameLine = true
            distanceLabel.SameLine = true
        end

        --- @type RB_ContextItem[]
        local contextItems = {
            {
                Label = "Open Entity Tab",
                OnClick = function(selectable)
                    if not selected or selected == "" then return end
                    if not EntityHelpers.EntityExists(selected) then return end
                    local entityTab = EntityTab.new(selected, nil, nil, nil)
                    entityTab:Render()
                end
            },
            {
                Label = "Open Visual Tab",
                OnClick = function(selectable)
                    if not selected or selected == "" then return end
                    local sceneryEnt = NearbyMap.GetRegisteredScenery(selected)
                    if sceneryEnt then
                        local entity = sceneryEnt
                        local visualTab = VisualTab.CreateByEntity(entity)
                        visualTab:Refresh()
                        return
                    end
                    local visualTab = VisualTab.new(selected, RBGetName(selected), nil, nil)
                    visualTab.isAttach = false
                    visualTab:Refresh()
                end
            },
            {
                Label = "Set Target",
                OnClick = function(selectable)
                    if not selected or selected == "" then return end
                    local proxy = nil
                    proxy = MovableProxy.CreateByGuid(selected)
                    if not proxy then return end
                    RB_GLOBALS.TransformEditor:Select({ proxy })
                end,
                Hint = "S",
                HotKey = {
                    Key = "S"
                }
            },
            {
                Label = "Add to Target",
                OnClick = function(selectable)
                    if not selected or selected == "" then return end
                    local proxy = MovableProxy.CreateByGuid(selected)
                    if not proxy then return end
                    RB_GLOBALS.TransformEditor:AddTarget(proxy)
                end,
                Hint = "A",
                HotKey = {
                    Key = "A"
                }
            }
        }

        local hovered = Ext.Enums.GuiItemStatusFlags.HoveredRect
        for _, item in ipairs(contextItems) do
            local sle = contextMenu:AddItemPacked(item)

            if item.HotKey then
                tempSubs[item.Label] = InputEvents.SubscribeKeyAndMouse(function(e)
                    if not selected or selected == "" then return end
                    if not guidToNameBtn[selected] then return end
                    if not ((guidToNameBtn[selected].StatusFlags & hovered) == hovered) then return end
                    if e.Event ~= "KeyDown" then return end
                    

                    item.OnClick(sle)
                end, item.HotKey)
            end
        end

        for _, hit in pairs(hits) do
            renderHit(panel, hit)
        end
    end

    nearbyNotif:Show(nearbyNotif.name, render)
    nearbyNotif.OnDismiss = function()
        
        for _, sub in pairs(tempSubs) do
            sub:Unsubscribe()
        end
        tempSubs = {}
    end
end

local function getCursorTransform(cursorUUID)
    local mouseRay = ScreenToWorldRay()
    if not mouseRay then return end

    local dis = cursorMaxDistance
    local hits = mouseRay:IntersectAll(dis)
    local hit = nil

    for _, h in pairs(hits or {}) do
        local targetUuid = h.Target and h.Target.Uuid and h.Target.Uuid.EntityUuid or nil
        if (not cursorUUID) or (not targetUuid) or (targetUuid ~= cursorUUID) then
            hit = h
            break
        end
    end
    if not hit then return end

    local pos, rot = nil, nil
    if hit then
        pos = hit.Position
        rot = MathUtils.DirectionToQuat(hit.Normal)
    else
        pos = mouseRay:At(dis)
        rot = Quat.new(CameraHelpers.GetCameraRotation())
    end
    return pos, rot
end

function TransformToolbar:CreateCursor(pos, onCreated)
    if self.Cursor and EntityHelpers.EntityExists(self.Cursor) or (self.creatingCursor) then
        return
    end

    if self.Cursor then
        NetChannel.Delete:SendToServer({ Guid = self.Cursor })
    end

    self.creatingCursor = true

    local rot = nil
    if not pos or not rot then
        pos, rot = getCursorTransform()
    end
    rot = rot or Quat.Identity()

    if not pos or not rot then
        self.creatingCursor = false
        return
    end

    NetChannel.Visualize:RequestToServer({
        Type = "Cursor",
        Position = pos,
        Rotation = rot,
        Duration = -1,
    }, function(response)
        for _, viz in pairs(response or {}) do
            self.Cursor = viz
            RB_GLOBALS.TransformEditor.Cursor = self.Cursor
        end
        self.creatingCursor = false
        onCreated = onCreated or function() end
        onCreated()
    end)

    self.CursorTimer = Timer:EveryFrame(function(timerID)
        RB_GLOBALS.TransformEditor.Gizmo.Visualizer:Visualize3DCursor(self.Cursor)
    end)
end

function TransformToolbar:MoveCursor()
    if not self.Cursor or not EntityHelpers.EntityExists(self.Cursor) then
        self:CreateCursor()
        return
    end

    local pos, rot = getCursorTransform(self.Cursor) 
    if not pos or not rot then return end

    NetChannel.SetTransform:RequestToServer({
        Guid = self.Cursor,
        Transforms = {
            [self.Cursor] = {
                Translate = pos,
                RotationQuat = rot,
            }
        }
    }, function()
    end)

    NetChannel.SetAttributes:SendToServer({
        Guid = self.Cursor,
        Attributes = {
            Visible = true,
        }
    })
end

function TransformToolbar:Add()
    local menu = TransformToolbar.new()
    menu:Render()
    return menu
end

function TransformToolbar:Toggle()
    if not self.TopToolBar then return end

    self.TopToolBar.Open = not self.TopToolBar.Open
    local open = self.TopToolBar.Open
    if not open then
        RB_GLOBALS.TransformEditor:HideAndDisableGizmo()
    else
        RB_GLOBALS.TransformEditor:ShowAndEnableGizmo()
    end
end
