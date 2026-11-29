--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local it: (string, () -> ()) -> () = JestGlobals.it :: any
local expect = JestGlobals.expect
local KRF = require(ReplicatedStorage.Packages.KRF)
local MotionActuator = require(ReplicatedStorage.Packages.KRF.server.Movement.utils.MotionActuator)

local applyImpulse = MotionActuator.ApplyImpulse
local updateActuator = MotionActuator.Update

local models: { Model } = {}

local function start(config: KRF.ServerStartConfig): ()
	local success: boolean, failure: KRF.ServerStartupFailure? = KRF.Server.Init(config)
	expect(success).toBe(true)
	expect(failure).toBeNil()
end

local function createActor(humanoid: boolean?): (KRF.Actor, KRF.MovementController, BasePart)
	local model: Model = Instance.new("Model")

	local root: Part = Instance.new("Part")
	root.Name = "HumanoidRootPart"
	root.Position = Vector3.new(0, 100, 0)
	root.Parent = model
	model.PrimaryPart = root

	if humanoid then
		Instance.new("Humanoid").Parent = model
	end

	model.Parent = workspace
	table.insert(models, model)
	local actor: KRF.Actor?, reason: string? = KRF.ActorRuntime.RegisterActor(model)
	assert(actor, reason)

	return actor, actor:GetController("MovementController") :: KRF.MovementController, root
end

JestGlobals.beforeEach(function()
	KRF.Server._ResetForTests()
end)

JestGlobals.afterEach(function()
	MotionActuator.ApplyImpulse = applyImpulse
	MotionActuator.Update = updateActuator

	for _, model: Model in models do
		local actor: KRF.Actor? = KRF.ActorRegistry.GetActorByModel(model)

		if actor then
			KRF.ActorRuntime.UnregisterActor(actor)
		end

		model:Destroy()
	end

	table.clear(models)
	KRF.Server._ResetForTests()
end)

it("applies raw impulse once while velocity, force and position contributions remain independent", function()
	start({})
	local _, movement: KRF.MovementController, root: BasePart = createActor()

	local velocity: KRF.VelocityMotionHandle? =
		movement:TargetVelocity({ velocity = Vector3.yAxis * 5, maxForce = 100 })

	local force: KRF.ForceMotionHandle? = movement:ApplyForce({ force = Vector3.xAxis * 10 })
	local hold: KRF.PositionMotionHandle? = movement:HoldPosition({ position = root.Position, maxForce = 1000 })
	assert(velocity and force and hold, "Every primitive must create a live handle")
	local calls: number = 0
	local requested: Vector3 = Vector3.xAxis * root.AssemblyMass * 7

	MotionActuator.ApplyImpulse = function(selected: BasePart, impulse: Vector3): (boolean, string?)
		expect(selected).toBe(root)
		expect(impulse).toBe(requested)
		calls += 1

		return applyImpulse(selected, impulse)
	end

	local applied: boolean, reason: string? = movement:ApplyImpulse(Vector3.xAxis * root.AssemblyMass * 7)
	expect(applied).toBe(true)
	expect(reason).toBeNil()
	expect(calls).toBe(1)
	expect(#movement:GetActiveMotions()).toBe(3)
	velocity:Release()
	expect(#movement:GetActiveMotions()).toBe(2)
	local momentum: Vector3 = root.AssemblyLinearVelocity
	force:Release()
	hold:Release()
	expect(root.AssemblyLinearVelocity).toBe(momentum)
	expect(#root:GetChildren()).toBe(0)
end)

it("keeps opposed same-kind handles and other Actors isolated with immutable historical snapshots", function()
	start({})
	local _, movement: KRF.MovementController = createActor()
	local _, other: KRF.MovementController = createActor()
	local first: KRF.VelocityMotionHandle? = movement:TargetVelocity({ velocity = Vector3.xAxis * 10, maxForce = 200 })

	local second: KRF.VelocityMotionHandle? =
		movement:TargetVelocity({ velocity = -Vector3.xAxis * 10, maxForce = 400 })

	local remote: KRF.ForceMotionHandle? = other:ApplyForce({ force = Vector3.yAxis })
	assert(first and second and remote, "Each independent contribution must be created")
	local snapshot: { KRF.MotionSnapshot } = movement:GetActiveMotions()
	expect(table.isfrozen(snapshot)).toBe(true)
	expect(table.isfrozen(snapshot[1])).toBe(true)
	expect(snapshot[1].kind).toBe("Velocity")
	expect(snapshot[1].velocity).toBe(Vector3.xAxis * 10)
	expect(snapshot[2].maxForce).toBe(400)
	expect(first:Update({ velocity = Vector3.yAxis, maxForce = 300 })).toBe(true)
	expect(snapshot[1].velocity).toBe(Vector3.xAxis * 10)
	expect(movement:GetActiveMotions()[1].maxForce).toBe(300)
	first:Release()
	first:Release()
	expect(#movement:GetActiveMotions()).toBe(1)
	expect(movement:GetActiveMotions()[1].id).toBe(snapshot[2].id)
	expect(#other:GetActiveMotions()).toBe(1)
	local updated: boolean, reason: string? = first:Update({ velocity = Vector3.zero })
	expect(updated).toBe(false)
	expect(reason).toBe("MotionReleased")
end)

it("rejects malformed creation and atomic updates without allocating or changing valid contributions", function()
	start({})
	local _, movement: KRF.MovementController, root: BasePart = createActor()

	for _, value: any in { false, "bad", {}, Vector3.new(0 / 0, 0, 0), Vector3.new(math.huge, 0, 0) } do
		local applied: boolean, reason: string? = movement:ApplyImpulse(value)
		expect(applied).toBe(false)
		expect(reason).toBe("MotionVectorInvalid")
	end

	for _, value: any in
		{ false, 42, {}, { force = Vector3.one, extra = true }, { force = Vector3.new(0, -math.huge, 0) } }
	do
		local handle: KRF.ForceMotionHandle?, reason: string? = movement:ApplyForce(value)
		expect(handle).toBeNil()

		expect(reason).toBe(
			if type(value) ~= "table"
				then "MotionOptionsInvalid"
				elseif value.extra then "MotionOptionUnknown:extra"
				else "MotionVectorInvalid"
		)
	end

	for _, limit: any in { -1, 0, math.huge, 0 / 0, "bad", 1e100, 1e-100 } do
		local handle: KRF.VelocityMotionHandle?, reason: string? =
			movement:TargetVelocity({ velocity = Vector3.zero, maxForce = limit })

		expect(handle).toBeNil()
		expect(reason).toBe("MotionLimitInvalid:maxForce")
	end

	expect(#root:GetChildren()).toBe(0)
	local options: KRF.PositionMotionOptions = { position = root.Position, maxForce = 1000 }
	local handle: KRF.PositionMotionHandle? = movement:HoldPosition(options)
	assert(handle, "Motion handle must be created")
	options.position = Vector3.zero
	expect(movement:GetActiveMotions()[1].position).toBe(root.Position)

	for _, patch: any in
		{
			{ position = Vector3.zero, maxForce = -2 },
			{ maxVelocity = math.huge },
			{ maxVelocity = 1e100 },
			{ maxVelocity = 1e-100 },
			{ position = Vector3.one, maxForce = 1e100 },
			{ position = Vector3.one, maxForce = 1e-100 },
			{ responsiveness = 4 },
			{ responsiveness = 201 },
			{ force = Vector3.one },
			false,
		}
	do
		local before: { KRF.MotionSnapshot } = movement:GetActiveMotions()
		local updated: boolean, reason: string? = handle:Update(patch)
		expect(updated).toBe(false)

		expect(reason).toBe(
			if type(patch) ~= "table"
				then "MotionOptionsInvalid"
				elseif patch.force then "MotionOptionUnknown:force"
				elseif patch.maxForce then "MotionLimitInvalid:maxForce"
				elseif patch.maxVelocity then "MotionLimitInvalid:maxVelocity"
				else "MotionLimitInvalid:responsiveness"
		)

		expect(movement:GetActiveMotions()).toEqual(before)
	end

	expect(handle:Update({ position = Vector3.yAxis, maxVelocity = 25, responsiveness = 50 })).toBe(true)
	expect(movement:GetActiveMotions()[1].position).toBe(Vector3.yAxis)
	local force: KRF.ForceMotionHandle? = movement:ApplyForce({ force = Vector3.zero })
	assert(force, "Force handle must be created")
	expect(force:Update({ force = Vector3.one })).toBe(true)
	expect(movement:GetActiveMotions()[2].force).toBe(Vector3.one)
end)

it("updates native velocity and force settings independently and rejects invalid vectors atomically", function()
	start({})
	local _, movement: KRF.MovementController, root: BasePart = createActor()
	local velocity: KRF.VelocityMotionHandle? = movement:TargetVelocity({ velocity = Vector3.zero, maxForce = 200 })
	local force: KRF.ForceMotionHandle? = movement:ApplyForce({ force = Vector3.zero })
	assert(velocity and force, "Both native contributions must be created")
	assert(velocity:Update({ velocity = Vector3.new(8, 4, 0), maxForce = 600 }))
	assert(force:Update({ force = Vector3.new(3, 7, 0) }))
	local nativeVelocity: LinearVelocity = root:FindFirstChildOfClass("LinearVelocity") :: LinearVelocity
	local nativeForce: VectorForce = root:FindFirstChildOfClass("VectorForce") :: VectorForce
	expect(nativeVelocity.VectorVelocity).toBe(Vector3.new(8, 4, 0))
	expect(nativeVelocity.MaxForce).toBe(600)
	expect(nativeVelocity.ForceLimitsEnabled).toBe(true)
	expect(nativeVelocity.RelativeTo).toBe(Enum.ActuatorRelativeTo.World)
	expect(nativeForce.Force).toBe(Vector3.new(3, 7, 0))
	expect(nativeForce.ApplyAtCenterOfMass).toBe(true)
	local updated: boolean, reason: string? = velocity:Update({ velocity = Vector3.new(0, 0 / 0, 0), maxForce = 1 })
	expect(updated).toBe(false)
	expect(reason).toBe("MotionVectorInvalid")
	expect(nativeVelocity.MaxForce).toBe(600)
	updated, reason = force:Update({ force = Vector3.new(0, 0, math.huge) })
	expect(updated).toBe(false)
	expect(reason).toBe("MotionVectorInvalid")
	expect(nativeForce.Force).toBe(Vector3.new(3, 7, 0))
	expect(force:Update({})).toBe(true)
end)

it("retires a lost assembly during update and never retargets an already bound PrimaryPart", function()
	start({})
	local actor: KRF.Actor, movement: KRF.MovementController, root: BasePart = createActor()
	local handle: KRF.ForceMotionHandle? = movement:ApplyForce({ force = Vector3.one })
	assert(handle, "Force must be active before assembly loss")

	local replacement: Part = Instance.new("Part")
	replacement.Parent = actor.model
	assert(actor.model, "Actor must retain its Model")
	actor.model.PrimaryPart = replacement
	assert(handle:Update({ force = Vector3.yAxis }))
	expect(#replacement:GetChildren()).toBe(0)
	root.Anchored = true
	local updated: boolean, reason: string? = handle:Update({ force = Vector3.zero })
	expect(updated).toBe(false)
	expect(reason).toBe("MotionReleased")
	expect(#root:GetChildren()).toBe(0)
	root.Anchored = false
	local created: KRF.ForceMotionHandle?, createReason: string? = movement:ApplyForce({ force = Vector3.zero })
	expect(created).toBeNil()
	expect(createReason).toBe("MotionAssemblyLost")
end)

it("keeps root-origin goals stable through updates and changes in assembly mass", function()
	start({})
	local actor: KRF.Actor, movement: KRF.MovementController, root: BasePart = createActor()
	root.RootPriority = 127

	local offset: Part = Instance.new("Part")
	offset.Position = root.Position + Vector3.new(6, 0, 0)
	offset.Parent = actor.model

	local weld: WeldConstraint = Instance.new("WeldConstraint")
	weld.Part0 = root
	weld.Part1 = offset
	weld.Parent = offset

	local target: Vector3 = Vector3.new(10, 125, 0)
	local handle: KRF.PositionMotionHandle? = movement:HoldPosition({ position = target, maxForce = 2000 })
	assert(handle, "Position handle must bind the welded assembly")
	local constraint: AlignPosition = root:FindFirstChildOfClass("AlignPosition") :: AlignPosition
	expect(root.AssemblyCenterOfMass).toBe(Vector3.new(3, 100, 0))
	expect(constraint.Position).toBe(Vector3.new(13, 125, 0))
	expect(constraint.Attachment0).toBe(root:FindFirstChildOfClass("Attachment"))
	expect((constraint.Attachment0 :: Attachment).Position).toBe(Vector3.zero)
	expect(constraint.ApplyAtCenterOfMass).toBe(true)
	expect(movement:GetActiveMotions()[1].position).toBe(target)
	offset.Massless = true
	expect(movement:GetActiveMotions()[1].position).toBe(target)
	expect(constraint.Position).toBe(target)
	assert(handle:Update({ position = target + Vector3.yAxis, maxForce = 3000 }))
	expect(constraint.Position).toBe(Vector3.new(10, 126, 0))
	expect(movement:GetActiveMotions()[1].position).toBe(Vector3.new(10, 126, 0))
	expect(constraint.MaxForce).toBe(3000)
end)

it("leaves assembly selection open after rejected impulses and native operation failures", function()
	start({})

	for _, mode: string in { "RejectedImpulse", "ImpulseFailure", "ActuatorFailure" } do
		local actor: KRF.Actor, movement: KRF.MovementController, originalRoot: BasePart = createActor()

		if mode == "RejectedImpulse" then
			MotionActuator.ApplyImpulse = function(): (boolean, string?)
				return false, "MotionImpulseRequiresServerOwnership"
			end
		elseif mode == "ImpulseFailure" then
			MotionActuator.ApplyImpulse = function(): (boolean, string?)
				error("NativeImpulseFailure")
			end
		else
			MotionActuator.Update = function(): ()
				error("NativeConfigurationFailure")
			end
		end

		if mode == "ActuatorFailure" then
			local handle: KRF.ForceMotionHandle?, reason: string? = movement:ApplyForce({ force = Vector3.one })
			expect(handle).toBeNil()
			expect(reason).toBe("MotionActuationFailed")
		else
			local applied: boolean, reason: string? = movement:ApplyImpulse(Vector3.one)
			expect(applied).toBe(false)

			expect(reason).toBe(
				if mode == "RejectedImpulse" then "MotionImpulseRequiresServerOwnership" else "MotionActuationFailed"
			)
		end

		MotionActuator.ApplyImpulse = applyImpulse
		MotionActuator.Update = updateActuator

		local replacement: Part = Instance.new("Part")
		replacement.Parent = actor.model
		assert(actor.model, "Actor must retain its Model after the failed operation")
		actor.model.PrimaryPart = replacement
		originalRoot:Destroy()
		local handle: KRF.ForceMotionHandle?, reason: string? = movement:ApplyForce({ force = Vector3.one })
		assert(handle, reason)
		expect(#replacement:GetChildren()).toBe(2)
		expect(#movement:GetActiveMotions()).toBe(1)
	end
end)

it("commits the first successful impulse binding without creating a sustained contribution", function()
	start({})
	local actor: KRF.Actor, movement: KRF.MovementController, originalRoot: BasePart = createActor()
	local applied: boolean, reason: string? = movement:ApplyImpulse(Vector3.zero)
	expect(applied).toBe(true)
	expect(reason).toBeNil()
	expect(#movement:GetActiveMotions()).toBe(0)
	expect(#originalRoot:GetChildren()).toBe(0)

	local replacement: Part = Instance.new("Part")
	replacement.Parent = actor.model
	assert(actor.model, "Actor must retain its Model after the impulse")
	actor.model.PrimaryPart = replacement
	originalRoot:Destroy()
	local handle: KRF.ForceMotionHandle?, createReason: string? = movement:ApplyForce({ force = Vector3.one })
	expect(handle).toBeNil()
	expect(createReason).toBe("MotionAssemblyLost")
	expect(#replacement:GetChildren()).toBe(0)
end)

it("preserves a successful reentrant binding when an outer actuator installation conflicts", function()
	start({})
	local actor: KRF.Actor, movement: KRF.MovementController, originalRoot: BasePart = createActor()

	local replacement: Part = Instance.new("Part")
	replacement.Parent = actor.model

	local retained: KRF.ForceMotionHandle? = nil
	local entered: boolean = false

	local connection: RBXScriptConnection = originalRoot.ChildAdded:Connect(function()
		if entered then
			return
		end

		entered = true
		assert(actor.model, "Actor must retain its Model during installation")
		actor.model.PrimaryPart = replacement
		retained = movement:ApplyForce({ force = Vector3.yAxis })
	end)

	local outer: KRF.ForceMotionHandle?, reason: string? = movement:ApplyForce({ force = Vector3.xAxis })
	connection:Disconnect()
	expect(outer).toBeNil()
	expect(reason).toBe("MotionActuationFailed")
	assert(retained, "The reentrant operation must retain its successful binding")
	expect(#originalRoot:GetChildren()).toBe(0)
	expect(#replacement:GetChildren()).toBe(2)
	expect(#movement:GetActiveMotions()).toBe(1)
	expect(retained:Update({ force = Vector3.one })).toBe(true)
	local additional: KRF.VelocityMotionHandle? = movement:TargetVelocity({ velocity = Vector3.zero, maxForce = 200 })
	assert(additional, "Subsequent operations must use the retained binding")
	expect(#replacement:GetChildren()).toBe(4)
end)

it(
	"retires externally removed resources and uses PrimaryPart despite an unrelated named root on non-Humanoids",
	function()
		start({})
		local actor: KRF.Actor, movement: KRF.MovementController, unusedRoot: BasePart = createActor()

		local primary: Part = Instance.new("Part")
		primary.Parent = actor.model
		assert(actor.model, "Actor must retain its Model")
		actor.model.PrimaryPart = primary

		local handle: KRF.ForceMotionHandle? = movement:ApplyForce({ force = Vector3.one })
		assert(handle, "Force must use the designated non-Humanoid PrimaryPart")
		expect(#unusedRoot:GetChildren()).toBe(0)
		local constraint: VectorForce = primary:FindFirstChildOfClass("VectorForce") :: VectorForce
		constraint:Destroy()
		expect(#movement:GetActiveMotions()).toBe(0)
		expect(#primary:GetChildren()).toBe(0)
		local updated: boolean, reason: string? = handle:Update({ force = Vector3.zero })
		expect(updated).toBe(false)
		expect(reason).toBe("MotionReleased")
	end
)

it("cleans up live motion when a dependent factory fails registration", function()
	local retained: KRF.ForceMotionHandle? = nil
	local retainedMovement: KRF.MovementController? = nil

	start({
		controllers = {
			{
				key = "FailAfterMotion",
				dependsOn = { "MovementController" },
				factory = function(actor: KRF.Actor): KRF.Controller
					local movement = actor:GetController("MovementController") :: KRF.MovementController
					retainedMovement = movement
					retained = movement:ApplyForce({ force = Vector3.one })
					assert(retained, "Factory must create motion before failing")
					error("ExpectedMotionFactoryFailure")
				end,
			},
		},
	})

	local model: Model = Instance.new("Model")

	local root: Part = Instance.new("Part")
	root.Parent = model
	model.PrimaryPart = root
	model.Parent = workspace
	table.insert(models, model)
	local actor: KRF.Actor?, reason: string? = KRF.ActorRuntime.RegisterActor(model)
	expect(actor).toBeNil()
	expect(reason).toBe("FactoryError:FailAfterMotion")
	expect(#root:GetChildren()).toBe(0)
	assert(retainedMovement and retained, "Failed factory must have captured its motion")
	expect(#retainedMovement:GetActiveMotions()).toBe(0)
	local updated: boolean, updateReason: string? = retained:Update({ force = Vector3.zero })
	expect(updated).toBe(false)
	expect(updateReason).toBe("MotionReleased")
end)

it("returns safe failures for native errors and teardown reentered during actuator installation", function()
	start({})
	local _, movement: KRF.MovementController, root: BasePart = createActor()

	MotionActuator.ApplyImpulse = function(): (boolean, string?)
		error("NativeImpulseFailure")
	end

	local applied: boolean, reason: string? = movement:ApplyImpulse(Vector3.one)
	expect(applied).toBe(false)
	expect(reason).toBe("MotionActuationFailed")
	MotionActuator.ApplyImpulse = applyImpulse

	MotionActuator.Update = function(): ()
		error("NativeConfigurationFailure")
	end

	local handle: KRF.ForceMotionHandle?, createReason: string? = movement:ApplyForce({ force = Vector3.one })
	expect(handle).toBeNil()
	expect(createReason).toBe("MotionActuationFailed")
	expect(#root:GetChildren()).toBe(0)
	MotionActuator.Update = updateActuator
	handle = movement:ApplyForce({ force = Vector3.one })
	assert(handle, "A valid contribution must still succeed after a failed creation")

	MotionActuator.Update = function(): ()
		error("NativeUpdateFailure")
	end

	local updated: boolean, updateReason: string? = handle:Update({ force = Vector3.zero })
	expect(updated).toBe(false)
	expect(updateReason).toBe("MotionReleased")
	expect(#root:GetChildren()).toBe(0)
	MotionActuator.Update = updateActuator

	local connection: RBXScriptConnection = root.ChildAdded:Connect(function()
		movement:Destroy()
	end)

	handle, createReason = movement:ApplyForce({ force = Vector3.one })
	connection:Disconnect()
	expect(handle).toBeNil()
	expect(createReason).toBe("MovementControllerDestroyed")
	expect(#root:GetChildren()).toBe(0)

	local stale: KRF.PositionMotionHandle?, staleReason: string? =
		movement:HoldPosition({ position = Vector3.zero, maxForce = 200 })

	expect(stale).toBeNil()
	expect(staleReason).toBe("MovementControllerDestroyed")
	movement:Destroy()
end)

it("selects the Humanoid root over PrimaryPart and leaves disconnected parts untouched", function()
	start({})
	local actor: KRF.Actor, movement: KRF.MovementController, root: BasePart = createActor(true)

	local disconnected: Part = Instance.new("Part")
	disconnected.Parent = actor.model
	assert(actor.model, "Registered Actor must retain its Model")
	actor.model.PrimaryPart = disconnected

	local force: KRF.ForceMotionHandle? = movement:ApplyForce({ force = Vector3.one })
	assert(force, "Force handle must be created")
	expect(#root:GetChildren()).toBe(2)
	expect(#disconnected:GetChildren()).toBe(0)
	local properties = actor:GetController("PropertyController") :: KRF.PropertyController
	assert(properties:SetBaseProperty("WalkSpeed", 24))
	assert(actor.model, "Registered Actor must retain its Model")
	local humanoid: Humanoid = actor.model:FindFirstChildOfClass("Humanoid") :: Humanoid
	expect(humanoid.WalkSpeed).toBe(24)
end)

it("fails clearly for missing, invalid or anchored roots without invalidating the Actor", function()
	start({})

	for _, mode: string in { "Missing", "HumanoidMissing", "Anchored", "WeldedAnchor" } do
		local actor: KRF.Actor, movement: KRF.MovementController, root: BasePart =
			createActor(mode == "HumanoidMissing")

		assert(actor.model, "Registered Actor must retain its Model")

		-- Root selection is fixed at the first physical operation.
		if mode == "Missing" then
			actor.model.PrimaryPart = nil
		elseif mode == "HumanoidMissing" then
			root.Name = "Other"
		elseif mode == "Anchored" then
			root.Anchored = true
		else
			local anchor: Part = Instance.new("Part")
			anchor.Anchored = true
			anchor.Parent = actor.model

			local weld: WeldConstraint = Instance.new("WeldConstraint")
			weld.Part0 = root
			weld.Part1 = anchor
			weld.Parent = anchor
		end

		local handle: KRF.ForceMotionHandle?, reason: string? = movement:ApplyForce({ force = Vector3.one })
		expect(handle).toBeNil()

		expect(reason).toBe(
			if mode == "Missing" or mode == "HumanoidMissing" then "MotionRootMissing" else "MotionAssemblyUnusable"
		)

		expect(#movement:GetActiveMotions()).toBe(0)
		expect(actor.enabled).toBe(true)
	end
end)

it("rejects ambiguous Humanoid roots without picking a disconnected assembly", function()
	start({})
	local actor: KRF.Actor, movement: KRF.MovementController, root: BasePart = createActor(true)

	local duplicate: Part = Instance.new("Part")
	duplicate.Name = "HumanoidRootPart"
	duplicate.Parent = actor.model
	local applied: boolean, reason: string? = movement:ApplyImpulse(Vector3.one)
	expect(applied).toBe(false)
	expect(reason).toBe("MotionRootAmbiguous")
	expect(#root:GetChildren()).toBe(0)
	expect(#duplicate:GetChildren()).toBe(0)
	expect(actor.enabled).toBe(true)
end)

it("makes handles inert and removes resources on root loss, anchoring, assembly replacement and teardown", function()
	start({})

	for _, mode: string in { "Root", "Anchor", "Assembly", "Destroy", "Unregister", "Model" } do
		local actor: KRF.Actor, movement: KRF.MovementController, root: BasePart = createActor()
		local handle: KRF.PositionMotionHandle? = movement:HoldPosition({ position = root.Position, maxForce = 1000 })
		assert(handle, "Motion handle must be created")

		if mode == "Root" then
			root:Destroy()
		elseif mode == "Anchor" then
			root.Anchored = true
		elseif mode == "Assembly" then
			local replacement: Part = Instance.new("Part")
			replacement.RootPriority = 127
			replacement.Parent = actor.model

			local weld: WeldConstraint = Instance.new("WeldConstraint")
			weld.Part0 = root
			weld.Part1 = replacement
			weld.Parent = replacement
		elseif mode == "Destroy" then
			movement:Destroy()
		elseif mode == "Unregister" then
			KRF.ActorRuntime.UnregisterActor(actor)
		else
			assert(actor.model, "Registered Actor must retain its Model")
			actor.model:Destroy()
		end

		expect(#movement:GetActiveMotions()).toBe(0)
		expect(#root:GetChildren()).toBe(0)
		local updated: boolean, reason: string? = handle:Update({ position = Vector3.zero })
		expect(updated).toBe(false)
		expect(reason).toBe("MotionReleased")
		handle:Release()
		local applied: boolean, applyReason: string? = movement:ApplyImpulse(Vector3.one)
		expect(applied).toBe(false)

		expect(applyReason).toBe(
			if mode == "Destroy"
					or mode == "Unregister"
					or mode == "Model"
				then "MovementControllerDestroyed"
				else "MotionAssemblyLost"
		)
	end
end)

it("lets authored Actions release handles explicitly while unowned completion leaves motion active", function()
	local function definition(release: boolean): KRF.ActionFactory
		return function(): KRF.ActionDefinition
			local handle: KRF.ForceMotionHandle? = nil

			local function cleanup(): ()
				if release and handle then
					handle:Release()
				end
			end

			return {
				id = if release then "Release" else "Leave",
				visibility = "ServerOnly",
				autoGrant = true,
				onStart = function(context: KRF.ActionExecutionContext): ()
					local movement = context.actor:GetController("MovementController") :: KRF.MovementController
					handle = movement:ApplyForce({ force = Vector3.one })
					assert(handle, "Motion handle must be created")
				end,
				onEnd = cleanup,
				onInterrupt = cleanup,
			}
		end
	end

	start({ actions = { definition(true), definition(false) } })
	local actor: KRF.Actor, movement: KRF.MovementController = createActor()
	local actions = actor:GetController("ActionController") :: KRF.ActionController

	for _, interrupted: boolean in { false, true } do
		local result: KRF.ActionRequestResult = actions:RequestAction("Release")
		assert(result.accepted and result.sequenceId, "Action request must be accepted")
		expect(#movement:GetActiveMotions()).toBe(1)

		if interrupted then
			assert(actions:InterruptAction(result.sequenceId, "GameCleanup"))
		else
			assert(actions:EndAction(result.sequenceId))
		end

		expect(#movement:GetActiveMotions()).toBe(0)
	end

	local result: KRF.ActionRequestResult = actions:RequestAction("Leave")
	assert(result.accepted and result.sequenceId, "Action request must be accepted")
	assert(actions:EndAction(result.sequenceId))
	expect(#movement:GetActiveMotions()).toBe(1)
	KRF.ActorRuntime.UnregisterActor(actor)
	expect(#movement:GetActiveMotions()).toBe(0)
end)
