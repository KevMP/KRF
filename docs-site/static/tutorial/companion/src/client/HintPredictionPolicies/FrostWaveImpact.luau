--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local KRF = require(ReplicatedStorage.Packages.KRF)
local policies: KRF.HintPredictionPolicies =
	{ ["FrostWave.Impact"] = { actorIdField = "attackerId", sequenceIdField = "sequenceId" } }
return policies
