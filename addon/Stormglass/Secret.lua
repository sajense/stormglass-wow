-- Stormglass: helpers for secret values.
--
-- In combat many numbers (meter amounts, threat, some names) arrive as
-- secrets. Addon code may hand a secret to the game to draw
-- (StatusBar:SetValue, FontString:SetText, AbbreviateNumbers) but any
-- comparison, arithmetic or truth test on one is a Lua error - that
-- includes `v == nil` and `v or default`. Everything that needs to reason
-- about a value goes through these helpers, which ask issecretvalue first.

local _, SG = ...
local S = {}
SG.Secret = S

local isSecret = issecretvalue or function() return false end

function S.IsSecret(v)
    return isSecret(v) == true
end

-- A plain number, or nil when the value is secret or missing.
function S.Number(v)
    if S.IsSecret(v) then return nil end
    return tonumber(v)
end

-- A plain boolean, or nil when secret or missing.
function S.Bool(v)
    if S.IsSecret(v) or v == nil then return nil end
    return v == true
end

-- v itself when secret or present, otherwise the fallback. Safe stand-in
-- for `v or fallback`.
function S.Or(v, fallback)
    if S.IsSecret(v) then return v end
    if v == nil then return fallback end
    return v
end

-- True when the value is secret or not nil. Safe stand-in for `v ~= nil`.
function S.Present(v)
    return S.IsSecret(v) or v ~= nil
end

-- True when every value in the list is readable.
function S.AllPlain(...)
    for i = 1, select("#", ...) do
        if S.IsSecret((select(i, ...))) then return false end
    end
    return true
end

-- Text for a number that may be secret, formatted like Blizzard's meter
-- ("33,625", "40.3", "1.2M"). AbbreviateLargeNumbers is a C function that
-- accepts secrets from add-on code and returns a secret string that
-- FontString:SetText can show.
function S.Abbrev(v)
    if not S.Present(v) then return "" end
    if AbbreviateLargeNumbers then return AbbreviateLargeNumbers(v) end
    if AbbreviateNumbers then return AbbreviateNumbers(v) end
    if S.IsSecret(v) then return v end
    return tostring(math.floor(v + 0.5))
end

-- Call an API that may throw on tainted or expired data (the session calls
-- do). Returns the results, or nil on error.
function S.Try(fn, ...)
    if not fn then return nil end
    local ok, a, b, c, d, e = pcall(fn, ...)
    if ok then return a, b, c, d, e end
    return nil
end
