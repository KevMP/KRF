--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local KRF = require(ReplicatedStorage.Packages.KRF)
local Techniques = require(ReplicatedStorage.Shared.Techniques)
local TechniqueEffects = require(script.Parent.Parent.utils.TechniqueEffects)
local definition: KRF.PresentationDefinition = {
	id = "FlamePalmCast",
	entry = { event = KRF.PresentationEvents.Action.Started, id = "FlamePalm" },
	predict = true,
	create = TechniqueEffects.Cast(Techniques.FlamePalm),
}
return definition
