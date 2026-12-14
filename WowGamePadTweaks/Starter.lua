-- Wow GamePad Tweaks starter profiles: /fct starter makes a profile named after the character's class with a ready
-- set of bindings (its spells and the common game actions) and switches the character to it. The new profile keeps
-- the current profile's button roles, so the bars stay on the same buttons. Spells the character hasn't learned are
-- skipped: running it again later replaces the starter profile's bindings and fills them in. Rogue only so far.
-- Layers: T no modifier held, L the left bar's button held, R the right bar's, B both; CT, CL, CR, CB the same in
-- combat (an empty one keeps the bar's action there).
local _, ns = ...

local Starter = {}
ns.Starter = Starter

-- [class file name] = { name, cells = { [code] = { [layer] = spell name or catalog id } } }.
local LAYOUTS = {
	ROGUE = { name = "Rogue", cells = {
		FB = { R = "Eviscerate", L = "Stealth", B = "Blood Fury" },
		FR = { R = "Kick", L = "Vanish", B = "game:healpotion", CT = "Eviscerate" },
		FL = { R = "Slice and Dice", L = "Sprint", B = "game:character", CT = "Kick" },
		FT = { T = "Sinister Strike", R = "Backstab", L = "Evasion", B = "game:spellbook" },
		DU = { T = "bind:autorun", R = "Gouge", L = "Cheap Shot", B = "Distract" },
		DD = { T = "game:bags", R = "Throw", L = "Sap", B = "Blind" },
		DL = { T = "game:questlog", R = "Kidney Shot", L = "Pick Pocket", B = "Feint" },
		DR = { T = "game:eatdrink", R = "Rupture", L = "Ambush", B = "Garrote", CT = "game:healpotion" },
		L3 = { B = "hold:lookbehind" },
	} },
}

-- The catalog entry for a catalog id ("game:bags") or a spellbook name ("Kick"; its highest rank), or nil.
local function resolve(what)
	local Actions = ns.Actions
	if what:find(":") then return Actions.Find(what) end
	for _, category in ipairs(Actions.Catalog()) do
		for _, entry in ipairs(category.entries) do
			if entry.category == "Spells" and entry.name == what then return entry end
		end
	end
end

local function build(layout)
	local Profile, Face = ns.Profile, ns.Face
	local char = Face.CharDB()
	if not (char and Profile.Ensure()) then return ns.log(Profile.L.PROFILE_NO_CHAR) end

	local id
	for _, profile in ipairs(Profile.List()) do
		if profile.name == layout.name then id = profile.id end
	end
	if not id then
		local err
		id, err = Profile.Copy(Profile.CurrentId(), layout.name)
		if not id then return ns.log("Couldn't make the profile: " .. tostring(err)) end
	end

	local list, placed, missing = {}, 0, {}
	for code, layers in pairs(layout.cells) do
		for layer, what in pairs(layers) do
			local entry = resolve(what)
			if entry then
				list[code] = list[code] or {}
				list[code][layer] = { id = entry.id, name = entry.name, icon = entry.icon, kind = ns.Actions.KindOf(entry) }
				placed = placed + 1
			else
				missing[#missing + 1] = what
			end
		end
	end
	char.cells = type(char.cells) == "table" and char.cells or {}
	char.cells[id] = list
	char.profile = id
	ns.Fire("FCT_PROFILES_CHANGED")
	ns.Fire("FCT_LAYOUT_CHANGED", "device")

	ns.log(string.format("This character now plays on the profile %s: %d bindings placed.", layout.name, placed))
	if #missing > 0 then
		table.sort(missing)
		ns.log("Not learned yet (run /fct starter again once you have them): " .. table.concat(missing, ", ") .. ".")
	end
end

function ns.commands.starter()
	local class = select(2, UnitClass("player"))
	local layout = LAYOUTS[class]
	if not layout then return ns.log("No starter profile for this class yet (rogue only so far).") end
	ns.whenPadFree("starter", function() build(layout) end)
end
