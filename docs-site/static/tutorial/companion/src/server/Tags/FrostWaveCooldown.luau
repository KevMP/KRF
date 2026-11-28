--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local KRF = require(ReplicatedStorage.Packages.KRF)
local Techniques = require(ReplicatedStorage.Shared.Techniques)
local definition: KRF.TagDefinition = {
	id = "FrostWaveCooldown",
	visibility = "ClientVisible",
	duplicateBehavior = "Ignore",
	defaultDuration = Techniques.FrostWave.cooldown,
}
return definition
