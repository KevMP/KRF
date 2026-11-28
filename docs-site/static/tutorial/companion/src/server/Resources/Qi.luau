--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local KRF = require(ReplicatedStorage.Packages.KRF)

local Qi: KRF.ResourceDefinition = {
	id = "Qi",
	max = { propertyName = "MaxQi" },
	initialValue = 0,
	regen = { rate = { propertyName = "QiRegen" } },
	visibility = "ClientVisible",
	autoAssign = true,
}
return Qi
