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
		local resources = actor:GetController("ResourceController") :: KRF.ResourceController
		resources:Drain("Health", Techniques.BURN_DAMAGE)
	end,
}
return definition
