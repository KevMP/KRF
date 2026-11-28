--!strict
local Techniques = {}

export type Technique = {
	id: string,
	cost: number,
	damage: number,
	range: number,
	halfAngle: number,
	windup: number,
	recovery: number,
	cooldown: number,
	status: string,
	maxTargets: number,
	color: Color3,
}

Techniques.BURN_DAMAGE = 4
Techniques.BURN_DURATION = 4
Techniques.CHILL_DURATION = 4
Techniques.CHILL_MULTIPLIER = 0.5
Techniques.DUMMY_HEALTH = 200
Techniques.ANIMATION = "rbxassetid://522635514"

Techniques.FlamePalm = table.freeze({
	id = "FlamePalm",
	cost = 20,
	damage = 24,
	range = 10,
	halfAngle = 35,
	windup = 0.25,
	recovery = 0.45,
	cooldown = 1.2,
	status = "Burning",
	maxTargets = 1,
	color = Color3.fromRGB(255, 132, 48),
}) :: Technique

Techniques.FrostWave = table.freeze({
	id = "FrostWave",
	cost = 30,
	damage = 18,
	range = 13,
	halfAngle = 60,
	windup = 0.35,
	recovery = 0.45,
	cooldown = 2,
	status = "Chilled",
	maxTargets = 6,
	color = Color3.fromRGB(104, 218, 255),
}) :: Technique

return table.freeze(Techniques)
