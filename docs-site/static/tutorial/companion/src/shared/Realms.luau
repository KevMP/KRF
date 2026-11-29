--!strict
local Realms = {}

Realms.NAMES = { "Qi Condensation", "Foundation Establishment", "Core Formation", "Nascent Soul" }
Realms.BREAKTHROUGH_SECONDS = 5

function Realms.MaxQi(realm: number): number
	return 100 * 2 ^ (realm - 1)
end

return Realms
