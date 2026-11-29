--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local KRF = require(ReplicatedStorage.Packages.KRF)
local Techniques = require(ReplicatedStorage.Shared.Techniques)
local TechniqueEffects = require(script.Parent.utils.TechniqueEffects)

local AssetPreload = {}

function AssetPreload.Start(): ()
	KRF.Assets.Preload({
		{ kind = "Animation", assetId = Techniques.ANIMATION },
		TechniqueEffects.Templates(),
	})
end

return AssetPreload
