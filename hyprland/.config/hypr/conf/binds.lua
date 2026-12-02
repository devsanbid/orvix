---------------------
---- BIND HELPERS ----
---------------------

-- Keybinds declared with bind() get an id, a group and a description, so
-- the Quickshell settings window can list them and change their keys:
--   * the catalog (defaults) is exported to $XDG_RUNTIME_DIR/orvix-keybinds.json
--   * local/settings.lua (generated) calls orvix_rebind() for changed keys
-- Plain hl.bind() still works for binds that shouldn't show up there.

local M = {}

-- Rebuilt on every config (re)load
ORVIX_BINDS = { list = {}, by_id = {} }

-- A modifier alone ("SUPER + SUPER_L": tap Super) is bound on release:
-- Hyprland then runs it only when no other key was pressed meanwhile, so
-- Super + 1 still goes to workspace 1
local function lone_modifier(keys)
    local last = (keys:match("([^+]+)$") or ""):match("^%s*(.-)%s*$"):upper()
    return last:match("^SUPER_[LR]$") or last:match("^ALT_[LR]$")
        or last:match("^CONTROL_[LR]$") or last:match("^SHIFT_[LR]$")
end

local function opts_for(opts, keys)
    if not lone_modifier(keys) then
        return opts
    end
    local copy = {}
    for k, v in pairs(opts) do
        copy[k] = v
    end
    copy.release = true
    return copy
end

-- Inside a release bind Hyprland sends global shortcuts as "released" only,
-- and Quickshell acts on "pressed": the dispatcher runs a moment later,
-- outside the bind, where a global is a normal press
ORVIX_LONE_TIMER = nil
local function dispatcher_for(dispatcher, keys)
    if not lone_modifier(keys) then
        return dispatcher
    end
    return function()
        -- Kept referenced until it fires
        ORVIX_LONE_TIMER = hl.timer(function()
            if type(dispatcher) == "function" then
                dispatcher()
            else
                hl.dispatch(dispatcher)
            end
        end, { timeout = 1, type = "oneshot" })
    end
end
M.lone_modifier = lone_modifier

function M.bind(id, group, description, keys, dispatcher, opts)
    -- Copy: callers may share one options table between binds
    local copy = {}
    for k, v in pairs(opts or {}) do
        copy[k] = v
    end
    copy.description = description
    opts = copy

    local entry = {
        id = id,
        group = group,
        description = description,
        keys = keys,
        default = keys,
        dispatcher = dispatcher,
        opts = opts,
    }
    ORVIX_BINDS.by_id[id] = entry
    table.insert(ORVIX_BINDS.list, entry)

    -- No default keys: listed in Settings, bound once keys are set
    if keys ~= "" then
        hl.bind(keys, dispatcher_for(dispatcher, keys), opts_for(opts, keys))
    end
end

-- "super + shift + q" and "SUPER+SHIFT+Q" are the same combo
local mod_order = { SUPER = 1, CTRL = 2, CONTROL = 2, ALT = 3, SHIFT = 4 }
local function normalize(keys)
    local mods, key = {}, ""
    for raw in keys:gmatch("[^+]+") do
        -- Loop variables are constants in Hyprland's Lua: use a local
        local part = raw:match("^%s*(.-)%s*$"):upper()
        if mod_order[part] then
            table.insert(mods, part == "CONTROL" and "CTRL" or part)
        else
            key = part
        end
    end
    table.sort(mods, function(a, b) return mod_order[a] < mod_order[b] end)
    table.insert(mods, key)
    return table.concat(mods, "+")
end

-- Moves a bind to other keys ("" disables it). Called by local/settings.lua
function orvix_rebind(id, keys)
    local entry = ORVIX_BINDS.by_id[id]
    if not entry then
        return
    end
    local old = entry.keys
    entry.keys = keys

    if old ~= "" then
        -- hl.unbind drops every bind on these keys: put back the others
        -- that share them (two actions on one combo)
        hl.unbind(old)
        local combo = normalize(old)
        for _, other in ipairs(ORVIX_BINDS.list) do
            if other ~= entry and other.keys ~= "" and normalize(other.keys) == combo then
                hl.bind(other.keys, dispatcher_for(other.dispatcher, other.keys), opts_for(other.opts, other.keys))
            end
        end
    end
    if keys ~= "" then
        hl.bind(keys, dispatcher_for(entry.dispatcher, keys), opts_for(entry.opts, keys))
    end
end

-- Navigation keys preset (conf/bind_presets.lua): new default keys for the
-- binds it lists. Called by local/settings.lua before its orvix_rebind()
-- calls, so the keys changed in Settings stay on top of it
local function load_presets()
    local ok, presets = pcall(require, "conf/bind_presets")
    if not ok then
        print("[keybinds] conf/bind_presets.lua failed: " .. tostring(presets))
        return {}
    end
    return presets
end

function orvix_bind_preset(name)
    local preset = load_presets()[name]
    if not preset then
        return
    end
    -- Sorted: the same order on every load
    local ids = {}
    for id in pairs(preset) do
        table.insert(ids, id)
    end
    table.sort(ids)
    for _, id in ipairs(ids) do
        local entry = ORVIX_BINDS.by_id[id]
        if entry then
            entry.default = preset[id]
            orvix_rebind(id, preset[id])
        end
    end
    M.export()
end

local function json_string(s)
    s = s:gsub("\\", "\\\\"):gsub('"', '\\"'):gsub("\n", "\\n")
    return '"' .. s .. '"'
end

-- Writes the default keys of every bind() for Quickshell; "preset" marks
-- the binds a navigation preset can move
function M.export()
    local in_preset = {}
    for _, preset in pairs(load_presets()) do
        for id in pairs(preset) do
            in_preset[id] = true
        end
    end
    local items = {}
    for _, b in ipairs(ORVIX_BINDS.list) do
        table.insert(items, string.format(
            '{"id":%s,"group":%s,"description":%s,"keys":%s,"preset":%s}',
            json_string(b.id), json_string(b.group), json_string(b.description), json_string(b.default),
            tostring(in_preset[b.id] == true)))
    end

    local dir = os.getenv("XDG_RUNTIME_DIR") or "/tmp"
    local file = io.open(dir .. "/orvix-keybinds.json", "w")
    if file then
        file:write("[" .. table.concat(items, ",") .. "]\n")
        file:close()
    end
end

-- Empty submap Quickshell enters while recording a shortcut, so the keys
-- reach the settings window instead of triggering binds. A submap needs at
-- least one bind to exist; this one is just a way out
hl.define_submap("orvix_capture", function()
    hl.bind("CTRL + ALT + SHIFT + F24", hl.dsp.submap("reset"))
end)

-- Enter passthrough mode (host stops handling keybinds)
hl.bind("SUPER + F12", hl.dsp.submap("passthru"))

-- Inside this submap, the only bind is the one that leaves it
hl.define_submap("passthru", function()
    hl.bind("SUPER + F12", hl.dsp.submap("reset"))
end)

-- The sandbox has to receive its own keys.
--
-- Hyprland handles a bind before the focused window sees the key, and this
-- build (0.57.2) has no per-window "ignore keybinds" rule: no no_keybinds or
-- ignore_keybinds string exists in the binary. A submap is the only
-- mechanism, and SUPER+F12 has to be remembered. So the submap follows the
-- focused window: a QEMU window named orvix-sandbox means keys go to the
-- guest, anything else means they come back to the host.
--
-- It is tied to the window, not to the sandbox's own state, so a VM that
-- crashed or was killed leaves no submap behind either.
local SANDBOX_CLASS = "orvix-sandbox"

local function is_sandbox(window)
    if type(window) ~= "table" then
        return false
    end
    local class = window.class or window.initial_class or ""
    local title = window.title or ""
    return class == "qemu" and title:find(SANDBOX_CLASS, 1, true) ~= nil
end

-- The sandbox has to receive its own keys.
--
-- Hyprland handles a bind before the focused window sees the key, and this
-- build (0.57.2) has no per-window "ignore keybinds" rule: neither no_keybinds
-- nor ignore_keybinds exists in the binary. A submap is the only mechanism,
-- and SUPER+F12 is easy to forget. So the submap follows the focused window:
-- a QEMU window titled orvix-sandbox means the keys go to the guest, anything
-- else means they come back to the host.
--
-- The callback's argument is userdata with readable properties (class,
-- initial_class, title, address), not a table -- `w.class` works, `w:class()`
-- does not.
--
-- It follows the window rather than the sandbox's own state, so a VM that
-- crashed or was killed leaves no submap behind either.
local SANDBOX_TITLE = "orvix-sandbox"

local function is_sandbox_window(w)
    if w == nil then
        return false
    end
    local got_class, class = pcall(function() return w.class end)
    local got_title, title = pcall(function() return w.title end)
    if not got_class or not got_title then
        return false
    end
    return tostring(class or "") == "qemu" and tostring(title or ""):find(SANDBOX_TITLE, 1, true) ~= nil
end

hl.on("window.active", function(w)
    hl.dispatch(hl.dsp.submap(is_sandbox_window(w) and "passthru" or "reset"))
end)

-- A sandbox that closes while it has the keys would leave the host with no
-- binds at all: nothing in passthru but SUPER+F12, and no window to focus out
-- of. Closing one steps back to the host's keys.
hl.on("window.close", function(w)
    if is_sandbox_window(w) then
        hl.dispatch(hl.dsp.submap("reset"))
    end
end)

return M
