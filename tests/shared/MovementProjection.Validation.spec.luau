--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local it = JestGlobals.it
local expect = JestGlobals.expect
local KRF = ReplicatedStorage.Packages.KRF
local Types = require(KRF.shared.Movement.types)
local Projection = require(KRF.shared.Movement.utils.MotionProjection)
local Descriptor = require(KRF.shared.Movement.utils.MotionDescriptor)
local Compiler = require(KRF.shared.Networking.utils.SchemaCompiler)
local Validator = require(KRF.shared.Networking.utils.SchemaValidator)

it("round-trips every operation under the declared full projection capacity", function()
	local state: Types.MotionProjection =
		{ epoch = 1, revision = 99, ownerId = 42, ready = true, active = {}, impulses = {} }

	for id = 1, 16 do
		local kind = if id % 3 == 0 then "Force" elseif id % 3 == 1 then "Velocity" else "Position"

		local spec = assert(
			Descriptor.Prepare(
				if kind == "Force"
					then { kind = kind, force = Vector3.yAxis }
					elseif kind == "Velocity" then { kind = kind, velocity = Vector3.xAxis, maxForce = 100 }
					else { kind = kind, position = Vector3.one, maxForce = 100 }
			)
		)

		table.insert(state.active, { id = id, revision = 1, createdAt = 10, spec = spec })
	end

	for id = 17, 48 do
		table.insert(state.impulses, {
			id = id,
			revision = 1,
			createdAt = 10,
			spec = { kind = "Impulse" :: "Impulse", impulse = Vector3.xAxis },
			prediction = { actorId = "actor", actionId = "Dash", sequenceId = id },
		})
	end

	local wire = Projection.Encode(state)
	expect(Validator.Validate(assert(Compiler.Compile(Projection.Schema)), wire)).toBe(true)
	local decoded = assert(Projection.Decode(wire))
	expect(#decoded.active).toBe(16)
	expect(#decoded.impulses).toBe(32)
	expect(decoded.active[1].spec.velocity).toBe(Vector3.xAxis)
	expect(table.isfrozen(decoded.active[1].spec)).toBe(true)
	expect(assert(decoded.impulses[1].prediction).sequenceId).toBe(17)
end)

it("rejects malformed or multi-operation descriptors without running unmanaged effects", function()
	for _, value: any in
		{
			false,
			{},
			{ kind = "Nope" },
			{ kind = "Impulse", impulse = Vector3.one, extra = 1 },
			{ kind = "Impulse", impulse = 3 },
			{ { kind = "Impulse", impulse = Vector3.one } },
			{ kind = "Force", force = Vector3.new(math.huge, 0, 0) },
		}
	do
		expect((Descriptor.Prepare(value))).toBeNil()
	end

	expect(Projection.Decode(false)).toBeNil()
	expect(Projection.Decode({})).toBeNil()
	expect(Projection.Decode({ active = { false }, impulses = {} })).toBeNil()

	local entry =
		{ id = 1, revision = 1, createdAt = 1, spec = { kind = "Impulse", impulse = { x = 1, y = 0, z = 0 } } }

	expect(Projection.Decode({ active = { entry }, impulses = {} })).toBeNil()
	expect(Projection.Decode({ active = {}, impulses = { entry, entry } })).toBeNil()
end)

it("rejects schema-valid records with duplicate identities or mismatched physical kinds", function()
	local state: Types.MotionProjection = {
		epoch = 1,
		revision = 1,
		ownerId = 42,
		ready = true,
		active = {},
		impulses = {
			{ id = 1, revision = 1, createdAt = 10, spec = { kind = "Impulse", impulse = Vector3.xAxis } },
		},
	}

	local wire = Projection.Encode(state)
	table.insert(wire.impulses, wire.impulses[1])
	expect(Projection.Decode(wire)).toBeNil()
	wire = Projection.Encode(state)
	wire.active = wire.impulses
	wire.impulses = {}
	expect(Projection.Decode(wire)).toBeNil()
	wire = Projection.Encode(state)
	wire.impulses[1].spec = { kind = "Impulse", force = { x = 1, y = 0, z = 0 } }
	expect(Projection.Decode(wire)).toBeNil()
end)
