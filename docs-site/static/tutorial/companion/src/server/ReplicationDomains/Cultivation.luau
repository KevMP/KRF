--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local KRF = require(ReplicatedStorage.Packages.KRF)
local CultivationController = require(script.Parent.Parent.Controllers.Cultivation)

local Cultivation: KRF.ReplicationDomainDefinition = {
	id = "Cultivation",
	state = KRF.Schema.Struct({ Realm = KRF.Schema.U8 }),
	events = { { id = "BrokeThrough", payload = KRF.Schema.Struct({ Realm = KRF.Schema.U8 }) } },
	audience = "All",
	snapshot = function(actor: KRF.Actor): { [string]: any }
		local cultivation = actor:GetController("Cultivation") :: CultivationController.Cultivation
		return { Realm = cultivation.GetRealm() }
	end,
	observe = function(actor: KRF.Actor, onCommitted: ({ any }?) -> ()): () -> ()
		local cultivation = actor:GetController("Cultivation") :: CultivationController.Cultivation
		return cultivation.Observe(function(realm: number)
			onCommitted({ { id = "BrokeThrough", payload = { Realm = realm } } })
		end)
	end,
}

return Cultivation
