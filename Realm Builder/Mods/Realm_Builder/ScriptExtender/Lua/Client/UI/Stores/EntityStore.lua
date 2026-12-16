--- @type table<string, EntityData>
local EntityDatas = {}
local BindDatas = {}
local GuidToDisplayName = {}
local DisplayNameToGuid = {}
local sceneryMap = {}
local cachedToRestore = {}

local function unpadName(name)
    if string.find(name, "_%d%d%d$") then
        name = string.gsub(name, "_%d%d%d$", "")
    end

    return name
end

--- @param displayName string
--- @param guid string
local function findUniqueName(displayName, guid)

    local unpadpedName = unpadName(displayName)
    local returnName = unpadpedName

    local cnt = 1
    while DisplayNameToGuid[returnName] and DisplayNameToGuid[returnName] ~= guid do
        cnt = cnt + 1
        local suf = RBStringUtils.PadNumber(cnt, 3)
        returnName = unpadpedName .. "_" .. suf
    end

    return returnName
end

local function addName(displayName, guid)
    if DisplayNameToGuid[displayName] then
        local existingGuid = DisplayNameToGuid[displayName]
        if existingGuid ~= guid then
            local newName = findUniqueName(displayName, guid)
            DisplayNameToGuid[newName] = guid
            GuidToDisplayName[guid] = newName
            return newName
        end
    else
        DisplayNameToGuid[displayName] = guid
        GuidToDisplayName[guid] = displayName
    end
    return displayName
end

local function removeName(displayName)
    if DisplayNameToGuid[displayName] then
        local guid = DisplayNameToGuid[displayName]
        DisplayNameToGuid[displayName] = nil
        GuidToDisplayName[guid] = nil
    end
end


--- @class FilterEditInfo
--- @field RemovedTags string[]

--- @type table<GUIDSTRING, FilterEditInfo> 
local toUpdateForFilterCache = {}
local filterDirty = false

--- @type table<string, table<GUIDSTRING, boolean>>
local tagMap = {}
--- @type table<string, table<GUIDSTRING, boolean>>
local groupMap = {}

--- @type table<string, integer>
local tagCount = {}

--- @type table<string, integer>
local groupCount = {}

local entityNameBlacklist = {
    ["Camera"] = true,
}


--- @param t table
--- @param v any
--- @return boolean
local function uniqueInsert(t, v)
    if not table.find(t, v) then
        table.insert(t, v)
        return true
    end
    return false
end

--- @param fns fun()[]?
local function callFns(fns)
    if fns then
        for _, fn in ipairs(fns) do
            fn()
        end
    end
end

--- @class EntityData
--- @field Guid string
--- @field DisplayName string
--- @field TemplateId string -- name_uuid
--- @field TemplateType 'item'|'character'|'scenery'|string
--- @field Tags string[]
--- @field Group string
--- @field Note string
--- @field IconTintColor vec4
--- @field VisualPreset RB_VisualPreset
--- @field Visible boolean
--- @field Gravity boolean
--- @field DisableGravityUntilMoved boolean
--- @field CanInteract boolean
--- @field Movable boolean
--- @field CanBeLooted boolean
--- @field LevelName string
--- @field Parent string? -- collection parent
--- @field Position Vec3?
--- @field Rotation Quat?
--- @field Scale Vec3?
--- @field Icon string?
--- mostly for export use
--- @field OverrideVisualUuid string?
--- @field OriginalVisualUuid string?
--- @field UseCustomVisualParameters boolean?
--- @field OverrideVisualParameters RB_ParameterSet?
--- @field WanderConfig WanderConfig? -- character only
--- @field VisualObjectMaterialOverride RB_ObjectEdit? -- item only
--- for preset to create a collection tree
--- @field Root string? -- root group name
--- @field Tree treeNode? -- tree structure of the collection
--- @field Collections table<string, string>? -- name of the collection

--- @class EntityStore
--- @field AddEntity fun(self:EntityStore, guid:string, data:EntityData|EntityData)
--- @field RemoveEntity fun(self:EntityStore, guid:string)
--- @field SetEntity fun(self:EntityStore, guid:string, data:EntityData)
--- @field GetEntity fun(self:EntityStore, guid:string):EntityHandle?
--- collection
--- @field CreateCollection fun(self:EntityStore, colName:string, parentKey:string?):string?, string?
--- @field RegisterCollection fun(self:EntityStore, colId:string, colName:string, parentKey:string?):string?, string?
--- @field DestroyCollection fun(self:EntityStore, colId:string)
--- @field RenameCollection fun(self:EntityStore, colId:string, newName:string):string?
--- export
--- @field GetStoredData fun(self:EntityStore, guid:string):EntityData|nil
--- @field GetStoredDatas fun(self:EntityStore, guids:string[]):table<string, EntityData>
--- @field GetExportCopy fun(self:EntityStore, guids:GUIDSTRING[]):table<GUIDSTRING, EntityData>
--- @field GetAllStored fun(self:EntityStore):table<string, EntityData>
--- @field CountGroupAndTag fun(self:EntityStore): (table<string, number>, table<string, number>)
--- @field GetDisplayNameFromGuid fun(self:EntityStore, guid:string):string|nil
--- @field GetGuidFromDisplayName fun(self:EntityStore, displayName:string?):string
--- @field RegisterDisplayName fun(self:EntityStore, displayName:string, guid?:string, discardName?:string):string?
--- @field RemoveDisplayName fun(self:EntityStore, displayName:string?)
--- @field GetAllDisplayNames fun(self:EntityStore):string[]
EntityStore = {
    Tree = TreeTable.new(),
    BindSubscriptions = {},
    FilterChangeSubscriptions = {}
}

setmetatable(EntityStore, {
    __index = function(t, k)
        return rawget(t, k) or EntityStore:GetStoredData(k)
    end,
    __newindex = function(t, k, v)
        if type(k) == "string" and type(v) ~= "function" then
            EntityDatas[k] = v
        else
            rawset(t, k, v)
        end
    end
})

function EntityStore:SetupServerListeners()
    Debug("Setting up EntityStore server listeners...")
    local popupNotif = Notification.new("Realm Builder")
    popupNotif.Pivot = {0.5, 0.1}
    popupNotif.FlickToDismiss = true

    NetChannel.Entities.Added:SetHandler(function (data)
        if not data.Entities or #data.Entities == 0 then
            return
        end

        local list = {}
        local now = Ext.Timer.MonotonicTime()
        for _, entity in ipairs(data.Entities) do
            if not EntityDatas[entity.Guid] then
                self:AddEntity(entity.Guid, entity)
                --Debug("New Prop", prop)
                table.insert(list, entity.Guid)
            end
        end
        now = Ext.Timer.MonotonicTime()
        if RB_GLOBALS.MainMenu then
            RB_GLOBALS.MainMenu:NewEntityAdded(list)
        end
        --Debug(string.format("Notified UI of %d new entities in %.2f ms", #list, (Ext.Timer.MonotonicTime() - now)))
    end)

    NetChannel.Entities.Deleted:SetHandler(function (data)
        if #data == 0 then
            return
        end

        for _, guid in ipairs(data) do
            if guid ~= nil and guid ~= "" and EntityDatas[guid] then
                EntityStore:RemoveEntity(guid)
            end
        end
        RB_GLOBALS.MainMenu:EntityDeleted(data)
    end)

    NetChannel.AttributeChanged:SetHandler(function(data)
        for _,guid in pairs(data.Guid) do
            if EntityDatas[guid] and data.Attributes and data.Attributes.Visible ~= nil then
                EntityDatas[guid].Visible = data.Attributes.Visible
                RB_GLOBALS.MainMenu.entityMenu:OuterUpdateEyeIcon(guid)
            end
        end
    end)

    local subs = self.BindSubscriptions
    NetChannel.BindProps:SetHandler(function(data)
        for _, info in ipairs(data.BindInfos) do
            local guid = info.Guid
            local parent = info.BindParent
            if RBUtils.IsCamera(parent) then parent = CAMERA_SYMBOL end
            if not parent then BindDatas[guid] = nil goto continue end
            BindDatas[guid] = BindDatas[guid] or {}
            BindDatas[guid].BindParent = parent
            BindDatas[guid].KeepLookingAt = info.KeepLookingAt
            BindDatas[guid].FollowParent = info.FollowParent

            if subs[guid] then
                for _, fn in ipairs(subs[guid]) do
                    fn(BindDatas[guid])
                end
            end

            ::continue::
        end
    end)
end

---@param guid GUIDSTRING
---@param callback fun(data:BindInfo)
---@return RBSubscription?
function EntityStore:SubscribeToBindChanges(guid, callback)
    if not guid or guid == "" then
        Error("SubscribeToBindChanges called with invalid guid")
        return nil
    end

    local subs = self.BindSubscriptions
    subs[guid] = subs[guid] or {}
    table.insert(subs[guid], callback)

    local sub = {}
    local unsub = function()
        for i, cb in ipairs(subs[guid]) do
            if cb == callback then
                table.remove(subs[guid], i)
                break
            end
        end
    end

    return { Unsubscribe = unsub, ID = sub }
end

function EntityStore:IsSpawned(guid)
    return EntityDatas[guid] ~= nil
end

---@param guid string
---@param data EntityData
function EntityStore:AddEntity(guid, data)
    --- currently rebuild the preset's collection tree from here
    if data.RootKey and data.Root and data.Tree and data.Collections then
        self:CreateCollecitonTree(data.RootKey, data.Root, data.Tree, data.Collections)
    end
    
    if cachedToRestore[guid] then
        data = cachedToRestore[guid]
        cachedToRestore[guid] = nil
    end

    EntityDatas[guid] = data

    if data.TemplateType then
        data.Tags = data.Tags or {}
        if not table.find(data.Tags, data.TemplateType) then
            table.insert(data.Tags, data.TemplateType)
        end
    end

    if data.IsScenery then
        data.Icon = RB_ICONS.Scenery
    end

    self:RegisterDisplayName(data.DisplayName or RBGetDisplayNameForTemplateId(data.TemplateId), guid)
        
    if data.Parent then
        local parentKey = data.Parent
        if not self.Tree:Find(parentKey) then
            if parentKey and cachedToRestore[parentKey] then
                self:RegisterCollection(parentKey, cachedToRestore[parentKey])
                cachedToRestore[parentKey] = nil
            elseif DisplayNameToGuid[parentKey] and (not self.Tree:IsLeaf(DisplayNameToGuid[parentKey])) then
                parentKey = DisplayNameToGuid[parentKey]
            else
                _, parentKey = self:CreateCollection(data.Parent)
            end
        end

        if not parentKey then
            Warning("Failed to add entity " .. guid .. " to tree because parent group is invalid: " .. tostring(data.Parent))
        else
            self.Tree:AddLeaf(guid, {}, parentKey)
        end
    else
        self.Tree:AddLeaf(guid, {})
    end

    self:BuildFilterCacheForGuid(guid)
    filterDirty = true
    callFns(self.FilterChangeSubscriptions)
end

function EntityStore:RemoveEntity(guid)
    cachedToRestore[guid] = self:GetStoredData(guid)
    self.Tree:Remove(guid)
    self:RemoveDisplayName(EntityDatas[guid] and EntityDatas[guid].DisplayName)

    for tagName, map in pairs(tagMap) do
        if map[guid] then
            map[guid] = nil
            tagCount[tagName] = (tagCount[tagName] or 1) - 1
            if tagCount[tagName] <= 0 then
                tagCount[tagName] = nil
            end
        end
    end

    for groupName, map in pairs(groupMap) do
        if map[guid] then
            map[guid] = nil
            groupCount[groupName] = (groupCount[groupName] or 1) - 1
            if groupCount[groupName] <= 0 then
                groupCount[groupName] = nil
            end
        end
    end

    callFns(self.FilterChangeSubscriptions)

    EntityDatas[guid] = nil
end

function EntityStore:SetProp(guid, data)
    for k, v in pairs(data) do
        if EntityDatas[guid] then
            EntityDatas[guid][k] = v
        end
    end
end

--- @param guid string
--- @return EntityData|nil
function EntityStore:GetStoredData(guid)
    if not EntityDatas[guid] then
        return nil
    end

    local rootKey = self.Tree.GetRootKey()
    local entity = Ext.Entity.Get(guid) --[[@as EntityHandle]]
    local data = EntityDatas[guid]
    if entity then
        data.CanInteract = entity.CanInteract and true or false
        --data.Visible = not entity.Invisibility
        data.Gravity = not entity.GravityDisabled 
        data.Movable = entity.CanMove and true or false
        data.CanBeLooted = entity.CanBeLooted and true or false
        data.Position = { RBGetPosition(guid) }
        data.Rotation = { RBGetRotation(guid) }
        data.Scale = { RBGetScale(guid) }
        local parentKey = self.Tree:GetParentKey(guid)
        data.Parent = parentKey == rootKey and nil or parentKey
        
        if EntityHelpers.IsCharacter(guid) then
            data.Gravity = nil
            data.CanBeLooted = nil
            data.Movable = nil
        elseif entity.Scenery then
            data.CanBeLooted = nil
            data.Movable = nil
        end
    end

    return data
end

function EntityStore:GetEntityPath(guid)
    return self.Tree:GetPath(guid, true, true)
end

--- @param guid any
--- @return 'item'|'character'|'scenery'|nil
function EntityStore:GetStoredTemplateType(guid)
    local data = self:GetStoredData(guid)
    if not data then
        return nil
    end
    local template = Ext.Template.GetTemplate(RBUtils.TakeTailTemplate(data.TemplateId))
    if not template then
        return nil
    end
    return template.TemplateType
end

function EntityStore:GetStoredDatas(guids)
    local results = {}
    for _, guid in pairs(guids) do
        if EntityDatas[guid] then
            results[guid] = self:GetStoredData(guid)
        end
    end
    return results
end

---@return table<GUIDSTRING, EntityData>
function EntityStore:GetAllStored()
    return RBUtils.DeepCopy(EntityDatas)
end

function EntityStore:GetEntity(guid)
    return Ext.Entity.Get(guid)
end

---@param displayName string
---@param guid GUIDSTRING
---@param discardName string?
---@return string|nil registered
function EntityStore:RegisterDisplayName(displayName, guid, discardName)
    if not displayName or displayName == "" then
        return
    end

    self:RemoveDisplayName(discardName)

    if entityNameBlacklist[displayName] then
        displayName = displayName .. " (Prop)"
    end

    local returnName = addName(displayName, guid)

    EntityDatas[guid].DisplayName = returnName

    return returnName
end

function EntityStore:RemoveDisplayName(displayName)
    if not displayName or displayName == "" then
        return
    end

    removeName(displayName)
end

function EntityStore:GetAllDisplayNames()
    local names = {}
    for guid, displayName in pairs(GuidToDisplayName) do
        if displayName and displayName ~= "" then
            table.insert(names, displayName)
        end
    end
    return names
end

--- @param guid GUIDSTRING
--- @return string|nil
function EntityStore:GetDisplayName(guid)
    return GuidToDisplayName[guid]
end

function EntityStore:GetGuidFromPropName(displayName)
    if DisplayNameToGuid[displayName] then
        return DisplayNameToGuid[displayName]
    end
    return nil
end

function EntityStore:GetBindParent(guid)
    return BindDatas[guid] and BindDatas[guid].BindParent or nil
end


--- @param guid GUIDSTRING
--- @return BindInfo|nil
function EntityStore:GetBindInfo(guid)
    return BindDatas[guid] or {}
end

--- these attributes are not needed for export
local uselessExportAttributes = {
    "Path",
    "Tags",
    "Group",
    "Note",
    "IconTintColor",
    "VisualPreset",
    "Persistent",
}

local uselessSceneryAttributes = {
    "CanInteract",
    "Movable",
    "Visible",
    "Gravity",
    "IsScenery",
    "DisplayName",
    "IsScenery",
    "CanBeLooted",
}

--- @param entData EntityData
function EntityStore:DeleteUselessExportAttributes(entData)
    for _, attr in pairs(uselessExportAttributes) do
        entData[attr] = nil
    end
    if entData.TemplateType == "scenery" then
        for _, attr in pairs(uselessSceneryAttributes) do
            entData[attr] = nil
        end
    end
end

---@param guids GUIDSTRING[]
---@return table<GUIDSTRING, EntityData>
function EntityStore:GetExportCopy(guids)
    local results = {}
    local hostLevel = _C().Level and _C().Level.LevelName or nil
    if not hostLevel then
        Warning("[Realm Builder] GetExportCopy called but host level is nil!")
        return results
    end
    for _, guid in pairs(guids) do
        if EntityDatas[guid] then
            local entity = Ext.Entity.Get(guid)
            if not entity then goto continue end
            local data = RBUtils.DeepCopy(self:GetStoredData(guid)) --[[@as EntityData]]
            local template = Ext.Template.GetTemplate(RBUtils.TakeTailTemplate(data.TemplateId))
            if not template then goto continue end
            data.TemplateType = template.TemplateType

            if data.TemplateType == "TileConstruction" then 
                goto continue
            end

            results[guid] = data
            self:DeleteUselessExportAttributes(data)

            data.Position = { RBGetPosition(guid) }
            data.Rotation = { RBGetRotation(guid) }
            data.Scale = { RBGetScale(guid) }
            if #data.Scale == 0 then
                data.Scale = {1,1,1}
            end

            local hasIcon = template.TemplateType == "character" or template.TemplateType == "item"
            if data.Scale[1] and data.Scale[2] and data.Scale[3] then
                data.Scale = math.min(data.Scale[1], data.Scale[2], data.Scale[3])
            end
            data.DisplayIcon = RBGetIcon(guid)
            data.Icon = hasIcon and template.Icon or nil
            data.LevelName = entity.Level and entity.Level.LevelName or hostLevel
        
            local visualTab = VisualTab.FetchByGuid(guid)
            if data.TemplateType == "character" and template and visualTab then
                data.OverrideVisualParameters = visualTab:ExportModifiedMaterialParams()
    
                if not next(data.OverrideVisualParameters or {}) then
                    data.OverrideVisualParameters = nil
                    goto continue
                end
                data.OriginalVisualUuid = template.CharacterVisualResourceID
                data.UseCustomVisualParameters = true
            elseif (data.TemplateType == "item" or data.TemplateType == "scenery") and template and visualTab then
                local isVisual = Ext.Resource.Get(template.VisualTemplate, "Visual") 
                if isVisual then -- currently only support VisualTemplate override for visual resource
                    data.VisualObjectMaterialOverride = visualTab:ExportObjectEdit()
                    if not next(data.VisualObjectMaterialOverride or {}) then
                        data.VisualObjectMaterialOverride = nil
                        goto continue
                    end
                    data.OriginalVisualUuid = template.VisualTemplate
                    data.UseCustomVisualParameters = true
                    
                    if not data.VisualObjectMaterialOverride then
                        data.UseCustomVisualParameters = nil
                    end
                end
            end

            ::continue::
        end
    end
    return results
end

function EntityStore:UploadVisualPresets()
    --- @type table<GUIDSTRING, RB_VisualPreset>
    local data = {}
    for guid,_ in pairs(EntityDatas) do
        local visualTab = VisualTab.FetchByGuid(guid)
        if visualTab then
            data[guid] = visualTab:ExportVisualPreset()
        end
    end
    NetChannel.StoreVisualPresets:SendToServer(data)
end

EntityStore:SetupServerListeners()

--#region Collection

--- @param colName string
--- @param parent string?
--- @return string? finalName, string? colId
function EntityStore:CreateCollection(colName, parent)
    local colId = RBUtils.Uuid_v4()

    local finalName = findUniqueName(colName, colId)

    if not self.Tree:AddTree(colId, parent) then
        return
    end

    DisplayNameToGuid[finalName] = colId
    GuidToDisplayName[colId]     = finalName

    return finalName, colId
end

--- @param colId string
--- @param colName string
--- @param parentKey string?
--- @return string?
--- @return string?
function EntityStore:RegisterCollection(colId, colName, parentKey)
    if not colId or not colName then
        return
    end

    if self.Tree:Find(colId) then
        return
    end

    local finalName = addName(colName, colId)

    self.Tree:AddTree(colId, parentKey)

    return finalName, colId
end

--- @param colId string
--- @return boolean?
function EntityStore:RemoveCollection(colId)
    local groupName = GuidToDisplayName[colId]

    if not groupName then
        Warning("Attempt to destory a unknown group")
        return
    end

    if self.Tree:IsLeaf(colId) then
        Warning("Attempt to destory a group that is not a tree")
        return
    end

    local parentKey = self.Tree:GetParentKey(colId)
    if parentKey == self.Tree.GetRootKey() then parentKey = nil end

    local suc = self.Tree:RemoveButKeepChildren(colId)

    if not suc then
        Warning("Failed to destory group: " .. groupName)
        return
    end

    removeName(groupName)
    cachedToRestore[colId] = {
        DisplayName = groupName,
        Parent = parentKey
    }

    return suc
end

function EntityStore:CascadeRemoveCollection(colId)
    local groupName = GuidToDisplayName[colId]

    if not groupName then
        Warning("Attempt to destory a unknown group")
        return
    end

    if self.Tree:IsLeaf(colId) then
        return
    end

    local node = self.Tree:Find(colId)
    for childColId, _ in pairs(node or {}) do
        self:CascadeRemoveCollection(childColId)
    end

    local parentKey = self.Tree:GetParentKey(colId)
    if parentKey == self.Tree.GetRootKey() then parentKey = nil end

    local suc = self.Tree:RemoveButKeepChildren(colId)

    if not suc then
        Warning("Failed to destory group: " .. groupName)
        return
    end

    removeName(groupName)
    cachedToRestore[colId] = {
        DisplayName = groupName,
        Parent = parentKey
    }

    return suc

end

--- @param colId string
--- @return boolean?
function EntityStore:RestoreCollection(colId)
    local store = cachedToRestore[colId]

    if not store then
        Warning("Attempt to restore a unknown group")
        return
    end

    local finalName = addName(store.DisplayName, colId)
    if store.Parent and not self.Tree:Find(store.Parent) then
        if cachedToRestore[store.Parent] then
            self:RestoreCollection(store.Parent)
        else
            -- do nothing
        end
    end

    self.Tree:AddTree(colId, store.Parent)

    cachedToRestore[colId] = nil

    return true
end

--- @param colId string
--- @param newName string
--- @return string? finalName
function EntityStore:RenameCollection(colId, newName)
    local oldName = GuidToDisplayName[colId]

    if not oldName then
        Warning("Attempt to rename a unknown group")
        return
    end

    removeName(oldName)
    local finalName = addName(newName, colId)

    return finalName
end

--- @alias treeNode table<string, treeNode>

--- @param rootKey string
--- @param rootName string
--- @param tree treeNode
--- @param collectionNames table<string, string> 
function EntityStore:CreateCollecitonTree(rootKey, rootName, tree, collectionNames)
    local finalName, rootId = self:RegisterCollection(rootKey, rootName)

    if not finalName or not rootId then
        Warning("Failed to create collection tree with root name: " .. rootName)
        return
    end

    --- @type {Node: treeNode, ParentKey:string}
    local stack = { { Node = tree, ParentKey = rootId } }

    while #stack > 0 do
        local node = table.remove(stack)

        for childColId, childNode in pairs(node.Node) do
            local childName = collectionNames[childColId]
            if not childName then
                goto continue
            end

            local finalChildName, newChildId = self:RegisterCollection(childColId, childName, node.ParentKey)
            if not finalChildName or not newChildId then
                Warning("Failed to register collection with id: " .. childColId .. " and name: " .. childName)
                goto continue
            end

            table.insert(stack, { Node = childNode, ParentKey = newChildId })
            ::continue::
        end

        
    end
end

--#endregion Collection

--#region Filter

function EntityStore:BuildFilterCache()
    for guid, info in pairs(toUpdateForFilterCache) do
        local data = EntityDatas[guid]
        if data then
            for _, tag in ipairs(data.Tags or {}) do
                tagMap[tag] = tagMap[tag] or {}
                tagMap[tag][guid] = true
            end
            if data.Group and data.Group ~= "" then
                groupMap[data.Group] = groupMap[data.Group] or {}
                groupMap[data.Group][guid] = true
            end
            for _, tag in ipairs(info.RemovedTags or {}) do
                if tagMap[tag] then
                    tagMap[tag][guid] = nil
                end
            end
            if info.LastGroup and info.LastGroup ~= "" and groupMap[info.LastGroup] then
                groupMap[info.LastGroup][guid] = nil
            end
        end
    end

    for tag, guids in pairs(tagMap) do
        if not next(guids) then
            tagMap[tag] = nil
        end
    end

    for group, guids in pairs(groupMap) do
        if not next(guids) then
            groupMap[group] = nil
        end
    end

    toUpdateForFilterCache = {}
    filterDirty = false
end

function EntityStore:BuildFilterCacheForGuid(guid)
    local data = EntityDatas[guid]
    if not data then
        return
    end

    for _, tag in ipairs(data.Tags or {}) do
        tagMap[tag] = tagMap[tag] or {}
        tagMap[tag][guid] = true
    end
    if data.Group and data.Group ~= "" then
        groupMap[data.Group] = groupMap[data.Group] or {}
        groupMap[data.Group][guid] = true
    end
end

function EntityStore:CountTagAndGroup()
    if filterDirty then
        self:BuildFilterCache()
    else
        return tagCount, groupCount
    end

    --- @type table<string, integer>
    tagCount = {}
    groupCount = {}
    for tag, guids in pairs(tagMap) do
        tagCount[tag] = RBTableUtils.CountMap(guids)
    end

    for group, guids in pairs(groupMap) do
        groupCount[group] = RBTableUtils.CountMap(guids)
    end

    return tagCount, groupCount
end

function EntityStore:AddTagToEntity(guid, tagName)
    if not EntityDatas[guid] then return end
    EntityDatas[guid].Tags = EntityDatas[guid].Tags or {}
    if uniqueInsert(EntityDatas[guid].Tags, tagName) then
        toUpdateForFilterCache[guid] = toUpdateForFilterCache[guid] or {}
        filterDirty = true
        callFns(self.FilterChangeSubscriptions)
    end
end

function EntityStore:RemoveTagFromEntity(guid, tagName)
    if EntityDatas[guid] and EntityDatas[guid].Tags then
        for i, tag in ipairs(EntityDatas[guid].Tags) do
            if tag == tagName then
                table.remove(EntityDatas[guid].Tags, i)
                toUpdateForFilterCache[guid] = toUpdateForFilterCache[guid] or {}
                toUpdateForFilterCache[guid].RemovedTags = toUpdateForFilterCache[guid].RemovedTags or {}
                uniqueInsert(toUpdateForFilterCache[guid].RemovedTags, tagName)
                filterDirty = true
                callFns(self.FilterChangeSubscriptions)
                break
            end
        end
    end
end

function EntityStore:ToggleTagFromEntity(guid, tagName)
    if tagMap[tagName] and tagMap[tagName][guid] then
        self:RemoveTagFromEntity(guid, tagName)
    else
        self:AddTagToEntity(guid, tagName)
    end
end

function EntityStore:SetGroup(guid, groupName)
    if groupName == "" then
        groupName = nil
    end
    if EntityDatas[guid] then
        local oldGroup = EntityDatas[guid].Group
        EntityDatas[guid].Group = groupName
        
        if oldGroup then
            groupMap[oldGroup] = groupMap[oldGroup] or {}
            groupMap[oldGroup][guid] = nil
        end
        if groupName then 
            groupMap[groupName] = groupMap[groupName] or {}
            groupMap[groupName][guid] = true
        end

        filterDirty = true
        callFns(self.FilterChangeSubscriptions)
    end
end

function EntityStore:SetNote(guid, note)
    if EntityDatas[guid] then
        EntityDatas[guid].Note = note
    end
end

--- @param fn fun()
--- @return RBSubscription
function EntityStore:SubscribeToFilterChange(fn)
    local sub = {
        Unsubscribe = function()
            for i, f in ipairs(self.FilterChangeSubscriptions) do
                if f == fn then
                    table.remove(self.FilterChangeSubscriptions, i)
                    break
                end
            end
        end,
        ID = {}
    }

    table.insert(self.FilterChangeSubscriptions, fn)

    return sub
end

--- @param tags string[]?
--- @param group string?
--- @param note string?
--- @return table<GUIDSTRING, boolean>
function EntityStore:Filter(tags, group, note)
    local candiates = {}

    if (not tags or #tags == 0) and (not group or group == "") and (not note or note == "") then
        for guid in pairs(EntityDatas) do
            candiates[guid] = true
        end
        return candiates
    end

    if group and group ~= "" and groupMap[group] then
        for guid in pairs(groupMap[group]) do
            candiates[guid] = true
        end
    else
        for guid in pairs(EntityDatas) do
            candiates[guid] = true
        end
    end

    for _, tag in ipairs(tags or {}) do
        if not tagMap[tag] then
            return {}
        end
        for guid in pairs(candiates) do
            if not tagMap[tag][guid] then
                candiates[guid] = nil
            end
        end
    end

    if not note or note == "" then return candiates end

    for guid in pairs(candiates) do
        local data = EntityDatas[guid]
        if not (data.Note and data.Note ~= "" and string.find(data.Note, note)) then
           candiates[guid] = nil
        end
    end

    return candiates
end

--#endregion