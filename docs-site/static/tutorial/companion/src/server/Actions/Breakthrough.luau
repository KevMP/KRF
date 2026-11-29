--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local KRF = require(ReplicatedStorage.Packages.KRF)
local Realms = require(ReplicatedStorage.Shared.Realms)
local Cultivation = require(script.Parent.Parent.Controllers.Cultivation)

local function Breakthrough(): KRF.ActionDefinition
	local elapsed = 0
	return {
		id = "Breakthrough",
		visibility = "ClientVisible",
		autoGrant = true,
		resourceRequirements = { Qi = { minPercent = 1 } },
		costs = { Qi = { percent = 1 } },
		locks = { "Stance" },
		onCanStart = function(context: KRF.ActionStartContext): (boolean, string?)
			local cultivation = context.actor:GetController("Cultivation") :: Cultivation.Cultivation
			return not cultivation.IsAtPeak(), "PeakRealm"
		end,
		onStopRequested = function(context: KRF.ActionExecutionContext): ()
			context:Interrupt("Released")
		end,
		onUpdate = function(context: KRF.ActionExecutionContext, deltaTime: number): ()
			elapsed += deltaTime
			if elapsed >= Realms.BREAKTHROUGH_SECONDS then
				local cultivation = context.actor:GetController("Cultivation") :: Cultivation.Cultivation
				cultivation.Advance()
				context:End()
			end
		end,
	}
end

return Breakthrough
