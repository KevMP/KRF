--!strict
local MovementTypes = require(script.Parent.Parent.types)

export type Config = {
	kind: MovementTypes.MotionKind,
	velocity: Vector3?,
	force: Vector3?,
	position: Vector3?,
	maxForce: number?,
	maxVelocity: number?,
	responsiveness: number?,
}

local MotionConfig = {}

local fields: { [MovementTypes.MotionKind]: { [string]: boolean } } = {
	Velocity = { velocity = true, maxForce = true },
	Force = { force = true },
	Position = { position = true, maxForce = true, maxVelocity = true, responsiveness = true },
}

local function finite(value: any): boolean
	return type(value) == "number" and value == value and math.abs(value) < math.huge
end

local function nativePositive(value: any): boolean
	-- Roblox's scalar actuator properties narrow Luau doubles to native floats.
	return finite(value) and value >= 1.401298464324817e-45 and value <= 3.4028234663852886e38
end

function MotionConfig.IsVector(value: any): boolean
	return typeof(value) == "Vector3" and finite(value.X) and finite(value.Y) and finite(value.Z)
end

function MotionConfig.Prepare(kind: MovementTypes.MotionKind, options: any, previous: Config?): (Config?, string?)
	if type(options) ~= "table" then
		return nil, "MotionOptionsInvalid"
	end

	local allowed: { [string]: boolean } = fields[kind]

	for key: any in next, options do
		if not allowed[key] then
			return nil, "MotionOptionUnknown:" .. tostring(key)
		end
	end

	-- Copy only known fields. Caller tables/metatables never become runtime state.
	local merged: { [string]: any } = if previous then table.clone(previous) :: any else { kind = kind }

	for key: string in allowed do
		local value: any = rawget(options, key)

		if value ~= nil then
			merged[key] = value
		end
	end

	local vectorField: string = if kind == "Velocity" then "velocity" elseif kind == "Force" then "force" else "position"

	if not MotionConfig.IsVector(merged[vectorField]) then
		return nil, "MotionVectorInvalid"
	end

	if kind ~= "Force" and not nativePositive(merged.maxForce) then
		return nil, "MotionLimitInvalid:maxForce"
	end

	if kind == "Position" then
		if merged.maxVelocity == nil then
			merged.maxVelocity = 100
		end

		if merged.responsiveness == nil then
			merged.responsiveness = 10
		end

		if not nativePositive(merged.maxVelocity) then
			return nil, "MotionLimitInvalid:maxVelocity"
		end

		if not finite(merged.responsiveness) or merged.responsiveness < 5 or merged.responsiveness > 200 then
			return nil, "MotionLimitInvalid:responsiveness"
		end
	end

	return table.freeze(merged) :: Config, nil
end

return MotionConfig
