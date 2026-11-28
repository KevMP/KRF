--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local KRF = require(ReplicatedStorage.Packages.KRF)

local Loadout = {}
local equipped = { "Meditate", "FlamePalm", "FrostWave", "Breakthrough" }

function Loadout.Profile(): KRF.ControlProfile
	local profile: KRF.ControlProfile = { routes = {} }
	for index, actionId in equipped do
		profile.routes[#profile.routes + 1] = {
			when = { kind = "Input", inputId = `AbilitySlot{index}`, gesture = "Pressed" },
			target = { kind = "Fixed", actionId = actionId },
		}
	end
	return profile
end

return Loadout
