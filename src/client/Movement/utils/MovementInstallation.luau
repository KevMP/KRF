--!strict
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Types = require(script.Parent.Parent.types)
local ActorTypes = require(script.Parent.Parent.Parent.Actor.types)
local ActionTypes = require(script.Parent.Parent.Parent.Action.types)
local NetworkingTypes = require(script.Parent.Parent.Parent.Networking.types)
local SignalTypes = require(script.Parent.Parent.Parent.Parent.shared.Signal.types)
local Shared = require(script.Parent.Parent.Parent.Parent.shared.Movement.types)
local Physics = require(script.Parent.Parent.Parent.Parent.shared.Movement.utils.MotionRuntime)
local Projection = require(script.Parent.Parent.Parent.Parent.shared.Movement.utils.MotionProjection)

local Actors: ActorTypes.ActorViewRegistryOwner =
	require(script.Parent.Parent.Parent.Actor.utils.ActorViewRegistryState)

local Reconciliation = require(script.Parent.MovementReconciliation)
local State = require(script.Parent.MovementRuntimeState)
local Prediction = require(script.Parent.MovementPrediction)

type Entry = {
	actor: ActorTypes.ActorView,
	model: Model?,
	character: boolean,
	physical: Physics.Runtime,
	reconciliation: Reconciliation.Runtime,
	projection: Shared.MotionProjection?,
	connections: { SignalTypes.Connection },
	step: (() -> ())?,
	disconnectDomain: () -> (),
	minimumEpoch: number,
}

local Installation = {}

function Installation.Install(
	catalog: Types.MovementPredictions,
	prediction: ActionTypes.ActionPredictionCoordinator?,
	readiness: NetworkingTypes.ActorViewStateReadinessSource?,
	localPlayer: Player?,
	observeSimulation: ((() -> ()) -> () -> ())?
): () -> ()
	local entries: { [ActorTypes.ActorView]: Entry } = {}
	local active: boolean = true
	local player: Player? = localPlayer or Players.LocalPlayer

	if player == nil then
		return function() end
	end

	local ownerPlayer: Player = player

	local observeStep = observeSimulation
		or function(callback: () -> ()): () -> ()
			local connection = RunService.PreSimulation:Connect(function(_deltaTime: number)
				callback()
			end)

			return function()
				connection:Disconnect()
			end
		end

	local modelWatches: { [ActorTypes.ActorView]: SignalTypes.Connection } = {}
	local stopAdded: () -> () = function() end
	local stopRemoved: () -> () = function() end
	local stopPrediction: () -> () = function() end
	local characterChanged: RBXScriptConnection? = nil
	local installedFacade: Types.ClientMovementRuntime? = nil

	local function report(reason: string): ()
		warn("[Movement] " .. reason)
	end

	local function eligible(actor: ActorTypes.ActorView): boolean
		return active
			and actor:IsAvailable()
			and Actors.IsCurrent(actor)
			and not Actors.IsInvalidating(actor)
			and actor:GetModel() ~= nil
	end

	local function detach(actor: ActorTypes.ActorView): ()
		local entry = entries[actor]

		if not entry then
			return
		end

		entries[actor] = nil

		if entry.step then
			entry.step()
		end

		for _, connection in entry.connections do
			connection:Disconnect()
		end

		entry.disconnectDomain()

		entry.reconciliation:Destroy()
		entry.physical:Destroy()
	end

	local function wake(entry: Entry): ()
		if entry.step or not entry.reconciliation:HasWork() then
			return
		end

		entry.step = observeStep(function()
			entry.reconciliation:Step()

			if not entry.reconciliation:HasWork() and entry.step then
				entry.step()
				entry.step = nil
			end
		end)
	end

	local function attach(actor: ActorTypes.ActorView): Entry?
		if not eligible(actor) then
			return nil
		end

		local existing = entries[actor]

		if existing then
			return existing
		end

		local current: Entry? = nil

		local function canExecute(root: BasePart?): boolean
			local entry: Entry? = current

			if
				not entry
				or not eligible(actor)
				or entry.model ~= actor:GetModel()
				or not entry.projection
				or entry.projection.ownerId ~= ownerPlayer.UserId
				or not entry.projection.ready
				or (readiness and not readiness:IsStateReady(actor))
			then
				return false
			end

			if root == nil then
				root = entry.physical:Resolve()
			end

			if root == nil then
				return false
			end

			-- ReceiveAge is a simulator hint, not a client proof of ownership. Pair it
			-- with server-verified assignment; the engine still decides actual simulation.
			local success: boolean, age: any = pcall(function()
				return (root :: any).ReceiveAge
			end)

			return success and age == 0
		end

		local function selectRoot(model: Model): BasePart?
			local selected: BasePart? = nil

			for _, child in model:GetDescendants() do
				if child:IsA("BasePart") and child:GetAttribute("KRF_MotionActor") == actor:GetId() then
					if selected then
						return nil
					end

					selected = child
				end
			end

			return selected
		end

		local physical: Physics.Runtime = Physics.new(actor:GetModel(), canExecute, true, selectRoot)

		local reconciliation: Reconciliation.Runtime = Reconciliation.new(actor:GetId(), {
			Now = function()
				return workspace:GetServerTimeNow()
			end,
			CanExecute = function()
				return canExecute(nil)
			end,
			ApplyImpulse = function(impulse)
				return physical:AttemptImpulse(impulse)
			end,
			Create = function(spec)
				local options: any = table.clone(spec)
				options.kind = nil

				return physical:Create(spec.kind :: Shared.MotionKind, options)
			end,
			Report = report,
		})

		local entry: Entry = {
			actor = actor,
			model = actor:GetModel(),
			character = actor:GetModel() == ownerPlayer.Character,
			physical = physical,
			reconciliation = reconciliation,
			projection = nil,
			minimumEpoch = 0,
			disconnectDomain = function() end,
			connections = {},
			step = nil,
		}

		current = entry
		entries[actor] = entry

		local function refresh(): ()
			local domain = actor:GetDomain("KRF.Movement")
			local decoded: Shared.MotionProjection? = if domain then Projection.Decode(domain:GetState()) else nil

			if decoded and decoded.epoch < entry.minimumEpoch then
				decoded = nil
			end

			entry.projection = decoded

			if decoded then
				reconciliation:Install(decoded)
			end

			if not decoded or not decoded.ready then
				physical:Clear()
			end

			reconciliation:Step()

			wake(entry)
		end

		local boundDomain: ActorTypes.DomainView? = nil
		local domainConnection: SignalTypes.Connection? = nil

		local function bindDomain(): ()
			local domain = actor:GetDomain("KRF.Movement")

			if domain ~= boundDomain then
				if domainConnection then
					domainConnection:Disconnect()
				end

				boundDomain = domain
				domainConnection = if domain then domain.OnChanged:Connect(refresh) else nil
			end

			refresh()
		end

		table.insert(
			entry.connections,
			actor.OnModelChanged:Connect(function()
				physical:Destroy()
				entry.model = actor:GetModel()
				physical = Physics.new(entry.model, canExecute, true, selectRoot)
				entry.physical = physical
				reconciliation:Suspend()
				bindDomain()
			end)
		)

		table.insert(
			entry.connections,
			actor.OnDomainsChanged:Connect(function()
				bindDomain()
			end)
		)

		entry.disconnectDomain = function()
			if domainConnection then
				domainConnection:Disconnect()
				domainConnection = nil
			end
		end

		bindDomain()

		return entry
	end

	local function localPhysics(actor: ActorTypes.ActorView): (Physics.Runtime?, string?)
		local entry = if actor:GetModel() == ownerPlayer.Character then attach(actor) else nil

		if not entry then
			return nil, "MovementLocalCharacterRequired"
		end

		return entry.physical, nil
	end

	local function shutdown(): ()
		if not active then
			return
		end

		active = false

		for _, connection in modelWatches do
			connection:Disconnect()
		end

		table.clear(modelWatches)

		if State.Get() == installedFacade then
			State.Install(nil)
		end

		stopAdded()
		stopRemoved()

		stopPrediction()

		if characterChanged then
			characterChanged:Disconnect()
		end

		for actor in entries do
			detach(actor)
		end
	end

	local success: boolean, setupFailure: any = pcall(function()
		installedFacade = table.freeze({
			ApplyImpulse = function(actor, impulse)
				local physical, reason = localPhysics(actor)

				if not physical then
					return false, reason
				end

				return physical:ApplyImpulse(impulse)
			end,
			TargetVelocity = function(
				actor: ActorTypes.ActorView,
				options: Shared.VelocityMotionOptions
			): (Shared.VelocityMotionHandle?, string?)
				local physical, reason = localPhysics(actor)

				if not physical then
					return nil, reason
				end

				return physical:Create("Velocity", options)
			end,
			ApplyForce = function(
				actor: ActorTypes.ActorView,
				options: Shared.ForceMotionOptions
			): (Shared.ForceMotionHandle?, string?)
				local physical, reason = localPhysics(actor)

				if not physical then
					return nil, reason
				end

				return physical:Create("Force", options)
			end,
			HoldPosition = function(
				actor: ActorTypes.ActorView,
				options: Shared.PositionMotionOptions
			): (Shared.PositionMotionHandle?, string?)
				local physical, reason = localPhysics(actor)

				if not physical then
					return nil, reason
				end

				return physical:Create("Position", options)
			end,
		}) :: Types.ClientMovementRuntime

		State.Install(installedFacade)

		local function watchView(actor: ActorTypes.ActorView): ()
			if not modelWatches[actor] then
				modelWatches[actor] = actor.OnModelChanged:Connect(function()
					attach(actor)
				end)
			end

			attach(actor)
		end

		stopAdded = Actors.ObserveInstallation(watchView)

		stopRemoved = Actors.ObserveInvalidation(function(actor)
			detach(actor)

			if modelWatches[actor] then
				modelWatches[actor]:Disconnect()
				modelWatches[actor] = nil
			end
		end)

		stopPrediction = Prediction.Install(catalog, prediction, {
			Acquire = function(actor)
				local entry = if actor:GetModel() == ownerPlayer.Character then attach(actor) else nil

				return if entry then entry.reconciliation else nil
			end,
			Find = function(actor)
				local entry = if actor:GetModel() == ownerPlayer.Character then entries[actor] else nil

				return if entry then entry.reconciliation else nil
			end,
			IsCurrent = function(actor, runtime)
				return active
					and eligible(actor)
					and actor:GetModel() == ownerPlayer.Character
					and entries[actor] ~= nil
					and entries[actor].reconciliation == runtime
			end,
			Wake = function(actor)
				local entry = entries[actor]

				if entry then
					wake(entry)
				end
			end,
			Report = report,
		})

		characterChanged = ownerPlayer:GetPropertyChangedSignal("Character"):Connect(function()
			for actor, entry in entries do
				if entry.character and actor:GetModel() ~= ownerPlayer.Character then
					if entry.projection then
						entry.minimumEpoch = entry.projection.epoch + 1
					end

					entry.projection = nil
					entry.reconciliation:Suspend()
					entry.physical:Clear()
				end

				entry.character = actor:GetModel() == ownerPlayer.Character
			end

			for _, actor in Actors.GetAllActorViews() do
				attach(actor)
			end
		end)

		for _, actor in Actors.GetAllActorViews() do
			watchView(actor)
		end
	end)

	if not success then
		shutdown()
		error(setupFailure, 0)
	end

	return shutdown
end

return table.freeze(Installation)
