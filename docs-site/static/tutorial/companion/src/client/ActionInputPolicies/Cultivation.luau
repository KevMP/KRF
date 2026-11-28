--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local KRF = require(ReplicatedStorage.Packages.KRF)
local policies: KRF.ActionInputPolicies =
	{ Meditate = { activation = "WhileDown" }, Breakthrough = { activation = "WhileDown" } }
return policies
