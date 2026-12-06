local addonName, ns = ...

-- The saved data. Everything is account-wide: a quest's rewards are the
-- same whoever opens it.
--
--   settings  see ns.DEFAULT_SETTINGS
--   quests    quest ID -> what the game showed for it; see Quests/Learn.lua
--   links     quest ID -> the quest the game offered straight after it was
--             handed in, for chains the data doesn't know about
--   paid      quest ID -> the money a hand-in paid at the level cap, where
--             the quest's XP is paid as money too
--   characters  "Name - Realm" -> { abandoned = { quest ID -> time } }, the
--             one thing kept per character: which quests they dropped
--   errors    faults in Worth It's own code, kept for a bug report

-- Bumped when the shape of the saved data changes, so an older table can
-- be brought up to date in Upgrade below instead of being thrown away.
local VERSION = 1

local function Upgrade(db)
    -- Nothing to do yet: version 1 is the first shape. Later versions add
    -- their steps here, oldest first, each guarded by the version it fixes.
    db.version = VERSION
end

local function Fill(target, defaults)
    for key, value in pairs(defaults) do
        if target[key] == nil then
            target[key] = value
        end
    end
end

ns.OnEvent("ADDON_LOADED", function(name)
    if name ~= addonName then
        return
    end

    WorthItQuestsDB = type(WorthItQuestsDB) == "table" and WorthItQuestsDB or {}
    local db = WorthItQuestsDB

    db.settings = type(db.settings) == "table" and db.settings or {}
    Fill(db.settings, ns.DEFAULT_SETTINGS)

    db.quests = type(db.quests) == "table" and db.quests or {}
    db.links = type(db.links) == "table" and db.links or {}
    db.paid = type(db.paid) == "table" and db.paid or {}
    db.characters = type(db.characters) == "table" and db.characters or {}

    if (db.version or 0) < VERSION then
        Upgrade(db)
    end

    db.errors = type(db.errors) == "table" and db.errors or {}

    ns.db = db
    ns.settings = db.settings
    ns.Send("DATABASE_READY")
end)

-- Errors of our own, kept for bug reports. The same error tends to repeat,
-- so each is kept once with a count.
local ERROR_LIMIT = 20

-- Whether the player has been told this session that something went wrong.
local errorMentioned = false

-- The last error noted and when, to tell a repeat from an echo.
local lastNoted, lastNotedAt = nil, 0

--- Notes an error raised by Worth It's own code.
---@param message string  the error text
---@param stack string    where it happened
function ns.NoteError(message, stack)
    if not ns.db then
        return
    end

    local errors = ns.db.errors
    message = tostring(message)

    -- One failure can reach us twice: where Init.lua catches it, and again
    -- in the error handler below that it's passed on to. Count it once.
    local now = GetTime()
    if message == lastNoted and now - lastNotedAt < 1 then
        return
    end
    lastNoted, lastNotedAt = message, now

    for _, known in ipairs(errors) do
        if known.message == message then
            known.count = known.count + 1
            known.at = date("%m-%d %H:%M:%S")
            return
        end
    end

    table.insert(errors, {
        message = message,
        stack = stack,
        count = 1,
        at = date("%m-%d %H:%M:%S"),
        version = C_AddOns.GetAddOnMetadata(addonName, "Version"),
    })
    while #errors > ERROR_LIMIT do
        table.remove(errors, 1)
    end

    -- Once a session is enough. The game shows the error itself to anyone
    -- who has asked to see them; this is for everyone else.
    if not errorMentioned then
        errorMentioned = true
        print(
            "|cffffd100Worth It|r Something went wrong inside Worth It. "
                .. "Type /worth report to send in the details."
        )
    end
end

-- Errors in our event handlers are noted where they're caught (see
-- Init.lua). That leaves the ones raised from a click, a hook or a timer,
-- which go straight to the game's error handler. So we stand in front of
-- it: anything that names Worth It's folder is noted, and everything, ours
-- or not, is passed on exactly as it came. Done at login, once the other
-- addons that take an interest in errors have put their own handlers in
-- place.
ns.OnEvent("PLAYER_LOGIN", function()
    local passOn = geterrorhandler()

    seterrorhandler(function(message, ...)
        -- This now runs for every error in the game, so it must never be
        -- the thing that fails. Looking at the message is done under
        -- protection: in restricted content it can be a value we aren't
        -- allowed to read.
        pcall(function()
            local readable = type(message) == "string"
                and not (issecretvalue and issecretvalue(message))
            if readable and message:find(addonName, 1, true) then
                ns.NoteError(message, debugstack(3, 12, 0))
            end
        end)
        return passOn(message, ...)
    end)
end)

--- This character's own record, made the first time it's asked for.
---@return table|nil
function ns.Me()
    if not ns.db then
        return nil
    end
    local key = ("%s - %s"):format(UnitName("player") or "?", GetRealmName() or "")
    local me = ns.db.characters[key]
    if type(me) ~= "table" then
        me = {}
        ns.db.characters[key] = me
    end
    me.abandoned = type(me.abandoned) == "table" and me.abandoned or {}
    return me
end

--- Forgets every reward and link Worth It has learned. Settings stay, and so
--- does each character's record of what they abandoned.
function ns.ForgetLearned()
    if not ns.db then
        return
    end
    ns.db.quests = {}
    ns.db.links = {}
    ns.db.paid = {}
    ns.Send("LEARNED_FORGOTTEN")
    ns.Send("REWARDS_CHANGED")
end
