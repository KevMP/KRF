--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local KRF = require(ReplicatedStorage.Packages.KRF)
local Realms = require(ReplicatedStorage.Shared.Realms)

export type Cultivation = KRF.Controller & {
	GetRealm: () -> number,
	IsAtPeak: () -> boolean,
	Advance: () -> (),
	Observe: ((number) -> ()) -> () -> (),
}

local Cultivation: KRF.ControllerDefinition = {
	key = "Cultivation",
	dependsOn = { "PropertyController" },
	factory = function(actor: KRF.Actor): KRF.Controller
		local properties = actor:GetController("PropertyController") :: KRF.PropertyController
		local realm = 1
		local listeners: { (number) -> () } = {}
		return {
			GetRealm = function(): number
				return realm
			end,
			IsAtPeak = function(): boolean
				return realm >= #Realms.NAMES
			end,
			Advance = function(): ()
				if realm >= #Realms.NAMES then
					return
				end
				realm += 1
				for _, listener in table.clone(listeners) do
					listener(realm)
				end
				properties:SetBaseProperty("MaxQi", Realms.MaxQi(realm))
			end,
			Observe = function(listener: (number) -> ()): () -> ()
				table.insert(listeners, listener)
				return function(): ()
					local index = table.find(listeners, listener)
					if index ~= nil then
						table.remove(listeners, index)
					end
				end
			end,
			Destroy = function(): ()
				table.clear(listeners)
			end,
		}
	end,
}

return Cultivation
