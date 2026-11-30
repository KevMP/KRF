--!strict
local ActorTypes = require(script.Parent.Parent.Parent.Actor.types)
local Types = require(script.Parent.Parent.types)
local Shared = require(script.Parent.Parent.Parent.Parent.shared.Movement.types)
local Config = require(script.Parent.Parent.Parent.Parent.shared.Movement.utils.MotionConfig)
local Constants = require(script.Parent.Parent.Parent.Parent.shared.Movement.utils.MotionConstants)
local Observers = require(script.Parent.Parent.Parent.Parent.shared.Signal.PrivateObservers)

export type IntentSource = {
	Now: () -> number,
	OwnerId: () -> number,
	Ready: () -> boolean,
	ValidateActivation: (string, number) -> boolean,
}

type State = {
	actor: ActorTypes.Actor,
	source: IntentSource,
	epoch: number,
	revision: number,
	ownerId: number,
	ready: boolean,
	nextId: number,
	active: { [number]: Shared.MotionOperation },
	impulses: { Shared.MotionOperation },
	markers: { number },
	markerFloor: number,
	window: number,
	updates: number,
	destroyed: boolean,
	retirementReason: string?,
	observers: Observers.Registry<() -> ()>,
}

local Intent = {}
Intent.__index = Intent

export type Runtime = typeof(setmetatable({} :: State, Intent))

function Intent.new(actor: ActorTypes.Actor, source: IntentSource): Runtime
	return setmetatable({
		actor = actor,
		source = source,
		epoch = 1,
		revision = 0,
		ownerId = source.OwnerId(),
		ready = source.Ready(),
		nextId = 0,
		active = {},
		impulses = {},
		markers = {},
		markerFloor = 0,
		window = source.Now(),
		updates = 0,
		destroyed = false,
		retirementReason = nil,
		observers = Observers.new(8, "MotionObserverLimitExceeded") :: Observers.Registry<() -> ()>,
	}, Intent)
end

function Intent.Observe(self: Runtime, callback: () -> ()): () -> ()
	return self.observers.Add(callback)
end

function Intent.Publish(self: Runtime): ()
	self.revision += 1

	for _, entry in self.observers.Snapshot() do
		if entry.active then
			local success: boolean, reason: string? = Observers.Run(entry.callback)

			if not success then
				warn("[Movement] intent committed; publication failed: " .. tostring(reason))
			end
		end
	end
end

function Intent.Refresh(self: Runtime): ()
	if self.destroyed then
		return
	end

	local ownerId: number = self.source.OwnerId()
	local ready: boolean = self.source.Ready()

	if self.destroyed then
		return
	end

	if self.revision >= 9007199254740990 or (ownerId ~= self.ownerId and self.epoch >= 4294967295) then
		self.retirementReason = "MotionIdentityExhausted"
		self:Destroy()

		return
	end

	local changed: boolean = ownerId ~= self.ownerId or ready ~= self.ready

	if ownerId ~= self.ownerId then
		self.ownerId = ownerId
		self.epoch += 1
		table.clear(self.active)
		table.clear(self.impulses)
	end

	self.ready = ready

	if changed then
		self:Publish()
	end
end

function Intent.Budget(self: Runtime): string?
	if self.destroyed then
		return self.retirementReason or "MovementControllerDestroyed"
	end

	self:Refresh()

	if self.destroyed then
		return self.retirementReason or "MovementControllerDestroyed"
	end

	local now: number = self.source.Now()

	if now - self.window >= 1 then
		self.window = now
		self.updates = 0
	end

	if self.updates >= Constants.MAX_UPDATES_PER_SECOND then
		return "MotionRateExceeded"
	end

	if self.nextId >= 4294967295 or self.revision >= 4294967294 then
		return "MotionIdentityExhausted"
	end

	return nil
end

function Intent.Marker(self: Runtime, metadata: any): (Shared.MotionAssociation?, string?)
	if metadata == nil then
		return nil, nil
	end

	if type(metadata) ~= "table" or getmetatable(metadata) ~= nil then
		return nil, "MotionPredictionOriginInvalid"
	end

	for key: any in next, metadata do
		if key ~= "prediction" then
			return nil, "MotionPredictionOriginInvalid"
		end
	end

	local marker: any = rawget(metadata, "prediction")

	if marker == nil then
		return nil, nil
	end

	if type(marker) ~= "table" or getmetatable(marker) ~= nil or rawget(marker, "actor") ~= self.actor then
		return nil, "MotionPredictionOriginInvalid"
	end

	for key: any in next, marker do
		if key ~= "actor" and key ~= "actionId" and key ~= "sequenceId" then
			return nil, "MotionPredictionOriginInvalid"
		end
	end

	local actionId: any = rawget(marker, "actionId")
	local sequenceId: any = rawget(marker, "sequenceId")

	if
		type(actionId) ~= "string"
		or #actionId == 0
		or #actionId > 128
		or type(sequenceId) ~= "number"
		or sequenceId < 1
		or sequenceId > 4294967295
		or sequenceId % 1 ~= 0
	then
		return nil, "MotionPredictionOriginInvalid"
	end

	if table.find(self.markers, sequenceId) or sequenceId <= self.markerFloor then
		return nil, "MotionPredictionAlreadyMarked"
	end

	if self.ownerId == 0 or not self.source.ValidateActivation(actionId, sequenceId) then
		return nil, "MotionPredictionOriginInvalid"
	end

	return table.freeze({ actorId = self.actor:GetId(), actionId = actionId, sequenceId = sequenceId }), nil
end

function Intent.Record(
	self: Runtime,
	spec: Shared.MotionSpec,
	marker: Shared.MotionAssociation?
): Shared.MotionOperation
	self.nextId += 1
	self.updates += 1

	if marker then
		table.insert(self.markers, marker.sequenceId)
		table.sort(self.markers)

		if #self.markers > Constants.MAX_ATTEMPTS then
			self.markerFloor = table.remove(self.markers, 1) :: number
		end
	end

	return table.freeze({
		id = self.nextId,
		revision = 1,
		createdAt = self.source.Now(),
		spec = spec,
		prediction = marker,
	})
end

function Intent.Prune(self: Runtime): ()
	local now: number = self.source.Now()

	while #self.impulses > 0 and now - self.impulses[1].createdAt > Constants.IMPULSE_FRESHNESS_SECONDS do
		table.remove(self.impulses, 1)
	end
end

function Intent.ApplyImpulse(
	self: Runtime,
	impulse: Vector3,
	metadata: Types.MotionPredictionOptions?,
	installRoot: (() -> ())?
): (boolean, string?)
	if not Config.IsVector(impulse) then
		return false, "MotionVectorInvalid"
	end

	local reason: string? = self:Budget()

	if reason then
		return false, reason
	end

	local marker: Shared.MotionAssociation?, markerReason: string? = self:Marker(metadata)

	if markerReason then
		return false, markerReason
	end

	self:Prune()

	if #self.impulses >= Constants.MAX_IMPULSES then
		table.remove(self.impulses, 1)
	end

	table.insert(self.impulses, self:Record(table.freeze({ kind = "Impulse" :: "Impulse", impulse = impulse }), marker))

	if installRoot then
		installRoot()
	end

	self:Publish()

	return true, nil
end

function Intent.Release(self: Runtime, id: number): ()
	if self.active[id] == nil then
		return
	end

	if self.revision >= 9007199254740990 then
		self.retirementReason = "MotionIdentityExhausted"
		self:Destroy()

		return
	end

	self.active[id] = nil
	self:Publish()
end

function Intent.Update(self: Runtime, id: number, options: any): (boolean, string?)
	local record: Shared.MotionOperation? = self.active[id]

	if record == nil or self.destroyed then
		return false, "MotionReleased"
	end

	local config: Config.Config?, reason: string? =
		Config.Prepare(record.spec.kind :: Shared.MotionKind, options, record.spec :: Config.Config)

	if not config then
		return false, reason
	end

	local budget: string? = self:Budget()

	if budget then
		return false, budget
	end

	if self.active[id] ~= record then
		return false, "MotionReleased"
	end

	self.updates += 1

	self.active[id] = table.freeze({
		id = id,
		revision = record.revision + 1,
		createdAt = record.createdAt,
		spec = config,
		prediction = record.prediction,
	})

	self:Publish()

	return true, nil
end

function Intent.Create(
	self: Runtime,
	kind: Shared.MotionKind,
	options: any,
	metadata: Types.MotionPredictionOptions?,
	installRoot: (() -> ())?
): (Shared.MotionHandle<any>?, string?)
	local config: Config.Config?, reason: string? = Config.Prepare(kind, options, nil)

	if not config then
		return nil, reason
	end

	local budget: string? = self:Budget()

	if budget then
		return nil, budget
	end

	local count: number = 0

	for _ in self.active do
		count += 1
	end

	if count >= Constants.MAX_ACTIVE then
		return nil, "MotionCapacityExceeded"
	end

	local marker: Shared.MotionAssociation?, markerReason: string? = self:Marker(metadata)

	if markerReason then
		return nil, markerReason
	end

	local record: Shared.MotionOperation = self:Record(config, marker)

	self.active[record.id] = record

	if installRoot then
		installRoot()
	end

	self:Publish()
	local runtime: Runtime = self

	return table.freeze({
		Update = function(_self: Shared.MotionHandle<any>, patch: any): (boolean, string?)
			return runtime:Update(record.id, patch)
		end,
		Release = function(_self: Shared.MotionHandle<any>): ()
			runtime:Release(record.id)
		end,
	}),
		nil
end

function Intent.Snapshot(self: Runtime): Shared.MotionProjection
	self:Prune()
	local active: { Shared.MotionOperation } = {}

	for _, record in self.active do
		table.insert(active, record)
	end

	table.sort(active, function(left: Shared.MotionOperation, right: Shared.MotionOperation)
		return left.id < right.id
	end)

	return table.freeze({
		epoch = self.epoch,
		revision = self.revision,
		ownerId = self.ownerId,
		ready = self.ready,
		active = table.freeze(active),
		impulses = table.freeze(table.clone(self.impulses)),
	})
end

function Intent.Destroy(self: Runtime): ()
	if self.destroyed then
		return
	end

	self.destroyed = true
	self.ready = false
	table.clear(self.active)
	table.clear(self.impulses)
	self:Publish()
	self.observers.Destroy()
end

return Intent
