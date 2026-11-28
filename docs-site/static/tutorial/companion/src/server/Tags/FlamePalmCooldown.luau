--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local KRF = require(ReplicatedStorage.Packages.KRF)
local Techniques = require(ReplicatedStorage.Shared.Techniques)
local definition: KRF.TagDefinition = {
	id = "FlamePalmCooldown",
	visibility = "ClientVisible",
	duplicateBehavior = "Ignore",
	defaultDuration = Techniques.FlamePalm.cooldown,
}
return definition
