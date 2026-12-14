-- Wow GamePad Tweaks face router: moves Interact, Inspect, Back and Jump between the face buttons, and runs any
-- catalog entry on any face or D-pad button, or on a back paddle, shoulder or trigger without a role, per crossbar
-- layer (a "cell").
--
-- Each routed key is bound (a non-priority override, so Blizzard's window binding sets still win) to a secure macro button. Its snippet reads the held pad buttons, picks the layer, and writes
-- `/click <Blizzard button> LeftButton 1` on press and `/click <Blizzard button> LeftButton` on release, which keeps
-- Interact hold-to-loot and Jump's release (verified in game). Unmodified face presses go to the reserved top-bar
-- button of the chosen action; other presses go to the native slot of that physical key on the bar Blizzard would
-- activate, so they behave exactly as without the addon.
-- A cell can instead hold a catalog entry (Actions.lua), stored per character and controller: a face action is a
-- click of its reserved top-bar button on that layer; anything a slot holds sits in its own shadow action slot
-- (Actions.Shadow) and fires with type "action" like Blizzard's buttons (ps-action-<layer>); when no shadow slot can
-- be placed it runs its secure macro text instead (ps-entry-<layer>). Routed cells apply on every crossbar page, and
-- a click catcher over the cell's crossbar slot takes mouse clicks, hover and gamepad focus.
-- A back paddle has no crossbar slot: only its cells route (a layer without one does nothing), and only while the
-- paddle has no role, so it still outputs PADPADDLEn. A shoulder or trigger set to None is the same, on the paddle
-- key the remap gives it (Layout.ActionKey). The stick presses (L3, R3) are the same, without roles: bound
-- only while a cell holds an entry, so an unused one keeps its native Auto-run or Ping.
-- A bind entry (Auto-run) is a game binding command, which no secure button can run. Its cell routes to nothing; out
-- of combat an insecure listener watches the pad and, while that cell's bar is the one up, binds the key to the command
-- itself (a priority override, over the router's). Bindings can't change in combat, so there the cell does nothing.
-- The header owns the bindings and drops them in vehicles, override/possess bars and pet battles, in combat too.
local _, ns = ...
local Layout = ns.Layout

local ACTION_SLOT = { interact = 5, inspect = 6, back = 7, jump = 8 }
-- The game's default bindings (bar slots 1-8), used only when the core binding context can't be read.
local ASSUMED_SLOT = { PADDLEFT = 1, PADDUP = 2, PADDRIGHT = 3, PADDDOWN = 4, PAD3 = 5, PAD4 = 6, PAD2 = 7, PAD1 = 8 }
-- Cells use the Bindings grid's ids: row codes (face positions first, in Layout.FACE_POSITIONS order, as the router
-- index; the paddles and stick presses last, so Glyphs' ps-key1..8 stay the crossbar keys) and layers T/L/R/B (top,
-- left, right, bottom bar).
local CODES = { "FB", "FR", "FL", "FT", "DU", "DL", "DR", "DD", "P1", "P2", "P3", "P4", "L3", "R3", "L1", "R1", "L2", "R2" }
local CODE_KEY = {
	FB = "PAD1", FR = "PAD2", FL = "PAD3", FT = "PAD4", DU = "PADDUP", DL = "PADDLEFT", DR = "PADDRIGHT", DD = "PADDDOWN",
	P1 = "PADPADDLE1", P2 = "PADPADDLE2", P3 = "PADPADDLE3", P4 = "PADPADDLE4", L3 = "PADLSTICK", R3 = "PADRSTICK",
	-- Never bound: a shoulder or trigger carries its cells on the key Layout.ActionKey names (keyOf).
	L1 = "PADLSHOULDER", R1 = "PADRSHOULDER", L2 = "PADLTRIGGER", R2 = "PADRTRIGGER",
}
local CODE_POS = { FB = "bottom", FR = "right", FL = "left", FT = "top" }
local POS_CODE = { bottom = "FB", right = "FR", left = "FL", top = "FT" }
local ROUTER_NAME = { DU = "DpadUp", DL = "DpadLeft", DR = "DpadRight", DD = "DpadDown", P1 = "Paddle1", P2 = "Paddle2", P3 = "Paddle3", P4 = "Paddle4", L3 = "LeftStick", R3 = "RightStick", L1 = "LeftShoulder", R1 = "RightShoulder", L2 = "LeftTrigger", R2 = "RightTrigger" }
-- The buttons that have a role or carry cells (PaddleFree): the paddles, shoulders and triggers.
local PADDLES = { P1 = true, P2 = true, P3 = true, P4 = true, L1 = true, R1 = true, L2 = true, R2 = true }
-- Buttons without a crossbar slot: those and the stick presses.
local NO_SLOT = { P1 = true, P2 = true, P3 = true, P4 = true, L3 = true, R3 = true, L1 = true, R1 = true, L2 = true, R2 = true }
-- A router's kind for a ring's Dynamic stick (Rings.lua): a face button and R3 aim with the left stick, the rest with
-- the right one.
local KIND = { L3 = "lstick", R3 = "rstick" }
local CELL_LAYERS = { "T", "L", "R", "B" }
-- F and H (friendly, hostile): targeting layers, used only with the Gamepad UI off (it has its own targeting bars
-- then): holding the friendly or hostile button swaps the routed keys to them (the targeting buttons below).
local TARGET_LAYERS_OFF = { "F", "H" }
local ALL_LAYERS = { "T", "L", "R", "B", "F", "H" }
local CELL_LAYER = { T = "top", L = "left", R = "right", B = "bottom", F = "friendly", H = "hostile" }
-- Combat layers: CT, CL, CR, CB hold what a bar's cell does in combat instead (the Bindings window's In combat page).
-- Combat start re-applies with them in place of their bar's cells (FCT_COMBAT_START runs before the lockdown); combat
-- end applies the bars again. An empty combat cell keeps the bar's action in combat.
local COMBAT_LAYER = { CT = "T", CL = "L", CR = "R", CB = "B" }
-- What a targeting layer does until the player puts something else there (clearing it brings this back).
local TARGET_DEFAULTS = {
	F = { FB = "game:targetself", DU = "game:party1", DR = "game:party2", DD = "game:party3", DL = "game:party4", FR = "game:targetfocus", FL = "game:assist", FT = "game:focus" },
	H = { FB = "game:targetenemy", FR = "game:cleartarget", FL = "game:assist", FT = "game:focus", DU = "game:targetfocus", DD = "game:marknext", DL = "game:startattack", DR = "game:petattack" },
}
-- A quick tap of the friendly or hostile button alone (Gamepad UI off).
local TARGET_TAP = { friendly = "/targetfriend", hostile = "/targetenemy" }
local CELL_BAR = { T = "topBar", L = "leftBar", R = "rightBar", B = "bottomBar" }
local CORE_CTX = Enum.BindingContext and Enum.BindingContext.GamepadModeInGameCore or 9
local BARS = { left = "leftBar", right = "rightBar", bottom = "bottomBar", friendly = "friendlyTargetingBar", hostile = "hostileTargetingBar", shortcuts = "shortcutsBar" }
local MOD_ROLES = { "leftmod", "rightmod" }
local TARGET_LAYERS = { friendly = true, hostile = true, shortcuts = true }
-- Blizzard checks the possess bar before the stance bar (PageUnit.overrideBars).
local OVERRIDES = {
	{ kind = "pet", bar = "possessBar", cvar = "GamepadPossessBarOverride", condition = "[pet]" },
	{ kind = "stance", bar = "stanceBar", cvar = "GamepadStanceBarOverride", condition = "[bonusbar]" },
}
local GUARD = "[vehicleui][overridebar][possessbar][bonusbar:5][petbattle] native; "
local BAR_RETRIES = 10

-- Same order as PageUnit:ActionBarModKeyDownStateCheck: crossbar modifiers (held only) win, then a targeting bar in
-- place of the top bar. Targeting bars latch with the modifier-toggle option and follow Blizzard's own rules when one
-- of two held modifiers is let go (HoldBindings.lua:87-96, 127-200), and a bar shows exactly while it is active
-- (StaticOverrideActionBar ActivateOverrideBar), so the shown bar decides, not the held buttons.
-- An override bar replaces its layer only on its page; restricted code can't read the page, but the bar's
-- (protected) button is visible exactly when Blizzard shows that bar in place of the layer's bar.
local ROUTER_SNIPPET = [[
	local name, layer, slot
	if down then
		-- A healer ring's release armed this button with a unit; no other route may cast on it.
		self:SetAttribute("unit", nil)
		local state = GetGamePadState()
		local held = state and state.buttons
		layer = "top"
		if held then
			local lm, rm = held[self:GetAttribute("ps-ileftmod") or 0], held[self:GetAttribute("ps-irightmod") or 0]
			if lm and rm then layer = "bottom"
			elseif lm then layer = "left"
			elseif rm then layer = "right"
			-- Gamepad UI off only (else these are unset): a held targeting button, which then doesn't tap-target.
			elseif held[self:GetAttribute("ps-ifriendly") or 0] then layer = "friendly"
			elseif held[self:GetAttribute("ps-ihostile") or 0] then layer = "hostile" end
			local tap = (layer == "friendly" or layer == "hostile") and self:GetFrameRef("tgt-" .. layer)
			if tap then tap:SetAttribute("ps-used", true) end
		end
		if layer == "top" then
			for _, kind in ipairs(TARGET_KINDS) do
				local shown = self:GetFrameRef("bar-" .. kind)
				if shown and shown:IsVisible() then
					layer = kind
					break
				end
			end
		end
		name = self:GetAttribute("ps-" .. layer)
		for _, kind in ipairs(OVERRIDE_KINDS) do
			if control:GetAttribute("state-" .. kind) == "on" and self:GetAttribute("ps-" .. kind .. "layer") == layer then
				local button = self:GetFrameRef(kind)
				if button and button:IsVisible() then
					name, layer = button:GetName(), kind
					break
				end
			end
		end
		-- A Dominos button (DominosBind.lua): the action it shows now, so its own paging and stances count. Nothing
		-- while it shows none.
		local dominos = self:GetFrameRef("dominos-" .. layer)
		slot = dominos and tonumber(dominos:GetAttribute("action")) or self:GetAttribute("ps-action-" .. layer)
		if dominos then name = slot and slot > 0 and "action" or nil
		elseif slot then name = "action"
		elseif self:GetAttribute("ps-entry-" .. layer) then name = "entry"
		elseif self:GetAttribute("ps-ring-" .. layer) then name = "ring"
		else
			-- Since 11.0.2 a macro can't /click a button that runs another macro (dropped without an error), so a
			-- player macro in the native slot fires as that slot, as Blizzard's button would. Anything else keeps the
			-- /click: the button's flyout radial and press dent. ID 0: an empty or reserved slot.
			local native = self:GetFrameRef("slot-" .. layer)
			local id = native and native:GetName() == name and native:GetID() or 0
			if id > 0 and GetActionInfo(id) == "macro" then name, slot = "action", id end
		end
		self:SetAttribute("ps-cur", name)
		self:SetAttribute("ps-curlayer", name and layer or nil)
	else
		name, layer = self:GetAttribute("ps-cur"), "release"
		self:SetAttribute("ps-curlayer", nil)
	end
	if self:GetAttribute("ps-debug") then self:SetAttribute("ps-route", format("%s %s %s %s", self:GetAttribute("ps-pos"), down and "down" or "up", layer, tostring(name))) end
	if not name then return false end
	-- A ring (Rings.lua): the press opens it (or closes it, open), the release fires the slot the stick points at.
	if name == "ring" then
		local rings = self:GetFrameRef("rings")
		self:SetAttribute("type", nil)
		self:SetAttribute("typerelease", nil)
		if rings and down then rings:RunAttribute("_open", self:GetAttribute("ps-ring-" .. layer), "hold", self:GetAttribute("ps-kind"), self:GetAttribute("ps-key")) end
		if rings and not down then rings:RunAttribute("_release", self:GetName()) end
		return
	end
	-- A shadow slot, or a macro's native slot: the pair Blizzard's action buttons use, UseAction on press and
	-- ReleaseAction on release (hold-to-cast, empower). The release keeps what the press set.
	-- The cast checks only on that route: on a macro press they'd look up a stale or default action.
	if name == "action" then
		if down then
			self:SetAttribute("type", "action")
			self:SetAttribute("typerelease", "actionrelease")
			self:SetAttribute("action", slot)
			self:SetAttribute("checkselfcast", true)
			self:SetAttribute("checkfocuscast", true)
			self:SetAttribute("checkmouseovercast", true)
		end
		return
	end
	self:SetAttribute("type", "macro")
	self:SetAttribute("typerelease", "macro")
	self:SetAttribute("checkselfcast", nil)
	self:SetAttribute("checkfocuscast", nil)
	self:SetAttribute("checkmouseovercast", nil)
	if name == "entry" then
		self:SetAttribute("macrotext", down and self:GetAttribute("ps-entry-" .. layer) or "")
		return
	end
	self:SetAttribute("macrotext", "/click " .. name .. (down and " LeftButton 1" or " LeftButton"))
]]

local Face = {}
ns.Face = Face

-- Shared with Actions.lua and Touch.lua. Press and release in one click, for the reserved buttons that act on press
-- (Jump, Back, Interact) or release (Inspect): a "click" type only sends the release.
Face.CLICK_BOTH = "/click %s LeftButton 1\n/click %s LeftButton"
function Face.ClickBoth(name) return Face.CLICK_BOTH:format(name, name) end
-- Self, focus and mouseover cast modifiers, as Blizzard's action buttons set them (ActionButton.lua OnLoad).
Face.CHECK_CASTS = { "checkselfcast", "checkfocuscast", "checkmouseovercast" }

-- Records are keyed by the character's GUID. Forever has no realms and every character has a first and a second name;
-- UnitName gives only the first, which other characters share, so 1.5.1's "Name-Realm" and "Name-" keys were shared
-- by every character of that first name. nil while the game doesn't give it (or gives a secret).
local function secret(value) return issecretvalue and issecretvalue(value) end

local function charKey()
	local guid = UnitGUID and UnitGUID("player")
	if secret(guid) or type(guid) ~= "string" or guid == "" then return end
	return guid
end
Face.CharKey = charKey

-- The first name, kept in the record for display only.
local function firstName()
	local name = UnitName and UnitName("player")
	if secret(name) or type(name) ~= "string" or name == "" or name == UNKNOWNOBJECT then return end
	return name
end

local function isGuid(key) return type(key) == "string" and key:find("^Player%-") ~= nil end
Face.IsGuid = isGuid

local NONE = {}

local function isSpell(id) return type(id) == "string" and (id:find("^spell:") or id:find("^spellgroup:")) ~= nil end

-- Every spell id an old record holds: its cells and touch buttons in every profile (and 1.5.1's touch.bars), and the
-- slots of the rings those open.
function Face.SpellsOf(record)
	local out, rings = {}, {}
	local function grid(rows)
		for _, row in pairs(type(rows) == "table" and rows or NONE) do
			for _, entry in pairs(type(row) == "table" and row or NONE) do
				local id = type(entry) == "table" and entry.id
				if isSpell(id) then out[#out + 1] = id end
				local ring = tonumber(tostring(id):match("^ring:(%d+)$"))
				if ring then rings[ring] = true end
			end
		end
	end
	local function sides(bars) for _, list in pairs(type(bars) == "table" and bars or NONE) do grid(list) end end
	for _, rows in pairs(type(record.cells) == "table" and record.cells or NONE) do grid(rows) end
	for _, bars in pairs(type(record.touchBars) == "table" and record.touchBars or NONE) do sides(bars) end
	sides(type(record.touch) == "table" and record.touch.bars)
	local list = type(record.rings) == "table" and type(record.rings.list) == "table" and record.rings.list or NONE
	for _, ring in ipairs(list) do
		if type(ring) == "table" and rings[ring.id] then
			for _, slot in pairs(type(ring.slots) == "table" and ring.slots or NONE) do
				if type(slot) == "table" and isSpell(slot.id) then out[#out + 1] = slot.id end
			end
		end
	end
	return out
end

-- ponytail: an old record is this character's when it holds a spell and this character knows every spell in it. A
-- low-level twin of the same first name and class can claim wrongly; the upgrade is a one-time Yes/No dialog.
function Face.Owns(record, known)
	local spells = Face.SpellsOf(record)
	if not spells[1] then return false end
	for _, id in ipairs(spells) do
		if not known(id) then return false end
	end
	return true
end

-- The old records of this first name ("Name-Realm", "Name-"), newest first: by the latest sync stamp of their sections,
-- else "Name-" (1.5.1 wrote the newest sessions there) before the others.
local function candidates(chars, name, stamps)
	local out = {}
	for key in pairs(chars) do
		if not isGuid(key) and type(key) == "string" and key:match("^(.*)%-[^%-]*$") == name then out[#out + 1] = key end
	end
	local newest = {}
	for _, key in ipairs(out) do
		newest[key] = 0
		for section, at in pairs(stamps or NONE) do
			local owner = type(section) == "string" and (section:match("^t?b:(.+):[^:]+$") or section:match("^[tpr]:(.+)$"))
			if owner == key and type(at) == "number" and at > newest[key] then newest[key] = at end
		end
	end
	table.sort(out, function(a, b)
		if newest[a] ~= newest[b] then return newest[a] > newest[b] end
		local ea, eb = a:sub(-1) == "-", b:sub(-1) == "-"
		if ea ~= eb then return ea end
		return a < b
	end)
	return out
end
Face.Candidates = candidates

-- Fill-only, all the way down: what the record lacks comes from old, so a table made early for this character (an
-- empty cells[profile] from the first apply, empty touch sides) still gets the old record's contents. An entry
-- ({ id, ... }) or a slot record ({ holds, ... }) is one value: two different actions are never mixed field by field.
-- Rings merge per ring id.
local function single(value) return type(value) ~= "table" or type(value.id) == "string" or type(value.holds) == "string" end

local function fillInto(own, old)
	for key, value in pairs(old) do
		local mine = own[key]
		if mine == nil then
			own[key] = value
		elseif type(mine) == "table" and type(value) == "table" and not single(mine) and not single(value) then
			fillInto(mine, value)
		end
	end
end

local function fill(own, old)
	for field, value in pairs(old) do
		if field == "rings" and type(value) == "table" and type(own.rings) == "table" then
			own.rings.list = type(own.rings.list) == "table" and own.rings.list or {}
			local have = {}
			for _, ring in ipairs(own.rings.list) do have[ring.id] = true end
			for _, ring in ipairs(type(value.list) == "table" and value.list or NONE) do
				if type(ring) == "table" and not have[ring.id] then own.rings.list[#own.rings.list + 1], have[ring.id] = ring, true end
			end
			if type(value.nextId) == "number" and (type(own.rings.nextId) ~= "number" or own.rings.nextId < value.nextId) then own.rings.nextId = value.nextId end
		elseif field == "profiles" and type(value) == "table" and type(own.profiles) == "table" then
			-- A profile is one unit: two layouts are never mixed role by role.
			for id, profile in pairs(value) do if own.profiles[id] == nil then own.profiles[id] = profile end end
		else
			fillInto(own, { [field] = value })
		end
	end
end

-- Claims every old record of this first name that Face.Owns, newest first, into chars[key]; claimed records are
-- removed, ambiguous ones left alone. known(id): this character knows that spell. Returns the claimed keys. The
-- profiles come along; a character still on a profile without bindings (the Default made at its first login, before
-- the spellbook let the claim run) moves to the newest claimed record's profile.
function Face.ClaimOld(chars, key, name, known, stamps)
	local own, claimed = chars[key], {}
	if type(own) ~= "table" or not name then return claimed end
	local adopt
	for _, old in ipairs(candidates(chars, name, stamps)) do
		local record = chars[old]
		if type(record) == "table" and Face.Owns(record, known) then
			adopt = adopt or type(record.profile) == "string" and record.profile or nil
			fill(own, record)
			chars[old] = nil
			claimed[#claimed + 1] = old
		end
	end
	local P, mine = ns.Profile, own.profile
	local empty = not (type(mine) == "string" and type(own.profiles) == "table" and own.profiles[mine]) or P and P.BindingsIn(own, mine) == 0
	if adopt and empty and type(own.profiles) == "table" and own.profiles[adopt] then own.profile = adopt end
	return claimed
end

-- A key is learned the first time it reads (PLAYER_LOGIN, else a world entry, else a short retry, which refreshes
-- everything). The claim waits for the spellbook (Actions' catalog has spells), out of combat, once per session.
local knownKey, learn, cellCache, claimTried
local RETRIES = 10

local function spellbookReady()
	for _, category in ipairs(ns.Actions.Catalog()) do
		for _, entry in ipairs(category.entries) do
			if entry.kind == "spell" or entry.kind == "spellgroup" then return true end
		end
	end
	return false
end

local function tryClaim()
	if claimTried or not (knownKey and ns.db and ns.Actions) or InCombatLockdown() then return end
	local chars = ns.db.chars
	local own = chars and chars[knownKey]
	if not (own and own.name) or not candidates(chars, own.name)[1] then
		claimTried = true
		return
	end
	if not spellbookReady() then return end

	claimTried = true
	local stamps = type(ns.db.sync) == "table" and ns.db.sync.stamps or nil
	local claimed = Face.ClaimOld(chars, knownKey, own.name, function(id) return ns.Actions.Find(id) ~= nil end, stamps)
	if not claimed[1] then return ns.debug("face: old records of %s left alone (not this character's spells)", own.name) end
	ns.debug("face: claimed %s", table.concat(claimed, ", "))
	-- The account macros those records used are this character's now (Actions' registry keeps a macro while used).
	for _, info in pairs(type(ns.db.macros) == "table" and ns.db.macros or NONE) do
		for _, old in ipairs(type(info.chars) == "table" and claimed or NONE) do
			if info.chars[old] then info.chars[old], info.chars[knownKey] = nil, true end
		end
	end
	cellCache = nil
	ns.Fire("FCT_RINGS_CHANGED")
	ns.Fire("FCT_LAYOUT_CHANGED", "device")
end

local function learnLater(left)
	if knownKey or left < 1 or not C_Timer then return end
	C_Timer.After(1, function()
		if learn() then
			ns.Fire("FCT_LAYOUT_CHANGED", "device")
			return tryClaim()
		end
		learnLater(left - 1)
	end)
end

function learn()
	local key = ns.db and charKey()
	if not key or key == knownKey then return false end

	knownKey, claimTried, cellCache = key, nil, nil
	ns.db.chars = type(ns.db.chars) == "table" and ns.db.chars or {}
	local char = type(ns.db.chars[key]) == "table" and ns.db.chars[key] or {}
	ns.db.chars[key] = char
	char.name = firstName() or char.name
	return true
end

ns.On("PLAYER_LOGIN", function()
	learn()
	tryClaim()
end)
ns.On("PLAYER_ENTERING_WORLD", function()
	if not learn() and not knownKey then learnLater(RETRIES) end
	tryClaim()
end)
ns.On("FCT_CATALOG_CHANGED", function() tryClaim() end)
ns.On("PLAYER_REGEN_ENABLED", function() tryClaim() end)

-- This character's table in ns.db.chars[GUID], and its key; nil before the GUID is known.
function Face.CharDB()
	local key = charKey() or knownKey
	if not (ns.db and key) then return nil end

	ns.db.chars = ns.db.chars or {}
	ns.db.chars[key] = ns.db.chars[key] or { name = firstName() }
	return ns.db.chars[key], key
end

-- An apply in progress, or any slot write (Actions.Busy), holds off a nested apply; the one that follows covers it.
local busy


-- 1.6.1 and 1.6.2 put Auto-run on all four cells of a button (1.6.2 kept each cell's entry in its under). A row with a
-- bind entry on every layer gets those entries back; a cell that had none keeps Auto-run and can be cleared on its own.
local function splitWholeRows(list)
	for _, row in pairs(list) do
		local whole = true
		for _, layer in ipairs(CELL_LAYERS) do
			local entry = row[layer]
			if not (entry and entry.kind == "bind") then whole = false end
		end
		for _, layer in ipairs(CELL_LAYERS) do
			local entry = row[layer]
			if entry and entry.under ~= nil then
				if whole and type(entry.under) == "table" then row[layer] = entry.under else entry.under = nil end
			end
		end
	end
end

-- Routed cells per character and profile: ns.db.chars[char].cells[profileId][code][layer] = { id, name, icon, kind }
-- (a migrated profile's id is its old device key, Profile.lua). The profile is the character's, whatever the pad.
-- Written out of combat only (the router attributes follow on the next apply). Older stores move in once: the
-- account-wide ns.db.faceEntries to the first character seen, a character's faceEntries[deviceKey][pos] to the
-- base layer of that face button.
local function resolveCells(create)
	local device, char = ns.Device.Current(), Face.CharDB()
	if not (device and char) then return nil, false end
	if ns.db.faceEntries then
		char.faceEntries = char.faceEntries or ns.db.faceEntries
		ns.db.faceEntries = nil
	end
	char.cells = char.cells or {}
	for deviceKey, list in pairs(char.faceEntries or {}) do
		if ns.Profile then ns.Profile.Adopt(char, deviceKey) end
		local byCode = char.cells[deviceKey] or {}
		char.cells[deviceKey] = byCode
		for pos, entry in pairs(list) do
			local code = POS_CODE[pos]
			if code then
				byCode[code] = byCode[code] or {}
				byCode[code].T = byCode[code].T or { id = entry.id, name = entry.name, icon = entry.icon, kind = ns.Actions.KindOf(entry) }
			end
		end
	end
	char.faceEntries = nil
	local id = device.key
	if ns.Profile then id = select(2, (create and ns.Profile.Ensure or ns.Profile.Current)()) end
	if not id then return nil, true end
	local list = char.cells[id]
	if not list and create then
		list = {}
		char.cells[id] = list
	end
	if list then splitWholeRows(list) end
	return list, true
end

-- Glyphs reads cells many times a second, so the resolved table is kept (false: none yet for this device) until the
-- layout, the device or the character changes.
local function cells(create)
	if cellCache == nil or (create and not cellCache) then
		local list, known = resolveCells(create)
		if not known then return nil end
		cellCache = list or false
	end
	return cellCache or nil
end

local function entryText(entry)
	return entry and (ns.Actions and ns.Actions.TextFor(entry.id) or entry.text)
end

-- True when this entry on this cell must go through the router: a face button's base layer (its storage slot is
-- reserved for the face actions), or an entry no storage slot can hold (a face action) on any layer. Everything
-- else goes into the cell's storage slot (Actions.Assign), D-pad base layer included. A paddle has no storage slot.
function Face.Routable(code, layer, entry)
	if not (CODE_KEY[code] and (CELL_LAYER[layer] or COMBAT_LAYER[layer])) then return false end
	-- A combat cell has no crossbar slot: the router carries it.
	if COMBAT_LAYER[layer] then return true end
	-- With the Gamepad UI off there are no crossbar slots: every cell goes through the router.
	if not ns.Active() then return true end
	if NO_SLOT[code] or layer == "T" and CODE_POS[code] then return true end
	return not not (entry and not ns.Actions.SLOT_KINDS[ns.Actions.KindOf(entry)])
end

-- True when a back paddle, shoulder or trigger carries its cells: this pad has it and it has no role, so it outputs a
-- paddle key (Layout.ActionKey).
function Face.PaddleFree(code)
	return not not (PADDLES[code] and Layout.ActionKey(code))
end

-- The key a cell row's router binds: a free paddle, shoulder or trigger's paddle key, else its own key.
local function keyOf(code)
	if PADDLES[code] then return Layout.ActionKey(code) or CODE_KEY[code] end
	return CODE_KEY[code]
end

-- The routed entry { id, name, icon, kind } on a cell, or nil. Callers must not modify it.
function Face.CellEntry(code, layer)
	local list = cells()
	local row = list and list[code]
	local entry = row and row[layer]
	if entry or not TARGET_DEFAULTS[layer] then return entry end
	-- A targeting layer's standard action (default = true: nothing is stored).
	local id = TARGET_DEFAULTS[layer][code]
	local found = id and ns.Actions and ns.Actions.Find(id)
	return found and { id = found.id, name = found.name, icon = found.icon, kind = ns.Actions.KindOf(found), default = true } or nil
end

local function nativeSlot(key)
	local ok, action = pcall(GetBindingAction, key, nil, CORE_CTX)
	local slot = tonumber((ok and action or ""):match("^GAMEPADACTIONBUTTON(%d)$"))
	return slot or ASSUMED_SLOT[key]
end

local BAR_INDEX = { T = 1, L = 2, R = 3, B = 4 }

-- A cell's storage slot on a crossbar page; nil for the reserved top-bar face slots, the paddles, or without the
-- Gamepad action bars.
local function storageSlot(code, layer, page)
	local util = GamepadActionBarBindingUtil
	local storage = util and util.GetGamepadStorageSlotIndexFromPageAndPageUnitSlotID
	if not storage or NO_SLOT[code] or not BAR_INDEX[layer] or (layer == "T" and CODE_POS[code]) then return end

	local ok, slot = pcall(storage, page, (BAR_INDEX[layer] - 1) * ns.Actions.PER_BAR + nativeSlot(CODE_KEY[code]))
	return ok and slot or nil
end

-- A routed cell applies on every crossbar page, so the cell's storage slots sit under it: shown around the routed entry
-- and fired natively when the router stands down. page: the page being edited, whose slot is emptied whatever it
-- holds; on every other page (or without a page) only the addon's own FCT: macros go, never the player's actions.
-- The reserved top-bar face slots and the paddles have none.
local function clearUnder(code, layer, page)
	local Actions = ns.Actions
	for p = 1, Actions.STANDARD_PAGES do
		local slot = storageSlot(code, layer, p)
		if slot and (p == page and C_ActionBar.HasAction(slot) or Actions.Ours(slot)) then
			local cleared, err = Actions.Clear(slot)
			if not cleared then return nil, err end
		end
	end
	return true
end

-- entry = { id, name, icon[, kind] } (a passed text is ignored: it is built from the id) or nil to give the cell
-- back (a face button's base layer goes back to its face action). page (1-3): the crossbar page shown while editing.
-- Fires FCT_LAYOUT_CHANGED("layout").
function Face.SetCellEntry(code, layer, entry, page)
	if InCombatLockdown() then return nil, "out of combat only" end
	if not (CODE_KEY[code] and (CELL_LAYER[layer] or COMBAT_LAYER[layer])) then return nil, "unknown cell " .. tostring(code) .. " " .. tostring(layer) end
	if page ~= nil and not (type(page) == "number" and page >= 1 and page <= ns.Actions.STANDARD_PAGES and page % 1 == 0) then return nil, "unknown page " .. tostring(page) end
	if entry and not Face.Routable(code, layer, entry) then return nil, tostring(entry.name) .. " goes into this button's crossbar slot, not the router" end
	-- An addon's Lua key binding: restricted code can't run a binding command, and the layer is known only at the
	-- press, too late to bind the key to it.
	if entry and entry.disabled then return nil, entry.note end
	if entry and PADDLES[code] and not Face.PaddleFree(code) then return nil, "this button has a role; set its role to None to use it for actions" end
	local list = cells(true)
	if not list then return nil, "no controller found" end

	local row = list[code] or {}
	local new = entry and { id = entry.id, name = entry.name, icon = entry.icon, kind = ns.Actions.KindOf(entry) }
	-- A slot kind gets its shadow slot now (a full range is refused here); anything else gives the cell's slot back.
	-- With the Gamepad UI off, nothing is written; the next apply while it is on places or releases the slot.
	local Actions = ns.Actions
	if ns.Active() then
		local done, ok, err = pcall(function()
			-- A combat cell runs as macro text: it has no shadow slot.
			if new and Actions.SLOT_KINDS[new.kind] and not COMBAT_LAYER[layer] then return Actions.Shadow(code, layer, new) end
			return Actions.ReleaseShadow(code, layer)
		end)
		if not done then return nil, "GamePad Tweaks couldn't place the action: " .. tostring(ok) end
		if not ok then return nil, err end
	end
	-- After the shadow slot: a slot kind placed there had an empty cursor, so this can't fail half way.
	if new then
		local ok, err = clearUnder(code, layer, page)
		if not ok then return nil, err end
	end
	local old = row[layer]
	row[layer] = new
	list[code] = next(row) and row or nil
	-- DominosBind.lua keeps action bar button bindings on the same combo in step.
	if not (old and new and old.id == new.id) then ns.Fire("FCT_CELL_SET", code, layer, new, old) end
	ns.Fire("FCT_LAYOUT_CHANGED", "layout")
	return true
end

-- For DominosBind.lua: the row codes in router order, each code's native key, and the key its router binds now.
Face.CODES, Face.CODE_KEY, Face.KeyOf = CODES, CODE_KEY, keyOf

-- Healer mode on a cell (Rings.HealerRing): its entry gets healer = true and the cell opens a ring of the group. A cell
-- without an entry copies the spell or item in its crossbar slot on page (default 1) as an entry with native = true,
-- and that slot stays as it is: Off drops the copy, so the slot fires natively again. Fires FCT_LAYOUT_CHANGED("layout").
function Face.SetHealer(code, layer, on, page)
	if InCombatLockdown() then return nil, "out of combat only" end
	if not (CODE_KEY[code] and CELL_LAYER[layer]) then return nil, "unknown cell " .. tostring(code) .. " " .. tostring(layer) end
	if not ns.Rings then return nil, "Healer mode needs the Rings module (Wow GamePad Tweaks - Rings) turned on." end
	local list = cells(true)
	if not list then return nil, "no controller found" end

	local row = list[code] or {}
	local entry = row[layer]
	if not entry and not on then return true end
	if not entry then
		local slot = storageSlot(code, layer, page or 1)
		local found = slot and ns.Actions.Find(ns.Actions.CurrentId(slot) or "")
		entry = found and { id = found.id, name = found.name, icon = found.icon, kind = ns.Actions.KindOf(found), native = true }
	end
	if on then
		local ok, err = ns.Rings.HealerAllowed(entry)
		if not ok then return nil, err end
	end

	local new = {}
	for key, value in pairs(entry) do new[key] = value end
	new.healer = on or nil
	if not on then new.healerLast = nil end
	if new.native and not on then new = nil end
	row[layer] = new
	list[code] = next(row) and row or nil
	ns.Fire("FCT_LAYOUT_CHANGED", "layout")
	return true
end

-- A Healer mode cell's middle (design/1.5.0.md 6): on, letting go in the middle casts on the place it last healed
-- (healerLast = true); off, nothing. Only on a cell in Healer mode. Fires FCT_LAYOUT_CHANGED("layout").
function Face.SetHealerLast(code, layer, on)
	if InCombatLockdown() then return nil, "out of combat only" end
	local list = cells(true)
	local row = list and list[code]
	local entry = row and row[layer]
	if not (entry and entry.healer) then return nil, "Healer mode is off on this button." end

	local new = {}
	for key, value in pairs(entry) do new[key] = value end
	new.healerLast = on or nil
	row[layer] = new
	ns.Fire("FCT_LAYOUT_CHANGED", "layout")
	return true
end

local APPLY_SNIPPET = ([[
	self:ClearBindings()
	local routed = self:GetAttribute("state-face") == "routed" and self:GetAttribute("ps-enabled")
	for i = 1, self:GetAttribute("ps-catchers") or 0 do
		local catcher = self:GetFrameRef("catcher" .. i)
		if catcher and routed and catcher:GetAttribute("ps-on") then catcher:Show() elseif catcher then catcher:Hide() end
	end
	-- Standing down (state change or ps-enabled off) ends any held press for Face.Pressed.
	if not routed then
		for i = 1, %d do
			local router = self:GetFrameRef("router" .. i)
			if router then router:SetAttribute("ps-curlayer", nil) end
		end
		return
	end
	for i = 1, %d do
		local router = self:GetAttribute("ps-router" .. i)
		local key = self:GetAttribute("ps-key" .. i)
		if key then self:SetBindingClick(false, key, router, "LeftButton") end
		-- With the Gamepad UI off and the modifiers acting as Shift and Ctrl, a key per routed layer.
		for n = 2, 4 do
			key = self:GetAttribute("ps-key" .. i .. "-" .. n)
			if key then self:SetBindingClick(false, key, router, "LeftButton") end
		end
	end
	-- Gamepad UI off: the friendly and hostile buttons go to the targeting buttons.
	for n = 1, 2 do
		local key = self:GetAttribute("ps-tgtkey" .. n)
		if key then self:SetBindingClick(false, key, self:GetAttribute("ps-tgtbtn" .. n), "LeftButton") end
	end
]]):format(#CODES, #CODES)
-- A state change drops a press in flight, so a later release can't go to the button it was aimed at.
local ONSTATE_SNIPPET = ([[
	for i = 1, %d do
		local router = self:GetFrameRef("router" .. i)
		if router then router:SetAttribute("ps-cur", nil) end
	end
]]):format(#CODES) .. APPLY_SNIPPET

local header = CreateFrame("Frame", "WowGamePadTweaksFaceHeader", UIParent, "SecureHandlerStateTemplate")
local routers = {}
for i, code in ipairs(CODES) do
	local pos = CODE_POS[code]
	local name = "WowGamePadTweaks" .. (pos and "Face" .. pos:gsub("^%l", string.upper) or ROUTER_NAME[code])
	local router = CreateFrame("Button", name, UIParent, "SecureActionButtonTemplate")
	router:SetSize(1, 1)
	router:EnableMouse(false)
	router:RegisterForClicks("AnyDown", "AnyUp")
	routers[i] = router
end

-- Gamepad UI off: the friendly and hostile buttons. Held, they bind (priority) the keys with a cell on their layer to
-- those keys' routers, which read the held button and fire that layer; let go, the bindings go. A press that routed
-- nothing is a tap: nearest friend or enemy, on the release.
local TARGET_ROLES = { "friendly", "hostile" }
local TARGET_SNIPPET = [[
	if down then
		self:SetAttribute("ps-used", nil)
		self:SetAttribute("macrotext", "")
		for n = 1, self:GetAttribute("ps-tn") or 0 do
			local key, router = self:GetAttribute("ps-tkey" .. n), self:GetAttribute("ps-trouter" .. n)
			if key and router then self:SetBindingClick(true, key, router, "LeftButton") end
		end
	else
		self:ClearBindings()
		self:SetAttribute("macrotext", self:GetAttribute("ps-used") and "" or self:GetAttribute("ps-tap"))
	end
]]
local targeters = {}
for i, role in ipairs(TARGET_ROLES) do
	local button = CreateFrame("Button", "WowGamePadTweaksTarget" .. role:gsub("^%l", string.upper), UIParent, "SecureActionButtonTemplate")
	button:SetSize(1, 1)
	button:EnableMouse(false)
	button:RegisterForClicks("AnyDown", "AnyUp")
	targeters[i] = button
end

-- Snippets and state drivers are protected calls, so they wait for the first out-of-combat apply.
local setUp
local function setup()
	if setUp then return end
	setUp = true

	header:Execute("OVERRIDE_KINDS = newtable('pet', 'stance'); TARGET_KINDS = newtable('shortcuts', 'friendly', 'hostile')")
	header:SetAttribute("_onstate-face", ONSTATE_SNIPPET)
	for _, override in ipairs(OVERRIDES) do RegisterStateDriver(header, override.kind, override.condition .. " on; off") end
	for i, router in ipairs(routers) do
		router:SetAttribute("ps-pos", CODE_POS[CODES[i]] or CODES[i])
		-- A dynamic ring aims with the stick of the hand that isn't on the button (Rings.lua); a paddle, like a
		-- D-pad button, with the right one; a stick press with the other stick.
		router:SetAttribute("ps-kind", CODE_POS[CODES[i]] and "face" or PADDLES[CODES[i]] and "paddle" or KIND[CODES[i]] or "dpad")
		router:SetAttribute("type", "macro")
		router:SetAttribute("typerelease", "macro")
		router:SetAttribute("pressAndHoldAction", true)
		header:WrapScript(router, "OnClick", ROUTER_SNIPPET)
		header:SetAttribute("ps-router" .. i, router:GetName())
		SecureHandlerSetFrameRef(header, "router" .. i, router)
		for n, role in ipairs(TARGET_ROLES) do SecureHandlerSetFrameRef(router, "tgt-" .. role, targeters[n]) end
	end
	for n, button in ipairs(targeters) do
		button:SetAttribute("type", "macro")
		button:SetAttribute("typerelease", "macro")
		button:SetAttribute("pressAndHoldAction", true)
		button:SetAttribute("ps-tap", TARGET_TAP[TARGET_ROLES[n]])
		header:WrapScript(button, "OnClick", TARGET_SNIPPET)
		header:SetAttribute("ps-tgtbtn" .. n, button:GetName())
	end
end

-- The ring arms the router by name: RunAttribute can't carry a frame handle. On the first apply with the Rings
-- module loaded, which may come after setup: an apply can run while the core loads, before any module.
local ringsLinked
local function linkRings()
	if ringsLinked or not ns.Rings then return end
	ringsLinked = true
	for _, router in ipairs(routers) do
		SecureHandlerSetFrameRef(router, "rings", ns.Rings.Frame())
		SecureHandlerSetFrameRef(ns.Rings.Frame(), router:GetName(), router)
	end
end

-- The per-press route line costs an insecure hook on every press, so it exists only once debug was on and the
-- snippet writes ps-route only while it is on.
local hooked
local function syncDebug()
	local on = ns.db and ns.db.options.debug or nil
	if on and not hooked then
		hooked = true
		for _, router in ipairs(routers) do
			router:HookScript("OnAttributeChanged", function(_, name, value)
				if name == "ps-route" then ns.debug("face %s combat=%s", value, tostring(InCombatLockdown())) end
			end)
		end
	end
	for _, router in ipairs(routers) do router:SetAttribute("ps-debug", on) end
end

local function bars()
	local frame = GamepadMainActionBarFrame
	return frame and frame.PageUnit and frame.PageUnit.actionBars
end

local function button(actionBars, barKey, slot)
	local bar = actionBars[barKey]
	return bar and bar.actionButtons and bar.actionButtons[slot]
end

-- The reserved top-bar button a face action ("jump", "back"...) clicks, or nil without the Gamepad action bars.
function Face.ActionButton(action)
	local actionBars = bars()
	return actionBars and ACTION_SLOT[action] and button(actionBars, "topBar", ACTION_SLOT[action])
end

-- Click catchers: our own secure button over each crossbar slot that shows a routed cell, so a mouse click, hover
-- and gamepad focus reach the routed action. A child of the native slot button: it follows its visibility, scale
-- and press dent, and sits one frame level above it (a child's default level). Made and set out of combat; shown by the header's snippets
-- only while routed. Keyed "code/layer".
local catchers, catcherCount, shadowOf = {}, 0, {}
-- "code/layer" -> the Dominos button a routed cell fires (as of the last apply).
local dominosOf = {}

local function dominosSlot(frame)
	local slot = frame and tonumber(frame:GetAttribute("action"))
	return slot and slot > 0 and slot or nil
end

-- Blizzard's tooltip for an action button (ActionBarActionButtonMixin:SetTooltip), on the shadow slot (or the slot a
-- Dominos button shows now).
local function catcherTooltip(self)
	local slot = self.shadow or dominosSlot(self.dominos)
	if not slot then return end
	if GetCVar("UberTooltips") == "1" then GameTooltip_SetDefaultAnchor(GameTooltip, self) else GameTooltip:SetOwner(self, "ANCHOR_RIGHT") end
	self.UpdateTooltip = GameTooltip:SetAction(slot) and catcherTooltip or nil
end

local function catcherLeave(self)
	self.UpdateTooltip = nil
	if GameTooltip:IsOwned(self) then GameTooltip:Hide() end
end

local function catcherFor(actionBars, code, layer, slot)
	local key = code .. "/" .. layer
	local catcher = catchers[key]
	if InCombatLockdown() then return catcher end
	local target = button(actionBars, CELL_BAR[layer], slot)
	if not target then return catcher end
	-- The key's native slot moved (a rebind, or the assumed slot before the bindings could be read).
	if catcher then
		if catcher:GetParent() ~= target then
			catcher:SetParent(target)
			catcher:ClearAllPoints()
			catcher:SetAllPoints(target)
		end
		return catcher
	end

	catcher = CreateFrame("Button", "WowGamePadTweaksCatcher" .. code .. layer, target, "SecureActionButtonTemplate")
	catcher:SetAllPoints(target)
	catcher:RegisterForClicks("AnyUp", "LeftButtonDown", "RightButtonDown")
	catcher:SetScript("OnEnter", catcherTooltip)
	-- A post-hook on our own frame: one debug line per mouse click, to tell a catcher click from a pad press.
	catcher:HookScript("OnClick", function(self, mouseButton, down)
		if not ns.db.options.debug then return end
		ns.debug("face catcher %s/%s %s %s: %s", code, layer, mouseButton, down and "down" or "up", tostring(self:GetAttribute("type") == "action" and "action " .. tostring(self:GetAttribute("action")) or self:GetAttribute("macrotext")))
	end)
	catcher:SetScript("OnLeave", catcherLeave)
	catcher:Hide()
	catcherCount = catcherCount + 1
	SecureHandlerSetFrameRef(header, "catcher" .. catcherCount, catcher)
	header:SetAttribute("ps-catchers", catcherCount)
	catchers[key] = catcher
	return catcher
end

-- route = { how, value } as the router runs it, or nil to stand the catcher down.
-- A face action's reserved button acts on press (Jump, Back, Interact) or release (Inspect), and a "click" type only
-- sends the release, so the catcher clicks it down and up, as Actions' game commands do.
local function aimCatcher(catcher, route, actionBars)
	local how, value = route and route[1], route and route[2]
	local click = how == "click" and button(actionBars, "topBar", ACTION_SLOT[value])
	local name = click and click:GetName()
	-- A hold action's button, clicked once from a catcher: its toggle (RightButton).
	local text = name and Face.ClickBoth(name) or how == "text" and value or how == "hold" and "/click " .. value .. " RightButton" or nil
	-- A Dominos button: the catcher clicks it, as a mouse click on the button itself would.
	local dominos = how == "dominos" and value or nil
	catcher:SetAttribute("type", how == "action" and "action" or dominos and "click" or text and "macro" or nil)
	catcher:SetAttribute("clickbutton", dominos)
	catcher.dominos = dominos
	catcher:SetAttribute("typerelease", how == "action" and "actionrelease" or nil)
	catcher:SetAttribute("action", how == "action" and value or nil)
	catcher:SetAttribute("macrotext", text)
	for _, check in ipairs(Face.CHECK_CASTS) do catcher:SetAttribute(check, how == "action" or nil) end
	catcher:SetAttribute("ps-on", how and true or nil)
	catcher.shadow = how == "action" and value or nil
end

-- The layer ("top", "left", "right", "bottom") an override bar replaces per its CVar, false for None, nil when unknown.
local function overrideLayer(cvar)
	local enum, value = Enum[cvar], tonumber(GetCVar(cvar))
	if not (enum and value) then return nil end

	for name, v in pairs(enum) do
		if v == value then
			if name == "None" then return false end
			local where = name:match("(%u%l+)Bar$")
			return where and where:lower()
		end
	end
end

local function sameFace(face)
	for pos, action in pairs(Layout.NATIVE_FACE) do
		if face[pos] ~= action then return false end
	end
	return true
end

-- The key a crossbar modifier's button outputs now: its role key while our remap runs (Gamepad UI on), else the native
-- key of the button holding the role (the game's native config is applied while the Gamepad UI is off).
local function modKey(role)
	if ns.Active() then return Layout.RoleKey(role) end
	for phys, held in pairs(Layout.Roles()) do
		if held == role then return Layout.NATIVE_KEY[phys] end
	end
end
Face.ModKey = modKey

-- GetGamePadState().buttons indexes of the crossbar modifiers, { leftmod, rightmod }; Touch.lua picks layers by them too.
local function modifierIndexes()
	local out = {}
	for _, role in ipairs(MOD_ROLES) do
		local key = modKey(role)
		local index = key and C_GamePad.ButtonBindingToIndex(key)
		out[role] = index and index + 1
	end
	return out
end
Face.ModifierIndexes = modifierIndexes

-- How a routed cell runs: ("click", face action), ("hold", our hold button's name: clicked down on the press and up
-- on the release, like a face action), ("ring", ring id, a healer ring's too) or ("text", secure macro text); nil
-- when the entry no longer resolves, and for a Healer mode copy without the Rings module (its slot fires natively).
local function resolve(entry)
	local healer = entry.healer and ns.Rings and ns.Rings.HealerRing(entry)
	if healer then return "ring", healer end
	if entry.native then return end
	local bind = tostring(entry.id):match("^bind:(%a+)$")
	if bind then
		local command = ns.Actions and ns.Actions.BindCommand(bind)
		return command and "bind", command
	end
	local action = tostring(entry.id):match("^face:(%a+)$")
	if action then return ACTION_SLOT[action] and "click", action end
	local hold = tostring(entry.id):match("^hold:(%a+)$")
	if hold then
		local name = ns.Actions and ns.Actions.HoldButton(hold)
		return name and "hold", name
	end
	local ring = tonumber(tostring(entry.id):match("^ring:(%d+)$"))
	if ring then
		if ns.Rings and ns.Rings.Get(ring) then return "ring", ring end
		return
	end
	-- A Dominos button (DominosBind.lua): the router fires its action, read at the press.
	local dominos = tostring(entry.id):match("^dominos:(.+)$")
	if dominos then
		local frame = _G[dominos]
		if type(frame) == "table" and frame.IsProtected and frame:IsProtected() then return "dominos", frame end
		return
	end
	local text = entryText(entry)
	if text then return "text", text end
end

-- Writes one router's targets (unresolved collects the override kinds it could not resolve); returns the key's slot
-- in a bar, nil for a paddle: it has none, so it has no native target, no targeting layer and no override bar.
local function aim(router, actionBars, code, action, routes, mods, unresolved)
	local slot = not NO_SLOT[code] and nativeSlot(CODE_KEY[code]) or nil
	for layer, barKey in pairs(BARS) do
		local target = slot and button(actionBars, barKey, slot)
		router:SetAttribute("ps-" .. layer, target and target:GetName() or nil)
		if TARGET_LAYERS[layer] and target then SecureHandlerSetFrameRef(router, "bar-" .. layer, target) end
		-- The snippet reads the slot a native target fires, to run a macro there without /click.
		if target then SecureHandlerSetFrameRef(router, "slot-" .. layer, target) end
	end
	-- Top: a face button's chosen face action, a D-pad button's own top-bar slot.
	local top = slot and button(actionBars, "topBar", action and ACTION_SLOT[action] or slot)
	router:SetAttribute("ps-top", top and top:GetName() or nil)
	-- A face button's top target is a reserved button: its scripts act, not a slot.
	if top and not action then SecureHandlerSetFrameRef(router, "slot-top", top) end
	for cellLayer, route in pairs(routes) do
		if route[1] == "click" then
			local target = button(actionBars, "topBar", ACTION_SLOT[route[2]])
			router:SetAttribute("ps-" .. CELL_LAYER[cellLayer], target and target:GetName())
		elseif route[1] == "hold" then
			router:SetAttribute("ps-" .. CELL_LAYER[cellLayer], route[2])
		end
	end
	for role, index in pairs(mods) do router:SetAttribute("ps-i" .. role, index) end
	-- The Gamepad UI's own targeting bars hold those layers.
	router:SetAttribute("ps-ifriendly", nil)
	router:SetAttribute("ps-ihostile", nil)

	for _, override in ipairs(slot and OVERRIDES or {}) do
		local kind, layer = override.kind, overrideLayer(override.cvar)
		local target = layer and button(actionBars, override.bar, slot)
		if layer and not (target and target:IsProtected()) then layer = nil end
		if layer == nil then unresolved[kind] = true end
		router:SetAttribute("ps-" .. kind .. "layer", layer or nil)
		if layer then SecureHandlerSetFrameRef(router, kind, target) end
	end
	return slot
end

local driver, summary, retries, refresh = nil, "not applied yet", 0, nil
-- fight: combat started, so applies use the combat cells; fought: the last apply used at least one.
local fight, fought = false, false

-- Bind cells (Auto-run on one bar of a button): { key, layers = { [layer] = command }, targets = { targeting bar
-- buttons } } per button, written by each apply. Out of combat, with the pad free and the router up, the listener
-- binds each such key to its command while that cell's bar is the one up (a priority override, over the router's),
-- and drops it otherwise, so the press goes to the router as usual. It follows every pad button press and release:
-- holding a crossbar modifier changes the bar before the key itself is pressed. Combat drops them (FCT_COMBAT_START).
local bindCells = {}
local bindListener = CreateFrame("Frame", nil, UIParent)
bindListener:EnableGamePadButton(true)
bindListener:SetPropagateKeyboardInput(true)
local bound = {}

-- Pad buttons held now, by key name, from the listener's own events (the mapped state can lag the event).
local heldKeys = {}

local function currentLayer(cell, mods)
	local ok, state = pcall(C_GamePad.GetDeviceMappedState)
	local buttons = ok and state and state.buttons
	local function down(role)
		local key = Layout.RoleKey(role)
		local index = mods[role]
		return key and heldKeys[key] or buttons and index and buttons[index] or false
	end
	local lm, rm = down("leftmod"), down("rightmod")
	if lm and rm then return "bottom" end
	if lm then return "left" end
	if rm then return "right" end
	for _, target in ipairs(cell.targets) do
		if target:IsVisible() then return "target" end
	end
	return "top"
end

-- Keys of the static (Gamepad UI off) bindings now bound: kept when combat starts.
local staticKeys = {}

local function updateBindCells()
	if InCombatLockdown() then return end
	local live = next(bindCells) and header:GetAttribute("state-face") == "routed" and header:GetAttribute("ps-enabled") and ns.padFree()
	local want, mods = {}, live and modifierIndexes()
	wipe(staticKeys)
	for _, cell in ipairs(live and bindCells or {}) do
		if cell.static then
			-- Gamepad UI off: each layer has its own key (Face.OFF_PREFIX), bound whatever is held, so it stays bound
			-- through combat.
			for key, command in pairs(cell.static) do
				want[key] = command
				staticKeys[key] = true
			end
		else
			local command = cell.layers[currentLayer(cell, mods)]
			if command then want[cell.key] = command end
		end
	end
	for key, command in pairs(bound) do
		if want[key] ~= command then
			SetOverrideBinding(bindListener, true, key, nil)
			bound[key] = nil
		end
	end
	for key, command in pairs(want) do
		if bound[key] ~= command then
			SetOverrideBinding(bindListener, true, key, command)
			bound[key] = command
		end
	end
	bindListener:SetShown(next(bindCells) ~= nil)
end

-- /fct autorun: what the bind cells want and hold now.
function ns.commands.autorun()
	local mods = modifierIndexes()
	ns.log(("autorun: %d cells, state %s, enabled %s, padFree %s, combat %s, shown %s, mods %s/%s"):format(#bindCells, tostring(header:GetAttribute("state-face")), tostring(header:GetAttribute("ps-enabled")), tostring(ns.padFree()), tostring(InCombatLockdown()), tostring(bindListener:IsShown()), tostring(mods.leftmod), tostring(mods.rightmod)))
	for _, cell in ipairs(bindCells) do
		local layers = {}
		for layer, command in pairs(cell.layers) do layers[#layers + 1] = layer .. "=" .. command end
		ns.log(("  %s: %s, now %s, bound %s, effective %s"):format(cell.key, table.concat(layers, " "), currentLayer(cell, mods), tostring(bound[cell.key]), tostring(GetBindingAction(cell.key, true))))
	end
end

bindListener:SetScript("OnGamePadButtonDown", function(_, key)
	heldKeys[key] = true
	updateBindCells()
end)
bindListener:SetScript("OnGamePadButtonUp", function(_, key)
	heldKeys[key] = nil
	updateBindCells()
end)
bindListener:Hide()

-- Back and Inspect used to be PS: game macros (Actions.LEGACY_FACE). Once per character, with the Gamepad UI on and
-- out of combat: routed cells with the old id become the face action, and crossbar slots holding the old macro become
-- routed cells (on every page, as routed cells are) and are cleared, so the registry deletes the macro.
-- The 96 slots are scanned once; a write that failed (Clear, ReleaseShadow) is kept in legacyLeft for the session and
-- only those are tried again on the next applies, so the scan and its chat lines don't repeat.
local legacyLeft

local function retryLegacy(Actions)
	for what, cell in pairs(legacyLeft) do
		local ok = type(cell) == "table" and Actions.ReleaseShadow(cell[1], cell[2]) or type(cell) ~= "table" and Actions.Clear(what)
		if ok then legacyLeft[what] = nil end
	end
	return next(legacyLeft) == nil
end

local function migrateLegacyFace(char)
	local Actions, list = ns.Actions, cells(true)
	local legacy = Actions.LEGACY_FACE
	if not (legacy and list) then return false end
	if legacyLeft and next(legacyLeft) then return retryLegacy(Actions) end

	legacyLeft = {}
	local function faceEntry(oldID)
		local entry = Actions.Find(legacy[oldID])
		return entry and { id = entry.id, name = entry.name, icon = entry.icon, kind = "face" }
	end
	local changed = false
	for code, row in pairs(list) do
		for layer, entry in pairs(row) do
			if legacy[entry.id] then
				row[layer], changed = faceEntry(entry.id) or entry, true
				if not Actions.ReleaseShadow(code, layer) then legacyLeft[code .. "/" .. layer] = { code, layer } end
			end
		end
	end
	local util = GamepadActionBarBindingUtil
	local storage = util and util.GetGamepadStorageSlotIndexFromPageAndPageUnitSlotID
	for page = 1, storage and Actions.STANDARD_PAGES or 0 do
		for _, code in ipairs(CODES) do
			for layer, barIndex in pairs(not NO_SLOT[code] and BAR_INDEX or {}) do
				local ok, slot = pcall(storage, page, (barIndex - 1) * Actions.PER_BAR + nativeSlot(CODE_KEY[code]))
				local oldID = ok and slot and Actions.CurrentId(slot)
				-- An unregistered PS: macro from an older build is taken on only when its body is the addon's own.
				if ok and slot and not legacy[oldID] then
					local adopted, foreign = Actions.AdoptLegacy(slot)
					oldID = adopted
					if foreign then ns.log(("your macro %s on page %d (%s, %s bar) isn't one GamePad Tweaks wrote, so it was left as is. To route %s there, pick it again in the Bindings window (/fct)."):format(foreign, page, CODE_KEY[code], CELL_LAYER[layer], foreign:sub(4))) end
				end
				if oldID and legacy[oldID] then
					list[code] = list[code] or {}
					list[code][layer], changed = list[code][layer] or faceEntry(oldID), true
					if not Actions.Clear(slot) then legacyLeft[slot] = true end
					ns.debug("face: %s on page %d moved from a macro slot to a routed cell %s/%s", oldID, page, code, layer)
				end
			end
		end
	end
	-- Panel and glyphs redraw; the refresh it asks for is covered by the apply running now.
	if changed then ns.Fire("FCT_LAYOUT_CHANGED", "layout") end
	return next(legacyLeft) == nil
end

-- Once per character: cells routed before SetCellEntry emptied the slot underneath may still have a FCT: macro there.
local function clearUnderRouted()
	local list = cells()
	if not (list and GamepadActionBarBindingUtil) then return false end

	local done = true
	for code, row in pairs(list) do
		for layer, entry in pairs(row) do
			-- A Healer mode copy keeps its slot: Off gives the cell back to it.
			if not entry.native and not clearUnder(code, layer) then done = false end
		end
	end
	return done
end

-- With the Gamepad UI off a router has no crossbar: no native targets, targeting or override bars, only its routed
-- cells (a hold action's button by name) and the modifier indexes.
local function aimOff(router, routes, mods)
	for layer in pairs(BARS) do
		router:SetAttribute("ps-" .. layer, nil)
		router:SetAttribute("frameref-bar-" .. layer, nil)
		router:SetAttribute("frameref-slot-" .. layer, nil)
	end
	router:SetAttribute("ps-top", nil)
	router:SetAttribute("frameref-slot-top", nil)
	for cellLayer, layer in pairs(CELL_LAYER) do
		local route = routes[cellLayer]
		router:SetAttribute("ps-" .. layer, route and route[1] == "hold" and route[2] or nil)
	end
	for role, index in pairs(mods) do router:SetAttribute("ps-i" .. role, index) end
	for _, role in ipairs(TARGET_ROLES) do
		local key = modKey(role)
		local index = key and C_GamePad.ButtonBindingToIndex(key)
		router:SetAttribute("ps-i" .. role, index and index + 1)
	end
	for _, override in ipairs(OVERRIDES) do router:SetAttribute("ps-" .. override.kind .. "layer", nil) end
end

-- The game key each layer of a cell takes while the Gamepad UI is off and the crossbar modifiers act as Shift and Ctrl
-- (DominosBind.lua): the modifier buttons make it a different key per layer, so a layer without a cell keeps the
-- key's own binding.
local OFF_PREFIX = { T = "", L = "SHIFT-", R = "CTRL-", B = "CTRL-SHIFT-" }
-- Off, the face actions are game bindings (their crossbar buttons are gone): bound to the key like Auto-run, so
-- Jump holds and Interact loots as on a keyboard. Back is the Escape key's command (stops a cast, clears the target,
-- closes a window). Inspect has no game binding: it needs the Gamepad UI.
local OFF_FACE_BIND = { jump = "JUMP", interact = "INTERACTTARGET", back = "TOGGLEGAMEMENU" }
Face.OFF_PREFIX = OFF_PREFIX
local MAX_KEYS = 4

-- ignorePanel: combat is starting and the settings screen closes in the same frame.
local function applyNow(ignorePanel)
	setup()
	linkRings()
	syncDebug()

	local face, actionBars = Layout.Face(), bars()
	local known = cells()
	local list = known or {}
	-- Gamepad UI off: only the routed cells run (no crossbar, no face moves), on keys per layer while the modifiers act
	-- as Shift and Ctrl, else on the button's own key with the router reading the held modifiers.
	local off = not ns.Active()
	local prefixed = off and ns.DominosBind and ns.DominosBind.ModsOn()
	local enabled
	if off then enabled = (ignorePanel or not ns.panelOpen) and true
	else enabled = (ignorePanel or not ns.panelOpen) and (not sameFace(face) or next(list)) and actionBars and button(actionBars, "topBar", 5) end
	local mods, unresolved, parts, short = modifierIndexes(), {}, {}, {}
	local targetKeys = { friendly = {}, hostile = {} }
	fought = false
	wipe(bindCells)
	-- Shadow slots are written only with the Gamepad UI on (bars 6-8 are the player's otherwise), out of combat and
	-- not at combat start, and only with this pad's cells known: an unplugged or sleeping pad, or one without cells
	-- yet, keeps every slot and FCT: macro as they are.
	local Actions = ns.Actions
	local writable = known and Actions and ns.Active() and not ignorePanel and not InCombatLockdown()
	if writable then
		ns.MigrateChar("legacyFaceDone", migrateLegacyFace)
		ns.MigrateChar("routedUnderDone", clearUnderRouted)
	end
	for i, code in ipairs(CODES) do
		local router, key, pos, row = routers[i], off and CODE_KEY[code] or keyOf(code), CODE_POS[code], list[code] or {}
		local action, label, routes = pos and face[pos], pos or code, {}
		-- A paddle with a role keeps its cells, unrouted and without shadow slots, until it is freed again.
		local carried = not PADDLES[code] or Face.PaddleFree(code)
		for _, cellLayer in ipairs(off and ALL_LAYERS or CELL_LAYERS) do
			-- A targeting layer (off only) falls back to its standard action.
			local combat = fight and carried and row["C" .. cellLayer] or nil
			if combat then fought = true end
			local entry = carried and (combat or row[cellLayer] or TARGET_DEFAULTS[cellLayer] and Face.CellEntry(code, cellLayer)) or nil
			local how, value
			if entry then how, value = resolve(entry) end
			-- A slot kind fires its shadow slot; placed now unless combat starts (else it stays macro text).
			local slotKind = entry and Actions and Actions.SLOT_KINDS[Actions.KindOf(entry)]
			if how == "text" and slotKind then
				local slot = Actions.ShadowSlot(code, cellLayer, entry.id)
				if not slot and writable then slot = Actions.Shadow(code, cellLayer, entry) end
				if slot then how, value = "action", slot end
			end
			-- A cell that no longer holds a slot kind gives its shadow slot back.
			if writable and not slotKind then Actions.ReleaseShadow(code, cellLayer) end
			local where = label .. (cellLayer == "T" and "" or "/" .. cellLayer)
			-- Off: a face action becomes its game binding (none for Inspect), and a Dominos button fires from its own.
			if off and how == "click" and OFF_FACE_BIND[value] then
				how, value = "bind", OFF_FACE_BIND[value]
			end
			-- A targeting layer's key is bound only while its button is held: a game binding can't follow that.
			if off and how == "bind" and TARGET_DEFAULTS[cellLayer] then
				parts[#parts + 1] = string.format("%s %s can't go on a targeting bar", where, tostring(entry.id))
				how, entry = nil, nil
			elseif off and (how == "click" or how == "dominos") then
				if how == "click" then parts[#parts + 1] = string.format("%s %s needs the Gamepad UI", where, tostring(entry.id)) end
				how = nil
				entry = nil
			end
			if how then routes[cellLayer] = { how, value, entry.name } end
			if entry and not how then parts[#parts + 1] = string.format("%s entry %s unavailable", where, tostring(entry.id)) end
		end
		-- Off: a face button's base layer without a cell runs its face action from the layout (Jump on A...).
		if off and pos and not row.T and not routes.T and OFF_FACE_BIND[action] then routes.T = { "bind", OFF_FACE_BIND[action], action } end
		local moved = enabled and (next(routes) or (not off and pos and action ~= Layout.NATIVE_FACE[pos]))
		local slot
		if moved and off then aimOff(router, routes, mods)
		elseif moved then slot = aim(router, actionBars, code, action, routes, mods, unresolved) end
		-- The keys this router takes: its button's key, or off with the modifiers on, one per routed layer (a bind
		-- layer's key goes to the listener alone).
		local keys, base = {}, false
		for _, cellLayer in ipairs(CELL_LAYERS) do
			if routes[cellLayer] and routes[cellLayer][1] ~= "bind" then base = true end
		end
		if moved and prefixed then
			for _, cellLayer in ipairs(CELL_LAYERS) do
				local route = routes[cellLayer]
				if route and route[1] ~= "bind" then keys[#keys + 1] = OFF_PREFIX[cellLayer] .. key end
			end
		elseif moved and (base or not off) then
			-- Not for targeting cells alone: the targeting button binds the key while it is held.
			keys[1] = key
		end
		local bindings
		for cellLayer, layer in pairs(CELL_LAYER) do
			local route = routes[cellLayer]
			local how = moved and route and route[1]
			-- A bind cell's press does nothing through the router (empty macro text): the listener binds the key itself.
			router:SetAttribute("ps-entry-" .. layer, how == "text" and route[2] or how == "bind" and "" or nil)
			if how == "bind" then
				bindings = bindings or { key = key, layers = {}, targets = {} }
				bindings.layers[layer] = route[2]
				-- Off: a fixed binding per layer key (only the base layer's without the modifiers).
				if off then
					bindings.static = bindings.static or {}
					if prefixed or cellLayer == "T" then bindings.static[OFF_PREFIX[cellLayer] .. key] = route[2] end
				end
			end
			router:SetAttribute("ps-action-" .. layer, how == "action" and route[2] or nil)
			router:SetAttribute("ps-ring-" .. layer, how == "ring" and route[2] or nil)
			if how == "dominos" then SecureHandlerSetFrameRef(router, "dominos-" .. layer, route[2]) else router:SetAttribute("frameref-dominos-" .. layer, nil) end
			shadowOf[code .. "/" .. cellLayer] = route and route[1] == "action" and route[2] or nil
			dominosOf[code .. "/" .. cellLayer] = how == "dominos" and route[2] or nil
			-- A moved face action on the base layer is a routed cell too.
			local shown = not off and (how and route or slot and cellLayer == "T" and pos and action ~= Layout.NATIVE_FACE[pos] and { "click", action }) or nil
			local catcher = shown and slot and catcherFor(actionBars, code, cellLayer, slot) or catchers[code .. "/" .. cellLayer]
			if catcher then aimCatcher(catcher, shown or nil, actionBars) end
		end
		-- Off: this key goes to its router while a targeting button is held, for the layers with a cell.
		for _, cellLayer in ipairs(TARGET_LAYERS_OFF) do
			if moved and routes[cellLayer] then
				local list = targetKeys[CELL_LAYER[cellLayer]]
				list[#list + 1] = { key, router:GetName() }
			end
		end
		header:SetAttribute("ps-key" .. i, keys[1])
		for n = 2, MAX_KEYS do header:SetAttribute("ps-key" .. i .. "-" .. n, keys[n]) end
		-- The targeting bars that take the top layer's place while shown, as the router reads them.
		for kind in pairs(bindings and bindings.layers.top and TARGET_LAYERS or {}) do
			local target = slot and button(actionBars, BARS[kind], slot)
			if target then bindings.targets[#bindings.targets + 1] = target end
		end
		bindCells[#bindCells + 1] = bindings
		-- An open ring binds A and B but the key that opened it.
		router:SetAttribute("ps-key", moved and key or nil)
		if moved then
			local cellParts = {}
			for _, cellLayer in ipairs(CELL_LAYERS) do
				local route = routes[cellLayer]
				local what = route and route[3] or cellLayer == "T" and pos and action ~= Layout.NATIVE_FACE[pos] and action
				if what then cellParts[#cellParts + 1] = (cellLayer == "T" and key or key .. "/" .. cellLayer) .. "=" .. what end
			end
			for _, part in ipairs(cellParts) do short[#short + 1] = part end
			parts[#parts + 1] = string.format("%s(%s%s) %s", label, key, slot and ", slot " .. slot or "", table.concat(cellParts, " "))
		end
	end

	-- The targeting buttons (Gamepad UI off): their own key, and the keys they swap while held. Bound even without cells,
	-- for the tap.
	for n, role in ipairs(TARGET_ROLES) do
		local button, list = targeters[n], targetKeys[role]
		header:SetAttribute("ps-tgtkey" .. n, off and enabled and modKey(role) or nil)
		local old = button:GetAttribute("ps-tn") or 0
		for k = 1, math.max(old, #list) do
			button:SetAttribute("ps-tkey" .. k, list[k] and list[k][1])
			button:SetAttribute("ps-trouter" .. k, list[k] and list[k][2])
		end
		button:SetAttribute("ps-tn", #list)
	end

	-- An override bar whose layer can't be resolved sends the routed keys back to native while it can be active.
	local native = ""
	for _, override in ipairs(OVERRIDES) do
		if unresolved[override.kind] then native = native .. override.condition end
	end
	local states = GUARD .. (native ~= "" and native .. " native; " or "") .. "routed"
	header:SetAttribute("ps-enabled", not not enabled)
	if states ~= driver then RegisterStateDriver(header, "face", states) end
	driver = states

	header:Execute(APPLY_SNIPPET)
	updateBindCells()
	summary = (enabled and "routed " or "off ") .. (#short > 0 and table.concat(short, " ") or "nothing moved")
	-- Shown in /fct status: the keys go back to native while that bar can be up.
	for _, override in ipairs(OVERRIDES) do
		if enabled and unresolved[override.kind] then summary = summary .. ("; %s bar unresolved: moved actions pause while %s"):format(override.kind, override.condition) end
	end
	Face.paused = enabled and (unresolved.pet and "pet" or unresolved.stance and "stance") or nil
	-- The bars can appear a few frames after the Gamepad UI turns on.
	if not actionBars and ns.Active() and retries < BAR_RETRIES and C_Timer.After then
		retries = retries + 1
		C_Timer.After(0, refresh)
	end
	if not actionBars then ns.debug("face: Gamepad action bars not found (gamepad UI off?)") end
	ns.debug("face %s: %s; states %s", enabled and "routed" or "off", #parts > 0 and table.concat(parts, " ") or "nothing moved", states)
end

-- A Lua error must not leave busy set (it would freeze the router until /reload). Each one goes to the debug log; the
-- first after a working apply also gets one chat line, and the next apply runs normally.
local failed
local function apply(ignorePanel)
	if busy or (ns.Actions and ns.Actions.Busy()) then return end
	busy = true
	local ok, err = pcall(applyNow, ignorePanel)
	busy = false
	if ok then
		failed = nil
		return
	end

	local message = tostring(err):match("^[^\n]*"):gsub("^.-([%w_]+%.lua:%d+:)", "%1")
	ns.debug("face apply failed: %s", tostring(err))
	ns.RecordError("face apply: " .. tostring(err))
	if not failed then ns.log("button routing skipped an update after an error (/reload to retry): " .. message) end
	failed = true
end

-- A short state for /fct selftest, e.g. "routed PAD1=interact PAD3=jump PADDUP/L=jump, state routed".
function Face.State()
	local shown = 0
	for _, catcher in pairs(catchers) do
		if catcher:GetAttribute("ps-on") then shown = shown + 1 end
	end
	local shadow = ns.Actions and ns.Actions.ShadowState and ns.Actions.ShadowState() or "none"
	return string.format("%s, state %s, shadow %s, catchers %d", summary, tostring(header:GetAttribute("state-face")), shadow, shown)
end

-- The shadow action slot a routed cell fires, or the slot its Dominos button shows now, or nil (as of the last apply).
function Face.Slot(code, layer)
	local key = code .. "/" .. tostring(layer)
	return shadowOf[key] or dominosSlot(dominosOf[key])
end

-- The routed cells of this character and pad whose entry fires from a shadow slot: { code, layer, id } each (a paddle
-- with a role and Healer mode cells fire none). Actions.lua gives them back their slots after lost settings.
function Face.ShadowNeeds()
	local list, out = cells(), {}
	for _, code in ipairs(CODES) do
		local row = list and list[code]
		local carried = not PADDLES[code] or Face.PaddleFree(code)
		for _, layer in ipairs(CELL_LAYERS) do
			local entry = carried and row and row[layer]
			if entry and not entry.healer and not entry.native and ns.Actions.SLOT_KINDS[ns.Actions.KindOf(entry)] then out[#out + 1] = { code = code, layer = layer, id = entry.id } end
		end
	end
	return out
end

-- Every entry of this character a shadow slot could hold, in every profile, whatever this machine's pad, roles or
-- Healer mode: { code, layer, id, pad } each (pad: the profile id). A synced bars 6-8 slot is freed only when none of them wants its action (another
-- machine may play on that pad).
function Face.AllShadowNeeds()
	local char, out = Face.CharDB(), {}
	for pad, list in pairs(char and type(char.cells) == "table" and char.cells or {}) do
		for code, row in pairs(type(list) == "table" and list or {}) do
			for layer, entry in pairs(type(row) == "table" and row or {}) do
				if type(entry) == "table" and type(entry.id) == "string" and ns.Actions.SLOT_KINDS[ns.Actions.KindOf(entry)] then out[#out + 1] = { code = code, layer = layer, id = entry.id, pad = pad } end
			end
		end
	end
	return out
end

-- True while this key's router is held down and its press went to this layer (T/L/R/B); a stance or pet bar that
-- took the press, a state change and a stand-down all read false. Readable in combat. Glyphs presses its mirror by it.
function Face.Pressed(code, layer)
	for i, c in ipairs(CODES) do
		if c == code then return CELL_LAYER[layer] ~= nil and routers[i]:GetAttribute("ps-curlayer") == CELL_LAYER[layer] end
	end
	return false
end

-- The click catcher over a routed cell's crossbar slot, or nil while it has none.
function Face.Catcher(code, layer)
	local catcher = catchers[code .. "/" .. tostring(layer)]
	return catcher and catcher:GetAttribute("ps-on") and catcher or nil
end

-- Applies now when the pad is free, so the queue isn't used for nothing.
function refresh()
	if not InCombatLockdown() and ns.padFree() then return apply() end
	ns.whenPadFree("face router", apply)
end
Face.Refresh = function() refresh() end

-- The settings screen owns the pad while open.
ns.On("FCT_PANEL_OPEN", function() refresh() end)

-- /fct debug on|off adds or drops the per-press route line.
local debugCommand = ns.commands.debug
function ns.commands.debug(args)
	debugCommand(args)
	refresh()
end

-- Registered before the refresh handlers below, so they read the new cells.
local function dropCells() cellCache = nil end
ns.On("PLAYER_ENTERING_WORLD", dropCells)
ns.On("FCT_LAYOUT_CHANGED", dropCells)
ns.On("FCT_ACTIVE_CHANGED", dropCells)
ns.On("PLAYER_ENTERING_WORLD", refresh)
ns.On("FCT_ACTIVE_CHANGED", function()
	retries = 0
	refresh()
end)
-- Fires synchronously before the lockdown starts: the last chance to apply for the fight.
ns.On("FCT_COMBAT_START", function()
	fight = true
	if ns.padFree() then apply(true) end
	-- Bindings can't change in combat: a bind cell's key goes back to the router (which does nothing on that bar).
	-- A static one (Gamepad UI off: Jump on A, Auto-run on a layer key) holds whatever is pressed, so it stays.
	for key in pairs(bound) do
		if not staticKeys[key] then
			SetOverrideBinding(bindListener, true, key, nil)
			bound[key] = nil
		end
	end
end)
ns.On("PLAYER_REGEN_ENABLED", function()
	fight = false
	-- The combat cells give way to the bars again.
	if fought then refresh() end
	updateBindCells()
end)
-- Closing a Blizzard window clears its SetOverrideBinding(UIParent, false, key, "") masks, which can leave ours
-- masked too; binding again restores them (out of combat; in combat it waits for the end).
ns.On("FCT_PAD_FREE", function(free)
	if free then refresh() else updateBindCells() end
end)
-- Actions.lua clears its spellbook cache first, then sends this.
ns.On("FCT_CATALOG_CHANGED", function(event)
	local list = ns.Actions.TEXT_EVENTS[event] and cells()
	if list and next(list) then refresh() end
end)
ns.On("GAMEPAD_STANCE_BAR_OVERRIDE_CHANGED", refresh)
ns.On("GAMEPAD_POSSESS_BAR_OVERRIDE_CHANGED", refresh)
-- "remap" only reports which config is applied; the router reads native key names either way.
ns.On("FCT_LAYOUT_CHANGED", function(reason) if reason ~= "remap" then refresh() end end)
