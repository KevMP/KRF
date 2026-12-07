--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local JestGlobals = require(ReplicatedStorage.DevPackages.JestGlobals)
local it = JestGlobals.it
local expect = JestGlobals.expect
local KRF = ReplicatedStorage.Packages.KRF
local Types = require(KRF.client.Actor.types)
local Shared = require(KRF.shared.Movement.types)
local Actors = require(KRF.client.Actor.utils.ActorViewRegistryState)
local ActorView = require(KRF.client.Actor.ActorView)
local DomainView = require(KRF.client.Actor.DomainView)
local Signal = require(KRF.shared.Signal.SignalModule)
local Projection = require(KRF.shared.Movement.utils.MotionProjection)
local Installation = require(KRF.client.Movement.utils.MovementInstallation)
local Runtime = require(KRF.client.Movement.ClientMovementRuntime)
local Actuator = require(KRF.shared.Movement.utils.MotionActuator)
local ActionTypes = require(KRF.client.Action.types)
local PayloadCodec = require(KRF.shared.ActionRequest.utils.ActionPayloadCodec)
local PredictionUtils = require(script.Parent.Utils.PresentationPredictionTestUtils)

local stops: { () -> () } = {}
local models: { Model } = {}
local owners: { Types.ActorViewOwner } = {}

JestGlobals.afterEach(function()
	for _, stop in stops do
		stop()
	end

	table.clear(stops)
	Actors.Reset()

	for _, owner in owners do
		owner:Destroy()
	end

	for _, model in models do
		model:Destroy()
	end

	table.clear(owners)
	table.clear(models)
end)

local function fixture(initialModel: boolean?)
	local model: Model = Instance.new("Model")

	local root: Part = Instance.new("Part")
	root.Name = "Root"
	root.Parent = model
	model.PrimaryPart = root
	model.Parent = workspace
	root:SetAttribute("KRF_MotionActor", "actor")
	table.insert(models, model)

	local state: Shared.MotionProjection =
		{ epoch = 1, revision = 1, ownerId = 42, ready = true, active = {}, impulses = {} }

	local domain: Types.DomainViewOwner = assert(DomainView.new("KRF.Movement", Projection.Encode(state), {}))

	local owner: Types.ActorViewOwner =
		assert(ActorView.new("actor", if initialModel == false then nil else model, { ["KRF.Movement"] = domain }))

	table.insert(owners, owner)
	assert(Actors.Install(owner.view))
	local characterChanged = Signal.new()

	local player: Player = {
		UserId = 42,
		Character = model,
		GetPropertyChangedSignal = function()
			return characterChanged
		end,
	} :: any

	local revision: number = 1

	return {
		model = model,
		root = root,
		owner = owner,
		domain = domain,
		player = player,
		changed = characterChanged,
		publish = function(
			active: { Shared.MotionOperation }?,
			impulses: { Shared.MotionOperation }?,
			epoch: number?,
			ownerId: number?
		): ()
			revision += 1
			local previous = domain.view:GetState()

			local current = Projection.Encode({
				epoch = epoch or 1,
				revision = revision,
				ownerId = ownerId or 42,
				ready = true,
				active = active or {},
				impulses = impulses or {},
			})

			domain:InstallState(current)
			domain:NotifyChanged({ previous = previous, current = current, source = "Commit" })
		end,
	}
end

it("exposes a frozen local facade and rejects calls before startup and on other or retired views", function()
	local test = fixture()
	expect(table.isfrozen(Runtime)).toBe(true)
	local success, reason = Runtime.ApplyImpulse(test.owner.view, Vector3.xAxis)
	expect(success).toBe(false)
	expect(reason).toBe("ClientNotReady")
	local stop = Installation.Install({}, nil, nil, test.player)
	table.insert(stops, stop)
	local other = assert(ActorView.new("other", nil, {}))
	table.insert(owners, other)
	assert(Actors.Install(other.view))
	local handle, failure = Runtime.ApplyForce(other.view, { force = Vector3.yAxis })
	expect(handle).toBeNil()
	expect(failure).toBe("MovementLocalCharacterRequired")
	Actors.Remove(test.owner.view)
	local retired, retiredReason = Runtime.ApplyImpulse(test.owner.view, Vector3.xAxis)
	expect(retired).toBe(false)
	expect(retiredReason).toBe("MovementLocalCharacterRequired")
	stop()
	expect((Runtime.TargetVelocity(test.owner.view, { velocity = Vector3.xAxis, maxForce = 100 }))).toBeNil()
	expect((Runtime.ApplyForce(test.owner.view, { force = Vector3.xAxis }))).toBeNil()
	expect((Runtime.HoldPosition(test.owner.view, { position = Vector3.zero, maxForce = 100 }))).toBeNil()
end)

it("runs all direct primitives locally with independent handles and no authoritative state changes", function()
	local test = fixture()
	table.insert(stops, Installation.Install({}, nil, nil, test.player))
	expect((Runtime.ApplyImpulse(test.owner.view, Vector3.xAxis))).toBe(true)
	local velocity = assert(Runtime.TargetVelocity(test.owner.view, { velocity = Vector3.xAxis, maxForce = 100 }))
	local force = assert(Runtime.ApplyForce(test.owner.view, { force = Vector3.yAxis }))
	local position = assert(Runtime.HoldPosition(test.owner.view, { position = test.root.Position, maxForce = 100 }))
	expect(#test.root:GetChildren()).toBe(6)
	expect(velocity:Update({ maxForce = 200 })).toBe(true)
	force:Release()
	position:Release()
	velocity:Release()
	expect(#test.root:GetChildren()).toBe(0)
	expect(#test.domain.view:GetState().active).toBe(0)
end)

it(
	"recovers current sustained intent through Model stream-out and domain membership changes without replaying impulses",
	function()
		local test = fixture()
		table.insert(stops, Installation.Install({}, nil, nil, test.player))
		local now: number = workspace:GetServerTimeNow()

		test.publish({ { id = 1, revision = 1, createdAt = now, spec = { kind = "Force", force = Vector3.yAxis } } }, {
			{
				id = 2,
				revision = 1,
				createdAt = now,
				spec = { kind = "Impulse", impulse = Vector3.xAxis * test.root.AssemblyMass * 5 },
			},
		})

		expect(#test.root:GetChildren()).toBe(2)
		local speed: number = test.root.AssemblyLinearVelocity.X
		test.owner:NotifyDomainsChanged({ added = { "Game.Unrelated" }, removed = {} })
		expect(test.root.AssemblyLinearVelocity.X).toBe(speed)
		test.owner:InstallModel(nil)
		test.owner:NotifyModelChanged(test.model, nil)
		expect(#test.root:GetChildren()).toBe(0)
		test.owner:InstallModel(test.model)
		test.owner:NotifyModelChanged(nil, test.model)
		task.wait()
		expect(#test.root:GetChildren()).toBe(2)
		expect(math.abs(test.root.AssemblyLinearVelocity.X - speed) < 1).toBe(true)
		test.publish()
		expect(#test.root:GetChildren()).toBe(0)
	end
)

it("attaches a previously streamed-out local Actor when its Model becomes available", function()
	local test = fixture(false)
	table.insert(stops, Installation.Install({}, nil, nil, test.player))
	test.owner:InstallModel(test.model)
	test.owner:NotifyModelChanged(nil, test.model)
	local handle = assert(Runtime.ApplyForce(test.owner.view, { force = Vector3.yAxis }))

	test.player.Character = nil
	test.changed:Fire()
	task.wait()
	expect(#test.root:GetChildren()).toBe(0)
	expect((handle:Update({ force = Vector3.zero }))).toBe(false)
end)

it("fences reassociation until a newer owner epoch and rejects unavailable or ambiguous physical roots", function()
	local test = fixture()
	local ready: boolean = false

	local readiness = {
		IsStateReady = function()
			return ready
		end,
	} :: any

	table.insert(stops, Installation.Install({}, nil, readiness, test.player))
	local denied, reason = Runtime.ApplyImpulse(test.owner.view, Vector3.xAxis)
	expect(denied).toBe(false)
	expect(reason).toBe("MotionOwnershipUnavailable")
	ready = true
	test.publish(nil, nil, 1, 43)
	expect((Runtime.ApplyForce(test.owner.view, { force = Vector3.yAxis }))).toBeNil()
	test.publish()
	local duplicate: Part = Instance.new("Part")
	duplicate:SetAttribute("KRF_MotionActor", "actor")
	duplicate.Parent = test.model
	expect((Runtime.TargetVelocity(test.owner.view, { velocity = Vector3.xAxis, maxForce = 100 }))).toBeNil()
	expect((Runtime.HoldPosition(test.owner.view, { position = Vector3.zero, maxForce = 100 }))).toBeNil()
	duplicate:Destroy()
	local force = assert(Runtime.ApplyForce(test.owner.view, { force = Vector3.yAxis }))
	force:Release()
	test.player.Character = nil
	test.changed:Fire()
	test.player.Character = test.model
	test.changed:Fire()
	test.publish(nil, nil, 1)
	expect((Runtime.ApplyForce(test.owner.view, { force = Vector3.yAxis }))).toBeNil()
	test.publish(nil, nil, 2)
	assert(Runtime.ApplyForce(test.owner.view, { force = Vector3.yAxis })):Release()
end)

it(
	"rebinds movement domain membership and stops simulation observation after the last authoritative release",
	function()
		local test = fixture()
		local frames: { [() -> ()]: boolean } = {}

		local function frame(): ()
			for callback in table.clone(frames) do
				callback()
			end
		end

		table.insert(
			stops,
			Installation.Install({}, nil, nil, test.player, function(callback)
				frames[callback] = true

				return function()
					frames[callback] = nil
				end
			end)
		)

		test.publish({
			{
				id = 1,
				revision = 1,
				createdAt = workspace:GetServerTimeNow(),
				spec = { kind = "Force", force = Vector3.yAxis },
			},
		})

		frame()
		expect((next(frames))).never.toBeNil()
		local change = assert(test.owner:InstallDomains({}))
		test.owner:NotifyDomainsChanged(change)
		expect(#test.root:GetChildren()).toBe(0)
		local restored = assert(test.owner:InstallDomains({ ["KRF.Movement"] = test.domain }))
		test.owner:NotifyDomainsChanged(restored)
		frame()
		expect(#test.root:GetChildren()).toBe(2)
		test.publish()
		frame()
		expect((next(frames))).toBeNil()
		local other = assert(ActorView.new("other", nil, {}))
		table.insert(owners, other)
		assert(Actors.Install(other.view))
		Actors.Remove(other.view)
	end
)

it("installs movement prediction without Presentation and adopts through the shared result facts", function()
	local test = fixture()
	local observations = PredictionUtils.port()

	local core: any = table.clone(observations.port)

	core.Decode = function(payload)
		return PayloadCodec.Decode(payload.payload, payload.encoded)
	end

	core.Estimate = function()
		return "LikelyAllowed"
	end

	local predictions = {
		Fireball = {
			predict = function(): Shared.MotionSpec?
				return { kind = "Force", force = Vector3.xAxis }
			end,
		},
	}

	local stop = Installation.Install(predictions, core :: ActionTypes.ActionPredictionCoordinator, nil, test.player)
	table.insert(stops, stop)

	local start = PredictionUtils.admit(observations, test.owner.view, "Fireball", { aim = 1 })
	task.wait()
	expect(#test.root:GetChildren()).toBe(2)
	PredictionUtils.outcome(observations, test.owner.view, "Fireball", start, "Accepted", 7)

	test.publish({
		{
			id = 1,
			revision = 1,
			createdAt = workspace:GetServerTimeNow(),
			spec = { kind = "Force", force = Vector3.zAxis },
			prediction = { actorId = "actor", actionId = "Fireball", sequenceId = 7 },
		},
	})

	expect(#test.root:GetChildren()).toBe(2)
	local constraint = test.root:FindFirstChildWhichIsA("VectorForce") :: VectorForce
	expect(constraint.Force).toBe(Vector3.zAxis)
	PredictionUtils.admit(observations, test.owner.view, "Dash")
	PredictionUtils.admit(observations, test.owner.view, "Fireball", { aim = 2 })
	Actors.Remove(test.owner.view)
	task.wait()
	expect(#test.root:GetChildren()).toBe(0)
end)

it("rolls back a partial native installation and does not let stale cleanup remove a newer owner", function()
	local test = fixture()
	local mutablePlayer: any = test.player
	local original = test.player.GetPropertyChangedSignal

	mutablePlayer.GetPropertyChangedSignal = function()
		error("NativeCharacterObserverFailure")
	end

	local success = pcall(Installation.Install, {}, nil, nil, test.player, nil)
	expect(success).toBe(false)
	local applied, reason = Runtime.ApplyImpulse(test.owner.view, Vector3.xAxis)
	expect(applied).toBe(false)
	expect(reason).toBe("ClientNotReady")
	mutablePlayer.GetPropertyChangedSignal = original

	local earlier = Installation.Install({}, nil, nil, test.player)
	table.insert(stops, earlier)
	local later = Installation.Install({}, nil, nil, test.player)
	table.insert(stops, later)
	earlier()
	local handle = assert(Runtime.ApplyForce(test.owner.view, { force = Vector3.yAxis }))
	handle:Release()
	Actors.Remove(test.owner.view)
	PredictionUtils.admit(PredictionUtils.port(), test.owner.view, "Dash")
	later()
	later()
end)

it("rolls back the facade when the Actor installation observer capacity is exhausted", function()
	local test = fixture()
	local observers: { () -> () } = {}

	for _ = 1, 64 do
		table.insert(observers, Actors.ObserveInstallation(function() end))
	end

	local success = pcall(Installation.Install, {}, nil, nil, test.player, nil)

	for _, stop in observers do
		stop()
	end

	expect(success).toBe(false)
	local applied, reason = Runtime.ApplyImpulse(test.owner.view, Vector3.xAxis)
	expect(applied).toBe(false)
	expect(reason).toBe("ClientNotReady")
	table.insert(stops, Installation.Install({}, nil, nil, test.player))
	expect((Runtime.ApplyImpulse(test.owner.view, Vector3.xAxis))).toBe(true)
end)

it("rejects every direct sustained primitive on a foreign view and fails closed on ambiguous roots", function()
	local test = fixture()
	table.insert(stops, Installation.Install({}, nil, nil, test.player))
	local other = assert(ActorView.new("foreign", nil, {}))
	table.insert(owners, other)
	assert(Actors.Install(other.view))
	expect((Runtime.TargetVelocity(other.view, { velocity = Vector3.xAxis, maxForce = 100 }))).toBeNil()
	expect((Runtime.HoldPosition(other.view, { position = Vector3.zero, maxForce = 100 }))).toBeNil()
	local duplicate = Instance.new("Part")
	duplicate:SetAttribute("KRF_MotionActor", "actor")
	duplicate.Parent = test.model
	expect((Runtime.ApplyForce(test.owner.view, { force = Vector3.xAxis }))).toBeNil()
	expect(#test.root:GetChildren()).toBe(0)
	duplicate:Destroy()
	test.root:SetAttribute("KRF_MotionActor", nil)
	expect((Runtime.ApplyImpulse(test.owner.view, Vector3.xAxis))).toBe(false)
	test.root:SetAttribute("KRF_MotionActor", "actor")
	expect((Runtime.ApplyImpulse(test.owner.view, Vector3.xAxis))).toBe(true)
end)

it("returns inert cleanup without a local Player and detaches an Actor with no movement domain", function()
	local stop = Installation.Install({}, nil, nil, nil)
	stop()
	local test = fixture()
	local removed = assert(test.owner:InstallDomains({}))
	test.owner:NotifyDomainsChanged(removed)
	table.insert(stops, Installation.Install({}, nil, nil, test.player))
	test.changed:Fire()
	Actors.Remove(test.owner.view)
	expect(#test.root:GetChildren()).toBe(0)
end)

it("ignores prediction admissions for foreign Actors and contains producer invalidation", function()
	local test = fixture()
	local observations = PredictionUtils.port()

	local core: any = table.clone(observations.port)

	core.Decode = function(payload)
		return PayloadCodec.Decode(payload.payload, payload.encoded)
	end

	core.Estimate = function()
		return "LikelyAllowed"
	end

	local predictions = {
		Fireball = {
			predict = function(): Shared.MotionSpec?
				Actors.Remove(test.owner.view)

				return { kind = "Force", force = Vector3.xAxis }
			end,
		},
	}

	table.insert(
		stops,
		Installation.Install(predictions, core :: ActionTypes.ActionPredictionCoordinator, nil, test.player)
	)

	local other = assert(ActorView.new("foreign", nil, {}))
	table.insert(owners, other)
	assert(Actors.Install(other.view))
	PredictionUtils.admit(observations, other.view, "Fireball", { aim = 1 })
	PredictionUtils.admit(observations, other.view, "Dash")
	task.wait()
	expect(#test.root:GetChildren()).toBe(0)
	PredictionUtils.admit(observations, test.owner.view, "Fireball", { aim = 1 })
	task.wait()
	expect(#test.root:GetChildren()).toBe(0)
	expect(Actors.IsCurrent(test.owner.view)).toBe(false)
end)

it(
	"executes authoritative NPC motion only for its projected owner and never replays an impulse after transfer",
	function()
		local test = fixture()
		test.player.Character = nil
		table.insert(stops, Installation.Install({}, nil, nil, test.player))
		local impulses: number = 0
		local original = Actuator.ApplyImpulse

		Actuator.ApplyImpulse = function(root: BasePart, impulse: Vector3): (boolean, string?)
			expect(root).toBe(test.root)
			expect(impulse).toBe(Vector3.xAxis)
			impulses += 1

			return true, nil
		end

		table.insert(stops, function()
			Actuator.ApplyImpulse = original
		end)

		local now: number = workspace:GetServerTimeNow()

		local velocity: Shared.MotionOperation = {
			id = 1,
			revision = 1,
			createdAt = now,
			spec = { kind = "Velocity", velocity = Vector3.xAxis * 10, maxForce = 100 },
		}

		local impulse: Shared.MotionOperation = {
			id = 2,
			revision = 1,
			createdAt = now,
			spec = { kind = "Impulse", impulse = Vector3.xAxis },
		}

		test.publish({ velocity }, { impulse }, 1, 43)
		expect(#test.root:GetChildren()).toBe(0)
		expect(impulses).toBe(0)
		test.publish({ velocity }, { impulse }, 2, 42)
		expect(#test.root:GetChildren()).toBe(2)
		expect(impulses).toBe(1)
		test.owner:NotifyDomainsChanged({ added = {}, removed = {} })
		expect(impulses).toBe(1)
		expect((Runtime.ApplyImpulse(test.owner.view, Vector3.xAxis))).toBe(false)
		test.publish(nil, nil, 3, 43)
		expect(#test.root:GetChildren()).toBe(0)
		test.publish(nil, nil, 4, 42)
		expect(impulses).toBe(1)
	end
)
