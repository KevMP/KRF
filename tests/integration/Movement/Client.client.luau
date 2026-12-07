--!strict
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local control: RemoteEvent = ReplicatedStorage:WaitForChild("MovementTestControl") :: RemoteEvent
local player: Player = Players.LocalPlayer
local KRF = require(ReplicatedStorage.Packages.KRF)
local ClientTypes = require(ReplicatedStorage.Packages.KRF.client.types)
local Native = require(ReplicatedStorage.Packages.KRF.client.Networking.utils.NativeClientDependencies)
local delaySeconds: number = 0
local predictionEnabled: boolean = true
local nextSend: number = 0
local nextReceive: number = 0

local function delivery(previous: number): number
	return math.max(previous + 0.0001, os.clock() + delaySeconds + math.random(-3, 3) / 1000)
end

local dependencies = table.clone(Native)

dependencies.DiscoverTransport = function(deadline: number): (ClientTypes.ClientTransport?, string?)
	local transport, reason = Native.DiscoverTransport(deadline)

	if not transport then
		return nil, reason
	end

	local wrapped = table.clone(transport)

	wrapped.SendReliable = function(payload)
		if delaySeconds == 0 then
			transport.SendReliable(payload)
		else
			nextSend = delivery(nextSend)
			task.delay(math.max(0, nextSend - os.clock()), transport.SendReliable, payload)
		end
	end

	wrapped.ConnectReliable = function(callback)
		return transport.ConnectReliable(function(payload)
			if delaySeconds == 0 then
				callback(payload)
			else
				nextReceive = delivery(nextReceive)
				task.delay(math.max(0, nextReceive - os.clock()), callback, payload)
			end
		end)
	end

	return wrapped, nil
end

KRF.Client._SetDependenciesForTests(dependencies)

local configured: ClientTypes.ClientInitConfig = {
	actionRequestSchemas = require(ReplicatedStorage.MovementSchemas),
	actionPredictionPolicies = { Dash = {} },
	movementPredictions = {
		Dash = {
			predict = function(ctx): KRF.MotionSpec?
				if not predictionEnabled then
					return nil
				end

				return { kind = "Impulse", impulse = Vector3.xAxis * ctx.parameters.impulse }
			end,
		},
	},
}

local initialized, failure = KRF.Client.Init(configured)
assert(initialized, if failure then failure.reason else "Client startup failed")

local function countConstraints(root: BasePart): number
	local count: number = 0

	for _, child: Instance in root:GetChildren() do
		if child:IsA("Constraint") and child.Name == "KRF_Motion" then
			count += 1
		end
	end

	return count
end

control.OnClientEvent:Connect(function(token: number, mode: string?, rtt: number?, npc: Model?)
	if mode == "NPC" and npc then
		local npcRoot: BasePart? = npc.PrimaryPart

		if npcRoot then
			local view: KRF.ActorView? = KRF.ActorViewRegistry.GetActorViewByModel(npc)

			control:FireServer(token, npcRoot.Position, npcRoot.AssemblyLinearVelocity, countConstraints(npcRoot), {
				visible = view ~= nil,
				movement = view ~= nil and view:GetDomain("KRF.Movement") ~= nil,
				private = view ~= nil and view:GetDomain("Game.Private") ~= nil,
			})
		end

		return
	end

	local character: Model? = player.Character
	local root: BasePart? = if character then character:FindFirstChild("HumanoidRootPart") :: BasePart? else nil

	if root then
		if mode == "Dash" or mode == "DashBaseline" then
			predictionEnabled = mode == "Dash"
			delaySeconds = 0
			local actor = KRF.ActorViewRegistry.GetActorViewByModel(character :: Model)
			assert(actor, "Owner Character ActorView missing")
			-- Calibrate the same real Action path before injecting transport delay.
			local warmStart: number = os.clock()
			local warmRtt: number? = nil

			local warmConnection = KRF.ClientActionRuntime.OnActionRequest:Connect(function(fact)
				if fact.kind == "RequestOutcome" and fact.operation == "Start" then
					warmRtt = os.clock() - warmStart
				end
			end)

			local wasEnabled: boolean = predictionEnabled
			predictionEnabled = false
			assert(KRF.ClientActionRuntime.RequestAction(actor, "Dash", { impulse = 0 }))

			repeat
				task.wait()
			until warmRtt ~= nil or os.clock() - warmStart > 3

			warmConnection:Disconnect()
			assert(warmRtt, "Calibration Action result missing")
			predictionEnabled = wasEnabled
			delaySeconds = math.max(0, ((rtt or 0) / 1000 - warmRtt) / 2)

			local before: number = root.AssemblyLinearVelocity.X
			local originX: number = root.Position.X
			local start: number = os.clock()
			local outcome: number? = nil

			local connection = KRF.ClientActionRuntime.OnActionRequest:Connect(function(fact)
				if fact.kind == "RequestOutcome" and fact.operation == "Start" then
					outcome = os.clock()
				end
			end)

			assert(KRF.ClientActionRuntime.RequestAction(actor, "Dash", { impulse = root.AssemblyMass * 8 }))
			local first: number? = nil
			local peak: number = before
			local deadline: number = os.clock() + 2

			repeat
				game:GetService("RunService").PostSimulation:Wait()
				local speed: number = root.AssemblyLinearVelocity.X
				peak = math.max(peak, speed)

				if not first and speed > before + 3 then
					first = os.clock()
				end
			until (outcome ~= nil and os.clock() > outcome + 0.4) or os.clock() >= deadline

			connection:Disconnect()

			control:FireServer(token, root.Position, root.AssemblyLinearVelocity, countConstraints(root), {
				firstPhysicsMs = if first then (first - start) * 1000 else -1,
				measuredRttMs = if outcome then (outcome - start) * 1000 else -1,
				velocityDelta = peak - before,
				finalSpeed = root.AssemblyLinearVelocity.X,
				beforeSpeed = before,
				elapsedMs = (os.clock() - start) * 1000,
				displacementX = root.Position.X - originX,
				actuatorCount = countConstraints(root),
			})

			delaySeconds = 0

			return
		end

		local constraints: number = countConstraints(root)

		control:FireServer(token, root.Position, root.AssemblyLinearVelocity, constraints)
	end
end)

control:FireServer("Ready")
