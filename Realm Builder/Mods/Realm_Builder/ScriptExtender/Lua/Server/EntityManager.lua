--- @class EntityManager
--- @field SavedEntities table<string, EntityData>
--- @field CachedTransforms table<string, Transform>
--- @field CachedEntityData table<string, EntityData>
--- @field CreateAt fun(self: EntityManager, TemplateId: string, x:number?, y:number?, z:number?, rx:number?, ry:number?, rz:number?, w:number?): string|nil, string|nil
--- @field AddEntity fun(self: EntityManager, guid: string): string|nil
--- @field SetEntity fun(self: EntityManager, guid: string, entInfo: EntityData)
--- @field LoadFromModVar fun(self: EntityManager):any
--- @field DeleteEntities fun(self: EntityManager, guid: string|string[], doBroadcast: boolean?): boolean
--- @field DeleteEntityByTemplateId fun(self: EntityManager, TemplateId: string): string[]
--- @field DeleteAll fun(self: EntityManager)
--- @field FreeEntity fun(self: EntityManager, guids: string|string[])
EntityManager = {
    SavedEntities = {},
    CachedTransforms = {},
    CachedEntityData = {},
}

--- @class EntitySave
--- @field SavedEntities table<string, boolean>
--- @field DeleteOnNextSession table<string, boolean>
--- @field SavedTemplates table<string, string>
--- @field SavedVisualPresets table<string, RB_VisualPreset>

--- @return EntitySave
local function getModVar()
    local modVar = Ext.Vars.GetModVariables(ModuleUUID)
    if not modVar.EntityManager then
        modVar.EntityManager = {
            SavedEntities = {},
            DeleteOnNextSession = {},
            SavedTemplates = {},
            SavedVisualPresets = {},
        }
    end
    if not modVar.EntityManager.SavedEntities then
        modVar.EntityManager.SavedEntities = {}
    end
    if not modVar.EntityManager.DeleteOnNextSession then
        modVar.EntityManager.DeleteOnNextSession = {}
    end
    if not modVar.EntityManager.SavedTemplates then
        modVar.EntityManager.SavedTemplates = {}
    end
    if not modVar.EntityManager.SavedVisualPresets then
        modVar.EntityManager.SavedVisualPresets = {}
    end
    return modVar.EntityManager
end

local function setModVar(modVar)
    local allModVars = Ext.Vars.GetModVariables(ModuleUUID)
    allModVars.EntityManager = modVar
    Ext.Vars.DirtyModVariables(ModuleUUID)
end

Ext.Events.Shutdown:Subscribe(function ()
    local modVars = getModVar()
   
    for guid, _ in pairs(modVars.DeleteOnNextSession) do
        Osi.RequestDelete(guid)
        Osi.RequestDeleteTemporary(guid)
        modVars.SavedEntities[guid] = nil
        modVars.DeleteOnNextSession[guid] = nil
        modVars.SavedTemplates[guid] = nil
    end

    for guid, templteId in pairs(modVars.SavedTemplates) do
        if not RBUtils.IsItemOrCharacterTemplate(templteId) then
            Osi.RequestDelete(guid)
            Osi.RequestDeleteTemporary(guid)
            modVars.SavedEntities[guid] = nil
            modVars.DeleteOnNextSession[guid] = nil
            modVars.SavedTemplates[guid] = nil
        end
    end

    local allFlagged = Ext.Vars.GetEntitiesWithVariable(RB_FLAG_FIELD)
    for _,uuid in pairs(allFlagged) do
        if RB_FlagHelpers.HasFlag(uuid, "IsGizmo") or RB_FlagHelpers.HasFlag(uuid, "DeleteLater") then
            Osi.RequestDeleteTemporary(uuid)
            Osi.RequestDelete(uuid)
        end
    end

    setModVar(modVars)
end)

RegisterConsoleCommand("rb_dump_modvar", function ()
    local modVar = getModVar()
    RainbowDumpTable(modVar)
end, "Dump the EntityManager mod variable to console.")

function EntityManager:StoreGuid(guid, templateId)
    local modVar = getModVar()
    modVar.SavedEntities[guid] = true
    modVar.SavedTemplates[guid] = templateId or Osi.GetTemplate(guid)
    setModVar(modVar)
end

function EntityManager:DeleteEntities(guids)
    guids = RBUtils.NormalizeGuidList(guids)
    local modVar = getModVar()
    
    for _, guid in RBUtils.FilteredPairs(guids, function(_,guid) return self.SavedEntities[guid] ~= nil end) do
        modVar.DeleteOnNextSession[guid] = true
        modVar.SavedEntities[guid] = nil

        self.CachedTransforms = self.CachedTransforms or {}
        self.CachedTransforms[guid] = EntityHelpers.SaveTransform(guid)
        self.CachedEntityData[guid] = self.SavedEntities[guid]

        self.SavedEntities[guid] = nil

        OsirisHelpers.TeleportTo(guid, 0, -10000, 0)
        Osi.TeleportToPosition(guid, 0, -10000, 0)

        Osi.SetVisible(guid, 0)
        Osi.SetCanInteract(guid, 0)
    end

    NetChannel.Entities.Deleted:Broadcast(guids)
    setModVar(modVar)

    return true
end

function EntityManager:RestoreEntities(guids)
    guids = RBUtils.NormalizeGuidList(guids)
    local modVar = getModVar()
    for _, guid in RBUtils.FilteredPairs(guids, function(_,guid) return modVar.DeleteOnNextSession[guid] == true end) do
        modVar.DeleteOnNextSession[guid] = nil
        modVar.SavedEntities[guid] = true

        local transform = self.CachedTransforms and self.CachedTransforms[guid]
        if transform then
            Osi.TeleportToPosition(guid, transform.Translate[1], transform.Translate[2], transform.Translate[3])
            OsirisHelpers.ToTransform(guid, transform)
        else
            --- @diagnostic disable-next-line
            OsirisHelpers.TeleportTo(guid, GetHostPosition())
        end
        if self.CachedEntityData and self.CachedEntityData[guid] then
            self.SavedEntities[guid] = self.CachedEntityData[guid]
        end

        Osi.SetVisible(guid, 1)
        Osi.SetCanInteract(guid, 1)
    end

    setModVar(modVar)
    NetChannel.Entities.Added:Broadcast({Entities = self:GetEntities(guids)})
    
    return true
end

function EntityManager:FreeEntity(guids)
    guids = RBUtils.NormalizeGuidList(guids)
    local modVar = getModVar()

    for _, guid in ipairs(guids) do
        if not guid or not self.SavedEntities[guid] then
            Warning("Invalid guid or prop not found: " .. tostring(guid))
        else
            self.SavedEntities[guid] = nil
            modVar.SavedEntities[guid] = nil
            modVar.DeleteOnNextSession[guid] = nil
            RB_FlagHelpers.ClearFlags(guid)
        end
    end

    NetChannel.Entities.Deleted:Broadcast(guids)

    setModVar(modVar)
end

--- @param guidToVisualPresets table<GUIDSTRING, RB_VisualPreset>
function EntityManager:StoreVisualPresets(guidToVisualPresets)
    local modVar = getModVar()
    for guid, preset in pairs(guidToVisualPresets) do
        if not guid or not preset then
            Warning("Invalid guid or preset: " .. tostring(guid) .. ", " .. tostring(preset))
        else
            modVar.SavedVisualPresets[guid] = preset
        end
    end
    setModVar(modVar)
end

local function CopyTemplateProperties(fromTemplate, toTemplate)
    Ext.Types.Unserialize(toTemplate, Ext.Types.Serialize(fromTemplate))
end

local debugText =
[[
    ===========================
    Create [%s] At (%.2f, %.2f, %.2f)
    TemplateId : %s
    Spawned As : %s
    ===========================
]]

---@param templateObj GameObjectTemplate
---@param templateId string
---@return string?, integer
function EntityManager.TemplateTrick(templateObj, templateId)
    local spawnTemplate = templateId
    local tempoFlag = 0
    if not templateObj then
        local visualRes = Ext.Resource.Get(templateId, "Visual") --[[@as ResourceVisualResource]]
        if visualRes then
            templateObj = Ext.Template.GetTemplate(INVISIBLE_HELPER_PREVIEW) --[[@as ItemTemplate]]
            templateObj.VisualTemplate = templateId
            for i, boundData in pairs(templateObj.AIBounds or {}) do
                templateObj.AIBounds[i].Max = visualRes.BoundsMax
                templateObj.AIBounds[i].Min = visualRes.BoundsMin
            end
            spawnTemplate = templateObj.Name .. "-" .. templateObj.Id
        else
            local effectRes = Ext.Resource.Get(templateId, "Effect") --[[@as ResourceEffectResource]]
            if effectRes then
                templateObj = Ext.Template.GetTemplate(INVISIBLE_HELPER_PREVIEW) --[[@as ItemTemplate]]
                templateObj.EffectTemplate = templateId
                spawnTemplate = templateObj.Name .. "-" .. templateObj.Id
            else
                Error("Invalid TemplateId: " .. tostring(templateId))
                return nil, 0
            end
        end
    else
        tempoFlag = templateObj.TemplateType == "character" and 1 or 0
        if templateObj.TemplateType == "scenery" or templateObj.TemplateType == "TileConstruction" then
            local sceneryTemplate = templateObj --[[@as SceneryTemplate|ConstructionTemplate]]  
            local helperATemplate = Ext.Template.GetTemplate(INVISIBLE_HELPER_SCENERY) --[[@as ItemTemplate]]

            CopyTemplateProperties(sceneryTemplate, helperATemplate)
            spawnTemplate = helperATemplate.Name .. "-" .. helperATemplate.Id
        elseif templateObj.TemplateType ~= "item" and templateObj.TemplateType ~= "character" then
            Debug(" Sorry , but we can't spawn root template of type: " .. tostring(templateObj.TemplateType))
            return nil, 0
        end
    end

    return spawnTemplate, tempoFlag
end

function EntityManager:CreateAt(templateId, x, y, z, rx, ry, rz, w)
    --Trace("CreateProp called with TemplateId: " .. tostring(TemplateId))
    if not templateId then
        Error("Template is nil")
        return nil
    end

    if x == nil or y == nil or z == nil then 
        x, y, z = GetHostPosition()
        if not x or not y or not z then
            x, y, z = 0, 0, 0
        end
    elseif x == 0 and y == 0 and z == 0 then
        x, y, z = GetHostPosition()
        if not x or not y or not z then
            x, y, z = 0, 0, 0
        end
    end

    local spawnTemplate = templateId --[[@as string?]]
    local templateObj = Ext.Template.GetRootTemplate(RBUtils.TakeTailTemplate(templateId))
    local tempoFlag = 0 --[[@as integer]]
    spawnTemplate, tempoFlag = self.TemplateTrick(templateObj, templateId)
    if not spawnTemplate then
        return nil
    end

    local newGuid = Osi.CreateAt(spawnTemplate, x, y, z, tempoFlag, 0, "") --[[@as string]]
    if not newGuid then
        Error("Failed to create Entity from TemplateId: " .. tostring(templateId))
        return nil
    end
    local templateType = templateObj and templateObj.TemplateType or "Visual"
    --Debug(debugText:format(tostring(templateType), x, y, z, tostring(templateId), tostring(newProp)))

    --[[
    if spawnTemplate ~= templateId then
        local ent = Ext.Entity.Get(newGuid)
        if not ent then return end
        local cached = ent.ServerItem:CreateCacheTemplate()
        if isTemplate then
            CopyTemplateProperties(templateObj, cached)
        else
            local visualRes = Ext.Resource.Get(templateId, "Visual")
            if visualRes then
                cached.VisualTemplate = templateId
                for i, boundData in pairs(cached.AIBounds or {}) do
                    cached.AIBounds[i].Max = visualRes.BoundsMax
                    cached.AIBounds[i].Min = visualRes.BoundsMin
                end
            else
                local effectRes = Ext.Resource.Get(templateId, "Effect")
                if effectRes then
                    cached.EffectTemplate = templateId
                else
                    Error("Invalid TemplateId: " .. tostring(templateId))
                end
            end
        end
    end
    ]]--

    OsirisHelpers.Propify(newGuid)
    RB_FlagHelpers.SetFlag(newGuid, "IsSpawned")

    if rx and ry and rz and w then
        OsirisHelpers.RotateTo(newGuid, rx, ry, rz, w)
    end
    if templateType == "character" then
        NetChannel.SetVisualTransform:Broadcast({Guid = newGuid, Transforms = { [newGuid] = { RotationQuat = {rx, ry, rz, w}, Translate = {x, y, z} } } })
    else
    end

    local propData = {
        TemplateId = templateId,
        Guid = newGuid,
    }

    self.SavedEntities[newGuid] = propData
    self:StoreGuid(newGuid, templateId)

    local TemplateName = RBStringUtils.TrimTail(templateId, 37)
    if TemplateName == "" then
        TemplateName = templateId
    end

    return newGuid, templateType
end

--[[
local entity = Ext.Entity.Get("748fc364-1753-adfa-3836-ab1432c5705f")
local visual = "cdb507c9-c999-8286-89e0-571ceba8f6f9"
Ext.System.ServerVisual.ItemSetVisualResource[entity] = visual
Ext.System.ServerVisual.UpdateVisuals[entity] = true
]]--

function EntityManager:SetEntity(guid, entInfo)
    if entInfo.VisualPreset and entInfo.VisualPreset ~= "" then
        self.SavedEntities[guid].VisualPreset = entInfo.VisualPreset
    end


    if type(entInfo.Gravity) == "boolean" then
        if entInfo.Gravity then
            Osi.SetGravity(guid, 0)
        else
            Osi.SetGravity(guid, 1)
        end
        if self.SavedEntities[guid] then
            self.SavedEntities[guid].Gravity = entInfo.Gravity
        end
    end

    if type(entInfo.Gravity) == "string" and entInfo.Gravity == "Flip" then
        local ent = Ext.Entity.Get(guid)
        if ent then
            Osi.SetGravity(guid, ent.GravityDisabled and 0 or 1)
            entInfo.Gravity = ent.GravityDisabled and true or false
        end
    end

    if type(entInfo.Visible) == "boolean" then
        if entInfo.Visible then
            Osi.SetVisible(guid, 1)
        else
            Osi.SetVisible(guid, 0)
        end
        if self.SavedEntities[guid] then
            self.SavedEntities[guid].Visible = entInfo.Visible
        end
    end

    if type(entInfo.Visible) == "string" and entInfo.Visible == "Flip" then
        local ent = Ext.Entity.Get(guid)
        if ent then
            Osi.SetVisible(guid, Osi.IsInvisible(guid) == 1 and 1 or 0)
            entInfo.Visible = Osi.IsInvisible(guid) == 1 and true or false
        end
    end

    if type(entInfo.Movable) == "boolean" then
        if entInfo.Movable then
            Osi.SetMovable(guid, 1)
        else
            Osi.SetMovable(guid, 0)
        end
        if self.SavedEntities[guid] then
            self.SavedEntities[guid].Movable = entInfo.Movable
        end
    end

    if type(entInfo.CanInteract) == "boolean" then
        if entInfo.CanInteract then
            Osi.SetCanInteract(guid, 1)
        else
            Osi.SetCanInteract(guid, 0)
        end
        if self.SavedEntities[guid] then
            self.SavedEntities[guid].CanInteract = entInfo.CanInteract
        end
    end
end

function EntityManager:AddEntity(guid)
    --Trace("AddProp called with guid: " .. tostring(guid))
    if not guid then
        Error("Invalid guid or object does not exist")
        return nil
    end

    if self.SavedEntities[guid] then
        return guid
    end

    local templateId = Osi.GetTemplate(guid)
    if not templateId then
        Error("Failed to get template for guid: " .. tostring(guid))
        self.SavedEntities[guid] = nil
        return nil
    end

    local propData = {
        TemplateId = templateId,
        Guid = guid,
    }

    self.SavedEntities[guid] = propData
    self:StoreGuid(guid, templateId)

    return guid
end

function EntityManager:LoadFromModVar()
    local modVar = getModVar()

    Debug("\n[Realm Builder] Loading from mod var\n")
    RainbowDumpTable(modVar)

    local existingEntities = {}
    for guid,_ in pairs(modVar.DeleteOnNextSession) do
        Osi.RequestDelete(guid)
        Osi.RequestDeleteTemporary(guid)
        modVar.SavedEntities[guid] = nil
        modVar.DeleteOnNextSession[guid] = nil
        modVar.SavedTemplates[guid] = nil
    end

    local allFlagged = Ext.Vars.GetEntitiesWithVariable(RB_FLAG_FIELD)
    for _,uuid in pairs(allFlagged) do
        if RB_FlagHelpers.HasFlag(uuid, "IsGizmo") or RB_FlagHelpers.HasFlag(uuid, "DeleteLater") then
            Osi.RequestDeleteTemporary(uuid)
            Osi.RequestDelete(uuid)
        end
    end

    for guid, _ in pairs(modVar.SavedEntities) do
        table.insert(existingEntities, guid)

        if not RBUtils.IsItemOrCharacterTemplate(modVar.SavedTemplates[guid]) then
            Osi.RequestDelete(guid)
            Osi.RequestDeleteTemporary(guid)
            modVar.SavedEntities[guid] = nil
            modVar.DeleteOnNextSession[guid] = nil
            modVar.SavedTemplates[guid] = nil
            goto continue
        end

        self.SavedEntities[guid] = {
            TemplateId = modVar.SavedTemplates[guid] or Osi.GetTemplate(guid),
            Guid = guid,
        }

        if modVar.SavedVisualPresets then
            NetChannel.ApplyVisualPreset:Broadcast({
                Guid = guid,
                Preset = modVar.SavedVisualPresets[guid],
            })
        end

        ::continue::
    end

    for guid, _ in pairs(modVar.SavedTemplates) do
        if not modVar.SavedEntities[guid] then
            modVar.SavedTemplates[guid] = nil
        end
    end

    NetChannel.Entities.Added:Broadcast({Entities = self:GetEntities(existingEntities)})

    setModVar(modVar)
end

function EntityManager:ScanForEntities()
    local modVar = getModVar()
    local allEntities = Ext.Vars.GetEntitiesWithVariable(RB_FLAG_FIELD)

    if not allEntities or #allEntities == 0 then
        local entities = Ext.Entity.GetAllEntitiesWithComponent("Tag")
        for _, entity in pairs(entities) do
            local uuid = entity.Uuid and entity.Uuid.EntityUuid
            table.insert(allEntities, uuid)
        end
    end
    
    local allToBroadcast = {}
    for _, uuid in pairs(allEntities) do
        if (RB_FlagHelpers.HasFlag(uuid, "IsSpawned") or EntityHelpers.IsTaggedProp(uuid)) and not modVar.DeleteOnNextSession[uuid] and not self.SavedEntities[uuid] then
            self:AddEntity(uuid)
            table.insert(allToBroadcast, uuid)
            --NetChannel.Entities.Added:Broadcast({Entities = self:GetEntities({uuid})})
        end
    end
    NetChannel.Entities.Added:Broadcast({Entities = self:GetEntities(allToBroadcast)})
end

function EntityManager:DeleteAll()
    for guid, _ in pairs(self.SavedEntities) do
        self:DeleteEntities(guid)
    end
end

function EntityManager:GetAllEntitiesForClients()
    local entityList = self.SavedEntities
    local items = {}
    for _, prop in pairs(entityList) do
        local item = self:GetEntityForClients(prop.Guid)
        if item then
            table.insert(items, item)
        else
            Warning("Prop not found for guid: " .. tostring(prop.Guid))
        end
    end
    return items
end

function EntityManager:GetEntityForClients(guid)
    local entityData = self.SavedEntities[guid]
    if not entityData then
        Warning("Entity data not found for guid: " .. tostring(guid))
        return nil
    end
    local entity = Ext.Entity.Get(guid) --[[@as EntityHandle]]
    if not entity then
        Warning("Entity handle not found for guid: " .. tostring(guid))
        return nil
    end
    local serverItem = entity.ServerItem

    local item = {
        TemplateId = entityData.TemplateId or Osi.GetTemplate(entityData.Guid),
        TemplateType = serverItem and serverItem.Template and serverItem.Template.TemplateType or "Unknown",
        Guid = entityData.Guid or guid,
        CanInteract = Osi.GetCanInteract(entityData.Guid) == 1 or false,
        Visible = Osi.IsInvisible(entityData.Guid) ~= 1 or false,
        Movable = Osi.IsMovable(entityData.Guid) == 1 or false,
    }

    if serverItem then
        item.Gravity = serverItem.FreezeGravity == false
    end

    return item
end

--- @param guids GUIDSTRING|GUIDSTRING[]
--- @return EntityData[]
function EntityManager:GetEntities(guids)
    local list = RBUtils.NormalizeGuidList(guids)
    local items = {}
    for _, guid in ipairs(list) do
        local entity = self:GetEntityForClients(guid)
        if entity then
            table.insert(items, entity)
        else
            Warning("Prop not found for guid: " .. tostring(guid))
        end
    end
    return items
end

function EntityManager:BF_DeleteAll()
    --Trace("BF_DeleteAll called")
    local modVar = getModVar()
    local allEntities = Ext.Entity.GetAllEntitiesWithComponent("Tag")
    local broadcastData = {}
    for _, entity in pairs(allEntities) do
        local uuid = entity.Uuid.EntityUuid
        if EntityHelpers.IsTaggedProp(uuid) then
            Osi.ClearTag(uuid, RB_PROP_TAG)
            Osi.RequestDelete(uuid)
            Osi.RequestDeleteTemporary(uuid)
            self.SavedEntities[uuid] = nil
            modVar.SavedEntities[uuid] = nil
            modVar.DeleteOnNextSession[uuid] = nil
            table.insert(broadcastData, uuid)
        end
    end

    setModVar(modVar)

    NetChannel.Entities.Deleted:Broadcast(broadcastData)
end

function EntityManager:DeleteEntitiesByTemplateId(templateId)
    local toDelete = {}

    for _, entityData in pairs(self.CachedEntityData) do
        if entityData.TemplateId == templateId then
            table.insert(toDelete, entityData.Guid)
        end
    end

    self:DeleteEntities(toDelete)
end

RegisterConsoleCommand("broadcast_all_ents", function (command, args)
    local allEntities = EntityManager:GetAllEntitiesForClients()
    NetChannel.Entities.Added:Broadcast({Entities = allEntities})
end)

--[[
    local t = Mods["Realm_Builder"].EntityManager
    for guid, entityData in pairs(t.SavedEntities) do
    _P("\nGuid: " .. guid)
        ---@type EntityHandle
        local entity = Ext.Entity.Get(guid)
        _DS(entity.ServerItem.Template.Name)
        _DS(entity.ServerItem.Template.TemplateStorageType)
        _DS(entity.ServerItem.Template.VisualTemplate)
    end
]]--