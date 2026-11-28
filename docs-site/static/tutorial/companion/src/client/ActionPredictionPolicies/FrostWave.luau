--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local KRF = require(ReplicatedStorage.Packages.KRF)
local Techniques = require(ReplicatedStorage.Shared.Techniques)
local policies: KRF.ActionPredictionPolicies = {
	FrostWave = {
		costs = { Qi = Techniques.FrostWave.cost },
		blockedTags = { "FrostWaveCooldown", "Attacking", "Meditating" },
	},
}
return policies
