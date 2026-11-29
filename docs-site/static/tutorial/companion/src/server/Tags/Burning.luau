--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local KRF = require(ReplicatedStorage.Packages.KRF)
local Techniques = require(ReplicatedStorage.Shared.Techniques)
local definition: KRF.TagDefinition = {
	id = "Burning",
	visibility = "ClientVisible",
	duplicateBehavior = "Refresh",
	defaultDuration = Techniques.BURN_DURATION,
	tickInterval = 1,
	onTick = function(actor: KRF.Actor, _deltaTime: number): ()
		local model = actor.model
		local humanoid = if model ~= nil then model:FindFirstChildOfClass("Humanoid") else nil
		if humanoid ~= nil and humanoid.Health > 0 then
			humanoid:TakeDamage(Techniques.BURN_DAMAGE)
		end
	end,
}
return definition
