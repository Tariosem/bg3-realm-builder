--- @class InputEvents
--- @field SubscribeKeyInput fun(key:EclLuaKeyInputEventParams?, callback:fun(e:EclLuaKeyInputEventParams):any):RBSubscription
--- @field SubscribeMouseInput fun(key:EclLuaMouseButtonEventParams?, callback:fun(e:EclLuaMouseButtonEventParams):any):RBSubscription
--- @field SubscribeMouseWheel fun(key:EclLuaMouseWheelEventParams?, callback:fun(e:EclLuaMouseWheelEventParams):any):RBSubscription
--- @field SubscribeKeyAndMouse fun(callback:fun(e:SimplifiedInputEvent):any, filterKey:Keybinding?):RBSubscription
InputEvents = InputEvents or {}

---@param key EclLuaKeyInputEventParams?
---@param callback fun(e:EclLuaKeyInputEventParams): any
---@return RBSubscription
function InputEvents.SubscribeKeyInput(key, callback)
    key = key or {}
    local SubscribeStartTime = Ext.Timer.MonotonicTime()
    local lastCallTime = 0
    local id = 0
    local unsubscribed = false
    local unsub = function()
        if id ~= -1 then
            unsubscribed = true
            Ext.Events.KeyInput:Unsubscribe(id)
            id = -1
        end
    end

    --- @param e EclLuaKeyInputEventParams
    id = Ext.Events.KeyInput:Subscribe(function(e)
        if unsubscribed then
            return
        end

        if key.Key and e.Key ~= key.Key then return end
        if key.Pressed and e.Pressed ~= key.Pressed then return end
        if key.Event and e.Event ~= key.Event then return end
        if key.Modifiers and e.Modifiers ~= key.Modifiers then return end
        if key.Repeat and e.Repeat ~= key.Repeat then return end
        local elapsed = Ext.Timer.MonotonicTime() - SubscribeStartTime

        local returnValue = callback(e)

        if returnValue == UNSUBSCRIBE_SYMBOL then
            unsub()
        end
    end)

    local sub = { Unsubscribe = unsub, ID = id} --[[@as RBSubscription]]

    return sub
end

---@param key EclLuaMouseButtonEventParams?
---@param callback fun(e:EclLuaMouseButtonEventParams): any
---@return RBSubscription
function InputEvents.SubscribeMouseInput(key, callback)
    key = key or {}
    local SubscribeStartTime = Ext.Timer.MonotonicTime()
    local lastCallTime = 0
    local id = 0
    local unsubscribed = false
    local unsub = function()
        if id ~= -1 then
            unsubscribed = true
            Ext.Events.MouseButtonInput:Unsubscribe(id)
            id = -1
        end
    end

    --- @param e EclLuaMouseButtonEventParams
    id = Ext.Events.MouseButtonInput:Subscribe(function(e)
        if unsubscribed then
            return
        end

        if key.Button and e.Button ~= key.Button then return end
        if (key.Pressed ~= nil) and e.Pressed ~= key.Pressed then return end

        local elapsed = Ext.Timer.MonotonicTime() - SubscribeStartTime

        local returnValue = callback(e)

        if returnValue == UNSUBSCRIBE_SYMBOL then
            unsub()
        end
    end)

    return { Unsubscribe = unsub, ID = id}


end

---@param key EclLuaMouseWheelEventParams?
---@param callback fun(e:EclLuaMouseWheelEventParams): any
---@return RBSubscription
function InputEvents.SubscribeMouseWheel(key, callback)
    key = key or {}
    local SubscribeStartTime = Ext.Timer.MonotonicTime()
    local id = 0
    local unsubscribed = false
    local unsub = function()
        if id ~= -1 then
            unsubscribed = true
            Ext.Events.MouseWheelInput:Unsubscribe(id)
            id = -1
        end
    end

    --- @param e EclLuaMouseWheelEventParams
    id = Ext.Events.MouseWheelInput:Subscribe(function(e)
        if unsubscribed then return end

        local elapsed = Ext.Timer.MonotonicTime() - SubscribeStartTime

        local returnValue = callback(e)

        if returnValue == UNSUBSCRIBE_SYMBOL then
            unsub()
        end
    end)

    return { Unsubscribe = unsub, ID = id}
end

--- @class SimplifiedInputEvent
--- @field Event "KeyDown"|"KeyUp"
--- @field Key  SimplifiedInputCode
--- @field X number? -- For mouse events
--- @field Y number? -- For mouse events
--- @field Pressed boolean
--- @field Repeat boolean
--- @field Modifiers? SimplifiedModfier[]
--- @field Clicks? integer

local MouseToCode = {
    [1] = "LMB",
    [2] = "MMB",
    [3] = "RMB",
}

local Enums = Enums
local simplifiedModfierEnum = Enums.SimplifiedModfier
local function excludeModfiers(modifs)
    for i = #modifs, 1, -1 do
        local simplified = simplifiedModfierEnum[tostring(modifs[i]):upper()]
        if not simplifiedModfierEnum[simplified] then
            table.remove(modifs, i)
        else
            modifs[i] = simplified
        end
    end
end

--- @param callback fun(e: SimplifiedInputEvent): any
--- @param filterKey Keybinding?
--- @return RBSubscription
function InputEvents.SubscribeKeyAndMouse(callback, filterKey)
    local subs = {}
    local lastModifiers = {}
    local filterIdentifier = nil
    if filterKey then
        filterIdentifier = Keybinding.new(filterKey.Key, filterKey.Modifiers or {}):CreateIdentifier()
    end

    local function checkKeyBinding(e)
        if not filterKey then
            return true
        end
        local eventIdentifier = Keybinding.new(e.Key, e.Modifiers or {}):CreateIdentifier()
        return eventIdentifier == filterIdentifier
    end

    local function unsub()
        for subEvent, sub in pairs(subs) do
            Ext.Events[subEvent]:Unsubscribe(sub)
            subs[subEvent] = nil
        end
    end

    --- @param e EclLuaKeyInputEventParams
    subs.KeyInput = Ext.Events.KeyInput:Subscribe(function(e)
        local modifs = RBUtils.LightCToArray(e.Modifiers) --[[@as SimplifiedModfier[] ]]
        excludeModfiers(modifs)
        table.sort(modifs)
        local event = {
            Event = e.Event,
            Key = tostring(e.Key):upper(),
            Pressed = e.Pressed,
            Modifiers = modifs,
            Repeat = e.Repeat,
            PreventAction = function (self)
                pcall(e.PreventAction, e)
                self.ActionPrevented = true
            end,
            StopPropagation = function (self)
                pcall(e.StopPropagation, e)
                self.PropagationStopped = true
            end
        }
        if not checkKeyBinding(event) then
            return
        end
        lastModifiers = modifs

        local returnValue = callback(event)
        if returnValue == UNSUBSCRIBE_SYMBOL then
            unsub()
        end
    end)

    --- @param e EclLuaMouseButtonEventParams
    subs.MouseButtonInput = Ext.Events.MouseButtonInput:Subscribe(function(e)
        local event = {
            Event = e.Pressed and "KeyDown" or "KeyUp",
            Modifiers = lastModifiers,
            Key = MouseToCode[e.Button] or ("MouseButton" .. e.Button),
            Pressed = e.Pressed,
            Repeat = e.Clicks > 1,
            X = e.X,
            Y = e.Y,
            CanPreventAction = e.CanPreventAction,
            PreventAction = function (self)
                pcall(e.PreventAction, e)
                self.ActionPrevented = true
            end,
            StopPropagation = function (self)
                self.PropagationStopped = true
                pcall(e.StopPropagation, e)
            end
        }
        if not checkKeyBinding(event) then
            return
        end
        local returnValue = callback(event)
        if returnValue == UNSUBSCRIBE_SYMBOL then
            unsub()
        end
    end)

    return { Unsubscribe = unsub }
end

--- @alias GlobalInputStates {Shift:boolean, Ctrl:boolean, Alt:boolean}
local RB_GLOBAL_INPUT_STATES = {
    Shift = false,
    Ctrl = false,
    Alt = false,
}

local keyEnums = Ext.Enums.SDLScanCode
local sub = InputEvents.SubscribeKeyInput({}, function (e)
    if e.Key == keyEnums.LSHIFT or e.Key == keyEnums.RSHIFT then
        RB_GLOBAL_INPUT_STATES.Shift = e.Pressed
    elseif e.Key == keyEnums.LCTRL or e.Key == keyEnums.RCTRL then
        RB_GLOBAL_INPUT_STATES.Ctrl = e.Pressed
    elseif e.Key == keyEnums.LALT or e.Key == keyEnums.RALT then
        RB_GLOBAL_INPUT_STATES.Alt = e.Pressed
    end
end)

local inputStateRef = {}
setmetatable(inputStateRef, {
    __index = function(_, key)
        return RB_GLOBAL_INPUT_STATES[key]
    end,
    __newindex = function()
        Error("RB_GLOBAL_INPUT_STATES is read-only")
    end
})

--- @return GlobalInputStates
function InputEvents.GetGlobalInputStatesRef()
    return inputStateRef
end