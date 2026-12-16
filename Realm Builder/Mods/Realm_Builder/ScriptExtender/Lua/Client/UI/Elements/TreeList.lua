--- @alias TreeKey any

--- @class TreeList
--- @field parent ExtuiTreeParent
--- @field panel ExtuiTreeParent
--- @field sortKeyCache table<TreeKey, number|string>
--- @field keyToOrder table<TreeKey, TreeKey[]> -- parent key -> child key list which represents render order
--- @field keyToSelectable table<TreeKey, ExtuiSelectable>
--- @field keyToCell table<TreeKey, ExtuiTableCell>
--- @field keyToArrow table<TreeKey, ExtuiImageButton>
--- @field keyToIndex table<TreeKey, integer>
--- @field indexToKey table<integer, TreeKey>
--- @field keyToSlot table<TreeKey, ExtuiButton> -- key -> the slot before
--- @field rootTable ExtuiTable
--- @field tree TreeTable
--- @field isVisible boolean
--- @field label string
--- @field keyField string
--- @field ExpandAll fun(self:TreeList, key:TreeKey)
--- @field CollapseAll fun(self:TreeList, key:TreeKey)
--- @field RenderLeaf fun(self:TreeList, key:TreeKey, node:ExtuiTableCell, fixedCell:ExtuiTableCell):ExtuiSelectable
--- @field RenderTree fun(self:TreeList, key:TreeKey, node:ExtuiTableCell, fixedCell:ExtuiTableCell):ExtuiSelectable
--- @field SetUpLeaf fun(self:TreeList, selectable:ExtuiSelectable, key:TreeKey)
--- @field SetUpTree fun(self:TreeList, tree:ExtuiSelectable, key:TreeKey)
--- @field FilterFunc fun(self:TreeList, key:TreeKey, keyword:string):boolean
--- @field RefreshSearch fun(self:TreeList)
--- @field ClearSelection fun(self:TreeList)
--- @field ClearList fun(self:TreeList)
--- @field SelectLogic fun(self:TreeList, key:TreeKey, parent:TreeKey)
--- @field SetupArrow fun(self:TreeList, arrow:ExtuiImageButton, key:TreeKey)
--- @field GetLowestSelected fun(self:TreeList):TreeKey[]
--- @field OnSelect fun(self:TreeList)
--- @field OnDragStart fun(self:TreeList, dragKey:TreeKey)
--- @field OnDragDrop fun(self:TreeList, from:TreeKey, to:TreeKey)
--- @field OnDragEnd fun(self:TreeList, dragKey:TreeKey)
--- @field OnAttach fun(self:TreeList)
--- @field OnDetach fun(self:TreeList)
--- @field MultiSelect boolean
--- @field GroupSelect boolean
--- @field new fun(parent:ExtuiTreeParent, label:string, tree:TreeTable, opts:table?):TreeList
TreeList = _Class("TreeList")

local emptyFunc = function() end

function TreeList:__init(parent, label, tree)
    self.parent = parent --[[@as ExtuiTreeParent]]

    self.panel = nil
    self.isVisible = false
    self.isValid = true
    self.label = label

    self.tree = tree

    self.recordedSelectedItems = {}

    self.keyToSelectable = {}
    self.keyToArrow = {}
    self.keyToCell = {}
    self.indexToKey = {}
    self.keyToIndex = {}
    self.keyToOrder = {}

    self.collapsedTree = {}

    self:SetupKeyListeners()

    self:SetupArrowFns()
    self:SetupDragDropFns()
    self:SetupSelectableFns()
    self:SetupSlotFns()
end

function TreeList:SetupKeyListeners()
    local stateToMap = {
        GroupSelect = "Shift",
        MultiSelect = "Ctrl"
    }
    self.InputStates = {}
    local o = InputEvents.GetGlobalInputStatesRef()
    setmetatable(self.InputStates, {
        __index = function(_, key)
            return o[stateToMap[key]]
        end
    })
end

function TreeList:Render()
    self.panel = self.parent --[[@as ExtuiTreeParent]]
    self:OnAttach()

    self:RenderTopBar()

    self.listWindow = self.panel:AddChildWindow("##" .. self.label .. "ListWindow")
    Ext.OnNextTick(function()
        self.listWindow.Size = { -20, 800 * SCALE_FACTOR }
    end)
    self.listWindow.NoResize = false

    local _, screenHeight = UIHelpers.GetScreenSize()
    local sliderHeight = ImguiHelpers.SafeAddSliderInt(self.panel, "##windowHeight", 800 * SCALE_FACTOR, screenHeight,
        200)
    sliderHeight:SetColor("Text", { 0, 0, 0, 0 })
    sliderHeight.SameLine = true
    sliderHeight.Vertical = true
    sliderHeight.VerticalSize = { 20, 800 * SCALE_FACTOR + 1 }
    sliderHeight.Value = RBUtils.ToVec4Int(800 * SCALE_FACTOR)
    sliderHeight.OnChange = function(slider)
        local height = slider.Value[1]
        self.listWindow.Size = { -20, height + 1 }
        sliderHeight.VerticalSize = { 20, height + 1 }
    end
    self:RenderList()
end

function TreeList:Collapsed()
    self.panel = nil

    if self.rootTable then
        self.rootTable:Destroy()
        self.rootTable = nil
    end
    if self.topBar then
        self.topBar:Destroy()
        self.topBar = nil
    end
    self.keyToSelectable = {}
    self.keyToIndex = {}
    self.indexToKey = {}
    self.keyToSlot = {}
    self.keyToSelectable = {}
    self.keyToCell = {}
end

function TreeList:Destroy()
    if not self.isValid then return end

    self:Collapsed()
    self.isValid = false
end

function TreeList:RenderTopBar()
    self:RenderCustomTopBar(self.panel)
    local rightA, leftA, topbar = ImguiElements.AddRightAlignCell(self.panel)

    self.topBar = topbar
    local searchInput = leftA:AddInputText("") --[[@as ExtuiInputText]]
    searchInput.IDContext = "TreeList" .. self.label .. "Search"
    searchInput.SizeHint = { -EPSILON, 0 }

    searchInput.Hint = "Search..."
    searchInput.Text = self.SearchKeyword or ""
    searchInput.OnChange = RBUtils.Debounce(50, function()
        self.SearchKeyword = searchInput.Text
        self:Hide(searchInput.Text)
    end)

    self.RefreshSearch = searchInput.OnChange
end

--- return true to show the item
function TreeList:FilterFunc(key, keyword)
    return true
end

function TreeList:Hide(keyword)
    for _, node in pairs(self.keyToCell) do
        node.Visible = false
    end

    local lowerKeyword = string.lower(keyword or "")
    for key, node in pairs(self.keyToCell) do
        if key == TreeTable.GetRootKey() then
            node.Visible = true
            goto continue
        end
        if self:FilterFunc(key, lowerKeyword) then
            node.Visible = true
            local path = self.tree:GetPath(key)
            for _, parentKey in pairs(path) do
                self.keyToCell[parentKey].Visible = true
            end
        else
        end
        ::continue::
    end
end

function TreeList:IterativeHide(key)
    local stack = { key }
    while #stack > 0 do
        local current = table.remove(stack)
        local node = self.tree:Find(current)
        if node and not self.tree:IsLeaf(current) then
            for childKey, _ in pairs(node) do
                if self.keyToCell[childKey] then
                    self.keyToCell[childKey].Visible = false
                end
                table.insert(stack, childKey)
            end
        end
    end
end

function TreeList:IterativeShow(key)
    local stack = { key }
    while #stack > 0 do
        local current = table.remove(stack)
        local node = self.tree:Find(current)
        if node then
            self.keyToCell[current].Visible = true
            if not self.collapsedTree[current] and not self.tree:IsLeaf(current) then
                for childKey, _ in pairs(node) do
                    table.insert(stack, childKey)
                end
            end
        end
    end
end

---@param tbl ExtuiTable
function TreeList:ApplyTreeTableStyle(tbl)
    tbl.RowBg = true
end

local spacing = 4
--- Renders the tree list
--- @param onComplete fun()?
function TreeList:RenderList(onComplete)
    -- validate renderOrder

    if self.__killRenderThread then
        self.__killRenderThread()
        self.__killRenderThread = nil
    end

    self:RecordSelectedItems()

    --- @type ExtuiTable
    self.rootTable = self.rootTable or self.listWindow:AddTable(self.label .. "##Root", 1)
    self.rootTable.OptimizedDraw = true
    self.rootTable.UserData = self.rootTable.UserData or {}
    if self.rootTable.UserData.Row then
        self.rootTable.UserData.Row:Destroy()
        self.rootTable.UserData.Row = nil
    end
    local row = self.rootTable:AddRow()
    self.rootTable.UserData.Row = row
    self:ApplyTreeTableStyle(self.rootTable)

    self.keyToArrow = {}
    self.keyToSlot = {}
    self.keyToSelectable = {}
    self.keyToCell = {
        --- @diagnostic disable-next-line
        [TreeTable.GetRootKey()] = row
    }
    self.keyToIndex = {}
    self.indexToKey = {}
    self.sortKeyCache = {}
    local itemCnt = 1

    local tree = self.tree
    local keyToArrow = self.keyToArrow
    local keyToSlot = self.keyToSlot
    local keyToSelectable = self.keyToSelectable
    local keyToCell = self.keyToCell
    local keyToIndex = self.keyToIndex
    local indexToKey = self.indexToKey

    local sortKeyCache = self.sortKeyCache
    local allKeys = self.tree:GetAllKeys()

    for _, key in pairs(allKeys) do
        sortKeyCache[key] = self:GetSortKey(key)
    end

    local eps = EPSILON
    local slotHeight = 5 * SCALE_FACTOR
    self.slotHeight = slotHeight
    local useThread = false
    local thread = nil
    local outerSuspended = false
    local yieldThreshold = 5 -- ms
    local lastYield = Ext.Timer.MonotonicTime()

    local yieldCnt = 0
    local function yieldThread()
        if not useThread then return end

        if Ext.Timer.MonotonicTime() - lastYield < yieldThreshold then return end
        lastYield = Ext.Timer.MonotonicTime()
        Ext.OnNextTick(function()
            if not thread then return end
            if coroutine.status(thread) == "suspended" then
                local ok, err = coroutine.resume(thread)
                if not ok then
                    Error("Error resuming TreeList render coroutine: " .. tostring(err))
                    self.panel.Disabled = false
                end
            else
                Error("TreeList render coroutine is no longer suspended!")
                self.panel.Disabled = false
            end

            yieldCnt = yieldCnt + 1
            --Debug("Yielded TreeList render coroutine after processing batch, total yields: " .. tostring(yieldCnt))
        end)
        coroutine.yield()
    end

    --local profileBefore = Ext.Timer.MicrosecTime()
    --local profileOutput = {}
    --local function sampleProfile(label)
    --    local now = Ext.Timer.MicrosecTime()
    --    profileOutput[#profileOutput+1] = { label = label, time = now - profileBefore }
    --    profileBefore = now
    --end
    local renderFunc = function()
        self.panel.Disabled = true
        self.hoveringKey = nil
        yieldThread()
        local stack = {}
        local rootChildren = self:GetOrderedChildren(TreeTable.GetRootKey())
        for i=#rootChildren, 1, -1 do
            table.insert(stack, { key = rootChildren[i], depth = 1 })
        end

        if #stack == 0 then
            self.panel.Disabled = false
            self.rootTable.Visible = false
            return
        end
        self.rootTable.Visible = true
        local lastCell = nil
        while #stack > 0 do
            if outerSuspended then
                self.panel.Disabled = false
                return
            end
            local item = table.remove(stack)
            local key, depth = item.key, item.depth
            local node = self.tree:Find(key)
            if node then
                local cell = row:AddCell()
                local slot = cell:AddButton("##" .. key .. "Slot")
                keyToSlot[key] = slot
                self:SetupHoveringDetection(cell, key)

                local indentDepth = (item.depth - 1) * 64 * SCALE_FACTOR
                local innerTab = cell:AddTable(self.label, 3)
                innerTab.PositionOffset = { 0, - slotHeight / 2 - spacing * SCALE_FACTOR}
                innerTab.OptimizedDraw = true
                innerTab.PreciseWidths = true
                innerTab.ColumnDefs[1] = { WidthFixed = true, Width = indentDepth }
                innerTab.ColumnDefs[2] = { WidthStretch = true }
                innerTab.ColumnDefs[3] = { WidthFixed = true }
                local indentRow = innerTab:AddRow()
                indentRow:AddCell() -- indent cell
                local leftCell = indentRow:AddCell()
                local fixedCell = indentRow:AddCell()
                cell.UserData = {
                    SelectableCell = leftCell,
                    FixedCell = fixedCell
                }
                local ele
                if tree:IsLeaf(key) then
                    ele = self:RenderLeaf(key, leftCell, fixedCell)
                    cell.Visible = false
                else
                    local icon = self.collapsedTree[key] and RB_ICONS.Tree_Collapsed or RB_ICONS.Tree_Expanded
                    local arrowImage = leftCell:AddImageButton("##" .. key, icon, IMAGESIZE.ROW)
                    StyleHelpers.ApplyBorderlessImageButtonStyle(arrowImage)
                    ele = self:RenderTree(key, leftCell, fixedCell)
                    ele.SameLine = true
                    keyToArrow[key] = arrowImage
                    cell.Visible = false

                    local children = self:GetOrderedChildren(key)
                    for i =#children, 1, -1 do
                        table.insert(stack, { key = children[i], depth = depth + 1 })
                    end
                end

                ele.AllowItemOverlap = true
                keyToSelectable[key] = ele
                keyToCell[key] = cell
                keyToIndex[key] = itemCnt
                indexToKey[itemCnt] = key
                itemCnt = itemCnt + 1

                lastCell = cell
            end
            yieldThread()
        end
        --sampleProfile("Finished creating UI elements")

        if lastCell then
            local lastSlot = row:AddCell():AddButton("##LastSlot")
            self:SetupSlot(lastSlot)
        end

        for key, ele in pairs(keyToSelectable) do
            if outerSuspended then
                self.panel.Disabled = false
                return
            end
            if ele.UserData and ele.UserData.IsLeaf then
                self:SetUpLeaf(ele, key)
            else
                self:SetUpTree(ele, key)
            end
            yieldThread()
        end
        --sampleProfile("Finished setting up selectables")

        for key, arrow in pairs(keyToArrow) do
            if outerSuspended then
                self.panel.Disabled = false
                return
            end
            self:SetupArrow(arrow, key)
            yieldThread()
        end
        --sampleProfile("Finished setting up arrows")

        for key, slot in pairs(keyToSlot) do
            if outerSuspended then
                self.panel.Disabled = false
                return
            end
            self:SetupSlot(slot, key)
            yieldThread()
        end

        self:IterativeShow(TreeTable.GetRootKey())
        self:OnRendered()
        if onComplete then
            onComplete()
        end
        self.__killRenderThread = nil
        self.panel.Disabled = false
        --_P("Finished in " .. tostring(Ext.Timer.MonotonicTime() - lastYield) .. " ms with " .. tostring(yieldCnt) .. " yields.")

        --for i, data in pairs(profileOutput) do
        --    _P(string.format("Profile %d: %s took %.2f ms", i, data.label, data.time))
        --end
    end

    if useThread then
        thread = coroutine.create(renderFunc)
        self.__killRenderThread = function()
            outerSuspended = true
        end

        local ok, err = coroutine.resume(thread)
        if not ok then
            Error("Error starting TreeList render coroutine: " .. tostring(err))
            self.panel.Disabled = false
        end
    else
        renderFunc()
    end
end

function TreeList:ClearList()
    --self:ClearSelection()
    self.keyToSelectable = {}
    self.keyToIndex = {}
    self.indexToKey = {}
    self.keyToCell = {}
    if self.rootTable and self.rootTable.UserData and self.rootTable.UserData.Row then
        self.rootTable.UserData.Row:Destroy()
        self.rootTable.UserData.Row = nil
    end
end

---@param key any
---@param node ExtuiTableCell
---@return ExtuiSelectable return the selectable
function TreeList:RenderLeaf(key, node, fixedCell)
    local selectable = node:AddSelectable(key) --[[@as ExtuiSelectable]]
    return selectable
end

---@param key any
---@param node ExtuiTableCell
---@return ExtuiSelectable return the selectable
function TreeList:RenderTree(key, node, fixedCell)
    local tree = node:AddSelectable(key) --[[@as ExtuiSelectable]]
    return tree
end

---@param key any
function TreeList:ToggleSelected(key)
    local ref = self.keyToSelectable[key]
    if ref then
        ref.Selected = not ref.Selected
    end
end

function TreeList:SetSelected(key, selected)
    local ref = self.keyToSelectable[key]
    if ref then
        ref.Selected = selected
    end
end

function TreeList:ClearSelection(notCallback)
    for k, ele in pairs(self.keyToSelectable) do
        ele.Selected = false
        ele.Highlight = false
    end
    if not notCallback then
        self:OnSelect()
    end
end

function TreeList:GetLowestSelected()
    local lowests = {}
    local lowestDepth = math.huge
    for key, _ in pairs(self:GetSelectedItems()) do
        local depth = self.tree:GetDepth(key)
        if depth and depth < lowestDepth then
            lowestDepth = depth
            lowests = { key }
        elseif depth and depth == lowestDepth then
            table.insert(lowests, key)
        end
    end
    return lowests
end

function TreeList:SelectLogic(key, parent)
    if self.InputStates.MultiSelect then
        -- do nothing, selectable will be marked selected by the selectable itself
    elseif self.InputStates.GroupSelect then
        if self.lastSelectedKey and self.keyToIndex and self.keyToIndex[self.lastSelectedKey] and self.keyToIndex[key] then
            local lastSelectedKey = self.lastSelectedKey
            local lastRef = self.keyToSelectable[self.lastSelectedKey]
            lastRef.Highlight = false
            local startIdx = self.keyToIndex[lastSelectedKey]
            local endIdx = self.keyToIndex[key]

            if startIdx and endIdx then
                self:ClearSelection(true)
                if startIdx > endIdx then
                    startIdx, endIdx = endIdx, startIdx
                end

                lastRef.Highlight = true
                for i = startIdx, endIdx do
                    local indexkey = self.indexToKey[i]
                    self:ToggleSelected(indexkey)
                end
            else
                Warning("Failed to determine range for group select")
                self:ToggleSelected(key)
            end
        else
            self:ToggleSelected(key)
        end
    else
        self:ClearSelection(true)
        self.keyToSelectable[key].Selected = true
        self.lastSelectedKey = key
        if parent and self.keyToSelectable[parent] and parent ~= TreeTable.GetRootKey() then
            self.keyToSelectable[parent].Highlight = true
        end
    end
end

function TreeList:SetupHoveringDetection(selectable, key)
    local onEnter = selectable.OnHoverEnter or function() end
    local onLeave = selectable.OnHoverLeave or function() end
    selectable.OnHoverEnter = function(sel)
        self.hoveringKey = key
        onEnter(sel)
    end
    selectable.OnHoverLeave = function(sel)
        self.hoveringKey = nil
        onLeave(sel)
    end
end

function TreeList:SetupDragDropFns()
    self.SelectableOnDragStart = function(sel)
        local key = sel.UserData and sel.UserData.Key
        if not self.InputStates.GroupSelect and not self.InputStates.MultiSelect then
            self:ClearSelection(true)
        end
        self.keyToSelectable[key].Selected = true
        self:OnSelect()
        local previewTable = sel.DragPreview:AddTable("##DragPreview", 2)
        previewTable.ColumnDefs[1] = { WidthStretch = true }
        previewTable.ColumnDefs[2] = { WidthFixed = true }
        self:ApplyTreeTableStyle(previewTable)
        local row = previewTable:AddRow()
        local keyToIndex = self.keyToIndex or {}
        for ikey, _ in RBUtils.SortedPairs(self:GetSelectedItems(), function(a, b)
            return keyToIndex[a] < keyToIndex[b]
        end) do
            local cell = row:AddCell()
            local fixedCell = row:AddCell()

            -- don't know why but this crashes
            --[[if self.tree:IsLeaf(ikey) then
                self:RenderLeaf(ikey, cell, fixedCell)
            else
                cell:AddImage(RB_ICONS.Collection, IMAGESIZE.ROW)
                local ele = self:RenderTree(ikey, cell, fixedCell)
                ele.SameLine = true
            end]] --


            cell:AddSelectable(self:GetSortKey(ikey))

            local ref = self.keyToCell[ikey]
            ref:SetStyle("Alpha", 0.5)
        end
        sel.UserData.UserDragStart(sel)
    end

    self.SelectableOnDragDrop = function(sel, drop)
        local dropped = drop.UserData or {}
        if dropped.Key then
            self:OnDragDrop(dropped.Key, sel.UserData.Key)
        end
    end

    self.SelectableOnDragEnd = function(sel)
        for ikey, _ in pairs(self:GetSelectedItems()) do
            local ref = self.keyToCell[ikey]
            if not ref then goto continue end
            ref:SetStyle("Alpha", 1.0)
            ::continue::
        end
    end
end

--- @param selectable ExtuiSelectable
function TreeList:SetupDragAndDrop(selectable)
    selectable.CanDrag = true
    selectable.DragDropType = "TreeList" .. self.label

    selectable.UserData = selectable.UserData or {}
    selectable.UserData.UserDragStart = selectable.OnDragStart or emptyFunc
    selectable.UserData.UserDragEnd = selectable.OnDragEnd or emptyFunc
    selectable.UserData.UserDragDrop = selectable.OnDragDrop or emptyFunc

    selectable.OnDragStart = self.SelectableOnDragStart
    selectable.OnDragEnd = self.SelectableOnDragEnd
    selectable.OnDragDrop = self.SelectableOnDragDrop
end

---@param selectable ExtuiSelectable
---@param key any
function TreeList:SetUpLeaf(selectable, key)
    selectable.SpanAllColumns = true

    selectable.UserData = selectable.UserData or {}
    selectable.UserData.Key = key
    selectable.UserData.IsLeaf = true

    if self.recordedSelectedItems[key] then
        selectable.Selected = true
    else
        selectable.Selected = false
    end

    selectable.UserData.UserOnClick = selectable.OnClick or emptyFunc
    selectable.OnClick = self.SelectableOnClick
    selectable.OnDoubleClick = self.SelectableOnDoubleClick
    --selectable.OnClick = self.FallBackSelectableOnClick

    self:SetupDragAndDrop(selectable, key)
end

local icons = RB_ICONS
local collapseUV = RB_ICON_UV01[icons.Tree_Collapsed]
local expandUV = RB_ICON_UV01[icons.Tree_Expanded]

function TreeList:SetupSelectableFns()
    local lastSelectedKey = nil
    self.SelectableOnClick = function(sel)
        lastSelectedKey = lastSelectedKey == sel.UserData.Key and nil or sel.UserData.Key
        self:SelectLogic(sel.UserData.Key, self.tree:GetParentKey(sel.UserData.Key))
        self:OnSelect()
        sel.UserData.UserOnClick(sel)
    end

    self.SelectableOnDoubleClick = function(e)
        if e.UserData and e.UserData.Key and e.UserData.Key == lastSelectedKey then
            self:SetupRenameInput(e.UserData.Key, e.Label)
        end
    end

    self.FallBackSelectableOnClick = RBUtils.DoubleClick(self.SelectableOnClick, self.SelectableOnDoubleClick)

    self.TreeUpdateLabel = function(sel)
        local key = sel.UserData and sel.UserData.Key
        if not self.keyToArrow[key] then return end
        local icon = self.collapsedTree[key] and collapseUV or expandUV
        self.keyToArrow[key].Image = icon
    end

    self.TreeExpand = function(sel)
        local key = sel.UserData and sel.UserData.Key
        self.collapsedTree[key] = nil
        self:IterativeShow(key)
        sel.UserData.UpdateLabel(sel)
    end


    self.TreeCollapse = function(sel)
        local key = sel.UserData and sel.UserData.Key
        self.collapsedTree[key] = true
        self:IterativeHide(key)
        sel.UserData.UpdateLabel(sel)
    end

    self.TreeToggle = function(sel)
        local key = sel.UserData and sel.UserData.Key
        self.collapsedTree[key] = not self.collapsedTree[key]
        if self.collapsedTree[key] then
            self:IterativeHide(key)
        else
            self:IterativeShow(key)
        end
        sel.UserData.UpdateLabel(sel)
    end
end

--- @class TreeListTreeUserData
--- @field Key TreeKey
--- @field IsTree boolean
--- @field ToggleLabel fun(sel:ExtuiSelectable)
--- @field Toggle fun(sel:ExtuiSelectable)
--- @field Collapse fun(sel:ExtuiSelectable)
--- @field Expand fun(sel:ExtuiSelectable)
--- @field UpdateLabel fun(sel:ExtuiSelectable)
--- @field UserOnClick fun(sel:ExtuiSelectable)

--- @param tree ExtuiSelectable
--- @param key TreeKey
function TreeList:SetUpTree(tree, key)
    --- @type TreeListTreeUserData
    local ud = tree.UserData or {}
    tree.UserData = ud

    ud.IsTree = true
    ud.Key = key

    tree.SpanAllColumns = true

    ud.UserOnClick = tree.OnClick or emptyFunc

    tree.OnClick = self.SelectableOnClick
    tree.OnDoubleClick = self.SelectableOnDoubleClick

    ud.Collapse = self.TreeCollapse
    ud.Expand = self.TreeExpand
    ud.Toggle = self.TreeToggle
    ud.UpdateLabel = self.TreeUpdateLabel

    self:SetupDragAndDrop(tree, key)
end

function TreeList:SetupArrowFns()
    self.ArrowOnClick = function(arrow)
        local key = arrow.UserData and arrow.UserData.Key
        if self.keyToSelectable[key] and self.keyToSelectable[key].UserData and self.keyToSelectable[key].UserData.Toggle then
            self.keyToSelectable[key].UserData.Toggle(self.keyToSelectable[key])
        end
    end

    self.ArrowOnRightClick = function(arrow)
        local key = arrow.UserData and arrow.UserData.Key
        self.collapsedTree[key] = not self.collapsedTree[key]
        if arrow.UserData.Show then
            self:ExpandAll(key)
        else
            self:CollapseAll(key)
        end

        arrow.UserData.Show = not arrow.UserData.Show
    end
end

---@param arrow ExtuiImageButton
---@param key any
function TreeList:SetupArrow(arrow, key)
    StyleHelpers.ApplyBorderlessImageButtonStyle(arrow)

    arrow.UserData = arrow.UserData or {}
    arrow.UserData.Key = key
    arrow.UserData.Show = self.collapsedTree[key] == true

    arrow.OnClick = self.ArrowOnClick
    arrow.OnRightClick = self.ArrowOnRightClick
end

function TreeList:SetupSlotFns()
    self.SlotOnDragDrop = function(slot, drop)
        local dropped = drop.UserData or {}
        if dropped.Key then
            self:OnSlotDragDrop(dropped.Key, slot.UserData.Key)
        end
    end
end

--- @param slot ExtuiButton
function TreeList:SetupSlot(slot, key)
    local slotHeight = self.slotHeight
    slot.PositionOffset = { 0, -slotHeight / 2 }
    slot.Size = { -EPSILON, slotHeight }

    slot:SetColor("Button", {0,0,0,0})
    slot:SetColor("ButtonHovered", {0,0,0,0})
    slot:SetColor("ButtonActive", {0,0,0,0})

    slot:SetColor("DragDropTarget", {1,1,1,1})
    slot:SetColor("DragDropTargetBg", {1, 1, 1, 1})

    slot.UserData = slot.UserData or {}
    slot.UserData.Key = key
    slot.DragDropType = "TreeList" .. self.label
    slot.CanDrag = false
    slot.OnDragDrop = self.SlotOnDragDrop
end

function TreeList:OnRenameInput(key, newName) end

function TreeList:SetupRenameInput(key, userLabel)
    if self.IsRenaming then return end
    local isLeaf = self.keyToSelectable[key] ~= nil
    local selec = isLeaf and self.keyToSelectable[key]
    if not selec then return end

    self.IsRenaming = true
    selec.Visible = false

    local node = self.keyToCell[key].UserData.SelectableCell
    if not node then
        self.IsRenaming = false
        selec.Visible = true
        return
    end

    userLabel = userLabel:gsub("##.*", "") -- remove id suffix
    local input = node:AddInputText("", userLabel) --[[@type ExtuiInputText?]]
    input.SizeHint = { -EPSILON, 0 }
    input.EnterReturnsTrue = true
    input.IDContext = "TreeList" .. self.label .. "RenameInput"
    input.SameLine = true
    --input.SizeHint = { #userLabel * 16 + 32, IMAGESIZE.SMALL[2] }

    local function rerender()
        if input then
            input:Destroy()
            input = nil
        end
        selec.Visible = true
        self.IsRenaming = false
    end

    local function rename()
        if not input then return end
        local newName = input.Text
        if newName == userLabel then
            rerender()
            return
        end
        input:Destroy()
        input = nil
        self.IsRenaming = false
        self:OnRenameInput(key, newName, selec)
    end

    input.OnChange = function(e)
        if not e.EnterReturnsTrue then return end
        rename()
    end

    Timer:After(3000, function(timerID)
        Timer:EveryFrame(function(timerID)
            local ok, focused = pcall(ImguiHelpers.IsFocused, input)
            if not ok then
                pcall(rerender)
                return UNSUBSCRIBE_SYMBOL
            end

            if not focused and input then
                pcall(rerender)
                return UNSUBSCRIBE_SYMBOL
            end
        end)
    end)
end

function TreeList:RenderCustomTopBar(panel)
    panel.Visible = false
end

function TreeList:ExpandAll(key)
    key = key or TreeTable.GetRootKey()

    self.collapsedTree = self.collapsedTree or {}


    self.collapsedTree[key] = nil
    self.keyToSelectable[key].UserData.Expand(self.keyToSelectable[key])

    local childStack = {}
    table.insert(childStack, key)

    while #childStack > 0 do
        local current = table.remove(childStack)
        local node = self.tree:Find(current)
        if node and not self.tree:IsLeaf(current) then
            for childKey, _ in pairs(node) do
                if not self.tree:IsLeaf(childKey) then
                    table.insert(childStack, childKey)
                    self.keyToSelectable[childKey].UserData.Expand(self.keyToSelectable[childKey])
                end
            end
        end
    end
end

function TreeList:SelectAll(key)
    local rootKey = TreeTable.GetRootKey()
    if not key then key = rootKey end
    if key == rootKey then
        for k, item in pairs(self.keyToSelectable) do
            item.Selected = true
        end

        self:OnSelect()
        return
    end

    local stack = { key }
    while #stack > 0 do
        local current = table.remove(stack)
        local node = self.tree:Find(current)
        if node then
            self.keyToSelectable[current].Selected = true
            if not self.tree:IsLeaf(current) then
                for childKey, _ in pairs(node) do
                    table.insert(stack, childKey)
                end
            end
        end
    end

    self:OnSelect()
end

function TreeList:CollapseAll(key)
    key = key or TreeTable.GetRootKey()

    self.collapsedTree = self.collapsedTree or {}

    self.collapsedTree[key] = nil
    self.keyToSelectable[key].UserData.Expand(self.keyToSelectable[key])

    local childStack = {}
    table.insert(childStack, key)

    while #childStack > 0 do
        local current = table.remove(childStack)
        local node = self.tree:Find(current)
        if node and not self.tree:IsLeaf(current) then
            for childKey, _ in pairs(node) do
                if not self.tree:IsLeaf(childKey) then
                    table.insert(childStack, childKey)
                    self.keyToSelectable[childKey].UserData.Collapse(self.keyToSelectable[childKey])
                end
            end
        end
    end
end

--- @return table<any, boolean> selected items
function TreeList:GetSelectedItems()
    local selectedItems = {}
    for key, item in pairs(self.keyToSelectable) do
        if item.Selected then
            selectedItems[key] = true
        end
    end
    return selectedItems
end

function TreeList:RecordSelectedItems()
    self.selectedItems = self:GetSelectedItems()
end

function TreeList:GetOrderedChildren(parentKey)
    local isChild, list = {}, {}
    for k in pairs(self.tree:Find(parentKey) or {}) do
        isChild[k] = true
        list[#list + 1] = k
    end

    local result, seen = {}, {}
    for _, k in ipairs(self.keyToOrder[parentKey] or {}) do
        if isChild[k] and not seen[k] then
            result[#result + 1] = k
            seen[k] = true
        end
    end

    local fresh = {}
    for _, k in ipairs(list) do
        if not seen[k] then fresh[#fresh + 1] = k end
    end
    
    if #fresh > 0 then
        table.sort(fresh, function(a, b) return self:ChildrenComparator(a, b) end)
        for _, k in ipairs(fresh) do result[#result + 1] = k end
    end
    
    self.keyToOrder[parentKey] = result
    return result
end

function TreeList:ClearOrderCache()
    self.keyToOrder = {}
end

function TreeList:ChildrenComparator(a, b)
    local ka, kb = self.sortKeyCache[a], self.sortKeyCache[b]
    if ka ~= kb then
        if type(ka) ~= type(kb) then
            return type(ka) < type(kb)
        end
        return ka < kb
    end
    return tostring(a) < tostring(b)
end

function TreeList:GetMovableSelection()
    local selected = self:GetSelectedItems()
    local moving = {}
    for key in pairs(selected) do
        -- if the parent of the selected item is not selected, we need to reparent it
        if not selected[self.tree:GetParentKey(key)] then
            moving[#moving + 1] = key
        end
    end
    table.sort(moving, function(a, b) return self.keyToIndex[a] < self.keyToIndex[b] end)
    return moving
end

function TreeList:OnSlotDragDrop(from, to)
    --- to can be nil, which means drop to the lastSlot
    if not from or (to and from == to) then return end
    local rootKey = TreeTable.GetRootKey()
    local parent = to and (self.tree:GetParentKey(to) or rootKey) or rootKey
    local moving = self:GetMovableSelection()
    if #moving == 0 then moving = { from } end
    self:Reorder(moving, parent, to)
end

function TreeList:OnDragDrop(from, to)
   if not from or (to and from == to) then return end
    local tree = self.tree
    local rootKey = TreeTable.GetRootKey()
    local parent = tree:IsLeaf(to) and (tree:GetParentKey(to) or rootKey) or to
    if not parent then
        parent = rootKey
    end
    local moving = self:GetMovableSelection()
    if #moving == 0 then moving = { from } end

    -- if target is a leaf, move before it, otherwise append to the end of the tree
    local beforeKey = tree:IsLeaf(to) and to or nil
    self:Reorder(moving, parent, beforeKey)
end

--- @param toMove any[] keys to move inside the parent
--- @param parentKey any the new parent key
--- @param beforeKey any? the key to place the moving items before, if nil then place at the end
function TreeList:Reorder(toMove, parentKey, beforeKey)
    local tree = self.tree
    local rootKey = TreeTable.GetRootKey()

    local valid = {}
    local ancestors = { [parentKey] = true }
    for _, key in pairs(tree:GetPath(parentKey)) do
        ancestors[key] = true
    end

    for _, key in pairs(toMove) do
        -- if the moving item is an ancestor of the target parent, skip it
        if not ancestors[key] then
            table.insert(valid, key)
        end
    end

    toMove = valid

    if #toMove == 0 then return end

    local movingSet = {}
    for _, key in pairs(toMove) do
        movingSet[key] = true
    end

    --- reparenting if the parent of the moving item is not the same as the target parent
    for _, key in pairs(toMove) do
        if ((tree:GetParentKey(key) or rootKey)  ~= parentKey) then
            tree:Reparent(key, parentKey)
        end
    end

    local siblings = self:GetOrderedChildren(parentKey)

    local anchor = nil
    if beforeKey then
        local idx
        for i, s in ipairs(siblings) do
            if s == beforeKey then idx = i break end
        end
        if idx then
            for i = idx, #siblings do
                if not movingSet[siblings[i]] then
                    anchor = siblings[i]
                    break
                end
            end
        end
    end

    local newOrder, placed = {}, false
    for _, s in ipairs(siblings) do
        --- if find the anchor the place the moving set before it
        if s == anchor then
            for _, k in ipairs(toMove) do newOrder[#newOrder + 1] = k end
            placed = true
        end
        if not movingSet[s] then newOrder[#newOrder + 1] = s end
    end
    if not placed then
        --- if not then place the moving set at the end of the list
        for _, k in ipairs(toMove) do newOrder[#newOrder + 1] = k end
    end

    self.keyToOrder[parentKey] = newOrder
    self:ClearSelection()
    self:RenderList()
end

function TreeList:GetSortKey(key)
    return tostring(key)
end

---@param selectedItems table<any, boolean>
function TreeList:OnSelect(selectedItems) end

function TreeList:OnDragStart(dragKey) end

function TreeList:OnDragEnd(dragKey) end

function TreeList:OnAttach() end

function TreeList:OnDetach() end

function TreeList:OnRendered() end

--- setup functions that rely on itemRefs or arrowRefs,
