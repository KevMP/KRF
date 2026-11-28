--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local KRF = require(ReplicatedStorage.Packages.KRF)
local FocusRequirements = require(ReplicatedStorage.Shared.ActionRequirements.Focus)

local Focus: KRF.ActionPredictionPolicies = {
	Focus = FocusRequirements,
}

return Focus
