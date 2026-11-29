--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local KRF = require(ReplicatedStorage.Packages.KRF)

local definition: KRF.PropertyDefinition = { id = "MaxQi", defaultBaseValue = 100, autoAssign = true }
return definition
