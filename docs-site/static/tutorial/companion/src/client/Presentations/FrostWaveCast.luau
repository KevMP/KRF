--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local KRF = require(ReplicatedStorage.Packages.KRF)
local Techniques = require(ReplicatedStorage.Shared.Techniques)
local TechniqueEffects = require(script.Parent.Parent.utils.TechniqueEffects)
local definition: KRF.PresentationDefinition = {
	id = "FrostWaveCast",
	entry = { event = KRF.PresentationEvents.Action.Started, id = "FrostWave" },
	predict = true,
	create = TechniqueEffects.Cast(Techniques.FrostWave),
}
return definition
