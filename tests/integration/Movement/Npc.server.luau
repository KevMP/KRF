--!strict
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local StudioTestService = game:GetService("StudioTestService")
local KRF = require(ReplicatedStorage.Packages.KRF)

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

local model: Model = Instance.new("Model")
model.Name = "OwnedNPC"

local root: Part = Instance.new("Part")
root.Position = Vector3.new(0, 15000, 0)
root.Parent = model
model.PrimaryPart = root

local actor: KRF.Actor? = nil
local token: number = 0
local characters: { Model } = {}

type Sample = { velocity: Vector3, constraints: number, visible: boolean, movement: boolean, private: boolean }

local function sample(): { [Player]: Sample }
	token += 1
	local received: { [Player]: Sample } = {}

	local connection: RBXScriptConnection = control.OnServerEvent:Connect(
		function(player: Player, message: any, _position: Vector3, velocity: Vector3, constraints: number, view: any)
			if message == token then
				received[player] = {
					velocity = velocity,
					constraints = constraints,
					visible = view.visible,
					movement = view.movement,
					private = view.private,
				}
			end
		end
	)

	control:FireAllClients(token, "NPC", nil, model)
	local deadline: number = os.clock() + 5

	while not received[Players:GetPlayers()[1]] or not received[Players:GetPlayers()[2]] do
		assert(os.clock() < deadline, "Both clients must report NPC physics")
		task.wait()
	end

	connection:Disconnect()

	return received
end

local function awaitSamples(check: ({ [Player]: Sample }) -> boolean, reason: string): { [Player]: Sample }
	local deadline: number = os.clock() + 6
	local observed: { [Player]: Sample } = sample()

	while not check(observed) and os.clock() < deadline do
		task.wait(0.1)
		observed = sample()
	end

	assert(check(observed), reason)

	return observed
end

local function serverConstraints(): number
	local count: number = 0

	for _, child in root:GetChildren() do
		if child:IsA("Constraint") and child.Name == "KRF_Motion" then
			count += 1
		end
	end

	return count
end

local success: boolean, failure: any = pcall(function()
	local started, startupFailure = KRF.Server.Init({
		actionRequestSchemas = require(ReplicatedStorage.MovementSchemas),
		replicationDomains = {
			{
				id = "Game.Private",
				audience = "Owner",
				state = KRF.Schema.U8,
				snapshot = function()
					return 42
				end,
			},
		},
		actions = {
			function(): KRF.ActionDefinition
				return {
					id = "Dash",
					visibility = "ClientVisible",
					autoGrant = true,
					onStart = function(ctx: KRF.ActionExecutionContext)
						ctx:End()
					end,
				}
			end,
		},
	})

	assert(started, if startupFailure then startupFailure.reason else "Startup failed")
	local deadline: number = os.clock() + 30

	while #Players:GetPlayers() < 2 or not ready[Players:GetPlayers()[1]] or not ready[Players:GetPlayers()[2]] do
		assert(os.clock() < deadline, "Two clients did not start")
		task.wait(0.1)
	end

	local first: Player = Players:GetPlayers()[1]
	local second: Player = Players:GetPlayers()[2]

	for index, player in { first, second } do
		local character: Model = Instance.new("Model")

		local characterRoot: Part = Instance.new("Part")
		characterRoot.Name = "HumanoidRootPart"
		characterRoot.Anchored = true
		characterRoot.Position = root.Position + Vector3.new(index * 20, 0, 0)
		characterRoot.Parent = character
		character.PrimaryPart = characterRoot
		character.Parent = workspace
		player.Character = character
		player.ReplicationFocus = root
		table.insert(characters, character)
	end

	model.Parent = workspace
	root:SetNetworkOwner(nil)
	actor = assert(KRF.ActorRuntime.RegisterActor(model))
	local movement = (actor :: KRF.Actor):GetController("MovementController") :: KRF.MovementController

	task.wait(0.5)

	local serverMotion =
		assert(movement:TargetVelocity({ velocity = Vector3.xAxis * 8, maxForce = root.AssemblyMass * 2000 }))

	task.wait(0.5)
	assert(serverConstraints() == 1 and root.AssemblyLinearVelocity.X > 5, "Server-owned NPC must use server physics")
	serverMotion:Release()
	local before: number = root.AssemblyLinearVelocity.X
	assert(movement:ApplyImpulse(Vector3.xAxis * root.AssemblyMass * 10))
	task.wait(0.2)
	assert(math.abs(root.AssemblyLinearVelocity.X - before - 10) < 1, "Server NPC impulse must apply once")

	root:SetNetworkOwner(first)
	assert(movement:ApplyImpulse(Vector3.zero))
	task.wait(0.5)
	assert(root:GetNetworkOwner() == first, "Movement must preserve game-assigned NPC ownership")

	local clientMotion =
		assert(movement:TargetVelocity({ velocity = Vector3.xAxis * 12, maxForce = root.AssemblyMass * 2000 }))

	task.wait(0.7)

	local moving = awaitSamples(function(observed)
		return observed[first].constraints == 1
			and root.AssemblyLinearVelocity.X > 8
			and observed[second].velocity.X > 8
	end, "Owner velocity did not replicate to server and observer")

	assert(serverConstraints() == 0, "Client-owned NPC must not create server actuators")
	assert(moving[first].visible and moving[second].visible, "Both clients must install the native ActorView")
	assert(moving[first].movement and not moving[second].movement, "Only the NPC owner may receive movement intent")

	assert(
		not moving[first].private and not moving[second].private,
		"Physics ownership must not grant unrelated private domains"
	)

	assert(
		moving[first].constraints == 1 and moving[second].constraints == 0,
		"Only the owner may create a local actuator"
	)

	assert(
		root.AssemblyLinearVelocity.X > 8 and moving[second].velocity.X > 8,
		`Owner velocity must replicate: server={root.AssemblyLinearVelocity} owner={moving[first].velocity} observer={moving[second].velocity}`
	)

	clientMotion:Release()
	task.wait(0.3)
	before = root.AssemblyLinearVelocity.X
	assert(movement:ApplyImpulse(Vector3.xAxis * root.AssemblyMass * 10))
	task.wait(0.4)

	local impulsed = awaitSamples(function(observed)
		return math.abs(root.AssemblyLinearVelocity.X - before - 10) < 2
			and math.abs(observed[second].velocity.X - before - 10) < 2
	end, "Owner impulse did not replicate once to server and observer")

	assert(
		math.abs(root.AssemblyLinearVelocity.X - before - 10) < 2,
		"Owner impulse must replicate exactly once to server"
	)

	assert(math.abs(impulsed[second].velocity.X - before - 10) < 2, "Owner impulse must replicate to observer")

	local retained =
		assert(movement:TargetVelocity({ velocity = Vector3.xAxis * 14, maxForce = root.AssemblyMass * 2000 }))

	task.wait(0.4)

	awaitSamples(function(observed)
		return math.abs(root.AssemblyLinearVelocity.X - 14) < 1 and math.abs(observed[second].velocity.X - 14) < 2
	end, "Retained velocity must settle before transfer")

	root:SetNetworkOwner(second)
	task.wait(0.5)
	local transferred = sample()

	assert(
		transferred[first].constraints == 0 and transferred[second].constraints == 0,
		"Transfer must drop old sustained motion"
	)

	assert(#movement:GetActiveMotions() == 0, "Transfer must clear authoritative intent")
	assert(not retained:Update({ velocity = Vector3.zero }), "Transferred handle must be invalidated")
	assert(math.abs(root.AssemblyLinearVelocity.X - 14) < 2, "Transfer must not replay an old impulse")
	assert(movement:TargetVelocity({ velocity = Vector3.xAxis * 6, maxForce = root.AssemblyMass * 2000 }))
	task.wait(0.5)
	local reassigned = sample()

	assert(
		reassigned[first].constraints == 0 and reassigned[second].constraints == 1,
		"New motion must execute on the new owner"
	)

	root:SetNetworkOwner(nil)
	task.wait(0.4)
	local unowned = sample()

	assert(
		unowned[first].constraints == 0 and unowned[second].constraints == 0,
		"Returning to server must remove client actuators"
	)

	assert(movement:TargetVelocity({ velocity = Vector3.xAxis * 4, maxForce = root.AssemblyMass * 2000 }))
	assert(serverConstraints() == 1, "Server must resume physical execution")
	KRF.ActorRuntime.UnregisterActor(actor :: KRF.Actor)
	task.wait(0.3)
	local removed = sample()

	assert(
		serverConstraints() == 0 and not removed[first].visible and not removed[second].visible,
		"Teardown must remove native views and physics"
	)
end)

if actor then
	KRF.ActorRuntime.UnregisterActor(actor)
end

model:Destroy()

for _, character in characters do
	character:Destroy()
end

control:Destroy()
StudioTestService:EndTest({ success = success, reason = if success then nil else tostring(failure) })
