--- @class RB_TextureResource
--- @field SourceFile string

--- @class FolderTrieNode
--- @field Children table<string, FolderTrieNode>
--- @field Resources table<GUIDSTRING, boolean>

--- @class TextureManager
--- @field TextureResources table<GUIDSTRING, RB_TextureResource>
--- @field TextureResourcesReverse table<string, GUIDSTRING>
--- @field CachedTrie FolderTrieNode
TextureResourceManager = {
    TextureResources = {},
    CachedTrie = {},

    VirtualTextureResources = {},
    VirtualTextureResourcesReverse = {},
}

function TextureResourceManager:PopulateTextureResource(id)
    local res = Ext.Resource.Get(id, "Texture") --[[@as ResourceTextureResource]]
    if not res then return nil end

    local s = RBStringUtils.GetPathAfterData(res.SourceFile or "")
    local paths = RBStringUtils.SplitByString(s, "/")

    local trieNode = self.CachedTrie
    local pathCnt = #paths
    for i=1, pathCnt - 1 do
        local subFolderName = paths[i]
        trieNode.Children = trieNode.Children or {}
        trieNode.Children[subFolderName] = trieNode.Children[subFolderName] or {}
        trieNode = trieNode.Children[subFolderName]

        if i == pathCnt - 1 then
            trieNode.Resources = trieNode.Resources or {}
            trieNode.Resources[id] = true
        end
    end

    self.TextureResources[id] = {}

    return res
end

--- @param pathParts string[]
--- @return string[]
function TextureResourceManager:ValidateTextureResourcePath(pathParts)
    local trieNode = self.CachedTrie
    local validPath = {}
    for _, part in ipairs(pathParts) do
        if trieNode.Children and trieNode.Children[part] then
            table.insert(validPath, part)
            trieNode = trieNode.Children[part]
        else
            break
        end
    end
    return validPath
end

function TextureResourceManager:PopulateVirtualTextureResource(id)
    local res = Ext.Resource.Get(id, "VirtualTexture") --[[@as ResourceVirtualTextureResource]]

    if res then
        self.VirtualTextureResources[id] = {
        }
    end
end

function TextureResourceManager:PopulateAllTextureResources()
    local textureResources = Ext.Resource.GetAll("Texture")
    local now = Ext.Timer.MonotonicTime()
    local uuid_blacklist = RESOUCE_UUID_BLACKLIST or {}
    --RBPrintPurple("[Realm Builder] Populating Texture Resources...")
    for _, res in pairs(textureResources) do
        if uuid_blacklist[res] then goto continue end
        self:PopulateTextureResource(res)
        ::continue::
    end
    --RBPrintPurple("[Realm Builder] Populated " .. #textureResources .. " texture resources in " .. string.format("%.2f", Ext.Timer.MonotonicTime() - now) .. " ms.")
    return #textureResources, Ext.Timer.MonotonicTime() - now
end

function TextureResourceManager:HasTextureResource(id)
    return self.TextureResources[id] ~= nil
end

function TextureResourceManager:HasVirtualTextureResource(id)
    return self.VirtualTextureResources[id] ~= nil
end