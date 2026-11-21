--- mostly server <- client channels
NetChannel = NetChannel or {}

--- @class NetChannel
--- @field SetHandler fun(channel:self, handler: fun(data:any, userID:number))
--- @field SetRequestHandler fun(channel:self, handler: fun(data:any, userID:number):any)
--- @field RequestToServer fun(channel:self , data:any, callback: fun(response:any))
--- @field SendToServer fun(channel:self , data:any)
--- @field SendToClient fun(channel:self , data:any, user:number)
--- @field RequestToClient fun(channel:self , data:any, user:number, callback: fun(response:any))
--- @field Broadcast fun(channel:self , data:any)
--- @field OnMessage fun(channel:self, data:LuaNetMessageEventParams)

--- @class TNetChannel<T>
--- @field SetHandler fun(channel:self, handler: fun(data:T, userID:number))
--- @field SetRequestHandler fun(channel:self, handler: fun(data:T, userID:number):any)
--- @field RequestToServer fun(channel:self , data:T, callback: fun(response:any))
--- @field SendToServer fun(channel:self , data:T)
--- @field SendToClient fun(channel:self , data:T, user:number)
--- @field RequestToClient fun(channel:self , data:T, user:number, callback: fun(response:any))
--- @field Broadcast fun(channel:self , data:T)

--- @class TRNetChannel<T, R>
--- @field SetHandler fun(channel:self, handler: fun(data:T, userID:number):R)
--- @field SetRequestHandler fun(channel:self, handler: fun(data:T, userID:number):R)
--- @field RequestToServer fun(channel:self , data:T, callback: fun(response:R))
--- @field RequestToClient fun(channel:self , data:T, user:number, callback: fun(response:R))
--- @field SendToServer fun(channel:self , data:T)
--- @field SendToClient fun(channel:self , data:T, user:number)
--- @field Broadcast fun(channel:self , data:T)

--- @class CallOsirisChannel<args, result> : NetChannel
--- @field SendToServer fun(self, data: {Function: string, Args: args})
--- @field RequestToServer fun(self, data: {Function: string, Args: args}, callback: fun(response: result))
NetChannel.CallOsiris = Ext.Net.CreateChannel(ModuleUUID, "CallOsiris")

--- @class CreateAtChannel : CallOsirisChannel<{[1]: string, [2]:number, [3]:number, [4]:number, [5]:number, [6]:number, [7]:string}, GUIDSTRING[]>

--- @class LoadStringChannel<Result> : NetChannel
--- @field RequestToServer fun(self, data: {Code: string}, callback: fun(response: Result))
NetChannel.LoadString = Ext.Net.CreateChannel(ModuleUUID, "LoadString")

--- @class SetServerEntityChannel : NetChannel
--- @field SendToServer fun(self, data: {Guid: GUIDSTRING, Data:any})
NetChannel.SetServerEntity = Ext.Net.CreateChannel(ModuleUUID, "SetServerEntity")

--- @class GetServerEntityChannel : NetChannel
--- @field RequestToServer fun(self, data: {Guid: GUIDSTRING, Data:any}, callback: fun(response: {Guid: GUIDSTRING, Data:any}))
NetChannel.GetServerEntity = Ext.Net.CreateChannel(ModuleUUID, "GetServerEntity")

--- @class DeleteChannel : NetChannel
--- @field SendToServer fun(channel:self , data: {Guid: GUIDSTRING[]|GUIDSTRING})
NetChannel.Delete = Ext.Net.CreateChannel(ModuleUUID, "Delete")

--- @class RestoreChannel : NetChannel
--- @field SendToServer fun(channel:self , data: {Guid: GUIDSTRING[]|GUIDSTRING})
NetChannel.Restore = Ext.Net.CreateChannel(ModuleUUID, "Restore")

--- @class SpawnData
--- @field TemplateId string
--- @field EntInfo EntityData?
--- @field RequestId integer?
--- @field Type "Preview"|"Spawn"

--- @class SpawnChannel : NetChannel
--- @field RequestToServer fun(channel:self , data: SpawnData, callback: fun(response: {Guid: GUIDSTRING, TemplateId: string}))
--- @field SendToServer fun(channel:self , data: SpawnData)
--- @field SendToClient fun(channel:self , data: SpawnResponseData, user:number)
NetChannel.Spawn = Ext.Net.CreateChannel(ModuleUUID, "Spawn")

--- @class ManageEntityChannel : NetChannel
--- @field SendToServer fun(channel:self , data: {Guid: GUIDSTRING?, Action: "Add"|"Remove"|"Clear"|"Load"|"BFDA"|"Restore"|"Scan"})
NetChannel.ManageEntity = Ext.Net.CreateChannel(ModuleUUID, "ManageEntity")

NetChannel.AddItem = Ext.Net.CreateChannel(ModuleUUID, "AddItem")

--- @class GetTemplateChannel : NetChannel
--- @field RequestToServer fun(channel:self , data: {Guid: GUIDSTRING[]|GUIDSTRING}, callback: fun(response: {GuidToTemplateId: table<GUIDSTRING, string>}))
NetChannel.GetTemplate = Ext.Net.CreateChannel(ModuleUUID, "GetTemplate")

NetChannel.Replicate = Ext.Net.CreateChannel(ModuleUUID, "Replicate")

--- @class SpawnPreviewChannel : NetChannel
--- @field RequestToServer fun(channel:self , data: {TemplateId: string, Position: Vec3?, Rotation: Quat?}, callback: fun(response: {Guid: GUIDSTRING, TemplateId: string}))
NetChannel.SpawnPreview = Ext.Net.CreateChannel(ModuleUUID, "SpawnPreview")

--- @class VisualizeData
--- @field Type "Point"|"Line"|"Box"|"OBB"|"Clear"|"Cursor"
--- @field Position Vec3|nil
--- @field EndPosition Vec3|nil
--- @field Rotation Quat|nil
--- @field HalfSizes Vec3|nil
--- @field Min Vec3|nil
--- @field Max Vec3|nil
--- @field Duration number|nil in ms
--- @field Width number|nil for lines
--- @field Scale number|nil

--- @class VisualizeChannel : NetChannel
--- @field RequestToServer fun(channel:self , data: VisualizeData, callback: fun(response: GUIDSTRING[]))
NetChannel.Visualize = Ext.Net.CreateChannel(ModuleUUID, "Visualize")

--- @class SetTransformChannel : NetChannel
--- @field SendToServer fun(channel:self , data: {Guid: GUIDSTRING[]|GUIDSTRING, Transforms: table<GUIDSTRING, Transform>})
--- @field RequestToServer fun(channel:self , data: {Guid: GUIDSTRING[]|GUIDSTRING, Transforms: table<GUIDSTRING, Transform>}, callback: fun(response: boolean))
NetChannel.SetTransform = Ext.Net.CreateChannel(ModuleUUID, "SetTransform")

--- @class TeleportToChannel : NetChannel
--- @field SendToServer fun(channel:self , data: {Guid: GUIDSTRING[]|GUIDSTRING, Position: Vec3, Rotation: Quat})
--- @field RequestToServer fun(channel:self , data: {Guid: GUIDSTRING[]|GUIDSTRING, Position: Vec3, Rotation: Quat}, callback: fun(response: boolean))
NetChannel.TeleportTo = Ext.Net.CreateChannel(ModuleUUID, "TeleportTo")

--- @class SetAttributesChannel : NetChannel
--- @field SendToServer fun(channel:self , data: {Guid: GUIDSTRING[]|GUIDSTRING, Attributes: table<'Moveable'|'Persistent'|'Gravity'|'Visible', boolean>})
NetChannel.SetAttributes = Ext.Net.CreateChannel(ModuleUUID, "SetAttributes")

--- @class ManageGizmoChannel : NetChannel
--- @field RequestToServer fun(channel:self , data: {GizmoType: TransformEditorMode|"All", Clear: boolean?}, callback: fun(response: {Guid: GUIDSTRING}))
NetChannel.ManageGizmo = Ext.Net.CreateChannel(ModuleUUID, "ManageGizmo")

--- @class BindChannel : NetChannel
--- @field SendToServer fun(channel:self , data: {Type: "Bind"|"Unbind"|"UpdateOffset"|"SetAttributes", Guid: GUIDSTRING|GUIDSTRING[], Parent: GUIDSTRING, Attributes: table<'FollowParent'|'KeepLookingAt', boolean>})
NetChannel.Bind = Ext.Net.CreateChannel(ModuleUUID, "Bind")

--- @class OsirisRequestChannel : NetChannel
--- @field SendToServer fun(channel:self , data: { Deactive: boolean?, CameraPosition: Vec3|nil, CameraRotation: Quat|nil })
NetChannel.UpdateCamera = Ext.Net.CreateChannel(ModuleUUID, "UpdateCamera")

--- @class UpdateDummiesChannel : NetChannel
--- @field SendToServer fun(channel:self , data: { Deactive: boolean?, DummyInfos: table<GUIDSTRING, {Position: Vec3, Rotation: Quat}>|nil })
NetChannel.UpdateDummies = Ext.Net.CreateChannel(ModuleUUID, "UpdateDummies")

--- @class PlayEffectChannel : NetChannel
--- @field SendToServer fun(self, data: RB_EffectPlayData[])
--- @field RequestToServer fun(self, data: RB_EffectPlayData[], callback: fun(response: integer[])) -- returns handles of loop effects
NetChannel.PlayEffect = Ext.Net.CreateChannel(ModuleUUID, "PlayEffect")

--- @class StopEffectChannel
--- @field SendToServer fun(self, data: {Type: "All"|"FxName"|"Object"|"Both"|"Handles", FxName: string|nil, Object: GUIDSTRING|nil, Handles: integer[]|nil})
NetChannel.StopEffect = Ext.Net.CreateChannel(ModuleUUID, "StopEffect")

--- @class CreateStatChannel
--- @field SendToServer fun(self, data: RB_CustomStatusData|RB_CustomSpellData)
NetChannel.CreateStat = Ext.Net.CreateChannel(ModuleUUID, "CreateStat")

--- @class StopStatusChannel
--- @field SendToServer fun(self, data: {Type: "All"|"Status", DisplayName: string, Object: GUIDSTRING|nil})
NetChannel.StopStatus = Ext.Net.CreateChannel(ModuleUUID, "StopStatus")

--- @class GetAtmosphereChannel : NetChannel
--- @field RequestToServer fun(channel:self , data: {}, callback: fun(response: Guid))
NetChannel.GetAtmosphere = Ext.Net.CreateChannel(ModuleUUID, "GetAtmosphere")

--- @class GetLightingChannel : NetChannel
--- @field RequestToServer fun(channel:self , data: {}, callback: fun(response: Guid))
NetChannel.GetLighting = Ext.Net.CreateChannel(ModuleUUID, "GetLighting")

--- @class SetAtmosphereChannel : NetChannel
--- @field RequestToServer fun(channel:self , data: {Atmosphere: ResourceAtmosphere}, callback: fun(response: boolean))
NetChannel.SetAtmosphere = Ext.Net.CreateChannel(ModuleUUID, "SetAtmosphere")

--- @class SetLightingChannel : NetChannel
--- @field RequestToServer fun(channel:self , data: {Lighting: Lighting}, callback: fun(response: boolean))
NetChannel.SetLighting = Ext.Net.CreateChannel(ModuleUUID, "SetLighting")

--- @class SetResourceChannel : NetChannel
--- @field SendToServer fun(channel:self , data: {ResourceType:ResourceBankType, ResourceUUID:string, Data:any})
NetChannel.SetResource = Ext.Net.CreateChannel(ModuleUUID, "SetResource")

--- @alias StoreVisualPresetsChannel TNetChannel<table<GUIDSTRING, RB_VisualPreset>>
--- @type StoreVisualPresetsChannel
NetChannel.StoreVisualPresets = Ext.Net.CreateChannel(ModuleUUID, "StoreVisualPresets")