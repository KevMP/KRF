--!strict
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local StudioTestService = game:GetService("StudioTestService")
local KRF = require(ReplicatedStorage.Packages.KRF)
local MotionChecks = require(script.Parent.Utils.MotionChecks)
local PlayerMotionChecks = require(script.Parent.Utils.PlayerMotionChecks)

Players.CharacterAutoLoads = false

local control: RemoteEvent = Instance.new("RemoteEvent")
control.Name = "MovementTestControl"

local ready: { [Player]: boolean } = {}

control.OnServerEvent:Connect(function(player: Player, message: any)
	if message == "Ready" then
		ready[player] = true
	end
end)

control.Parent = ReplicatedStorage

local model: Model? = nil
local actor: KRF.Actor? = nil
local ownershipResults: { PlayerMotionChecks.OwnershipResult } = {}

local floor: Part = Instance.new("Part")
floor.Anchored = true
floor.Size = Vector3.new(512, 4, 512)
floor.Position = Vector3.new(0, -2, 0)
floor.Parent = workspace

local success: boolean, failure: any = pcall(function()
	local started: boolean, startupFailure: KRF.ServerStartupFailure? = KRF.Server.Init({
		actionRequestSchemas = require(ReplicatedStorage.MovementSchemas),
		actions = {
			function(): KRF.ActionDefinition
				return {
					id = "Dash",
					visibility = "ClientVisible",
					autoGrant = true,
					onStart = function(ctx: KRF.ActionExecutionContext): ()
						local movement = ctx.actor:GetController("MovementController") :: KRF.MovementController

						assert(movement:ApplyImpulse(Vector3.xAxis * ctx.parameters.impulse, {
							prediction = { actor = ctx.actor, actionId = ctx.actionId, sequenceId = ctx.sequenceId },
						}))

						ctx:End()
					end,
				}
			end,
		},
		tags = {
			{
				id = "Chilled",
				duplicateBehavior = "Refresh",
				visibility = "ServerOnly",
				properties = { WalkSpeed = { multiply = 0.5 }, JumpPower = { multiply = 0.8 } },
			},
		},
	})

	assert(started, if startupFailure ~= nil then startupFailure.reason else "Startup failed")

	local rig: Model =
		Players:CreateHumanoidModelFromDescription(Instance.new("HumanoidDescription"), Enum.HumanoidRigType.R15)

	model = rig
	local humanoid: Humanoid = rig:FindFirstChildOfClass("Humanoid") :: Humanoid
	local root: BasePart = rig:FindFirstChild("HumanoidRootPart") :: BasePart

	humanoid.WalkSpeed = 11
	humanoid.JumpPower = 35
	humanoid.UseJumpPower = false
	-- Keep the NPC away from the two clients' automatically spawned characters.
	rig:PivotTo(CFrame.new(100, 6, 100))
	rig.Parent = workspace
	root:SetNetworkOwner(nil)

	local registered: KRF.Actor?, reason: string? = KRF.ActorRuntime.RegisterActor(rig, {
		properties = { WalkSpeed = 20, JumpPower = 60 },
	})

	assert(registered ~= nil, reason)
	actor = registered
	local tags = registered:GetController("TagController") :: KRF.TagController
	local movement = registered:GetController("MovementController") :: KRF.MovementController

	assert(
		humanoid.WalkSpeed == 20 and humanoid.JumpPower == 60 and humanoid.UseJumpPower,
		"Registration did not apply resolved settings"
	)

	local function settle(): ()
		humanoid:Move(Vector3.zero)
		local deadline: number = os.clock() + 5

		repeat
			RunService.Heartbeat:Wait()
		until humanoid.FloorMaterial ~= Enum.Material.Air or os.clock() >= deadline

		assert(humanoid.FloorMaterial ~= Enum.Material.Air, "Rig never landed")
		task.wait(0.3)
	end

	local function walk(): number
		local origin: Vector3 = root.Position
		local elapsed: number = 0

		repeat
			humanoid:Move(Vector3.new(1, 0, 0))
			elapsed += RunService.PostSimulation:Wait()
		until elapsed >= 1

		humanoid:Move(Vector3.zero)

		return (root.Position.X - origin.X) / elapsed
	end

	local function jump(): number
		settle()
		local origin: number = root.Position.Y
		local peak: number = origin

		humanoid.Jump = true

		local elapsed: number = 0

		repeat
			elapsed += RunService.PostSimulation:Wait()
			peak = math.max(peak, root.Position.Y)
		until elapsed >= 1.5

		return peak - origin
	end

	settle()
	local normalDistance: number = walk()

	assert(
		normalDistance > 14 and normalDistance < 26,
		`Rig walk speed was {normalDistance}, expected 20; state={humanoid:GetState().Name} position={root.Position} velocity={root.AssemblyLinearVelocity} direction={humanoid.MoveDirection}`
	)

	local normalJump: number = jump()
	assert(normalJump > 5, "Rig did not jump using resolved JumpPower")
	assert(tags:AddTag("Chilled"))
	assert(humanoid.WalkSpeed == 10 and humanoid.JumpPower == 48, "Tag settings were not committed")
	settle()
	local slowedDistance: number = walk()
	assert(slowedDistance > 5 and slowedDistance < normalDistance * 0.75, "Tag did not slow physical walking")
	local slowedJump: number = jump()
	assert(slowedJump > 2 and slowedJump < normalJump * 0.85, "Tag did not reduce physical jump height")
	assert(tags:RemoveTag("Chilled"))
	assert(humanoid.WalkSpeed == 20 and humanoid.JumpPower == 60, "Tag removal did not restore resolved values")

	local hold: KRF.PositionMotionHandle? =
		movement:HoldPosition({ position = root.Position, maxForce = root.AssemblyMass * 2000 })

	assert(hold, "Position handle must be created")
	assert(tags:AddTag("Chilled"))
	assert(humanoid.WalkSpeed == 10 and #movement:GetActiveMotions() == 1, "Motion disrupted MV1 Property application")
	hold:Release()
	assert(tags:RemoveTag("Chilled"))
	movement:Destroy()

	assert(
		humanoid.WalkSpeed == 11 and humanoid.JumpPower == 35 and not humanoid.UseJumpPower,
		"Movement cleanup did not restore original settings"
	)

	settle()
	assert(walk() > 5, "Native walking stopped after MovementController destruction")
	assert(jump() > 2, "Native JumpHeight jumping stopped after MovementController destruction")
	MotionChecks.Run()
	ownershipResults = PlayerMotionChecks.Run(control, ready)
end)

if actor ~= nil then
	KRF.ActorRuntime.UnregisterActor(actor)
end

if model ~= nil then
	model:Destroy()
end

floor:Destroy()
control:Destroy()

StudioTestService:EndTest({
	success = success,
	reason = if success then nil else tostring(failure),
	ownership = ownershipResults,
})
