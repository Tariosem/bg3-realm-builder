--- @class VisualBrowser : RootTemplateBrowser
--- @field dataManager VisualResourceManager
--- @field new fun(manager:VisualResourceManager, displayName:string):VisualBrowser
VisualBrowser = _Class("VisualBrowser", RootTemplateBrowser)

VisualBrowser.MiscOptions = {
    {
        Name = "Folder View",
        Values = { "On", "Off" },
        Tooltip = { "Will populated a folder explorer view of the resources." },
        Default = "Off",
        OnSelect = function(_, value, browser)
            browser.folderView = value == "On"
            browser:RenderIcons()
        end,
    }
}

function VisualBrowser:SubclassInit()
    RootTemplateBrowser.SubclassInit(self)
    self.selectedFields = { ["SourceFile"] = true }
    self.iconTooltipName = "SourceFile"
    self.tooltipNameOptions = { "SourceFile", "Uuid"}
    self.folderView = false
end

function VisualBrowser:RenderPage()
    IconBrowser.RenderPage(self)
    if self.folderExplorer then
        self.folderExplorer:Destroy()
    end
    self.folderExplorer = nil

    if self.folderView then
        self.iconsContainer.Visible = false

        if not self.dataManager.triePopulated then
            self.dataManager:PopulateFolderTrie()
        end

        self.folderExplorer = ImguiElements.AddFolderExplorer(self.iconsWindow, {
            root = self.dataManager.CachedTrie,
            resType = "Visual",
            renderOnParent = true,
            pathValidator = function (pathParts)
                return self.dataManager:ValidateVisualResourcePath(pathParts)
            end,
            onClick = function (guid, group)
                local popup = group.UserData and group.UserData.Popup
                if not popup then
                    local res = Ext.Resource.Get(guid, "Visual") --[[@as ResourceVisualResource]]
                    if not res then return end
                    popup = group:AddPopup("Root Template Details")
                    popup.IDContext = guid .. "Popup" .. RBUtils.Uuid_v4()
                    local attrs = res
                    ImguiElements.AddReadOnlyAttrTable(popup, attrs)
                end
                popup:Open()
            end,
            onRightClick = function (guid, group)
                local rPopup = group.UserData and group.UserData.RPopup
                if not rPopup then
                    local entry = self.dataManager.Data[guid]
                    rPopup = group:AddPopup("Preview Template")
                    rPopup.IDContext = entry.Uuid .. "RPopup" .. RBUtils.Uuid_v4()
                    self:RenderCustomizationTab(rPopup, entry)
                    local actTab = ImguiElements.AddContextMenu(rPopup, "Actions")
                    actTab:AddItem(GetLoca("Spawn"), function()
                        local selected = self.selectedGuid or RBGetHostCharacter()
                        if not selected then return end
                        local spawnPos = {RBGetPosition(selected)}
                        local spawnRot = {RBGetRotation(selected)}
                        if not spawnPos or not spawnRot then return end
                        local spawnId = entry.TemplateId or entry.Uuid
                        Commands.SpawnCommand(spawnId, { Position=spawnPos, Rotation=spawnRot })
                    end)
                end
                rPopup:Open()
            end,
            onDragStart =function (sel, guid)
                local entry = self.dataManager.Data[guid]
                sel.DragPreview:AddText(entry[self.iconTooltipName] or "Unknown")
            end,
            onDragEnd = function (sel, guid)
                local entry = self.dataManager.Data[guid]
                if self.templateType == "prefab" or self.templateType == "character" then
                    Timer:Ticks(20, function (timerID)
                        local spawnPos, spawnRot = PickingUtils.GetPickingHitPosAndRot()
                        if not spawnPos or not spawnRot then return end
                        Commands.SpawnCommand(entry.TemplateId, { Position=spawnPos, Rotation=spawnRot })
                    end)
                else
                    PlacementPreview:StartPreview(entry, entry[self.iconTooltipName])
                end
            end,
            canDrag = true,
        })
    else
        self.iconsContainer.Visible = true
    end
end
