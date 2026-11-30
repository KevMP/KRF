--!strict
local Types = require(script.Parent.Parent.types)
local Config = require(script.Parent.MotionConfig)
local Descriptor = {}

function Descriptor.Prepare(value: any): (Types.MotionSpec?, string?)
	if type(value) ~= "table" or getmetatable(value) ~= nil then
		return nil, "MotionDescriptorInvalid"
	end

	local kind: any = rawget(value, "kind")

	if kind == "Impulse" then
		for key: any in next, value do
			if key ~= "kind" and key ~= "impulse" then
				return nil, "MotionDescriptorInvalid"
			end
		end

		if not Config.IsVector(rawget(value, "impulse")) then
			return nil, "MotionVectorInvalid"
		end

		return table.freeze({ kind = "Impulse" :: "Impulse", impulse = rawget(value, "impulse") :: Vector3 }), nil
	elseif kind ~= "Velocity" and kind ~= "Force" and kind ~= "Position" then
		return nil, "MotionDescriptorInvalid"
	end

	local options = table.clone(value)
	options.kind = nil

	return Config.Prepare(kind, options, nil)
end

function Descriptor.Options(spec: Types.MotionSpec): { [string]: any }
	local options: { [string]: any } = table.clone(spec) :: any
	options.kind = nil

	return options
end

return table.freeze(Descriptor)
