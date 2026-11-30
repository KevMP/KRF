--!strict
local Types = require(script.Parent.Parent.types)
local Schema = require(script.Parent.Parent.Parent.Networking.Schema)
local Constants = require(script.Parent.MotionConstants)
local Descriptor = require(script.Parent.MotionDescriptor)
local Compiler = require(script.Parent.Parent.Parent.Networking.utils.SchemaCompiler)
local Validator = require(script.Parent.Parent.Parent.Networking.utils.SchemaValidator)

local vector = Schema.Struct({ x = Schema.F64, y = Schema.F64, z = Schema.F64 })

local operation = Schema.Struct({
	id = Schema.U32,
	revision = Schema.U32,
	createdAt = Schema.F64,
	spec = Schema.Struct({
		kind = Schema.Enum({ "Impulse", "Velocity", "Force", "Position" }),
		impulse = Schema.Optional(vector),
		velocity = Schema.Optional(vector),
		force = Schema.Optional(vector),
		position = Schema.Optional(vector),
		maxForce = Schema.Optional(Schema.F64),
		maxVelocity = Schema.Optional(Schema.F64),
		responsiveness = Schema.Optional(Schema.F64),
	}),
	prediction = Schema.Optional(
		Schema.Struct({ actorId = Schema.String(64), actionId = Schema.String(128), sequenceId = Schema.U32 })
	),
})

local Projection = {
	Schema = Schema.Struct({
		epoch = Schema.U32,
		revision = Schema.F64,
		ownerId = Schema.F64,
		ready = Schema.Boolean,
		active = Schema.Array(operation, Constants.MAX_ACTIVE),
		impulses = Schema.Array(operation, Constants.MAX_IMPULSES),
	}),
}

local compiled = assert(Compiler.Compile(Projection.Schema))

function Projection.Encode(state: Types.MotionProjection): any
	local wire: any = table.clone(state)

	for _, field: string in { "active", "impulses" } do
		wire[field] = {}

		for _, entry: Types.MotionOperation in (state :: any)[field] do
			local record: any = table.clone(entry)
			record.spec = table.clone(entry.spec)

			for _, name: string in { "impulse", "velocity", "force", "position" } do
				local value: Vector3? = record.spec[name]

				if value then
					record.spec[name] = { x = value.X, y = value.Y, z = value.Z }
				end
			end

			table.insert(wire[field], record)
		end
	end

	return wire
end

function Projection.Decode(wire: any): Types.MotionProjection?
	if not Validator.Validate(compiled, wire) then
		return nil
	end

	if wire.epoch == 0 or wire.revision < 0 or wire.revision % 1 ~= 0 or wire.revision > 9007199254740991 then
		return nil
	end

	local state: any = table.clone(wire)

	local seen: { [number]: boolean } = {}

	for _, field: string in { "active", "impulses" } do
		state[field] = {}

		local previousId: number = 0

		for _, entry: any in wire[field] do
			if seen[entry.id] or entry.id <= previousId or entry.revision == 0 then
				return nil
			end

			seen[entry.id] = true
			previousId = entry.id

			local spec: any = table.clone(entry.spec)

			for _, name: string in { "impulse", "velocity", "force", "position" } do
				local value: any = spec[name]

				if value then
					spec[name] = Vector3.new(value.x, value.y, value.z)
				end
			end

			local prepared = Descriptor.Prepare(spec)

			if prepared == nil or (field == "impulses") ~= (prepared.kind == "Impulse") then
				return nil
			end

			local record: any = table.clone(entry)
			record.spec = prepared
			state[field][#state[field] + 1] = table.freeze(record)
		end

		table.freeze(state[field])
	end

	return table.freeze(state)
end

return table.freeze(Projection)
