--- @class IconBrowserMiscOptions
--- @field Name string
--- @field Values string[]
--- @field Tooltip string[]|nil
--- @field Default string
--- @field OnSelect fun(self: IconBrowserMiscOptions, value:string, browser: IconBrowser)

--- @class IconBrowser<K>
--- @field panel ExtuiWindow
--- @field browser ExtuiChildWindow
--- @field browserOptions ExtuiTable
--- @field dataManager ManagerBase<K>
--- @field iconsImage table<string, ExtuiImageButton|ExtuiStyledRenderable>
--- @field tooltipNameOptions string[]
--- @field MiscOptions IconBrowserMiscOptions[]
--- @field CreateCachedSort fun(self, field:string)
--- @field OnSelectChange fun(self, guid:GUIDSTRING)
--- @field Toggle fun(selfr)
--- @field Close fun(self)
--- @field RenderPage fun(self)
--- @field RenderCustomizationTab fun(self)
--- @field RefreshTagFilter fun(self)
--- @field GetSelected fun(self):GUIDSTRING
--- @field SaveToFile fun(self, field:string, content:any):boolean ok
--- @field new fun(dataManager:ManagerBase<K>, displayName:string):IconBrowser<K>
--- @field SubclassInit fun(self)
IconBrowser = _Class("IconBrowser")

--- @generic K
--- @param dataManager ManagerBase<K>
--- @param DisplayName string
function IconBrowser:__init(dataManager, DisplayName)
    local screenWidth, screenHeight = UIHelpers.GetScreenSize()
    self.displayName = DisplayName or "Icons"
    self.dataManager = dataManager
    self.searchData = dataManager.Data or {}
    self.searchResult = self.searchData
    self.selectedGroups = {}
    self.selectedTags = {}
    self.selectedFields = { DisplayName = true, TemplateName = true, Uuid = true }
    self.excludeTags = {}   -- { UnknownIcon = true, Timeline = true }
    self.excludeGroups = {} -- { Blacklist = true }
    self.iconTooltipName = "DisplayName"
    self.iconToName = false

    self.matchAllTags = true
    self.nameAscend = true

    self.tempDisableSearch = false

    self.iconButtonBgColor = nil
    self.iconWidth = 75 * SCALE_FACTOR
    self.iconPC = 10
    self.iconPR = 10
    self.cellsPadding = { 10 * SCALE_FACTOR, 10 * SCALE_FACTOR }
    self.browserWidth = self.iconPR * (self.iconWidth + self.cellsPadding[1]) + 20 * SCALE_FACTOR
    self.browserHeight = self.iconPC * (self.iconWidth + self.cellsPadding[2]) + 280 * SCALE_FACTOR
    self.lastPosition = { screenWidth * 0.6, screenHeight * 0.15 }
    self.lastSize = { self.browserWidth * 1.2, self.browserHeight * 1.2 }

    self.selectedGuid = nil

    self.AutoSave = true

    self.updateTagsFn = {}
    self.isValid = true

    if self.SubclassInit then
        self:SubclassInit()
    end

    self:LoadChanges()
end

function IconBrowser:Render()
    local screenWidth, screenHeight = UIHelpers.GetScreenSize()
    if self.lastPosition[1] + self.lastSize[1] > screenWidth then
        self.lastPosition[1] = math.max(0, screenWidth - self.lastSize[1])
    end
    if self.lastPosition[2] + self.lastSize[2] > screenHeight then
        self.lastPosition[2] = math.max(0, screenHeight - self.lastSize[2])
    end
    self.panel = WindowManager.RegisterWindow("generic", self.displayName, self.lastPosition,
        self.lastSize)
    self.panel.Closeable = true

    self.browserOptions = self.panel:AddTable("Icons Browser", 6)

    self.topMenuBar = self.panel:AddMainMenu()
    self.editMenu = self.topMenuBar:AddMenu(GetLoca("File"))
    self.uiParamMenu = self.topMenuBar:AddMenu(GetLoca("UI"))

    self:RenderFileMenu()
    self:RenderUiConfigMenu()
    self:RenderSearchOptionsMenu()
    self:RenderMiscMenu()
    self:RenderBrowserBase()

    self.isVisible = true

    self:SetupInputSubs()
end

function IconBrowser:SetupInputSubs()
    --- @param e EclLuaKeyInputEventParams
    local pageKeyHandle = function(e)
        if not self.isValid then return UNSUBSCRIBE_SYMBOL end

        if self.panel.Open == false then return end

        if e.Key == "COMMA" and e.Pressed then
            if self.currentPage > 1 then
                self:SetPage(self.currentPage - 1)
            end
        elseif e.Key == "PERIOD" and e.Pressed then
            if self.currentPage < self.allPages then
                self:SetPage(self.currentPage + 1)
            end
        end
    end

    self.pageKeySub = InputEvents.SubscribeKeyInput({}, function(e)
        return pageKeyHandle(e)
    end)

    local debounceSearch = --[[Debounce(100,]] function()
        if not self.isValid then return end

        if self.panel.Open == false then return end

        self:Search()
    end --)

    self.quickFavoriteKeySub = InputEvents.SubscribeKeyInput({ Key = "F" }, function(e)
        if not self.isValid then return UNSUBSCRIBE_SYMBOL end

        if self.panel.Open == false then return end

        local tag = GetLoca("Favorite")

        if e.Pressed and self.hoveredEntry then
            local entry = self.searchData[self.hoveredEntry]
            if entry then
                if not self.dataManager:HasTagInData(entry.Uuid, tag) then
                    self.dataManager:AddTagToData(entry.Uuid, tag)
                else
                    self.dataManager:RemoveTagFromData(entry.Uuid, tag)
                end
                if self.updateTagsFn[entry.Uuid] then
                    self.updateTagsFn[entry.Uuid]()
                end
                self:RefreshTagFilter()
                if self.selectedTags[tag] or self.excludeTags[tag] then
                    debounceSearch()
                end
            end
        end
    end)


    self.toUnSubOnDestroy = {
        self.pageKeySub,
        self.quickFavoriteKeySub,
        self.turnPageWheelSub,
    }
end

function IconBrowser:RenderFileMenu()
    self.editMenu:Tooltip():AddText(GetLoca("Save custom tags, groups, and notes."))
    self.fileSave = self.editMenu:AddItem(GetLoca("Save"))
    self.fileLoad = self.editMenu:AddItem(GetLoca("Load"))
    local autoSaveOnText = GetLoca("Auto Save")
    local autoSaveOffText = autoSaveOnText .. "(X)"
    self.fileAutoSave = self.editMenu:AddItem(self.AutoSave and autoSaveOnText or autoSaveOffText)

    self.fileSave.OnClick = function()
        self:SaveChanges()
    end

    self.fileLoad.OnClick = function()
        self:LoadChanges()
    end

    StyleHelpers.SetAlphaByBool(self.fileAutoSave, self.AutoSave)


    self.fileAutoSave.OnClick = function()
        self.AutoSave = not self.AutoSave
        StyleHelpers.SetAlphaByBool(self.fileAutoSave, self.AutoSave)
        local config = self.GetConfig and self:GetConfig() or {}
        config.autoSave = self.AutoSave
        self.fileAutoSave.Label = self.AutoSave and autoSaveOnText or autoSaveOffText
        self:SaveToConfig()
    end
end

function IconBrowser:RenderUiConfigMenu()
    local imagePerCol = self.iconPC
    local imagePerRow = self.iconPR
    local cellsPadding = self.cellsPadding
    local iconWidth = self.iconWidth
    self.saveToConfig = self.uiParamMenu:AddButton(GetLoca("Save To Config"))
    local iconSizeSlider = ImguiHelpers.SafeAddSliderInt(self.uiParamMenu, GetLoca("Image Size"), iconWidth, 20, 200)
    local browserWidthSlider = ImguiHelpers.SafeAddSliderInt(self.uiParamMenu, GetLoca("Image Per Row"), imagePerRow, 2,
        20)
    local browserHeightSlider = ImguiHelpers.SafeAddSliderInt(self.uiParamMenu, GetLoca("Image Per Column"), imagePerCol,
        4, 30)
    local cellsPaddingSlider = ImguiHelpers.SafeAddSliderInt(self.uiParamMenu, GetLoca("Image Padding"), cellsPadding[1],
        0, 20)
    cellsPaddingSlider.Components = 2
    cellsPaddingSlider.Value = RBUtils.ToVec4Int(cellsPadding[1], cellsPadding[2])
    local iconButtonBgColroEdit = self.uiParamMenu:AddColorEdit(GetLoca("Button Background Color"))
    iconButtonBgColroEdit.Color = self.iconButtonBgColor or { 0, 0, 0, 0.6 }

    local function getEstimatedTopBarHeight()
        local panelHeight = self.panel.LastSize[2]
        local iconsHeight = self.iconsWindow and self.iconsWindow.LastSize[2] or 300 * SCALE_FACTOR
        return panelHeight - iconsHeight == 0 and 240 * SCALE_FACTOR or panelHeight - iconsHeight
    end

    local function clampSize(width, height)
        local lastPos = self.panel.LastPosition
        local screenWidth, screenHeight = UIHelpers.GetScreenSize()
        local maxWidth = screenWidth - lastPos[1]
        local maxHeight = screenHeight - lastPos[2]
        width = math.min(width, maxWidth)
        height = math.min(height, maxHeight)
        return width, height
    end

    self.saveToConfig.OnClick = function()
        self.lastPosition = self.panel.LastPosition
        self.lastSize = self.panel.LastSize
        self:SaveToConfig()
    end

    iconSizeSlider.OnChange = function(value)
        self.iconWidth = value.Value[1]
        local iconWidth = self.iconWidth
        if iconWidth < 20 then
            iconWidth = 20
        end
        for _, imageIcon in pairs(self.iconsImage) do
            if self.iconToName then break end
            imageIcon.Image.Size = { iconWidth, iconWidth }
        end
    end

    browserWidthSlider.OnChange = function(value)
        local ImagePerLine = value.Value[1]
        if ImagePerLine < 1 then
            ImagePerLine = 1
        end
        ImagePerLine = math.floor(ImagePerLine)
        self.iconPR = ImagePerLine
        local browserWidth = ImagePerLine * (self.iconWidth + self.cellsPadding[1]) + 20 * SCALE_FACTOR
        self.browserWidth = browserWidth

        self.browserWidth, self.browserHeight = clampSize(self.browserWidth, self.browserHeight)
        self.panel:SetSize({ browserWidth * 1.2, self.browserHeight * 1.2 })

        self.iconsContainer.Columns = ImagePerLine
        self:SetPage(1)
    end

    browserHeightSlider.OnChange = function(value)
        local ImagePerColumn = value.Value[1]
        if ImagePerColumn < 1 then
            ImagePerColumn = 1
        end
        self.iconPC = ImagePerColumn
        if self.iconToName then
            self.browserHeight = self.iconPC * (48 * SCALE_FACTOR + self.cellsPadding[2]) + 40 * SCALE_FACTOR +
                getEstimatedTopBarHeight()
        else
            self.browserHeight = self.iconPC * (self.iconWidth + self.cellsPadding[2]) + 40 * SCALE_FACTOR +
                getEstimatedTopBarHeight()
        end
        self.browserWidth, self.browserHeight = clampSize(self.browserWidth, self.browserHeight)
        self.panel:SetSize({ self.browserWidth * 1.2, self.browserHeight * 1.2 })
        self:SetPage(1)
    end

    cellsPaddingSlider.OnChange = function(value)
        local sliderValue = value.Value
        self.cellsPadding = { sliderValue[1], sliderValue[2] }
        self.iconsContainer:SetStyle("CellPadding", self.cellsPadding[1], self.cellsPadding[2])
    end

    iconButtonBgColroEdit.OnChange = function(color)
        self.iconButtonBgColor = color.Color
        if not self.iconToName then
            for _, imageIcon in pairs(self.iconsImage) do
                imageIcon.Background = self.iconButtonBgColor
            end
        else
            for _, buttonIcon in pairs(self.iconsImage) do
                buttonIcon:SetColor("Button", self.iconButtonBgColor)
            end
        end
    end
end

function IconBrowser:RenderSearchOptionsMenu()
    self.browserOptions.ColumnDefs[1] = { WidthStretch = false, WidthFixed = true }
    self.browserOptions.ColumnDefs[2] = { WidthStretch = false, WidthFixed = true }
    self.browserOptions.ColumnDefs[3] = { WidthStretch = true }
    self.browserOptions.ColumnDefs[4] = { WidthStretch = true }
    self.browserOptions.ColumnDefs[5] = { WidthStretch = false, WidthFixed = true }
    self.browserOptions.ColumnDefs[6] = { WidthStretch = false, WidthFixed = true }

    self.optionRow = self.browserOptions:AddRow()

    self.searchInputContainer = self.optionRow:AddCell()
    self.searchInput = self.searchInputContainer:AddInputText("")
    self.searchInput.IDContext = "IconSearchInput"
    self.searchInputContainer:AddText(GetLoca("Keywords")).SameLine = true

    self.searchInputContainer:Tooltip():AddText(GetLoca("Right-click to select search fields"))

    self.searchPopup = self.searchInputContainer:AddPopup("SearchPopup")

    self.searchInputContainer.OnRightClick = function()
        self.searchPopup:Open()
    end

    self.searchPopup:AddText(GetLoca("Search by:"))

    local skip = {
        Tags = true,
        Group = true,
        Note = true,
        SourceBones = true,
        TargetBones = true,
        SourceBone = true,
        TargetBone = true,
    }

    local fields = {}
    local cleanFields = {}
    local firstEntry = next(self.searchData)
    if firstEntry then
        for field, value in pairs(self.searchData[firstEntry]) do
            if not skip[field] and type(value) == "string" then
                cleanFields[field] = true
                table.insert(fields, field)
            end
        end
    end
    for field, _ in pairs(self.selectedFields) do
        if not cleanFields[field] then
            self.selectedFields[field] = nil
        end
    end

    table.sort(fields, function(a, b)
        if a == "DisplayName" then
            return true
        elseif b == "DisplayName" then
            return false
        end
        if self.nameAscend then
            return a < b
        else
            return a > b
        end
    end)

    for _, field in ipairs(fields) do
        local selection = self.searchPopup:AddSelectable(GetLoca(field))
        selection.Selected = self.selectedFields[field] or false
        selection.DontClosePopups = true
        selection.OnClick = function()
            if self.selectedFields[field] then
                self.selectedFields[field] = nil
            else
                self.selectedFields[field] = true
            end
        end
    end

    self.noteInputContainer = self.optionRow:AddCell()
    self.noteInput = self.noteInputContainer:AddInputText("")
    self.noteInput.IDContext = "IconNoteInput"
    self.noteInputContainer:AddText(GetLoca("Note")).SameLine = true

    self.tagsFilterContainer = self.optionRow:AddCell()

    self:RefreshTagFilter()

    self.groupFilterContainer = self.optionRow:AddCell()

    self:AddGroupFilter()

    self.searchButtonContainer = self.optionRow:AddCell()

    self.searchButton = self.searchButtonContainer:AddButton(GetLoca("Search"))
    StyleHelpers.ApplyConfirmButtonStyle(self.searchButton)
    self.searchButton.OnClick = function()
        self:Search()
    end

    local debounceTimer = nil

    local AutoSearch = function()
        if debounceTimer then
            Timer:Cancel(debounceTimer)
            debounceTimer = nil
        end

        debounceTimer = Timer:After(50, function()
            self:Search()
        end)
    end

    self.noteInput.OnChange = function()
        AutoSearch()
    end
    self.searchInput.OnChange = RBUtils.Debounce(300, function()
        self:Search()
        --AutoSearch()
    end)
    ---#endregion Search Options
end

function IconBrowser:RenderMiscMenu()
    self.MiscValues = self.MiscValues or {}
    local options = self.MiscOptions or {}

    local iconPRBefore = self.iconPR
    local defaultOptions = {
        {
            Name = GetLoca("Name Order"),
            Values = { GetLoca("Name Ascend"), GetLoca("Name Descend") },
            Default = GetLoca("Name Ascend"),
            OnSelect = function(_, value)
                if value == GetLoca("Name Ascend") then
                    self.nameAscend = true
                else
                    self.nameAscend = false
                end
                self:RenderIcons()
            end,
        },
        {
            Name = GetLoca("Tooltip Name"),
            Values = self.tooltipNameOptions or { self.iconTooltipName },
            Default = self.iconTooltipName,
            OnSelect = function(_, value)
                self.iconTooltipName = value
                self:RenderIcons()
            end,
        },
        {
            Name = GetLoca("Match Tags"),
            Values = { GetLoca("Match All Tags"), GetLoca("Match Any Tags") },
            Default = GetLoca("Match All Tags"),
            OnSelect = function(_, value)
                if value == GetLoca("Match All Tags") then
                    self.matchAllTags = true
                else
                    self.matchAllTags = false
                end
                self:Search()
            end,
        },
        
    }

    if not self.disableIcon then
        table.insert(defaultOptions, {
            Name = GetLoca("Icon to Name"),
            Values = { GetLoca("Use Buttons"), GetLoca("Use Image Buttons") },
            Default = self.iconToName and GetLoca("Use Buttons") or GetLoca("Use Image Buttons"),
            OnSelect = function(_, value)
                self.iconToName = value == GetLoca("Use Buttons")
                if self.iconToName then
                    iconPRBefore = self.iconPR
                    self.iconPR = 1
                else
                    self.iconPR = iconPRBefore
                end

                self:RenderPage()
            end,
        })
    end

    self.miscButtonContainer = self.optionRow:AddCell()

    self.miscSearchButton = self.topMenuBar:AddMenu(GetLoca("Misc"))
    self.miscPopup = self.miscSearchButton

    local function renderOption(option)
        local menu = self.miscPopup:AddMenu(option.Name)

        local selected = self.MiscValues[option.Name] or option.Default or option.Values[1]
        local items = {}
        for i, value in ipairs(option.Values) do
            local item = menu:AddSelectable(value)
            item.Selected = selected == value
            item.OnClick = function()
                option:OnSelect(value, self)
                self.MiscValues[option.Name] = value
                for _, v in ipairs(items) do
                    v.Selected = v.Label == value
                end
            end
            if option.Tooltip and option.Tooltip[i] then
                item:Tooltip():AddText(option.Tooltip and option.Tooltip[i] or ""):SetColor("Text", {1, 1, 1, 1})
            end
            table.insert(items, item)
        end
    end

    for _, option in ipairs(defaultOptions) do
        renderOption(option)
    end

    for _, option in ipairs(options) do
        renderOption(option)
    end
end

function IconBrowser:GetSelected()
    return self.selectedGuid or RBGetHostCharacter()
end

function IconBrowser:RenderBrowserBase()
    self.browser = self.panel:AddChildWindow("Browser")

    self.pageTopTable = self.browser:AddTable("IconsBrowserTable", 2)

    self.pageTopTable.ColumnDefs[1] = { WidthStretch = true }
    self.pageTopTable.ColumnDefs[2] = { WidthFixed = true }

    local pageButtonsRow = self.pageTopTable:AddRow()

    local browserComboCell = pageButtonsRow:AddCell()
    local browserCombo = NearbyCombo.new(browserComboCell)

    browserCombo.ExcludeCamera = true
    browserCombo.SameLine = true
    browserCombo.OnChange = function(sel, guid, displayName)
        self.selectedGuid = guid
        if self.OnSelectChange then
            self:OnSelectChange(guid)
        end
    end

    local pageButtonsContainer = pageButtonsRow:AddCell()

    self.firstButton = pageButtonsContainer:AddButton("<<")
    self.previousButton = pageButtonsContainer:AddButton("<")
    self.pageInput = pageButtonsContainer:AddInputInt("")
    local justAText = pageButtonsContainer:AddText(" / ")
    justAText.SameLine = true
    self.allPageInput = pageButtonsContainer:AddInputInt("")
    self.nextButton = pageButtonsContainer:AddButton(">")
    self.lastButton = pageButtonsContainer:AddButton(">>")

    self.iconsBrowser = self.browser:AddChildWindow("Icons Browser")

    self:Search()
end

function IconBrowser:CreateCachedSort(field)
    local now = Ext.Timer.MonotonicTime()
    local cacheFiled = "__SortCache_" .. field
    local cnt = 0
    local sortKeyArray = {}
    for uuid, entry in pairs(self.searchData) do
        cnt = cnt + 1
        local value = entry[field] or "Unknown"
        sortKeyArray[cnt] = { uuid, value }
    end

    table.sort(sortKeyArray, function(a, b)
        if a[2] == b[2] then
            return a[1] < b[1]
        else
            return a[2] < b[2]
        end
    end)

    self[cacheFiled] = sortKeyArray

    for k, v in pairs(self[cacheFiled]) do
        local entry = self.searchData[v[1]]
        if not entry.Uuid then
            self[cacheFiled][k] = nil
            Error("[IconsBrowser] Removed invalid entry from sort cache: " .. tostring(v[1]))
        end
    end

    --Info("[IconsBrowser] Cached sort for field '" .. field .. "' with " .. tostring(cnt) .. " entries in " .. tostring(Ext.Timer.MonotonicTime() - now) .. " ms.")
end

function IconBrowser:RenderIcons()
    --Debug("Called RenderIcons")
    self.uuidsSorted = {}

    local sortCacheKey = self.iconTooltipName and ("__SortCache_" .. self.iconTooltipName)
    if not self[sortCacheKey] then
        self:CreateCachedSort(self.iconTooltipName)
    end
    local sortCache = self[sortCacheKey]
    local from = self.nameAscend and 1 or #sortCache
    local to = self.nameAscend and #sortCache or 1
    local step = self.nameAscend and 1 or -1

    local now = Ext.Timer.MonotonicTime()
    local result = {}
    local idx = 0
    for i = from, to, step do
        local uuid = sortCache[i][1]
        if self.searchResult[uuid] then
            idx = idx + 1
            result[idx] = uuid
        end
    end
    self.uuidsSorted = result
    --Info("[IconsBrowser] Sorted " .. tostring(#self.uuidsSorted) .. " entries in " .. tostring(Ext.Timer.MonotonicTime() - now) .. " ms.")
    -- Debug for icons

    self:UpdatePageCnt()

    self.iconsImage = self.iconsImage or {}
    self.updateTagsFn = {}

    self.currentPage = math.floor(self.currentPage or 1)
    self.allPages = math.floor(self.allPages or 1)

    self.pageInput.IDContext = "PageInput"
    self.pageInput.ItemWidth = 75 * SCALE_FACTOR
    self.pageInput.Value = RBUtils.ToVec4Int(self.currentPage)

    self.allPageInput.IDContext = "AllPageInput"
    self.allPageInput.ItemWidth = 75 * SCALE_FACTOR
    self.allPageInput.ReadOnly = true
    self.allPageInput.Value = RBUtils.ToVec4Int(self.allPages)

    self.previousButton.SameLine = true
    self.pageInput.SameLine = true
    self.allPageInput.SameLine = true
    self.nextButton.SameLine = true
    self.lastButton.SameLine = true

    self:RenderPage()

    self.firstButton.OnClick = function()
        self:SetPage(1)
    end

    self.nextButton.OnClick = function()
        if self.currentPage < self.allPages then
            self:SetPage(self.currentPage + 1)
        end
    end

    self.pageInput.OnChange = function(text)
        local page = tonumber(text.Value[1])
        if page and page >= 1 and page <= self.allPages then
            self:SetPage(page)
        elseif page and page < 1 then
            self:SetPage(1)
            text.Value = RBUtils.ToVec4Int(1)
        elseif page and page > self.allPages then
            self:SetPage(self.allPages)
            text.Value = RBUtils.ToVec4Int(self.allPages)
        end
    end

    self.pageInput.OnRightClick = function(text)
        text.Value = RBUtils.ToVec4Int(self.currentPage)
    end

    self.previousButton.OnClick = function()
        if self.currentPage > 1 then
            self:SetPage(self.currentPage - 1)
        end
    end

    self.lastButton.OnClick = function()
        self:SetPage(self.allPages)
    end
end

function IconBrowser:UpdatePageCnt()
    local oldIconsCnt = self.iconsCnt or 0
    local oldCurrentPage = self.currentPage or 1

    self.imagePerPage = self.iconPR * self.iconPC
    self.iconsCnt = #self.uuidsSorted
    local div = self.iconsCnt / self.imagePerPage
    self.allPages = math.floor(div + 0.9999999)

    --Debug("Icons count: " .. tostring(self.iconsCnt) .. ", Image per page: " .. tostring(self.imagePerPage) .. ", All pages: " .. tostring(self.allPages))

    if self.allPages < 1 then
        self.allPages = 1
    end

    if self.iconsCnt == oldIconsCnt then
        self.currentPage = oldCurrentPage
    else
        self.currentPage = 1
        ImguiHelpers.SetImguiDisabled(self.previousButton, true)
        ImguiHelpers.SetImguiDisabled(self.firstButton, true)
        ImguiHelpers.SetImguiDisabled(self.nextButton, false)
        ImguiHelpers.SetImguiDisabled(self.lastButton, false)
    end

    if self.currentPage > self.allPages then
        self.currentPage = 1
    end

    if self.pageInput.Value[1] ~= self.currentPage then
        self.pageInput.Value = RBUtils.ToVec4Int(self.currentPage)
    end
end

function IconBrowser:SetPage(page)
    --Debug("[IconsBrowser] SetPage called with page: " .. tostring(page))
    if page < 1 or page > self.allPages then
        Warning("[IconsBrowser] Invalid page number: " .. tostring(page))
        return
    end
    self.currentPage = page
    if tonumber(self.pageInput.Value[1]) ~= self.currentPage then
        self.pageInput.Value = RBUtils.ToVec4Int(self.currentPage)
    end
    if self.currentPage == 1 then
        ImguiHelpers.SetImguiDisabled(self.previousButton, true)
        ImguiHelpers.SetImguiDisabled(self.firstButton, true)
    end

    if self.currentPage == self.allPages then
        ImguiHelpers.SetImguiDisabled(self.nextButton, true)
        ImguiHelpers.SetImguiDisabled(self.lastButton, true)
    end

    if self.currentPage > 1 then
        ImguiHelpers.SetImguiDisabled(self.previousButton, false)
        ImguiHelpers.SetImguiDisabled(self.firstButton, false)
    end

    if self.currentPage < self.allPages then
        ImguiHelpers.SetImguiDisabled(self.nextButton, false)
        ImguiHelpers.SetImguiDisabled(self.lastButton, false)
    end
    self:RenderPage()
end

function IconBrowser:RenderPage()
    self.updateTagsFn = {}

    self:UpdatePageCnt()

    self.allPageInput.Value = RBUtils.ToVec4Int(self.allPages)

    local fromIndex = (self.currentPage - 1) * self.imagePerPage + 1
    local toIndex = math.min(fromIndex + self.imagePerPage - 1, #self.uuidsSorted)

    if self.iconsContainer then
        if self.__killRenderingThread then
            self.__killRenderingThread()
            self.__killRenderingThread = nil
        end
        ImguiHelpers.DestroyAllChildren(self.iconsContainer)
        self.iconsContainer:Destroy()
        self.iconsContainer = nil
        self.iconsImage = {}
    end

    self.iconsWindow = self.iconsWindow or self.iconsBrowser:AddChildWindow("Icons Window")
    self.iconsContainer = self.iconsContainer or self.iconsWindow:AddTable("IconsBrowserTable", self.iconPR)

    local lastYield = Ext.Timer.MicrosecTime()
    local yieldThreshold = 1000 -- in ms
    local stopRendering = false
    local thread
    thread = coroutine.create(function()
        self.panel.Disabled = true -- Disable panel during rendering to prevent interaction issues
        if self.uuidsSorted and #self.uuidsSorted > 0 then
            local row = self.iconsContainer:AddRow()
            for i = fromIndex, toIndex do
                if stopRendering then
                    self.panel.Disabled = false
                    return
                end
                local cell = row:AddCell()
                local uuid = self.uuidsSorted[i]
                local entry = self.searchResult[uuid]
                local iconImage = self:RenderIcon(entry, cell)
                self:IconSetup(iconImage, entry)
                self.iconsImage[uuid] = iconImage
                if Ext.Timer.MonotonicTime() - lastYield > yieldThreshold then
                    Ext.OnNextTick(function()
                        local ok, err = coroutine.resume(thread)
                        if not ok then
                            self.panel.Disabled = false
                            Error("[IconBrowser] Error in RenderPage coroutine: " .. tostring(err))
                        end
                    end)
                    coroutine.yield()
                    lastYield = Ext.Timer.MonotonicTime()
                end
            end
        else
            --self.iconsBrowser:AddText(GetLoca("Not Found"))
        end
        self.panel.Disabled = false
    end)
    self.__killRenderingThread = function()
        stopRendering = true
    end
    local ok, err = coroutine.resume(thread)
    if not ok then
        Error("[IconBrowser] Error in RenderPage coroutine: " .. tostring(err))
    end

    self.iconsContainer:SetStyle("CellPadding", self.cellsPadding[1], self.cellsPadding[2])
end

function IconBrowser:RenderIcon(entry, cell)
    return cell:AddImage(entry.Icon)
end

function IconBrowser:IconSetup(iconImage, entry)
    local userOnHoverEnter = iconImage.OnHoverEnter
    local userOnHoverLeave = iconImage.OnHoverLeave

    iconImage.OnHoverEnter = function()
        self.hoveredEntry = entry.Uuid

        if userOnHoverEnter then
            userOnHoverEnter(iconImage)
        end
    end
    iconImage.OnHoverLeave = function()
        self.hoveredEntry = nil

        if userOnHoverLeave then
            userOnHoverLeave(iconImage)
        end
    end
    iconImage:SetColor("Button", self.iconButtonBgColor or { 0, 0, 0, 0.6 })

    iconImage.IDContext = "IconImage_" .. entry.Uuid
end

--- @param popup ExtuiTreeParent
--- @param entry any
function IconBrowser:RenderCustomizationTab(popup, entry)
    local filterTab = popup
    local custom = self.dataManager.customizationData[entry.Uuid] or {}

    local noteInput = filterTab:AddInputText(GetLoca("Note"))
    noteInput.Text = custom.Note or ""

    local function autoSaveChanges()
        if self.AutoSave then
            self:SaveChanges()
        end
    end

    local function pulseInput(input)
        GuiAnim.PulseBorder(input, 0.5)
    end

    --- @param text ExtuiInputText
    local noteDebounceFunc = function(text)
        if not text.EnterReturnsTrue then return end
        self.tempDisableSearch = true

        custom = self.dataManager.customizationData[entry.Uuid] or {}
        local newNote = text.Text

        if newNote == custom.Note then
            self.tempDisableSearch = false
            return
        end

        if newNote == nil then
            newNote = ""
        end

        if newNote ~= newNote then
            newNote = ""
        end

        self.dataManager:ChangeDataNote(entry.Uuid, newNote)
        autoSaveChanges()
        self.tempDisableSearch = false

        pulseInput(noteInput)
    end


    noteInput:Tooltip():AddText(GetLoca("[Enter] to save changes"))
    noteInput.EnterReturnsTrue = true
    noteInput.OnChange = function(e)
        noteDebounceFunc(e)
    end

    local groupInput = filterTab:AddInputText(GetLoca("Group"))
    groupInput:Tooltip():AddText(GetLoca("[Enter] to save changes"))
    groupInput.Text = custom.Group or ""
    groupInput.EnterReturnsTrue = true

    groupInput.OnChange = function(text)
        if not text.EnterReturnsTrue then return end
        self.tempDisableSearch = true
        local newGroup = text.Text

        custom = self.dataManager.customizationData[entry.Uuid] or {}
        if newGroup == custom.Group then
            self.tempDisableSearch = false
            return
        end

        if newGroup == nil then
            newGroup = ""
        end

        if newGroup ~= newGroup then
            newGroup = ""
        end

        self.dataManager:ChangeDataGroup(entry.Uuid, newGroup)
        autoSaveChanges()
        self:AddGroupFilter()
        self.tempDisableSearch = false

        pulseInput(groupInput)
    end

    local tagsInput = filterTab:AddInputText(GetLoca("Tags"))
    tagsInput.EnterReturnsTrue = true
    tagsInput:Tooltip():AddText(GetLoca("[Enter] to add tag or remove if it already exists"))

    local tagsPrefix = filterTab:AddText(GetLoca("Tags") .. ":")
    local tagGroup = filterTab:AddGroup("Tags Group")
    
    tagGroup.SameLine = true

    local function updateTags()
        custom = self.dataManager.customizationData[entry.Uuid]
        local tags = custom and custom.Tags or {}
        tags = RBUtils.DeepCopy(tags)
        for _, tag in ipairs(tags) do
            if not tag or tag == "" then
                table.remove(tags, _)
            end
        end
        ImguiHelpers.DestroyAllChildren(tagGroup)
        if next(tags) == nil then
            
        else
            for _, tag in ipairs(tags) do
                tagGroup:AddButton("X##" .. tag).OnClick = function()
                    self.dataManager:RemoveTagFromData(entry.Uuid, tag)
                    updateTags()
                    self:RefreshTagFilter()
                    if self.selectedTags[tag] or self.excludeTags[tag] then
                        self:Search()
                    end
                end
                tagGroup:AddText(tag).SameLine = true
            end
        end
        autoSaveChanges()
    end

    self.updateTagsFn[entry.Uuid] = updateTags

    tagsInput.OnChange = function(text)
        if not text.EnterReturnsTrue or text.Text == "" then return end

        local tag = text.Text
        if self.dataManager:HasTagInData(entry.Uuid, tag) then
            self.dataManager:RemoveTagFromData(entry.Uuid, tag)
        else
            self.dataManager:AddTagToData(entry.Uuid, tag)
        end
        updateTags()
        self:RefreshTagFilter()
        text.Text = ""
        if self.selectedTags[tag] or self.excludeTags[tag] then
            self:Search()
        end

        pulseInput(tagsInput)
    end

    updateTags()

    --- @param input ExtuiInputText
    local function stylizeInput(input)
        input.ItemWidth = self.browserWidth * 0.4
        input:SetStyle("FrameBorderSize", 0.5)
        input:SetColor("Border", { 1, 1, 1, 0.5 })
    end

    for _, input in pairs({ noteInput, groupInput, tagsInput }) do
        stylizeInput(input)
    end
end

function IconBrowser:Destroy()
    if not self.isValid then
        return
    end

    if self.tagsFilterMenu then
        self.tagsFilterMenu:Destroy()
        self.tagsFilterMenu = nil
    end

    for _, sub in pairs(self.toUnSubOnDestroy or {}) do
        if sub and sub.Unsubscribe then
            sub:Unsubscribe()
        end
    end

    for i = #self.oldSortedParents or {}, 1, -1 do
        local parent = self.oldSortedParents[i].Key
        --table.insert(oldParentDelete, parent)
        local parentElement = self.tagsParentElements[parent]
        if parentElement then
            local ud = parentElement.UserData
            if ud and ud.Subcriptions then
                for _, sub in pairs(ud.Subcriptions) do
                    if sub and sub.Unsubscribe then
                        sub:Unsubscribe()
                    end
                end
                ud.Subcriptions = nil
            end
            if ud and ud.RenameInput then
                ud.RenameInput:Destroy()
                ud.RenameInput = nil
            end

            self.tagsParentElements[parent] = nil
            parentElement:Destroy()
        end
    end

    if self.panel then
        ImguiHelpers.DestroyAllChildren(self.panel)
        WindowManager.DeleteWindow(self.panel)
        self.panel = nil
    end

    self.isValid = false
end

function IconBrowser:Focus()
    if self.panel then
        ImguiHelpers.FocusWindow(self.panel)
    end
end

function IconBrowser:Close()
    if self.panel and self.panel.Open then
        self.panel.Open = false
        if self.panel.OnClose then
            self.panel:OnClose()
        end
    end
end

function IconBrowser:Toggle()
    if not self.panel then
        self:Render()
        self.panel:SetCollapsed(false)
        return
    end

    self.panel.Open = not self.panel.Open
    if self.panel.Open then
        self.panel:SetCollapsed(false)
    elseif self.panel.OnClose then
        self.panel:OnClose()
    end
end
