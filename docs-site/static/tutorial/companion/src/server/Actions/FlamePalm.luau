--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local KRF = require(ReplicatedStorage.Packages.KRF)
local Techniques = require(ReplicatedStorage.Shared.Techniques)
local TechniqueAction = require(script.Parent.Parent.utils.TechniqueAction)

local function FlamePalm(): KRF.ActionDefinition
	return TechniqueAction.Define(Techniques.FlamePalm)
end

return FlamePalm
