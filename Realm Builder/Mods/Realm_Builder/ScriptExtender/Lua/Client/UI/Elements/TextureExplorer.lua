local defaultPath = ""
local renderFolder --[[@type fun(parent: ExtuiTreeParent, path: string[], setter:fun(newValue: FixedString), pathUpdater:fun(newPath: string[])): table<string, ExtuiGroup[]>]]

--- @class popupItemGroupUserData
--- @field Image ExtuiImageButton
--- @field Selectable ExtuiSelectable

--- @class popupItemGroup : ExtuiGroup
--- @field UserData popupItemGroupUserData

--- @param parent ExtuiTreeParent
--- @param label string
--- @param icon string
--- @param onclick function
--- @return popupItemGroup
local function renderPopupItem(parent, label, icon, onclick)
    local group = parent:AddGroup("##" .. label) --[[@as popupItemGroup]]
    local imgBtn = group:AddImageButton("##" .. label, icon, IMAGESIZE.FRAME)
    StyleHelpers.ApplyBorderlessImageButtonStyle(imgBtn)
    local selectable = group:AddSelectable(label)
    selectable.DontClosePopups = true
    selectable.SameLine = true
    selectable.Size = { 0, 0 }
    imgBtn.OnClick = function()
        onclick()
    end
    local itemHE = imgBtn.OnHoverEnter
    local itemHL = imgBtn.OnHoverLeave
    imgBtn.OnHoverEnter = function()
        selectable.Highlight = true
        if itemHE then
            itemHE(imgBtn)
        end
    end
    imgBtn.OnHoverLeave = function()
        selectable.Highlight = false
        if itemHL then
            itemHL(imgBtn)
        end
    end

    selectable.OnClick = function()
        selectable.Selected = false
        onclick()
    end
    group.UserData = { Image = imgBtn, Selectable = selectable }
    return group
end


--- @param parent ExtuiTreeParent
--- @param resource ResourceTextureResource|ResourceVisualResource
--- @param ctx FolderExplorerContext
local function renderResourceItem(parent, resource, ctx)
    local sourceFileName = RBStringUtils.GetLastPath(resource.SourceFile)
    local guid = resource.Guid
    local group
    group = renderPopupItem(parent, sourceFileName .. "##" .. guid,
        RB_ICONS.Box, function()
            ctx.onClick(guid, group)
        end)
    local imgBtn = group.UserData.Image --[[@as ExtuiImageButton]]
    imgBtn.Tint = { 0.3, 0.7, 0.3, 1 }

    group.OnHoverEnter = function()
        group.UserData.Selectable:Tooltip():AddText(guid)
        group.OnHoverEnter = nil
    end

    group.OnRightClick = function()
        ctx.onRightClick(guid, group)
    end

    if ctx.canDrag then
        group.CanDrag = true
        group.DragDropType = string.sub(guid, 1, 8)
        
        group.OnDragStart = function(sel)
            ctx.onDragDrop(sel, guid)
        end
        group.OnDragEnd = function(sel)
            sel.DragPreview:Clear()
        end
    end

    return group, sourceFileName
end

--- @param parent ExtuiTreeParent
--- @param trieNode FolderTrieNode
--- @param currentPath string[]
--- @param pathUpdater fun(newPath: string[])
--- @param allGroups table<string, ExtuiGroup[]>
--- @return integer
local function renderSubFolders(parent, trieNode, currentPath, pathUpdater, allGroups)
    allGroups = allGroups or {}
    local cnt = 0
    for childName, childNode in RBUtils.SortedPairs(trieNode.Children or {}) do
        local newPath = {}
        for _, p in ipairs(currentPath) do
            table.insert(newPath, p)
        end
        table.insert(newPath, childName)
        local group = renderPopupItem(parent, childName, RB_ICONS.Folder_Outline, function()
            pathUpdater(newPath)
        end)
        group.OnHoverEnter = function()
            group.UserData.Selectable:Tooltip():AddText(table.concat(newPath, "/"))
            group.OnHoverEnter = nil
        end
        local lowerName = childName:lower()
        allGroups[lowerName] = allGroups[lowerName] or {}
        table.insert(allGroups[lowerName], group)
        cnt = cnt + 1
    end
    return cnt
end

--- @param parent ExtuiChildWindow
--- @param path string[]
--- @param ctx FolderExplorerContext
--- @return table<string, ExtuiGroup[]>
function renderFolder(parent, path, ctx)
    ImguiHelpers.DestroyAllChildren(parent)

    local root = ctx.root
    local allGroups = {}
    local validPath = ctx.pathValidator(path)

    for _, p in ipairs(validPath) do
        local nextNode = root.Children[p]
        if not nextNode then
            Debug("renderFolder: Invalid path: " .. table.concat(path, "/"))
            break
        end
        root = nextNode
    end

    local childCnt = 0
    childCnt = childCnt + renderSubFolders(parent, root, validPath, ctx.pathUpdater, allGroups)

    --- @type table<string, ResourceTextureResource[]|ResourceVisualResource[]>
    local sortedRes = {}
    for resourceId, _ in pairs(root.Resources or {}) do
        local res = Ext.Resource.Get(resourceId, ctx.resType) --[[@as ResourceTextureResource|ResourceVisualResource]]
        if res then
            local sourceFileName = RBStringUtils.GetLastPath(res.SourceFile)
            sortedRes[sourceFileName] = sortedRes[sourceFileName] or {}
            table.insert(sortedRes[sourceFileName], res)
        end
    end

    for _, resList in RBUtils.SortedPairs(sortedRes) do
        table.sort(resList, function(a, b)
            return a.Guid < b.Guid
        end)
        for _, res in ipairs(resList) do
            local group, itemName = renderResourceItem(parent, res, ctx)
            local lowerName = itemName:lower()
            allGroups[lowerName] = allGroups[lowerName] or {}
            table.insert(allGroups[lowerName], group)
            childCnt = childCnt + 1
        end
    end

    local clampMaxHeight = 1000 * SCALE_FACTOR
    local itemHeight = IMAGESIZE.FRAME[2] + 10 * SCALE_FACTOR
    local totalHeight = childCnt * itemHeight + 30 * SCALE_FACTOR
    parent.Size = { 0, math.min(clampMaxHeight, totalHeight) }
    return allGroups
end

local hoverColor = ColorUtils.HexToRGBA("FFFFBF75")
local normalColor = {1, 1, 1, 1}

--- @param text ExtuiText
local function setupText(text)
    text:SetColor("Text", normalColor)
    text.OnHoverEnter = function ()
        text:SetColor("Text", hoverColor)
    end
    text.OnHoverLeave = function ()
        text:SetColor("Text", normalColor)
    end
end

--- @param parent ExtuiTreeParent
--- @param path string[]
--- @param ctx FolderExplorerContext
--- @param sameLine boolean
local function renderFolderTextLink(parent, path, ctx, sameLine)
    local uuid = RBUtils.Uuid_v4()
    local lastPath = path[#path]
    local textLink = parent:AddText(lastPath)
    setupText(textLink)
    if sameLine then
        textLink.SameLine = true
    end

    textLink.OnClick = function()
        local newPath = {}
        for i = 1, #path - 1 do
            table.insert(newPath, path[i])
        end
        ctx.pathUpdater(newPath)
    end

    local sepLink = parent:AddButton("/" .. "##SepLink" .. uuid)
    sepLink:SetColor("Text", normalColor)
    sepLink.OnHoverEnter = function ()
        sepLink:SetColor("Text", hoverColor)
    end
    sepLink.OnHoverLeave = function ()
        sepLink:SetColor("Text", normalColor)
    end
    sepLink:SetColor("Button", {0,0,0,0})
    sepLink:SetColor("ButtonHovered", {0,0,0,0})
    sepLink:SetColor("ButtonActive", {0,0,0,0})
    sepLink.SameLine = true

    sepLink.OnClick = function()
        local popup = parent:AddPopup("##Popup" .. uuid)
        popup:SetSizeConstraints({900 * SCALE_FACTOR, 0})
        renderFolder(popup:AddChildWindow("##"), path, ctx)
        sepLink.OnClick = function()
            popup:Open()
        end
        popup:Open()
    end
end

--- @param parent ExtuiTreeParent
--- @param currentPath string[]
--- @param ctx FolderExplorerContext
local function renderFolderPath(parent, currentPath, ctx)
    ImguiHelpers.DestroyAllChildren(parent)

    local pathGroup = parent:AddGroup("##TextureFolderPath")
    local suf = #currentPath > 0 and "/" or ""
    local currentPathText = table.concat(currentPath, "/") .. suf

    for i, path in pairs(currentPath) do
        local sameLine = i > 1
        local newPath = {}
        for j = 1, i do
            table.insert(newPath, currentPath[j])
        end
        renderFolderTextLink(pathGroup, newPath, ctx, sameLine)
    end

    local pathInput = parent:AddInputText("##TextureFolderPathInput", "")
    local function getValidPathFromInput()
        local currentText = pathInput.Text
        if not currentText or currentText == "" then
            return currentPath
        end
        local searchTerm = ""
        local path = RBStringUtils.SplitByString(currentText, "/")
        if currentText:sub(-1) ~= "/" then
            searchTerm = path[#path] or ""
            path[#path] = nil
        end
        local validPath = ctx.pathValidator(path)
        return validPath, searchTerm
    end

    pathInput.SameLine = true
    pathInput.SizeHint = { 200 * SCALE_FACTOR, 0 }

    local function enterFocus()
        pathGroup.Visible = false
        pathInput.Text = currentPathText
        pathInput.SizeHint = { 1000 * SCALE_FACTOR, 0 }
        pathInput.EnterReturnsTrue = true
        pathInput.EscapeClearsAll = true
    end

    local function leaveFocus()
        pathGroup.Visible = true
        pathInput.Text = ""
        pathInput.SizeHint = { 200 * SCALE_FACTOR, 0 }
        pathInput.EnterReturnsTrue = false
        pathInput.EscapeClearsAll = false
    end

    pathInput.OnClick = function()
        enterFocus()

        local confirmKeySub = nil --[[@type RBSubscription?]]

        local function cancelInput()
            if confirmKeySub then
                confirmKeySub:Unsubscribe()
                confirmKeySub = nil
            end
            leaveFocus()
        end

        local function confirmInput()
            leaveFocus()
            local newValidPath = getValidPathFromInput()
            ctx.pathUpdater(newValidPath)
        end

        pathInput.OnChange = function ()
            if pathInput.EnterReturnsTrue then
                confirmInput()
            elseif pathInput.Text == "" then
                cancelInput()
            end
        end
        
        Timer:After(1000, function()
            Timer:EveryFrame(function()
                local ok, focused = pcall(function()
                    return ImguiHelpers.IsFocused(pathInput)
                end)
                if not ok or not focused then
                    pcall(cancelInput)
                    return UNSUBSCRIBE_SYMBOL
                end
            end)
        end)
    end
end

--- @class FolderExplorerContext
--- @field root FolderTrieNode
--- @field getter fun(): FixedString
--- @field setter fun(newValue: FixedString)
--- @field onClick fun(guid: FixedString, group: ExtuiGroup)
--- @field onRightClick fun(guid: FixedString, group: ExtuiGroup)
--- @field pathValidator fun(pathParts: string[]): string[]
--- @field resType "Texture"|"Visual"
--- @field renderOnParent boolean
--- @field canDrag boolean
--- @field pathUpdater fun(newPath: string[])
--- @field onDragStart fun(sel: ExtuiSelectable, guid: FixedString)
--- @field onDragEnd fun(sel: ExtuiSelectable, guid: FixedString)

--- @param parent ExtuiTreeParent
--- @param ctx FolderExplorerContext
--- @return ExtuiTreeParent
function ImguiElements.AddFolderExplorer(parent, ctx)
    local id = RBUtils.Uuid_v4()
    local initRes = nil
    local initFileName = "None"
    local safeGetter = nil
    local initValue = GUID_NULL
    if ctx.getter and ctx.setter then
        safeGetter = function()
            local propertyValue = ctx.getter()
            if not RBUtils.IsUuidShape(propertyValue) then
                propertyValue = GUID_NULL
            end
            return propertyValue
        end
        initValue = safeGetter()
        initRes = Ext.Resource.Get(initValue, ctx.resType) --[[@as ResourceTextureResource]]
        if not initRes then
            Debug("ImguiElements.AddTexturePopup: Initial texture resource not found for id " .. tostring(initValue))
        end
        initFileName = initRes and RBStringUtils.GetLastPath(initRes.SourceFile) or "None"
    end
    local initPath = initRes and RBStringUtils.GetPathAfterData(initRes.SourceFile) or defaultPath
    local initPathParts = ctx.pathValidator(RBStringUtils.SplitByString(initPath, "/"))
    local lastValidPath = {}
    local allGroups = {} --[[@type table<string, ExtuiGroup[]>]]
    local popup = ctx.renderOnParent and parent:AddGroup("Folder Explorer") or parent:AddPopup("EditStringParameterPopup##" .. id)
    local alignedTable = ImguiElements.AddAlignedTable(popup)

    --- @type ExtuiChildWindow
    local folderWindow = nil

    local function checkIfSamePath(newPath)
        if #newPath ~= #lastValidPath then
            return false
        end
        for i, p in ipairs(newPath) do
            if p ~= lastValidPath[i] then
                return false
            end
        end
        return true
    end

    local function updateFolderInput() end
    local function updateFolder() end
    --- @param newPath string[]
    local function pathUpdater(newPath)
        if checkIfSamePath(newPath) then
            return
        end
        lastValidPath = newPath
        updateFolderInput(table.concat(newPath, "/"))
        updateFolder(newPath)
    end
    ctx.pathUpdater = pathUpdater
    local function updateSelectedResource()
    end
    function updateFolderInput(path)
    end

    function updateFolder(path)
        if not folderWindow then
            return
        end
        allGroups = renderFolder(folderWindow, path, ctx)
    end

    local currentFileNameInput, jumpToCell = nil, nil
    if ctx.getter and ctx.setter then
        currentFileNameInput, jumpToCell = alignedTable:AddInputText("Current Texture", initFileName)
        currentFileNameInput.ReadOnly = true

        local jumpToBtn = jumpToCell:AddButton("<")
        local resetBtn = ImguiElements.AddResetButton(jumpToCell, true)
        resetBtn.OnClick = function()
            ctx.setter(initValue)
            updateSelectedResource()
        end
        jumpToBtn:Tooltip():AddText("Jump to folder of current texture")
        jumpToBtn.SameLine = true
        jumpToBtn.OnClick = function()
            if not safeGetter then return end
            local propertyValue = safeGetter()
            local res = Ext.Resource.Get(propertyValue, "Texture") --[[@as ResourceTextureResource]]
            if res then
                local afterData = RBStringUtils.GetPathAfterData(res.SourceFile)
                local pathParts = RBStringUtils.SplitByString(afterData, "/")
                pathParts[#pathParts] = nil -- remove file name
                local validPath = TextureResourceManager:ValidateTextureResourcePath(pathParts)
                pathUpdater(validPath)
            end
        end
    end

    local fodlerPathInput = alignedTable:AddNewLine("Path")
    renderFolderPath(fodlerPathInput, initPathParts, ctx)
    --local folderPresent = alignedTable:AddNewLine("Folder")
    local folderExplorerCell = alignedTable:AddNewLine("Folder Explorer")
    local folderSearchInput = folderExplorerCell:AddInputText("##TextureFolderSearch")
    folderSearchInput.Hint = "Search..."
    folderSearchInput.OnChange = function()
        local keyWord = folderSearchInput.Text:lower()
        for itemName, groups in pairs(allGroups) do
            if folderSearchInput.Text == "" or itemName:find(keyWord, 1, true) then
                for _, group in ipairs(groups) do
                    group.Visible = true
                end
            else
                for _, group in ipairs(groups) do
                    group.Visible = false
                end
            end
        end
    end
    folderWindow = folderExplorerCell:AddChildWindow("Folder Explorer")

    function updateFolderInput()
        renderFolderPath(fodlerPathInput, lastValidPath, ctx)
    end

    if ctx.getter and ctx.setter then
        function updateSelectedResource()
            if not safeGetter then return end
            local propertyValue = safeGetter()
            local res = Ext.Resource.Get(propertyValue, "Texture") --[[@as ResourceTextureResource]]
            if not currentFileNameInput then return end
            currentFileNameInput.Text = res and RBStringUtils.GetLastPath(res.SourceFile) or "None"
        end
    end

    lastValidPath = initPathParts
    updateFolder(lastValidPath)

    if not ctx.renderOnParent then
        --- @diagnostic disable-next-line
        popup:SetSizeConstraints({900 * SCALE_FACTOR, 0}, {1200 * SCALE_FACTOR, 2000 * SCALE_FACTOR})
    end

    return popup
end
