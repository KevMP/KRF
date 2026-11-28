--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local KRF = require(ReplicatedStorage.Packages.KRF)
local Techniques = require(ReplicatedStorage.Shared.Techniques)
local Health: KRF.ResourceDefinition = {
	id = "Health",
	max = { value = Techniques.DUMMY_HEALTH },
	initialValue = Techniques.DUMMY_HEALTH,
	visibility = "ClientVisible",
	autoAssign = true,
}
return Health
