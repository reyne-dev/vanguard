local unlocker, vanguard, bot = ...
local distance = vanguard.Distance
local sqrt = math.sqrt

-- Vertex: a 3D point that doubles as a vector. Component access is
-- positional ([1], [2], [3]) so the table serializes compactly; named
-- properties (.x/.y/.z, .length, .lengthSquared, .map) are routed through
-- a getter table. Length-related getters cache their result lazily on
-- first access.

local vertex_to_map = {}

---@class Vertex
local Vertex = {}

---@return string
function Vertex:__tostring()
    return "Vertex(" .. self.x .. ", " .. self.y .. ", " .. self.z .. ")"
end

---@param other Vertex
---@return Vertex
function Vertex:__add(other)
    return Vertex:New(self.x + other.x, self.y + other.y, self.z + other.z)
end

---@param other Vertex|number
---@return Vertex
function Vertex:__sub(other)
    if type(other) == "number" then
        return Vertex:New(self.x - other, self.y - other, self.z - other)
    end
    return Vertex:New(self.x - other.x, self.y - other.y, self.z - other.z)
end

---@param other number
---@return Vertex
function Vertex:__mul(other)
    return Vertex:New(self.x * other, self.y * other, self.z * other)
end

---@param other number
---@return Vertex
function Vertex:__div(other)
    return Vertex:New(self.x / other, self.y / other, self.z / other)
end

-- Lazily-computed property getters. Results that depend only on (x, y, z)
-- are cached under the corresponding `_<name>` key; vertices are treated
-- as immutable in runtime code paths so a single fill is sufficient.
local getters = {
    x = function(self) return self[1] end,
    y = function(self) return self[2] end,
    z = function(self) return self[3] end,

    map = function(self) return vertex_to_map[self] end,

    lengthSquared = function(self)
        local cached = rawget(self, "_lengthSquared")
        if cached then return cached end
        cached = self.x * self.x + self.y * self.y + self.z * self.z
        rawset(self, "_lengthSquared", cached)
        return cached
    end,

    length = function(self)
        local cached = rawget(self, "_length")
        if cached then return cached end
        cached = sqrt(self.lengthSquared)
        rawset(self, "_length", cached)
        return cached
    end,
}

function Vertex:__index(k)
    local method = rawget(Vertex, k)
    if method then return method end
    local getter = getters[k]
    if getter then return getter(self) end
    return nil
end

function Vertex:__newindex(k, v)
    if k == "x" then
        self[1] = v
    elseif k == "y" then
        self[2] = v
    elseif k == "z" then
        self[3] = v
    else
        rawset(self, k, v)
    end
end

---@param x number
---@param y number
---@param z number
---@param map any?
---@return Vertex
function Vertex:New(x, y, z, map)
    local v = setmetatable({ x, y, z }, Vertex)
    if map then
        vertex_to_map[v] = map
    end
    return v
end

function Vertex:Hydrate(v, map)
    setmetatable(v, Vertex)
    if map then
        vertex_to_map[v] = map
    end
    return v
end

---@param rhs Vertex
---@return number
function Vertex:Dot(rhs)
    return self.x * rhs.x + self.y * rhs.y + self.z * rhs.z
end

---@return number, number, number
function Vertex:Position()
    return self.x, self.y, self.z
end

---@param b Vertex
---@return number
function Vertex:Distance(b)
    return distance(self.x, self.y, self.z, b.x, b.y, b.z)
end

---@param other Vertex
---@return number
function Vertex:DistanceSquared(other)
    local dx = self.x - other.x
    local dy = self.y - other.y
    local dz = self.z - other.z
    return dx * dx + dy * dy + dz * dz
end

bot.Vertex = Vertex
