--- workaround for spawning scenery
local isSpawning = false

--- @type table<integer, fun(data: SpawnResponseData)>
local spawnIdCallbacks = {}
local spawnId = 0

--- @param data SpawnResponseData
NetChannel.Spawn:SetHandler(function(data, userID)
    if data.RequestId then
        local callback = spawnIdCallbacks[data.RequestId]
        if callback then
            callback(data)
        end
    end
    if data.Idle ~= nil then
        isSpawning = not data.Idle
    end
end)

local function getSpawnId()
    spawnId = spawnId + 1
    return spawnId
end

--- @param id integer
--- @param callback fun(data: {Guid: GUIDSTRING, RequestId: integer})?
local function setSpawnIdCallback(id, callback)
    spawnIdCallbacks[id] = callback
end

--- @param prefabObj PrefabTemplate
---@param entInfo EntityData
local function spawnPrefab(prefabObj, entInfo)
    local pivotTransform = {
        Translate = entInfo.Position or { 0, 0, 0 },
        RotationQuat = entInfo.Rotation or { 0, 0, 0, 1 },
        Scale = { 1, 1, 1 }
    }
    local spawned = {}

    local reqId = getSpawnId()
    local folderName = prefabObj.Name
    local cnt = 1
    while EntityStore:GetDisplayName(folderName) do
        cnt = cnt + 1
        folderName = prefabObj.Name .. "_" .. RBStringUtils.PadNumber(cnt, 3)
    end

    local function pushCommand()
        HistoryManager:PushCommand({
            Undo = function()
                NetChannel.Delete:SendToServer({ Guid = spawned })
            end,
            Redo = function()
                NetChannel.Restore:SendToServer({ Guid = spawned })
            end,
            Description = "Spawn Prefab"
        })
    end

    local childrenCnt = #prefabObj.Children
    setSpawnIdCallback(reqId, function(data)
        table.insert(spawned, data.Guid)
        --_P("Spawned: " .. #spawned .. " / " .. childrenCnt)
        if #spawned == childrenCnt then
            pushCommand()
            setSpawnIdCallback(reqId, nil)
            --_P("Prefab spawn complete.")
        end
    end)

    for i, child in pairs(prefabObj.Children or {}) do
        local childTemplateId = child
        local childTemplateObj = Ext.Template.GetTemplate(childTemplateId)
        local childTemplateNameId = childTemplateObj.Name .. "_" .. child
        if not childTemplateObj then
            Warning("[spawnPrefab] Child template not found: " .. tostring(childTemplateId))
            goto continue
        end
        local childEntInfo = {}


        -- Calculate relative position/rotation
        local childTransform = MathUtils.ParentToWorldSpace(pivotTransform, prefabObj.ChildrenTransforms[i])
        if not childTransform then
            Warning("[spawnPrefab] Failed to calculate relative transform for prefab child.")
            childTransform = {
                Translate = pivotTransform.Translate,
                RotationQuat = pivotTransform.RotationQuat,
                Scale = { 1, 1, 1 }
            }
        end
        childEntInfo.Transform = childTransform
        childEntInfo.Parent = folderName

        NetChannel.Spawn:SendToServer({
            TemplateId = childTemplateNameId,
            EntInfo = childEntInfo,
            RequestId = reqId
        })
    
        ::continue::
    end
end

---@param template string
---@param entInfo EntityData|nil
function Commands.SpawnCommand(template, entInfo)
    entInfo = entInfo and RBUtils.DeepCopy(entInfo) or {}
    local packedData = {
        TemplateId = template,
        EntInfo = entInfo
    }
    local spawnedGuid = nil

    local templateObj = Ext.Template.GetTemplate(RBUtils.TakeTailTemplate(template))
    local isVisual = Ext.Resource.Get(template, "Visual")
    if not templateObj and not isVisual then
        Warning("[SpawnCommand] Template not found: " .. tostring(template))
        return
    end
    if templateObj and templateObj.TemplateType == "prefab" then
        --- @diagnostic disable-next-line
        spawnPrefab(templateObj, entInfo)
        return
    end
    if isVisual then
        packedData.EntInfo.DisplayName = RBStringUtils.GetLastPath(isVisual.SourceFile)
    end

    local reqId = getSpawnId()
    setSpawnIdCallback(reqId, function(data)
        spawnedGuid = data.Guid
        HistoryManager:PushCommand({
            Undo = function()
                NetChannel.Delete:SendToServer({ Guid = spawnedGuid })
            end,
            Redo = function()
                NetChannel.Restore:SendToServer({ Guid = spawnedGuid })
            end,
            Description = "Spawn Entity"
        })
    end)
    packedData.RequestId = reqId

    NetChannel.Spawn:SendToServer(packedData)
end

--- @param targets GUIDSTRING[]
function Commands.DuplicateCommand(targets)
    if #targets == 0 then return end
    local oriTransforms = {}
    for _, guid in pairs(targets) do
        oriTransforms[guid] = EntityHelpers.SaveTransform(guid)
    end
    local spawnedDuplications = {}
    local templateMap = {}
    local originStats = {}


    local duplicateCnt = 0
    local toGet = {}
    for _, guid in pairs(targets) do
        local stored = EntityStore:GetStoredData(guid)
        if stored then
            templateMap[guid] = stored.TemplateId
            originStats[guid] = RBUtils.DeepCopy(stored)
            originStats[guid].DisplayName = nil
            originStats[guid].Parent = stored.Parent
        else
            table.insert(toGet, guid)
        end
    end

    local spawn
    NetChannel.GetTemplate:RequestToServer({ Guid = toGet }, function(response)
        for guid, templateId in pairs(response.GuidToTemplateId) do
            templateMap[guid] = templateId
        end

        for _, guid in pairs(targets) do
            local templateId = templateMap[guid]
            if templateId then
                duplicateCnt = duplicateCnt + 1
            end
        end
        if duplicateCnt == 0 then
            Warning("[DuplicateCommand] No valid entities to duplicate.")
            return
        end
        spawn()
    end)

    local function selectAndPushCommand()
        local proxies = {}
        for _, guid in pairs(spawnedDuplications) do
            local proxy = MovableProxy.CreateByGuid(guid)
            if proxy then
                table.insert(proxies, proxy)
            end
        end

        HistoryManager:PushCommand({
            Undo = function()
                NetChannel.Delete:SendToServer({ Guid = spawnedDuplications })
            end,
            Redo = function()
                NetChannel.Restore:SendToServer({ Guid = spawnedDuplications })
            end,
            Description = "Duplicate Entities"
        })

        Timer:Ticks(30, function()
            RB_GLOBALS.TransformEditor:Select(proxies)
            RB_GLOBALS.TransformEditor.Gizmo:BeginDrag(nil, "Translate", {X = true, Y = true, Z = true})
        end)
    end

    local reqId = getSpawnId()
    setSpawnIdCallback(reqId, function(data)
        table.insert(spawnedDuplications, data.Guid)
        --_P("Duplicated: " .. #spawnedDuplications .. " / " .. duplicateCnt)
        if #spawnedDuplications == duplicateCnt then
            selectAndPushCommand()
            setSpawnIdCallback(reqId, nil)
            --_P("Duplication complete.")
        end
    end)

    function spawn()
        for guid, templateId in pairs(templateMap) do
            local transform = oriTransforms[guid]

            local entData = originStats[guid] or {}
            entData.Parent = originStats[guid] and originStats[guid].Parent or nil
            entData.Position = transform.Translate
            entData.Rotation = transform.RotationQuat
            NetChannel.Spawn:SendToServer({
                TemplateId = templateId,
                EntInfo = entData,
                RequestId = reqId
            })
        end
    end
end

--- @param data RB_SceneData
local function rebuildCollectionTree(data)
    local uuid = RBUtils.Uuid_v4
    local rootKey = uuid()
    local newCollectionNames = {}
    local oldToNew = {}

    for collectionId, collectionName in pairs(data.Collections or {}) do
        local newId = uuid()
        oldToNew[collectionId] = newId
        newCollectionNames[newId] = collectionName
    end

    data.Collections = newCollectionNames
    
    for _, spawned in pairs(data.Spawned or {}) do
        local p = spawned.Parent
        if not p or p == data.RootCollection or p == "" then
            spawned.Parent = rootKey
        elseif oldToNew[p] then
            spawned.Parent = oldToNew[p]
        else
            spawned.Parent = rootKey  -- unknown parent, never leave a dangling id
        end
    end

    local oldTree = TreeTable.FromTableStatic(data.Tree)

    for old, new in pairs(oldToNew) do
        oldTree:Rename(old, new)
    end

    data.RootKey = rootKey
    data.Tree = oldTree:ToTable()
end

--- the passed data is a copy of the original scene data, so we can modify it without affecting the original
--- @param data RB_SceneData
function Commands.SpawnPreset(data)
    local spawnedGuids = {}
    local toSpawnCnt = RBTableUtils.CountMap(data.Spawned)
    local pivotTransform = data.Transform

    local function pushCommand()
        HistoryManager:PushCommand({
            Undo = function()
                NetChannel.Delete:SendToServer({ Guid = spawnedGuids })
                EntityStore:CascadeRemoveCollection(data.RootKey)
            end,
            Redo = function()
                NetChannel.Restore:SendToServer({ Guid = spawnedGuids })
            end,
            Description = "Spawn Preset"
        })
    end
    
    local reqId = getSpawnId()
    setSpawnIdCallback(reqId, function(data)
        table.insert(spawnedGuids, data.Guid)

        --_P("Spawned: " .. #spawnedGuids .. " / " .. toSpawnCnt)
        if #spawnedGuids == toSpawnCnt then
            pushCommand()
            setSpawnIdCallback(reqId, nil)
            --_P("Preset spawn complete.")
        end
    end)

    local parentToWorld = MathUtils.ParentToWorldSpace
    local function spawnNode(entData)
        local localTransform = entData.Transform or {
            Translate = entData.Position or { 0, 0, 0 },
            RotationQuat = entData.Rotation or { 0, 0, 0, 1 },
            Scale = entData.Scale or { 1, 1, 1 }
        }
        if data.PresetType == "Relative" then
            entData.Transform = parentToWorld(pivotTransform, localTransform)
        else
            entData.Transform = localTransform
        end

        if not entData.Group then
            entData.Group = data.Name
        end

        NetChannel.Spawn:SendToServer({
            TemplateId = entData.TemplateId,
            EntInfo = entData or {},
            Type = data.SpawnType,
            RequestId = reqId
        })
    end

    local spawnedList = {}
    for savedGuid, entData in pairs(data.Spawned or {}) do
        table.insert(spawnedList, entData)
    end

    --- dirty hack to rebuild the collection tree
    local firstData = spawnedList[1]
    if firstData then
        rebuildCollectionTree(data)
        firstData.RootKey = data.RootKey
        firstData.Root = data.Name
        firstData.Tree = data.Tree
        firstData.Collections = data.Collections
    end

    for _, entData in pairs(spawnedList) do
        spawnNode(entData)
    end
end

SpawnInspector = {}

function SpawnInspector.IsSpawning()
    return isSpawning
end