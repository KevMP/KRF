--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local KRF = require(ReplicatedStorage.Packages.KRF)

local MotionChecks = {}

local function simulate(seconds: number): ()
	local elapsed: number = 0

	repeat
		elapsed += RunService.PostSimulation:Wait()
	until elapsed >= seconds
end

function MotionChecks.Run(): ()
	local model: Model = Instance.new("Model")

	local root: Part = Instance.new("Part")
	root.Size = Vector3.new(2, 2, 2)
	root.RootPriority = 127
	root.Position = Vector3.new(-100, 80, 0)
	root.Parent = model
	model.PrimaryPart = root

	-- An asymmetric assembly detects torque caused by applying force at the root.
	local offset: Part = Instance.new("Part")
	offset.Size = Vector3.new(2, 2, 2)
	offset.Position = root.Position + Vector3.new(6, 0, 0)
	offset.Parent = model

	local weld: WeldConstraint = Instance.new("WeldConstraint")
	weld.Part0 = root
	weld.Part1 = offset
	weld.Parent = offset
	model.Parent = workspace
	root:SetNetworkOwner(nil)
	local actor: KRF.Actor?, reason: string? = KRF.ActorRuntime.RegisterActor(model)
	assert(actor, reason)
	local movement = actor:GetController("MovementController") :: KRF.MovementController

	local success: boolean, failure: any = pcall(function()
		local mass: number = root.AssemblyMass
		local before: Vector3 = root.AssemblyLinearVelocity
		assert(movement:ApplyImpulse(Vector3.new(10, 0, 0) * mass))
		RunService.PostSimulation:Wait()

		assert(
			math.abs(root.AssemblyLinearVelocity.X - before.X - 10) < 0.1,
			"Impulse did not apply raw mass-dependent momentum"
		)

		local force: KRF.ForceMotionHandle? =
			movement:ApplyForce({ force = Vector3.new(0, workspace.Gravity + 30, 0) * mass })

		assert(force, "Force handle must be created")
		simulate(0.5)
		assert(root.AssemblyLinearVelocity.Y > 5, "Continuous force did not accelerate the assembly")
		assert(root.AssemblyAngularVelocity.Magnitude < 0.1, "Center-of-mass force introduced torque")
		force:Release()

		local velocity: KRF.VelocityMotionHandle? =
			movement:TargetVelocity({ velocity = Vector3.new(0, 5, 0), maxForce = mass * 1000 })

		assert(velocity, "Velocity handle must be created")
		simulate(0.5)
		assert((root.AssemblyLinearVelocity - Vector3.new(0, 5, 0)).Magnitude < 1, "Velocity target did not converge")
		assert(velocity:Update({ velocity = Vector3.new(6, 0, 0), maxForce = mass * 1500 }))
		simulate(0.4)

		assert(
			(root.AssemblyLinearVelocity - Vector3.new(6, 0, 0)).Magnitude < 1,
			"Updated velocity target did not converge"
		)

		assert(root.AssemblyAngularVelocity.Magnitude < 0.1, "Velocity actuation introduced torque")

		local opposed: KRF.VelocityMotionHandle? =
			movement:TargetVelocity({ velocity = Vector3.new(0, -5, 0), maxForce = mass * 500 })

		local extra: KRF.ForceMotionHandle? = movement:ApplyForce({ force = Vector3.xAxis * mass * 5 })
		assert(opposed and extra, "Overlapping contributions must be created")
		before = root.AssemblyLinearVelocity
		assert(movement:ApplyImpulse(Vector3.xAxis * mass * 10))
		assert(#movement:GetActiveMotions() == 3, "Overlapping contributions were canceled")
		velocity:Release()
		opposed:Release()
		extra:Release()
		local target: Vector3 = root.Position + Vector3.new(0, 10, 0)

		local hold: KRF.PositionMotionHandle? =
			movement:HoldPosition({ position = target, maxForce = mass * 2000, responsiveness = 30 })

		assert(hold, "Position handle must be created")
		simulate(1)

		assert(
			(root.Position - target).Magnitude < 1,
			`Position hold missed root origin: root={root.Position} target={target} center={root.AssemblyCenterOfMass} velocity={root.AssemblyLinearVelocity} angular={root.AssemblyAngularVelocity}`
		)

		assert(root.AssemblyAngularVelocity.Magnitude < 0.1, "Position hold introduced torque")
		before = root.AssemblyLinearVelocity
		assert(movement:ApplyImpulse(Vector3.xAxis * mass * 10))
		assert(#movement:GetActiveMotions() == 1, "Impulse canceled position hold")
		assert(hold:Update({ position = target + Vector3.new(0, 5, 0) }))
		simulate(0.8)
		assert((root.Position - target - Vector3.new(0, 5, 0)).Magnitude < 1, "Position update did not converge")
		local momentum: Vector3 = root.AssemblyLinearVelocity
		local position: Vector3 = root.Position
		hold:Release()
		assert(root.Position == position and root.AssemblyLinearVelocity == momentum, "Release reset physics state")
		RunService.PostSimulation:Wait()
		assert(root.AssemblyLinearVelocity.Y < momentum.Y, "Released hold still resisted gravity")

		-- A target beyond an anchored wall must not teleport through it.
		local wall: Part = Instance.new("Part")
		wall.Anchored = true
		wall.Size = Vector3.new(2, 100, 100)
		wall.Position = root.Position + Vector3.new(12, 0, 0)
		wall.Parent = model

		local blocked: KRF.PositionMotionHandle? = movement:HoldPosition({
			position = root.Position + Vector3.new(20, 0, 0),
			maxForce = mass * 1000,
			maxVelocity = 10,
		})

		assert(blocked, "Collision test hold must be created")
		simulate(1.8)
		assert(offset.Position.X < wall.Position.X, "Position actuation ignored collision")
		KRF.ActorRuntime.UnregisterActor(actor)
		assert(#movement:GetActiveMotions() == 0 and #root:GetChildren() == 0, "Actor teardown stranded actuators")
	end)

	KRF.ActorRuntime.UnregisterActor(actor)
	model:Destroy()
	assert(success, tostring(failure))
end

return MotionChecks
