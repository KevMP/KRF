--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local KRF = require(ReplicatedStorage.Packages.KRF)

local function Meditate(): KRF.ActionDefinition
	return {
		id = "Meditate",
		visibility = "ClientVisible",
		autoGrant = true,
		blockedTags = { "Meditating" },
		activeTags = { "Meditating" },
		locks = { "Stance" },
		interruptibleBy = { "FlamePalm", "FrostWave", "Breakthrough" },
		onStopRequested = function(context: KRF.ActionExecutionContext): ()
			context:End()
		end,
	}
end

return Meditate
