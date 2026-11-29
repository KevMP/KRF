--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local KRF = require(ReplicatedStorage.Packages.KRF)
local Techniques = require(ReplicatedStorage.Shared.Techniques)
local definition: KRF.TagDefinition = {
	id = "Chilled",
	visibility = "ClientVisible",
	duplicateBehavior = "Refresh",
	defaultDuration = Techniques.CHILL_DURATION,
	properties = { WalkSpeed = { multiply = Techniques.CHILL_MULTIPLIER } },
}
return definition
