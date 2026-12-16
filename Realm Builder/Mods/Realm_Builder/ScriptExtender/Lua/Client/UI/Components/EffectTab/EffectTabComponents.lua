--- @class RB_EffectTabComponents
local effectTabComponents = {}
local effectDragDropFlag = "RB_Effect_DragDrop_Flag"
EffectDragDropFlag = effectDragDropFlag

--- @class RB_EffectDragDropData
--- @field Icon string
--- @field Uuid GUIDSTRING
--- @field EffectName string
--- @field SourceBone string
--- @field TargetBone string
--- @field Bone string
--- @field isMultiEffect boolean
--- @field isLoop boolean
--- @field isBeam boolean
--- @field atPosition boolean
--- @field atObject boolean
--- @field Scale number
--- @field Duration number
--- @field TimeOffset number
--- @field Disabled boolean

RBEffectUtils = RBEffectUtils or {}

--- @param effectEntry RB_Effect
--- @return RB_EffectDragDropData
function RBEffectUtils.CreateEffectDragDropDataFromEffect(effectEntry)
    --- @type RB_EffectDragDropData
    local dragDropData = {
        Icon = effectEntry.Icon,
        Uuid = effectEntry.Uuid,
        EffectName = effectEntry.EffectName,
        isMultiEffect = effectEntry.isMultiEffect or false,
        isLoop = effectEntry.isLoop or false,
        isBeam = effectEntry.isBeam or false,
        SourceBone = effectEntry.SourceBone or "",
        TargetBone = effectEntry.TargetBone or "",
        Bone = effectEntry.SourceBone or effectEntry.TargetBone or "",
    }

    return dragDropData
end

--- @param effectEntry RB_EffectDragDropData
--- @return RB_EffectPlayData
function RBEffectUtils.PlayEffectDragDropData(effectEntry)
    --- @type RB_EffectPlayData
    local playData = {
        FxName = effectEntry.Uuid,
        SourceBone = effectEntry.SourceBone,
        TargetBone = effectEntry.TargetBone,
        Scale = effectEntry.Scale or 1.0,
        Duration = effectEntry.Duration,
        TimeOffset = effectEntry.TimeOffset,
        Flags = {
            PlayLoop = effectEntry.isLoop,
            PlayBeamEffect = effectEntry.isBeam,
            PlayAtPosition = effectEntry.atPosition,
            PlayAtPositionAndRotation = effectEntry.atObject
        }
    }

    return playData
end

local getName = RBGetName
local getIcon = RBGetIcon
local nameCache = {}
local iconCache = {}

local function makeCache(obj)
    for guid, guids in pairs(obj) do
        nameCache[guid] = getName(guid)
        iconCache[guid] = getIcon(guid) or RB_ICONS.Box
        for _, targetGuid in ipairs(guids) do
            nameCache[targetGuid] = getName(targetGuid)
            iconCache[targetGuid] = getIcon(targetGuid) or RB_ICONS.Box
        end
    end
end

--- @param parent RB_UI_Tree
--- @param obj table<GUIDSTRING, GUIDSTRING[]> -- [casterGUID] -> targetGUID[]
function effectTabComponents:AddCasterTargetSelector(parent, obj)
    local tab = parent:AddTable("##" .. parent.Label, 2)
    local row = tab:AddRow()
    local leftCell = row:AddCell()
    local leftAligned = ImguiElements.AddAlignedTable(leftCell)
    local rightCell = row:AddCell()
    tab.ColumnDefs[1] = { WidthStretch = true }
    tab.ColumnDefs[2] = { WidthStretch = true }
    tab.BordersInnerV = true

    local caution = rightCell:AddText("Selected Caster -> Target Pairs")
    caution.Font = "Tiny"
    caution:SetColor("Text", {0.5, 0.5, 0.5, 1})
    local caution = rightCell:AddText("(Click to Remove)")
    caution.Font = "Tiny"
    caution:SetColor("Text", {0.5, 0.5, 0.5, 1})

    local function updatePresentation()
        ImguiHelpers.DestroyAllChildren(rightCell)
        local caution = rightCell:AddText("Selected Caster -> Target Pairs")
        caution.Font = "Tiny"
        caution:SetColor("Text", {0.5, 0.5, 0.5, 1})
        local caution = rightCell:AddText("(Click to Remove)")
        caution.Font = "Tiny"
        caution:SetColor("Text", {0.5, 0.5, 0.5, 1})

        makeCache(obj)

        for casterGuid, targetGuids in RBUtils.SortedPairs(obj, function (a, b)
            local nameA = nameCache[a] or a
            local nameB = nameCache[b] or b
            return nameA < nameB
        end) do
            local casterName = nameCache[casterGuid] or casterGuid
            local casterIcon = iconCache[casterGuid] or RB_ICONS.Box


            for i, targetGuid in RBUtils.SortedPairs(targetGuids, function (a, b)
                local nameA = nameCache[a] or a
                local nameB = nameCache[b] or b
                return nameA < nameB
            end) do
                local group = rightCell

                local sel = group:AddSelectable("##" .. casterGuid .. "->" .. targetGuid .. i)
                sel.AllowOverlap = true
                local casterNameLabel = group:AddText(casterName)
                local casterIconBtn = group:AddImage(casterIcon, IMAGESIZE.FRAME)
                casterNameLabel.SameLine = true
                casterIconBtn.SameLine = true

                local toLabel = group:AddText(" -> ")
                toLabel.SameLine = true

                local targetName = nameCache[targetGuid] or targetGuid
                local targetIcon = iconCache[targetGuid] or RB_ICONS.Box

                local targetNameLabel = group:AddText(targetName)
                local targetIconBtn = group:AddImage(targetIcon, IMAGESIZE.FRAME)
                targetNameLabel.SameLine = true
                targetIconBtn.SameLine = true


                sel.OnClick = function ()
                    obj[casterGuid] = obj[casterGuid] or {}
                    table.remove(obj[casterGuid], i)
                    if #obj[casterGuid] == 0 then
                        obj[casterGuid] = nil
                    end
                    updatePresentation()
                end
            end
        end

    end

    local selectedCasterGroup = leftAligned:AddGroup("Caster")
    local selectedCaster = nil
    local function updateSelectedCaster(guid)
        selectedCaster = guid
        ImguiHelpers.DestroyAllChildren(selectedCasterGroup)
        if not selectedCaster or not RBUtils.IsUuidShape(guid) then
            local imgSel = ImguiElements.AddImageSelectable(selectedCasterGroup, "None Selected", RB_ICONS.Box)
            imgSel.Disabled = true
            return
        end

        local name = nameCache[guid] or getName(guid)
        local icon = iconCache[guid] or getIcon(guid) or RB_ICONS.Box
        local imgSel = ImguiElements.AddImageSelectable(selectedCasterGroup, name, icon)
        imgSel.Disabled = true
    end
    
    local casterPicker = NearbyCombo.new(leftAligned:AddNewLine("Pick Caster"))
    casterPicker.ExcludeCamera = true
    casterPicker.OnChange = function (sel, Guid, displayName)
        updateSelectedCaster(Guid)
    end
    updateSelectedCaster(nil)

    local targetPicker = NearbyCombo.new(leftAligned:AddNewLine("Pick Targets"))
    targetPicker.ExcludeCamera = true
    targetPicker.OnChange = function (sel, Guid, displayName)
        if selectedCaster then
            obj[selectedCaster] = obj[selectedCaster] or {}
            table.insert(obj[selectedCaster], Guid)
            updatePresentation()
        end
        targetPicker:SetSelected(nil)
    end

    return updatePresentation
end

--- @param parent RB_UI_Tree
--- @param effectEntry RB_EffectDragDropData
function effectTabComponents:AddEffectEntry(parent, effectEntry, expanded)
    local effectManager = RB_GLOBALS.MultiEffectManager
    local uid = RBUtils.Uuid_v4()
    local managerEntry = effectManager.Data[effectEntry.Uuid]
    if not managerEntry then
        Warning("[EffectTabComponents] Effect with UUID: " .. tostring(effectEntry.Uuid) .. " not found in MultiEffectManager!")
        local errorTree = parent:AddTree("Missing Effect " .. effectEntry.Uuid .. "## " .. uid)
        errorTree.Disabled = true
        return errorTree
    end
    local tree = parent:AddTree(managerEntry.EffectName .. "## " .. uid, expanded or false)
    tree:AddTreeIcon(managerEntry.Icon or RB_ICONS.Box)

    tree.UserData = {
        Effect = effectEntry,
    }

    return tree
end

local addBtnHint = [[Drag a effect from the browser and drop here to add it;
Or select an effect by click it and then click here to add it.]]

local function tryToReadEffectFromBrowser()
    local effectBrowser = RB_GLOBALS.MainMenu.browsers.effect
    if not effectBrowser or not effectBrowser.selectedEffectUuid then return nil end
    local effectManager = RB_GLOBALS.MultiEffectManager
    local entry = effectManager.Data[effectBrowser.selectedEffectUuid]
    if not entry then return nil end
    local effectData = RBEffectUtils.CreateEffectDragDropDataFromEffect(entry)
    return effectData
end

local hoverActiveColor = ColorUtils.HexToRGBA("FFFFBF3E")
local hoverColor = ColorUtils.HexToRGBA("FB848484")

--- @param parent ExtuiTreeParent
--- @param handleDrop fun(droppedData: RB_EffectDragDropData)
function effectTabComponents:AddEffectListAddBtn(parent, handleDrop)
    local addBtn = parent:AddImageButton("AddEffects", RB_ICONS.Plus_Square, IMAGESIZE.FRAME)
    
    addBtn:SetColor("Button", { 0, 0, 0, 0 })
    addBtn:SetColor("ButtonHovered", { 0, 0, 0, 0 })
    addBtn:SetColor("ButtonActive", { 0, 0, 0, 0 })

    

    addBtn:Tooltip():AddText(addBtnHint):SetColor("Text", {1, 1, 1, 1})

    addBtn.OnClick = function ()
        local effectData = tryToReadEffectFromBrowser()
        if not effectData then return end
        handleDrop(effectData)
    end
    
    addBtn.DragDropType = EffectDragDropFlag
    addBtn.OnDragDrop = function (sel, drop)
        local droppedEffect = drop.UserData and drop.UserData.Effect
        if not droppedEffect then return end
        handleDrop(droppedEffect)
    end

    --- @param e ExtuiImageButton 
    addBtn.OnHoverEnter = function (e)
       local tt = addBtn:Tooltip()
       ImguiHelpers.DestroyAllChildren(tt)

       local effectData = tryToReadEffectFromBrowser()
       if not effectData then
           tt:AddText(addBtnHint):SetColor("Text", {1, 1, 1, 1})
           e.Tint = hoverColor
           return
       end

       
       tt:AddText("Add effect: ")
       tt:AddImage(effectData.Icon, IMAGESIZE.FRAME)
       local t = tt:AddText(effectData.EffectName)
       t.SameLine = true
       t:SetColor("Text", {1, 1, 1, 1})
       e.Tint = hoverActiveColor
    end

    addBtn.OnHoverLeave = function (e)
        e.Tint = { 1, 1, 1, 1 }
    end
end

--- @param parent ExtuiTreeParent
--- @param label string
--- @param effectList RB_EffectDragDropData[]
--- @param contextRenderFunc fun(tree: RB_UI_Tree, effectEntry: RB_EffectDragDropData, index: integer)
--- @param handleDrop fun(droppedData: RB_EffectDragDropData?, insertIndex: integer)
--- @return fun(), RB_UI_Tree
function effectTabComponents:AddEffectList(parent, label, effectList, contextRenderFunc, handleDrop)
    local rootTree = ImguiElements.AddTree(parent, label)
    rootTree:SetOpen(true)

    local expanded = {}
    local function refreshList()
        rootTree:DestroyChildren()
        rootTree:ClearContent()

        for i, effectEntry in ipairs(effectList) do
            local wasExpanded = expanded[effectEntry] ~= nil
            local function updateUI(disabled) end
            local childTree = self:AddEffectEntry(rootTree, effectEntry, wasExpanded)
            local disabledBtn = ImguiElements.AddVisibleButton(childTree.FixedCell, not effectEntry.Disabled, function(v)
                updateUI(not v)
            end, label .. "##DisabledToggle##" .. i)

            function updateUI(disabled)
                if disabled then
                    childTree:SetOpen(false)
                end
                childTree.Panel.Disabled = disabled
                effectEntry.Disabled = disabled
            end

            contextRenderFunc(childTree, effectEntry, i)
            local expandFn = childTree.OnExpand
            if wasExpanded then
                expandFn(childTree)
            end
            childTree.OnExpand = function()
                expanded[effectEntry] = true
                if expandFn then
                    expandFn(childTree)
                end
            end

            local collapseFn = childTree.OnCollapse
            childTree.OnCollapse = function()
                expanded[effectEntry] = nil
                if collapseFn then
                    collapseFn(childTree)
                end
            end

            childTree.CanDrag = true
            childTree.DragDropType = effectDragDropFlag
            childTree.OnDragStart = function ()
                childTree.DragPreview:AddText(effectEntry.EffectName)
            end
            childTree.OnDragDrop = function (sel, drop)
                handleDrop(drop.UserData and drop.UserData.Effect, i)
            end

            updateUI(effectEntry.Disabled and true or false)
        end

    end

    refreshList()

    return refreshList, rootTree
end

--- @param parent ExtuiTreeParent
--- @param label string
--- @param initValue string?
--- @return ExtuiInputText
function effectTabComponents:AddBoneInput(parent, label, initValue)
    local group = parent:AddGroup(label)
    local input = group:AddInputText("##" .. label .. "_BoneInput", initValue or "")
    input.Hint = "Enter Bone Name like: lefthand,righthand"

    local confirm = group:AddButton("<")
    confirm.OnClick = function ()
        input.Text = BoneHelpers.ParseBoneList(input.Text)
        input:OnChange()
    end
    confirm.OnHoverEnter = function ()
        confirm:Tooltip():AddText("Find best matching bone names for the given input.")
        confirm.OnHoverEnter = nil
    end

    local reset = ImguiElements.AddResetButton(group, true)
    reset.OnClick = function ()
        input.Text = initValue or ""
    end

    confirm.SameLine = true

    return input
end

EffectTabComponents = effectTabComponents