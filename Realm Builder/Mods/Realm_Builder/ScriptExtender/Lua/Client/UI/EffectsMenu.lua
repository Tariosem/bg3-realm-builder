local EFFECTSMENU_WIDTH = 1000 * SCALE_FACTOR
local EFFECTSMENU_HEIGHT = 1200 * SCALE_FACTOR

--- @class EffectsMenu
--- @field customEffects RB_CustomEffectData[]
EffectsMenu = _Class("EffectsMenu")

--- @class EffectsMenu
function EffectsMenu:__init(parent)
    self.panel = nil
    self.parent = parent or nil
    self.customEffects = {}
    self.customEffectsTabs = {}
    self.isVisible = false
    self.isAttach = true

    self.selectedTags = {}
    self.selectedGroups = {}
    self.searchNote = ""
    self.nameAscend = true

    self:Load()
end

function EffectsMenu:Render()
    self.isVisible = true

    if self.parent and self.isAttach then
        self.panel = self.parent:AddTabItem(GetLoca("Effects"))
        self.isWindow = false
    else
        self.panel = WindowManager.RegisterWindow("generic", "Effects Menu")
        self.panel:SetSize({ EFFECTSMENU_WIDTH, EFFECTSMENU_HEIGHT })
        self.isWindow = true
    end

    local saveOpe = function()
        self:Save()
    end

    local loadOpe = function()
        self:Load()
        self:RenderCustomEffects(self.customEffectsChildWin)
    end

    local clearAllOpe = function()
        self:ClearAll()
    end

    local stopAllOpe = function()
        ConfirmPopup:DangerConfirm(
            GetLoca("Are you sure?"),
            function()
                NetChannel.StopStatus:SendToServer({ Type = "All" })
                NetChannel.StopEffect:SendToServer({ Type = "All" })
            end,
            nil
        )
    end

    local detachCell = nil
    if self.isWindow then
        self.mainMenu = self.panel:AddMainMenu()
        self.fileMenu = self.mainMenu:AddMenu(GetLoca("File")) --[[@as ExtuiMenu]]
        self.debugMenu = self.mainMenu:AddMenu(GetLoca("Debug")) --[[@as ExtuiMenu]]
    else

        local menuTable = self.panel:AddTable("EffectsMenuMainMenuTable", 6)
        local menuRow = menuTable:AddRow()
        local fileCell = menuRow:AddCell()
        local debugCell = menuRow:AddCell()
        detachCell = menuRow:AddCell()

        local fileOpenBtn = fileCell:AddSelectable(GetLoca("File"))
        local debugOpenBtn = debugCell:AddSelectable(GetLoca("Debug"))
        self.fileMenu = fileCell:AddPopup("FileMenu")
        self.debugMenu = debugCell:AddPopup("DebugMenu")


        fileOpenBtn.OnClick = function(e)
            --- @diagnostic disable-next-line
            self.fileMenu:Open()
            fileOpenBtn.Selected = false
        end
        debugOpenBtn.OnClick = function(e)
            --- @diagnostic disable-next-line
            self.debugMenu:Open()
            debugOpenBtn.Selected = false
        end
    end

    local saveButton = ImguiElements.AddMenuButton(self.fileMenu, GetLoca("Save Custom Effects"), saveOpe, self.isWindow)
    local loadButton = ImguiElements.AddMenuButton(self.fileMenu, GetLoca("Load Custom Effects"), loadOpe, self.isWindow)
    local clearAllButton = ImguiElements.AddMenuButton(self.fileMenu, GetLoca("Clear All"), clearAllOpe, self.isWindow)

    local bruteForceDeleteAllButton = ImguiElements.AddMenuButton(self.debugMenu, GetLoca("Stop all effects"), stopAllOpe,
        self.isWindow)
    StyleHelpers.ApplyDangerSelectableStyle(bruteForceDeleteAllButton)
    StyleHelpers.ApplyDangerSelectableStyle(clearAllButton)

    if detachCell then
        local detachButton = ImguiElements.AddSelectableButton(detachCell, GetLoca("Detach"), function()
            if not self.parent then return end
            self.isAttach = not self.isAttach
            self:Refresh()
        end)
    end

    if self.isWindow then
        self.panel.Closeable = true
        self.panel.OnClose = function()
            if not self.parent then return end
            self.isAttach = true
            self:Refresh()
        end
    end

    self.panel:AddText("Remember to save your changes!"):SetColor("Text", {1, 0.5, 0.5, 1})
    local childWin = self.panel:AddChildWindow("EffectsMenuPanelChildWindow")
    self.customEffectsChildWin = childWin

    Ext.OnNextTick(function()
        childWin.Size = { -20, 800 * SCALE_FACTOR }
    end)
    childWin.NoResize = false

    local _, screenHeight = UIHelpers.GetScreenSize()
    local sliderHeight = ImguiHelpers.SafeAddSliderInt(self.panel, "##windowHeight", 800 * SCALE_FACTOR, screenHeight, 200)
    sliderHeight:SetColor("Text", {0,0,0,0})
    sliderHeight.SameLine = true
    sliderHeight.Vertical = true
    sliderHeight.VerticalSize = {20, 800 * SCALE_FACTOR + 1}
    sliderHeight.Value = RBUtils.ToVec4Int(800 * SCALE_FACTOR)
    sliderHeight.OnChange = function(slider)
        local height = slider.Value[1]
        childWin.Size = { -20, height + 1}
        sliderHeight.VerticalSize = {20, height + 1}
    end

    self:RenderCustomEffects(childWin)

    local focusWin = self.panel:AddChildWindow("EffectsMenuPanelFocusWindow")
    self.focusWin = focusWin
end

--- @param parent ExtuiTreeParent
function EffectsMenu:RenderCustomEffects(parent)
    if not parent then return end
    ImguiHelpers.DestroyAllChildren(parent)
    local customEffectsTable = parent:AddTable("CustomEffectsTable", 2)

    customEffectsTable.ColumnDefs[1] = { WidthFixed = true }
    customEffectsTable.ColumnDefs[2] = { WidthStretch = true }
    local imageSize = IMAGESIZE.FRAME

    local managePopup = parent:AddPopup("ManageEffectPopup")
    local selectedEntry = nil --[[@type RB_CustomEffectData]]
    local selectedRow = nil --[[@type ExtuiTableRow]]
    local function refreshCustomEffects() end

    --- @type RB_ContextItem[]
    local contextItems = {
        {
            Label = GetLoca("Delete from List"),
            OnClick = function()
                if not selectedEntry then return end
                selectedEntry.Hidden = true
                selectedRow.Visible = false
                local uuid = selectedEntry.Uuid
                if self.focusTab and self.focusTab.entry and self.focusTab.entry.Uuid == uuid then
                    ImguiHelpers.DestroyAllChildren(self.focusWin)
                    self.focusTab = nil
                end
                self:ClearRef(uuid)
                self.customEffects[uuid] = nil
            end,
        }
    }

    local contextMenu = ImguiElements.AddContextMenu(managePopup, GetLoca("Manage Effect"))
    contextMenu:AddItems(contextItems)

    local function renderPlusSquare() end

    function refreshCustomEffects()
        ImguiHelpers.DestroyAllChildren(customEffectsTable)

        local sortedUuid = {}
        local sortCache = {}
        for uuid, entry in pairs(self.customEffects) do
            sortCache[uuid] = entry.DisplayName
            table.insert(sortedUuid, uuid)
        end
        table.sort(sortedUuid, function(a, b)
            return sortCache[a] < sortCache[b]
        end)

        for _, uuid in ipairs(sortedUuid) do
            local entry = self.customEffects[uuid]
            if not entry or entry.Hidden then goto continue end

            local row = customEffectsTable:AddRow()
            local iconCell = row:AddCell()
            local effectCell = row:AddCell()
            local existingTab = self.customEffectsTabs[uuid]

            local function tabOnChange()
                refreshCustomEffects()
            end

            if existingTab then
                existingTab.OnChange = tabOnChange
            end

            local validIcon = RBCheckIcon(entry.Icon)
            local effectButton = iconCell:AddImageButton("##CustomEffectButton_" .. entry.Uuid, validIcon, imageSize)
            local effectSelectable = effectCell:AddSelectable(entry.DisplayName)
            effectButton:Tooltip():AddText(entry.DisplayName or "Unknown Effect")

            ImguiHelpers.LinkElementToSelectable(effectButton, effectSelectable)

            local function onClick()
                effectSelectable.Selected = false
                local tab = existingTab
                if tab then
                    self:FocusTab(tab)
                    return
                end

                if entry.StatsType == "SpellData" then
                    --- @diagnostic disable-next-line
                    tab = SpellTab:Add(entry)
                elseif entry.StatsType == "StatusData" then
                    --- @diagnostic disable-next-line
                    tab = StatusTab:Add(entry)
                else
                    tab = CustomEffectTab:Add(entry)
                end
                self:FocusTab(tab)
                tab.OnChange = tabOnChange
                self.customEffectsTabs[uuid] = tab
            end

            local function onRightClick()
                selectedEntry = entry
                selectedRow = row
                managePopup:Open()
            end

            effectButton.OnClick = onClick
            effectSelectable.OnClick = function ()
                effectSelectable.Selected = false
                onClick()
            end
            effectButton.OnRightClick = onRightClick
            effectSelectable.OnRightClick = onRightClick

            ::continue::
        end

        renderPlusSquare()
    end

    --- Create
    function renderPlusSquare()
        local row = customEffectsTable:AddRow()
        local createEffectCell = row:AddCell()
        local emptyCell = row:AddCell()
        local createEffectButton = createEffectCell:AddImageButton("##CreateCustomEffect", RB_ICONS.Plus_Square, imageSize)
        local createSelectable = emptyCell:AddSelectable(GetLoca("Create New Effect"))

        local onClick = function()
            local createPopup = createEffectCell:AddPopup("createPopup")
            local ctxMenu = ImguiElements.AddContextMenu(createPopup, "Create A Blank Effect")
            ctxMenu:AddItem("New Effect", function()
                local newName, entry = self:RegisterNewEntry(self:FindUniqueName(GetLoca("New Effect")))
                local tab = CustomEffectTab:Add(entry)
                self:FocusTab(tab)
                self.customEffectsTabs[newName] = tab
                refreshCustomEffects()
            end):Tooltip():AddText("CAUTION: [Effect] will disappear on party members\n if you enter photo mode, use [Status] or [Spell] instead."):SetColor("Text", {1, 0.5, 0.5, 1})

            ctxMenu:AddItem("New Spell", function()
                local uuid, entry = self:RegisterNewEntry(self:FindUniqueName(GetLoca("New Spell")))
                entry.Icon = "GenericIcon_Intent_Damage"
                entry.StatsType = "SpellData"

                for effectType, _ in pairs(Enums.SpellEffectType) do
                    entry.Effects[effectType] = {}
                end

                --- @diagnostic disable-next-line
                local tab = SpellTab:Add(entry)
                self:FocusTab(tab)
                self.customEffectsTabs[uuid] = tab
                refreshCustomEffects()
            end)

            ctxMenu:AddItem("New Status", function()
                local uuid, entry = self:RegisterNewEntry(self:FindUniqueName(GetLoca("New Status")))
                entry.Icon = "PassiveFeature_CosmicOmen"
                entry.StatsType = "StatusData"

                for effectType, _ in pairs(Enums.StatusEffectType) do
                    entry.Effects[effectType] = {}
                end

                --- @diagnostic disable-next-line
                local tab = StatusTab:Add(entry)
                self:FocusTab(tab)
                self.customEffectsTabs[uuid] = tab
                refreshCustomEffects()
            end)

            createEffectButton.OnClick = function ()
                createPopup:Open()
            end
            createSelectable.OnClick = function ()
                createSelectable.Selected = false
                createPopup:Open()
            end
            createSelectable.Selected = false
            createPopup:Open()
        end

        ImguiHelpers.LinkElementToSelectable(createEffectButton, createSelectable)
        createEffectButton.OnClick = onClick
        createSelectable.OnClick = onClick
    end

    refreshCustomEffects()
end

--- @param tab RB_EffectTab
function EffectsMenu:FocusTab(tab)
    if not tab then return end
    ImguiHelpers.DestroyAllChildren(self.focusWin)
    tab:Render(self.focusWin)
    self.focusTab = tab
end

local function leftPadNumber(num, length)
    local str = tostring(num)
    while #str < length do
        str = "0" .. str
    end
    return str
end

function EffectsMenu:FindUniqueName(baseName)
    local name = baseName
    local counter = 1
    while true do
        local exists = false
        for _, entry in pairs(self.customEffects) do
            if entry.DisplayName == name then
                exists = true
                break
            end
        end

        if not exists then
            return name
        end

        counter = counter + 1
        name = baseName .. "_" .. leftPadNumber(counter, 3)
    end
end

function EffectsMenu:RegisterNewEntry(basename)
    local uuid = RBUtils.Uuid_v4()

    --- @type RB_CustomEffectData
    local entry = {
        DisplayName = basename or self:FindUniqueName(GetLoca("New Effect")),
        Uuid = uuid,
        Description = "",
        Icon = "GenericIcon_Intent_Utility",
        Effects = {},
        Note = "",
        Group = "",
        Tags = {},
    }

    self.customEffects[uuid] = entry
    return uuid, entry
end

function EffectsMenu:Save(uuid)
    if not self.customEffects or next(self.customEffects) == nil then
        Warning("[EffectsMenu] No custom effects to save.")
        return false
    end

    local toSave = {}

    if not uuid then
        for effectId, effect in pairs(self.customEffects) do
            toSave[effectId] = self.customEffects[effectId]
        end
    else
        if not self.customEffects[uuid] then
            return false
        end
        toSave[uuid] = self.customEffects[uuid]
    end

    for name, effect in pairs(toSave) do
        if not effect then goto continue end
        local filePath = FilePath.GetCustomEffectPath(effect.DisplayName .. "_" .. effect.Uuid)
        local jsonData = Ext.Json.Stringify(effect)
        if not Ext.IO.SaveFile(filePath, jsonData) then
            Error("[EffectsMenu] Failed to save custom effect: " .. effect.DisplayName)
            return false
        end
        ::continue::
    end

    local toRef = {}
    for _, effect in pairs(self.customEffects) do
        toRef[effect.Uuid] = effect.DisplayName
    end

    local refFilePath = FilePath.GetEffectReferencePath()
    local refData = Ext.Json.Stringify(toRef)
    if not Ext.IO.SaveFile(refFilePath, refData) then
        Error("[EffectsMenu] Failed to save custom effects reference file: " .. refFilePath)
        return false
    end
end

function EffectsMenu:ClearRefs()
    local refFilePath = FilePath.GetEffectReferencePath()
    if not Ext.IO.SaveFile(refFilePath, "{}") then
        Error("[EffectsMenu] Failed to clear custom effects reference file: " .. refFilePath)
        return false
    end
end

function EffectsMenu:ClearRef(uuid)
    local refFilePath = FilePath.GetEffectReferencePath()
    local refData = Ext.IO.LoadFile(refFilePath)
    if not refData then
        --Warning("[EffectsMenu] No custom effects reference file found at: " .. refFilePath)
        return false
    end

    local toRef = Ext.Json.Parse(refData)
    if not toRef then
        Error("[EffectsMenu] Failed to parse custom effects reference file: " .. refFilePath)
        return false
    end
    toRef[uuid] = nil
    local newRefData = Ext.Json.Stringify(toRef)
    if not Ext.IO.SaveFile(refFilePath, newRefData) then
        Error("[EffectsMenu] Failed to clear custom effect reference from file: " .. refFilePath)
        return false
    end

    return true
end

local function checkStatEffectTypes(data)
    local enums = {}
    if data.StatsType == "SpellData" then
        enums = Enums.SpellEffectType
    elseif data.StatsType == "StatusData" then
        enums = Enums.StatusEffectType
    else
        return false
    end

    local seenEffectTypes = {}
    for effectType, _ in pairs(data.Effects) do
        if not enums[effectType] then
            --Warning("[EffectsMenu] Effect has invalid effect type: " .. effectType .. " in effect UUID: " .. data.Uuid)
            data.Effects[effectType] = nil
        else
            seenEffectTypes[effectType] = true
        end
    end

    for effectType, _ in pairs(enums) do
        if not seenEffectTypes[effectType] then
            --Warning("[EffectsMenu] Effect missing effect type: " .. effectType .. " in effect UUID: " .. data.Uuid)
            data.Effects[effectType] = {}
        end
    end

    return true
end

--- @param data RB_CustomEffectData
local function isValidEffectData(data)
    if not data then return false end
    if not data.Uuid or data.Uuid == "" then return false end
    local validIcon = RBCheckIcon(data.Icon)
    if not validIcon or validIcon == RB_ICONS.Box then
        validIcon = "GenericIcon_Intent_Utility"
        --Warning("[EffectsMenu] Effect with UUID: " .. tostring(data.Uuid) .. " has invalid icon: " .. tostring(data.Icon) .. ". Reverting to default icon.")
        data.Icon = validIcon
    end
    if data.StatsType then
        checkStatEffectTypes(data)
    else
    end
    return true
end

function EffectsMenu:Load()
    local refFilePath = FilePath.GetEffectReferencePath()
    local refData = Ext.IO.LoadFile(refFilePath)
    if not refData then
        --Warning("[EffectsMenu] No custom effects reference file found at: " .. refFilePath)
        return
    end

    local toRef = Ext.Json.Parse(refData)
    if not toRef then
        Error("[EffectsMenu] Failed to parse custom effects reference file: " .. refFilePath)
        return
    end

    self.customEffects = {}
    for uuid, displayName in pairs(toRef) do
        local fileName = displayName .. "_" .. uuid
        local filePath = FilePath.GetCustomEffectPath(fileName)
        local jsonData = Ext.IO.LoadFile(filePath)
        if jsonData then
            local effect = Ext.Json.Parse(jsonData)
            if effect and isValidEffectData(effect) then
                self.customEffects[effect.Uuid] = effect
            else
                Error("[EffectsMenu] Invalid custom effect data in file: " .. filePath)
            end
        else
            Warning("[EffectsMenu] Custom effect file not found: " .. filePath)
        end
    end
end

function EffectsMenu:ClearAll()
    ConfirmPopup:DangerConfirm(
        GetLoca("Are you sure?"),
        function()
            for name, tab in pairs(self.customEffectsTabs) do
                if tab then
                    tab:Destroy()
                end
            end
            self.customEffects = {}
            self:RenderCustomEffects(self.customEffectsChildWin)
            self:ClearRefs()
        end,
        nil
    )
end

function EffectsMenu:Add(parent)
    local instance = EffectsMenu.new(parent)
    instance:Render()
    return instance
end

function EffectsMenu:Collapsed()
    for uuid, tab in pairs(self.customEffectsTabs) do
        if tab then
            tab.OnChange = nil
        end
    end

    if self.isWindow then
        WindowManager.DeleteWindow(self.panel)
    else
        if self.panel then
            self.panel:Destroy()
        end
    end

    self.panel = nil
    self.isVisible = false
end

function EffectsMenu:Destroy()
    self:Collapsed()
    self.parent = nil
    self.customEffects = {}
    for _, tab in pairs(self.customEffectsTabs) do
        if tab then
            tab:Destroy()
        end
    end
    self.customEffectsTabs = {}
    self.isVisible = false
end

function EffectsMenu:Refresh()
    self:Collapsed()
    self:Render()
end
