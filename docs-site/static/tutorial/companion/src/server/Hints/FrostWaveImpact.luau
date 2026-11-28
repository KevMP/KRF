--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local KRF = require(ReplicatedStorage.Packages.KRF)
local definition: KRF.HintDefinition = {
	id = "FrostWave.Impact",
	direction = "ServerToClient",
	target = "Actor",
	mode = "Pulse",
	payload = KRF.Schema.Struct({
		attackerId = KRF.Schema.String(64),
		sequenceId = KRF.Schema.U32,
		Damage = KRF.Schema.U16,
	}),
}
return definition
