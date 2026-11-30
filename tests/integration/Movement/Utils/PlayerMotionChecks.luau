--!strict
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local KRF = require(ReplicatedStorage.Packages.KRF)

local PlayerMotionChecks = {}

export type OwnershipResult = { player: string, ownerImpulseDeltaX: number, prediction: { any } }

function PlayerMotionChecks.Run(control: RemoteEvent, ready: { [Player]: boolean }): { OwnershipResult }
	local results: { OwnershipResult } = {}

	local deadline: number = os.clock() + 30

	while #Players:GetPlayers() < 2 or not ready[Players:GetPlayers()[1]] or not ready[Players:GetPlayers()[2]] do
		assert(os.clock() < deadline, "Two clients did not become ready")
		task.wait(0.1)
	end

	for index: number, player: Player in Players:GetPlayers() do
		-- Use a real Character with fixed welded topology and mass. Avatar appearance
		-- loading and animation must not replace assemblies during a primitive check.
		local character: Model = Instance.new("Model")
		character.Name = player.Name

		local root: Part = Instance.new("Part")
		root.Name = "HumanoidRootPart"
		root.Size = Vector3.new(2, 2, 2)
		root.RootPriority = 127
		root.Position = Vector3.new(index * 25, 15000, -100)
		root.Parent = character

		local head: Part = Instance.new("Part")
		head.Name = "Head"
		head.Size = Vector3.new(2, 2, 2)
		head.Position = root.Position + Vector3.new(0, 3, 0)
		head.Parent = character

		local weld: WeldConstraint = Instance.new("WeldConstraint")
		weld.Part0 = root
		weld.Part1 = head
		weld.Parent = head

		local humanoid: Humanoid = Instance.new("Humanoid")
		humanoid.RequiresNeck = false
		humanoid.PlatformStand = true
		humanoid.Parent = character
		character.PrimaryPart = root
		character.Parent = workspace
		player.Character = character
		root:SetNetworkOwnershipAuto()
		local ownershipDeadline: number = os.clock() + 5

		while root:GetNetworkOwner() ~= player and os.clock() < ownershipDeadline do
			task.wait()
		end

		assert(root:GetNetworkOwner() == player, "Automatic ownership must assign the Character to its player")
		local actor: KRF.Actor?, reason: string? = KRF.ActorRuntime.RegisterActor(character)
		assert(actor, reason)
		local movement = actor:GetController("MovementController") :: KRF.MovementController
		local token: number = 0

		local function sample(mode: string?, rtt: number?): (Vector3, Vector3, number, any)
			token += 1
			local position: Vector3? = nil
			local velocity: Vector3? = nil
			local count: number = -1
			local metrics: any = nil

			local connection: RBXScriptConnection = control.OnServerEvent:Connect(
				function(
					sender: Player,
					received: any,
					point: Vector3,
					speed: Vector3,
					actuators: number,
					measurement: any
				)
					if sender == player and received == token then
						position, velocity, count = point, speed, actuators
						metrics = measurement
					end
				end
			)

			control:FireClient(player, token, mode, rtt)
			local timeout: number = os.clock() + 5

			while position == nil and os.clock() < timeout do
				task.wait()
			end

			connection:Disconnect()
			assert(position and velocity, "Owner client did not report physics")

			if mode ~= "Unowned" then
				assert(root:GetNetworkOwner() == player, "Fixture lost client network ownership")
			end

			return position, velocity, count, metrics
		end

		local success: boolean, failure: any = pcall(function()
			local _, _, initialCount: number = sample()
			assert(initialCount == 0, "Owner must observe the Character before motion creation")

			local velocity: KRF.VelocityMotionHandle? =
				movement:TargetVelocity({ velocity = Vector3.new(10, 5, 0), maxForce = root.AssemblyMass * 2000 })

			assert(velocity, "Velocity handle must be created")
			task.wait(1)
			local _, speed: Vector3, count: number = sample()

			assert(
				count == 1 and speed.X > 5 and speed.Y > 1,
				"Server velocity constraint was not effective on its owner client"
			)

			velocity:Release()
			task.wait(0.2)
			local _, beforeForce: Vector3, beforeForceCount: number = sample()
			assert(beforeForceCount == 0, "Owner must remove velocity before the force check")

			local force: KRF.ForceMotionHandle? =
				movement:ApplyForce({ force = Vector3.yAxis * root.AssemblyMass * (workspace.Gravity + 40) })

			assert(force, "Force handle must be created")
			task.wait(0.3)
			local _, forceStart: Vector3, forceStartCount: number = sample()
			assert(forceStartCount == 1, "Owner must install force before measuring acceleration")
			task.wait(0.6)
			local _, accelerated: Vector3, forceCount: number = sample()

			assert(
				accelerated.Y > forceStart.Y + 5 and forceCount == 1,
				`Owner force failed: before={beforeForce} after={accelerated} nativeCount={forceCount} active={#movement:GetActiveMotions()} mass={root.AssemblyMass} state={humanoid:GetState().Name} position={root.Position}`
			)

			force:Release()
			local position: Vector3 = sample()
			local target: Vector3 = position + Vector3.new(0, 10, 0)

			local hold: KRF.PositionMotionHandle? =
				movement:HoldPosition({ position = target, maxForce = root.AssemblyMass * 3000, responsiveness = 30 })

			assert(hold, "Position handle must be created")
			task.wait(1)
			local held: Vector3, _heldSpeed: Vector3, heldCount: number = sample()

			assert(
				heldCount == 1 and (held - target).Magnitude < 2,
				"Server hold was not effective on its owner client"
			)

			hold:Release()
			task.wait(0.2)
			local _, beforeClientImpulse: Vector3, beforeCount: number = sample()
			assert(beforeCount == 0, "Owner must remove sustained actuators before the impulse check")

			local applied: boolean, impulseReason: string? =
				movement:ApplyImpulse(Vector3.xAxis * root.AssemblyMass * 20)

			assert(applied, impulseReason)
			task.wait(0.2)
			local _, impulseSpeed: Vector3, impulseCount: number = sample()
			local clientDelta: number = impulseSpeed.X - beforeClientImpulse.X
			assert(impulseCount == 0 and clientDelta > 10, `Owner impulse missing: delta={clientDelta}`)

			for _, child in root:GetChildren() do
				assert(
					not (child:IsA("Constraint") and child.Name == "KRF_Motion"),
					"Server created a second player actuator"
				)
			end

			local retained =
				assert(movement:ApplyForce({ force = Vector3.yAxis * root.AssemblyMass * workspace.Gravity }))

			task.wait(0.2)
			root:SetNetworkOwner(nil)
			task.wait(0.4)
			local _, _, suspended = sample("Unowned")
			assert(suspended == 0, "Owner failed to suspend after ownership loss")
			root:SetNetworkOwner(player)
			task.wait(0.4)
			local _, _, recovered = sample()
			assert(recovered == 1, "Current sustained intent failed to recover after ownership restoration")
			task.wait(0.2)
			local measurements: { any } = {}

			for _, rtt: number in { 50, 100, 200 } do
				local _, _, predictedCount, predicted = sample("Dash", rtt)
				assert(predictedCount == 1, "Dash changed the independent sustained actuator count")

				assert(
					predicted and predicted.firstPhysicsMs >= 0 and predicted.firstPhysicsMs < 125,
					"Predicted dash missed the next usable local step budget"
				)

				assert(predicted.measuredRttMs >= rtt * 0.7, "Configured latency did not produce measured RTT")

				assert(
					predicted.velocityDelta > 4 and predicted.velocityDelta < 12,
					"Predicted dash missing or applied twice"
				)

				local _, _, baselineCount, baseline = sample("DashBaseline", rtt)
				assert(baselineCount == 1, "Baseline dash duplicated or removed an independent actuator")

				assert(
					baseline
						and baseline.firstPhysicsMs >= 0
						and baseline.velocityDelta > 4
						and baseline.velocityDelta < 12,
					"Unpredicted dash did not execute exactly once: "
						.. game:GetService("HttpService"):JSONEncode(baseline)
				)

				table.insert(measurements, { configuredRttMs = rtt, predicted = predicted, baseline = baseline })
			end

			retained:Release()
			table.insert(results, { player = player.Name, ownerImpulseDeltaX = clientDelta, prediction = measurements })

			KRF.ActorRuntime.UnregisterActor(actor)
			task.wait(0.2)
			local _, _, remaining: number = sample()
			assert(remaining == 0, "Owner client retained actuators after Actor teardown")
		end)

		KRF.ActorRuntime.UnregisterActor(actor)
		character:Destroy()
		assert(success, tostring(failure))
	end

	return results
end

return PlayerMotionChecks
