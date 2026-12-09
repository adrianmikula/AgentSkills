-- Starter Lune test runner for compiled roblox-ts output.
-- Copy to lune/jest.luau and expand mocks for the Roblox APIs your project uses.
-- This file intentionally demonstrates the required seams; it is not a complete
-- Roblox engine mock.

local fs = require("@lune/fs")
local process = require("@lune/process")
local luau = require("@lune/luau")
local roblox = require("@lune/roblox")

local OUT_DIR = "out"

-- TODO: expose datatypes your compiled code expects.
_G.Vector3 = roblox.Vector3
_G.Vector2 = roblox.Vector2
_G.CFrame = roblox.CFrame
_G.Color3 = roblox.Color3
_G.UDim = roblox.UDim
_G.UDim2 = roblox.UDim2
_G.Enum = roblox.Enum

-- TODO: add deterministic task scheduling.
_G.task = {
    spawn = function(callback, ...)
        if type(callback) == "thread" then
            return coroutine.resume(callback, ...)
        end
        return callback(...)
    end,
    defer = function(callback, ...)
        if type(callback) == "thread" then
            return coroutine.resume(callback, ...)
        end
        return callback(...)
    end,
    delay = function(_duration, callback, ...)
        return callback(...)
    end,
    wait = function(duration)
        return duration or 0
    end,
}

-- TODO: create a minimal Instance mock with Parent, children, FindFirstChild,
-- WaitForChild, GetDescendants, IsA, Clone, and signal properties used by tests.
local function createInstance(className, name)
    local instance = {
        ClassName = className,
        Name = name or className,
        Parent = nil,
        _children = {},
        _events = {},
    }

    function instance:IsA(checkClass)
        return checkClass == "Instance" or self.ClassName == checkClass
    end

    function instance:FindFirstChild(childName, recursive)
        local direct = self._children[childName]
        if direct then return direct end
        if recursive then
            for _, descendant in ipairs(self:GetDescendants()) do
                if descendant.Name == childName then return descendant end
            end
        end
        return nil
    end

    function instance:WaitForChild(childName)
        local child = self:FindFirstChild(childName, true)
        if not child then
            error("WaitForChild timed out: " .. self.Name .. "." .. childName)
        end
        return child
    end

    function instance:GetChildren()
        local children = {}
        for _, child in pairs(self._children) do
            table.insert(children, child)
        end
        return children
    end

    function instance:GetDescendants()
        local descendants = {}
        local function visit(parent)
            for _, child in pairs(parent._children) do
                table.insert(descendants, child)
                visit(child)
            end
        end
        visit(self)
        return descendants
    end

    function instance:Clone()
        local clone = createInstance(self.ClassName, self.Name)
        for key, value in pairs(self) do
            if key ~= "Parent" and key ~= "_children" and key ~= "_events" then
                clone[key] = value
            end
        end
        for _, child in pairs(self._children) do
            local childClone = child:Clone()
            childClone.Parent = clone
            clone._children[childClone.Name] = childClone
        end
        return clone
    end

    return setmetatable(instance, {
        __newindex = function(self, key, value)
            rawset(self, key, value)
            if key ~= "Parent" and type(value) == "table" and value.ClassName then
                value.Parent = self
                self._children[value.Name] = value
            end
        end,
    })
end

-- TODO: build game:GetService and workspace from the compiled module tree.
local services = {}
_G.game = {
    GetService = function(_self, serviceName)
        if not services[serviceName] then
            services[serviceName] = createInstance("Service", serviceName)
        end
        return services[serviceName]
    end,
}
_G.workspace = createInstance("Workspace", "Workspace")
_G.script = createInstance("ModuleScript", "jest")

-- TODO: hook require so ModuleScript instances resolve to compiled .luau files.
local loadedModules = {}
local function requireModule(moduleInstance)
    local path = moduleInstance._sourcePath
    if loadedModules[path] then return loadedModules[path] end
    local source = fs.readFile(path)
    local bytecode = luau.compile(source)
    local chunk = luau.load(bytecode, { debugName = moduleInstance.Name })
    local env = setmetatable({
        script = moduleInstance,
        require = _G.require,
    }, { __index = _G })
    setfenv(chunk, env)
    local result = chunk()
    loadedModules[path] = result
    return result
end
_G.require = requireModule

-- TODO: load include/RuntimeLib and include/Promise before specs if compiled
-- output uses TS.import. Mirror their paths into mock ModuleScript instances.

-- Minimal Jest/TestEZ-compatible globals. Expand matchers as needed.
local beforeEachHooks = {}
local afterEachHooks = {}
_G.beforeEach = function(fn) table.insert(beforeEachHooks, fn) end
_G.afterEach = function(fn) table.insert(afterEachHooks, fn) end
_G.describe = function(name, fn)
    print("Suite: " .. name)
    fn()
end
_G.test = function(name, fn)
    for _, hook in ipairs(beforeEachHooks) do hook() end
    local ok, err = pcall(fn)
    for i = #afterEachHooks, 1, -1 do
        local hookOk, hookErr = pcall(afterEachHooks[i])
        if not hookOk then warn("afterEach failed: " .. tostring(hookErr)) end
    end
    if not ok then error(err, 0) end
end
_G.expect = function(value)
    return {
        toBe = function(expected)
            if value ~= expected then
                error("Expected " .. tostring(value) .. " to be " .. tostring(expected), 2)
            end
        end,
        toEqual = function(expected)
            if value ~= expected then
                error("Expected " .. tostring(value) .. " to equal " .. tostring(expected), 2)
            end
        end,
    }
end

-- TODO: discover compiled *.spec.luau files under out/, sort deterministically,
-- clear hooks per spec, require each module, and invoke the returned function.
local specFiles = fs.readDir(OUT_DIR)
print("Loaded " .. tostring(#specFiles) .. " top-level entries from out/ — implement recursive spec discovery.")
process.exit(0)
