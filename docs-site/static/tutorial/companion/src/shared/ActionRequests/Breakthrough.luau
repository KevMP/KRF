--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local KRF = require(ReplicatedStorage.Packages.KRF)
local schemas: KRF.ActionRequestSchemas = {
	Breakthrough = { stop = {}, allowInputInterrupt = true, requiresClientRelease = true, onDisconnect = "Interrupt" },
}
return schemas
