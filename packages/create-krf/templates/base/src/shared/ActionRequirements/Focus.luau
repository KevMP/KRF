--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local KRF = require(ReplicatedStorage.Packages.KRF)

local FocusRequirements: KRF.ActionPredictionPolicy = {
	blockedTags = { "Focused" },
}

return FocusRequirements
