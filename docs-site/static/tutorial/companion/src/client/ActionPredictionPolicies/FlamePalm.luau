--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local KRF = require(ReplicatedStorage.Packages.KRF)
local Techniques = require(ReplicatedStorage.Shared.Techniques)
local policies: KRF.ActionPredictionPolicies = {
	FlamePalm = {
		costs = { Qi = Techniques.FlamePalm.cost },
		blockedTags = { "FlamePalmCooldown", "Attacking", "Meditating" },
	},
}
return policies
