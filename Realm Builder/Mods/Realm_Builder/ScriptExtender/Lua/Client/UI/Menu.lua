--- @enum RB_BrowserType
local RB_BrowserType = {
    Item = "item",
    Effect = "effect",
    Visual = "visual",
    Character = "character",
    Scenery = "scenery",
    Prefab = "prefab",
    Construction = "construction",
    CCAV = "CCAV"
}

--- @generic T
--- @class RB_MainMenu
--- @field isValid boolean
--- @field effectsMenu EffectsMenu
--- @field entityMenu OutlinerMenu
--- @field sceneMenu SceneMenu
--- @field styleMenu StyleMenu
--- @field browserMenu PieMenu
--- @field browsers table<RB_BrowserType, IconBrowser<T>>
--- @field panel ExtuiWindowBase
--- @field tabBar ExtuiTabBar
--- @field FocusOnTab fun(self:RB_MainMenu, guid:string, doDetach:boolean|nil)
RealmBuilderMainMenu = _Class("Menu")

--- @type TutorialMenu
local TutorialMenu = Ext.Require("Client/Editor/Tutorial.lua")

function RealmBuilderMainMenu:__init()
    self.isValid = true
    self.panel = nil
    self.tabs = {}

    self:RegisterEvents()
end

function RealmBuilderMainMenu:RegisterEvents()
    local meMod = KeybindManager:CreateModule("GeneralShortcuts")

    meMod:RegisterEvent("OpenMainMenu", function(e)
        if e.Event ~= "KeyDown" then return end

        if self.panel then
            self.panel.Open = not self.panel.Open
        end
        NetChannel.ManageEntity:SendToServer({ Action = "Scan" })
    end)

    meMod:RegisterEvent("OpenTransformToolbar", function(e)
        if e.Event ~= "KeyDown" then return end
        if self.transformBar then
            self.transformBar:Toggle()
        end
    end)
    
    meMod:RegisterEvent("OpenBrowserMenu", function(e)
        if e.Repeat then return end
        local pieMenu = self.browserMenu
        if pieMenu:IsPicking() then
            pieMenu:End()
        elseif e.Event == "KeyDown" then
            pieMenu:Start()
        end
    end)

    InputEvents.SubscribeKeyInput({}, function(e)
        if not e.Event ~= "KeyUp" then return end
        local pieMenu = self.browserMenu
        if not pieMenu:IsPicking() then return end
        if e.Key == meMod:GetKeyByEvent("OpenBrowserMenu").Key then
            pieMenu:End()
        end
    end)
    
    meMod:RegisterEvent("DeleteAllGizmos", function (e)
        local globalEditor = RB_GLOBALS.TransformEditor
        if e.Event ~= "KeyDown" then return end
        if globalEditor.GizmoDragging then return end
        
        if not globalEditor.Gizmo.Guid then
            NetChannel.ManageGizmo:RequestToServer({ Clear = true }, function (response)
                globalEditor.Gizmo.Guid = nil
                globalEditor.Gizmo.ModeToGizmo = {}
            end)
        end
        globalEditor.Gizmo:DeleteItem()
        globalEditor.Target = nil
    end)

    meMod:RegisterEvent("OpenVisualTab", function (e)
        if e.Event ~= "KeyDown" then return end
        local host = RBGetHostCharacter()

        if IsInCharacterCreationMirror() then
            VisualTab.new(host, RBGetName(host), nil, nil):Render()
            return
        end

        local pick = PickingUtils.GetPickingEntity()
        local pickId = HandleToUuid(pick)

        if not pick then
            pickId = host
        end

        --- @type VisualTab?
        local vT = nil
        if pickId then
            vT = VisualTab.new(pickId, RBGetName(pickId), nil, nil):Render()
        elseif pick.Visual then
            VisualHelpers.RegisterVisual(pick)
            if pick.Scenery then
                vT = VisualTab.CreateByEntity(pick, pick.Scenery.Uuid, "Scenery"):Render()
            elseif pick.Construction then
                vT = VisualTab.CreateByEntity(pick, pick.Construction.InstanceId, "Construction"):Render()
                --_D(pick:GetAllComponents())
            end
        end

        if vT then
            vT.isAttach = false
            vT:Refresh()
        end
    end)
end

--- @type PieMenu
local pieMenu = Ext.Require("Client/UI/Elements/Custom/PieMenu.lua").new("Browsers") --[[@as PieMenu]]
function RealmBuilderMainMenu:RenderBrowserMenu()
    
    local function ToggleBrowser(targetKey)
       local targetBrowser = self.browsers[targetKey]
        for key, browser in pairs(self.browsers) do
            if key ~= targetKey and browser and browser.panel and browser.panel.Open then
                browser:Close()
            end
        end
        targetBrowser:Toggle() 
    end


    local allAvailableBrowsers = {
        {Key = "item", Label = "Item", icon = RB_ICONS.Box},
        {Key = "effect", Label = "Effect", icon = RB_ICONS.Mask},
        {Key = "visual", Label = "Visual", icon = RB_ICONS.Bounding_Box},
        {Key = "character", Label = "Character", icon = RB_ICONS.Character_Standing},
        {Key = "scenery", Label = "Scenery", icon = RB_ICONS.Scenery},
        {Key = "prefab", Label = "Prefab", icon = RB_ICONS.Collection},
        --{Key = "construction", Label = "Tile Construction"},
        {Key = "CCAV", Label = "Character Creation", icon = RB_ICONS.Character},
    }

    self.browserBtns = {}
    --- @type PieMenuOption[]
    local pies = {}
    for _, browser in pairs(allAvailableBrowsers) do
        --- @type PieMenuOption
        local pie = {}
        pie.Text = GetLoca(browser.Label)
        pie.Icon = browser.icon
        pie.Callback = function()
            ToggleBrowser(browser.Key)
        end
        if self.browsers[browser.Key] then
            table.insert(pies, pie)
        end
    end
    pieMenu:AddOptions(pies)
    allAvailableBrowsers = nil

    self.browserMenu = pieMenu
end

function RealmBuilderMainMenu:Render()
    local screenWidth, screenHeight = UIHelpers.GetScreenSize()
    local MENU_WIDTH = screenWidth * 0.25
    local MENU_HEIGHT = screenHeight
    local MENU_X = screenWidth - MENU_WIDTH
    local MENU_Y = 0

    local panel = WindowManager.RegisterWindow("Citadel", "Realm Builder", {MENU_X, MENU_Y}, {MENU_WIDTH, MENU_HEIGHT})
    self.panel = panel
    panel.Closeable = true
    WindowManager.SetMainWindowHandle(panel)

    self.tabBar = self.panel:AddTabBar("TabBar")
    self.tabBar.Reorderable = true

    self.browsers = {}

    local now = Ext.Timer.MonotonicTime()
    Timer:Ticks(1, function()
        TutorialMenu.Add(self.tabBar)
        self.styleMenu = StyleMenu:Add(self.tabBar)
    end)

    Timer:Ticks(2, function()
        self.sceneMenu = SceneMenu:Add(self.tabBar)
        RB_GLOBALS.SceneMenu = self.sceneMenu
    end)

    Timer:Ticks(3, function()
        self.entityMenu = OutlinerMenu:Add(self.tabBar)
    end)

    Timer:Ticks(4, function()
        self.effectsMenu = EffectsMenu:Add(self.tabBar)
    end)


    Timer:Ticks(5, function()
        self.transformBar = TransformToolbar:Add(self.tabBar)
        self.transformBar:Toggle()
    end)

    Timer:Ticks(6, function()
        KeybindMenu:Render(self.tabBar)
    end)

    Timer:Ticks(7, function()
        local begin = Ext.Timer.MonotonicTime()
        RBPrintPurple("[REALM BUILDER]: Indexing resources for browsers...")

        local ok, err = xpcall(function ()
            self.browsers.item = ItemBrowser.new(RB_GLOBALS.ItemManager, "Item - Browser")
            self.browsers.item:CreateCachedSort("DisplayName")
        end, debug.traceback)
        local function printError(browserName)
            if ok then return end
            RBPrintPurple("REALM BUILDER: Failed to index resources for " .. browserName .. " browser: " .. err)
        end
        printError("Item")

        ok, err = xpcall(function ()
            self.browsers.effect = EffectBrowser.new(RB_GLOBALS.MultiEffectManager, "Effect - Browser")
            self.browsers.effect:CreateCachedSort("DisplayName")
        end, debug.traceback)
        printError("Effect")

        ok, err = xpcall(function ()
            self.browsers.character = RootTemplateBrowser.new(RB_GLOBALS.CharacterManager, "Character - Browser")
            self.browsers.character.templateType = "character"
            self.browsers.character:CreateCachedSort("TemplateName")
        end, debug.traceback)
        printError("Character")

        ok, err = xpcall(function ()
            self.browsers.scenery = RootTemplateBrowser.new(RB_GLOBALS.SceneryManager, "Scenery - Browser")
            self.browsers.scenery:CreateCachedSort("TemplateName")
        end, debug.traceback)
        printError("Scenery")

        ok, err = xpcall(function ()
            self.browsers.prefab = RootTemplateBrowser.new(RB_GLOBALS.PrefabManager, "Prefab - Browser")
            self.browsers.prefab.templateType = "prefab"
            self.browsers.prefab:CreateCachedSort("TemplateName")
        end, debug.traceback)
        printError("Prefab")

        ok, err = xpcall(function ()
            self.browsers.construction = RootTemplateBrowser.new(RB_GLOBALS.TileConstructionManager, "Tile Construction - Browser")
            self.browsers.construction:CreateCachedSort("TemplateName")
        end, debug.traceback)
        printError("Tile Construction")

        ok, err = xpcall(function ()
            local visualBrowser = VisualBrowser.new(RB_GLOBALS.VisualManager, "Visual - Browser")

            self.browsers.visual = visualBrowser
            self.browsers.visual:CreateCachedSort("SourceFile")    
        end, debug.traceback)
        printError("Visual")

        ok, err = xpcall(function ()
            local ccavBrowser = CCAVBrowser.new(RB_GLOBALS.CCAVManager, "Character Creation Visuals - Browser")

            ccavBrowser.tooltipNameOptions = {"DisplayName", "VisualName", "Uuid"}

            self.browsers.CCAV = ccavBrowser
            self.browsers.CCAV:CreateCachedSort("DisplayName")

        end, debug.traceback)
        printError("Character Creation Visuals")

        RBPrintPurple("[REALM BUILDER]: Finished indexing resources for browsers, time: " .. Ext.Timer.MonotonicTime() - begin .. " ms.")
        self:RenderBrowserMenu()
    end)

    Timer:Ticks(10, function()
        local tab = self.tabBar:AddTabItem("Materials")
        local childWin = tab:AddChildWindow("Material Presets Workshop")
        local window = WindowManager.RegisterWindow("generic", "Material Presets Workshop")
        local render = MaterialPresetsMenu:RenderCCModExportMenu(childWin)
        local isWindow = false

        local tabDetachFunc
        window.Closeable = true
        window.Open = false
        window.OnClose = function ()
            if not isWindow then return end

            childWin.OnRightClick = tabDetachFunc
            isWindow = false
        
            ImguiHelpers.DestroyAllChildren(childWin)
            ImguiHelpers.DestroyAllChildren(window)
            render(childWin)
        end

        tabDetachFunc = function ()
            if isWindow then return end
            childWin.OnRightClick = tabDetachFunc
            window.Open = true
            isWindow = true

            ImguiHelpers.DestroyAllChildren(childWin)
            ImguiHelpers.DestroyAllChildren(window)
            MaterialPresetsMenu:RenderCCPresetsLib(childWin)
            render(window)
        end

        childWin.OnRightClick = tabDetachFunc
        
        
    end)
end

function RealmBuilderMainMenu:NewEntityAdded(guid)
    if self.entityMenu then
        self.entityMenu:NewEntityAdded(guid)
    end
end

function RealmBuilderMainMenu:EntityDeleted(guid)
    if self.entityMenu then
        self.entityMenu:EntityDeleted(guid)
    end
end

function RealmBuilderMainMenu:Destroy()
    if not self.isValid then
        return
    end
    if self.styleMenu then
        self.styleMenu:Destroy()
        self.styleMenu = nil
    end
    if self.sceneMenu then
        self.sceneMenu:Destroy()
        self.sceneMenu = nil
    end
    if self.entityMenu then
        self.entityMenu:Destroy()
        self.entityMenu = nil
    end
    if self.effectsMenu then
        self.effectsMenu:Destroy()
        self.effectsMenu = nil
    end
    if self.panel then
        --- @diagnostic disable-next-line
        WindowManager.DeleteWindow(self.panel)
        self.panel = nil
    end
    self.isValid = false
end

--- @return RB_MainMenu
function RealmBuilderMainMenu:Add()
    local menu = RealmBuilderMainMenu.new()
    menu:Render()
    return menu
end

--- @type RB_MainMenu
EventsSubscriber.RegisterOnSessionLoaded(function()
    if (not Ext.Utils.GetGameState() == "Running") then return end
    if RB_GLOBALS.MainMenu == nil then
        RB_GLOBALS.MainMenu = RealmBuilderMainMenu:Add()
        RB_GLOBALS.MainMenu.panel.Open = false
    end
end, 100)



