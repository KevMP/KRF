--!strict
local Types = require(script.Parent.Parent.Parent.Parent.shared.Movement.types)
local Constants = require(script.Parent.Parent.Parent.Parent.shared.Movement.utils.MotionConstants)
local Descriptor = require(script.Parent.Parent.Parent.Parent.shared.Movement.utils.MotionDescriptor)

export type PhysicalPort = {
	Now: () -> number,
	CanExecute: () -> boolean,
	ApplyImpulse: (Vector3) -> (boolean, string?, boolean),
	Create: (Types.MotionSpec) -> (Types.MotionHandle<any>?, string?),
	Report: (string) -> (),
}

type Attempt = {
	key: string,
	actionId: string,
	spec: Types.MotionSpec,
	expires: number,
	status: string,
	sequenceId: number?,
	handle: Types.MotionHandle<any>?,
	matched: boolean,
	fired: boolean,
	impulseAttempted: boolean,
	expired: boolean,
}

type Applied = { revision: number, handle: Types.MotionHandle<any> }

type State = {
	actorId: string,
	port: PhysicalPort,
	attempts: { [string]: Attempt },
	order: { string },
	state: Types.MotionProjection?,
	applied: { [number]: Applied },
	seenImpulse: number,
	holds: { [number]: number },
	epoch: number,
	revision: number,
	destroyed: boolean,
	retiredSequences: { [string]: number },
	ambiguousActions: { [string]: boolean },
	readinessReported: boolean,
}

local Reconciliation = {}
Reconciliation.__index = Reconciliation

export type Runtime = typeof(setmetatable({} :: State, Reconciliation))

function Reconciliation.new(actorId: string, port: PhysicalPort): Runtime
	return setmetatable({
		actorId = actorId,
		port = port,
		attempts = {},
		order = {},
		state = nil,
		applied = {},
		seenImpulse = 0,
		holds = {},
		epoch = 0,
		revision = -1,
		destroyed = false,
		retiredSequences = {},
		ambiguousActions = {},
		readinessReported = false,
	}, Reconciliation)
end

local function release(attempt: Attempt): ()
	local handle = attempt.handle

	attempt.handle = nil

	if handle then
		handle:Release()
	end
end

function Reconciliation.Admit(self: Runtime, key: string, actionId: string): boolean
	if self.destroyed or self.attempts[key] then
		return false
	end

	if #self.order >= Constants.MAX_ATTEMPTS then
		local oldest: string? = nil

		for _, candidate in self.order do
			if self.attempts[candidate].expired then
				oldest = candidate
				break
			end
		end

		if not oldest then
			return false
		end

		local retired: Attempt = self.attempts[oldest]

		if (retired.fired or retired.impulseAttempted) and not retired.matched then
			if retired.sequenceId then
				self.retiredSequences[retired.actionId] =
					math.max(self.retiredSequences[retired.actionId] or 0, retired.sequenceId)
			elseif retired.status ~= "Rejected" then
				self.ambiguousActions[retired.actionId] = true
			end
		end

		self.attempts[oldest] = nil
		table.remove(self.order, assert(table.find(self.order, oldest)))
	end

	self.attempts[key] = {
		key = key,
		actionId = actionId,
		spec = { kind = "Impulse", impulse = Vector3.zero },
		expires = self.port.Now() + Constants.PREDICTION_SECONDS,
		status = "Admitted",
		sequenceId = nil,
		handle = nil,
		matched = false,
		fired = false,
		impulseAttempted = false,
		expired = false,
	}

	table.insert(self.order, key)

	return true
end

function Reconciliation.Skip(self: Runtime, key: string): ()
	local attempt = self.attempts[key]

	if not attempt or attempt.fired or attempt.impulseAttempted or attempt.matched then
		return
	end

	self.attempts[key] = nil
	table.remove(self.order, assert(table.find(self.order, key)))
	self:Step()
end

function Reconciliation.Predict(self: Runtime, key: string, actionId: string, spec: Types.MotionSpec): boolean
	if self.attempts[key] == nil then
		self:Admit(key, actionId)
	end

	local attempt: Attempt? = self.attempts[key]

	if
		not attempt
		or attempt.fired
		or attempt.impulseAttempted
		or attempt.expired
		or self.port.Now() >= attempt.expires
		or attempt.matched
		or attempt.status == "Rejected"
		or not self.port.CanExecute()
	then
		return false
	end

	local prepared, reason = Descriptor.Prepare(spec)

	if not prepared then
		self.port.Report(reason or "MotionDescriptorInvalid")

		return false
	end

	local handle: Types.MotionHandle<any>? = nil
	local fired: boolean = false

	attempt.spec = prepared

	if prepared.kind == "Impulse" then
		attempt.impulseAttempted = true

		local _reason: string?
		fired, _reason, attempt.impulseAttempted = self.port.ApplyImpulse(prepared.impulse :: Vector3)
	else
		handle = self.port.Create(prepared)
		fired = handle ~= nil
	end

	if self.destroyed or self.attempts[key] ~= attempt then
		if handle then
			handle:Release()
		end

		return false
	end

	if not fired then
		self.port.Report(
			if attempt.impulseAttempted then "MovementPredictionImpulseUncertain" else "MovementPredictionNotApplied"
		)

		return false
	end

	attempt.spec = prepared
	attempt.handle = handle
	attempt.fired = true

	return true
end

function Reconciliation.Outcome(self: Runtime, key: string, status: string, sequenceId: number?): ()
	local attempt: Attempt? = self.attempts[key]

	if not attempt or attempt.matched or attempt.status == "Accepted" or attempt.status == "Rejected" then
		return
	end

	attempt.status = status

	if status == "Accepted" then
		attempt.sequenceId = sequenceId

		local state = self.state

		if state then
			for _, operation in state.active do
				local marker = operation.prediction

				if
					marker
					and marker.actorId == self.actorId
					and marker.actionId == attempt.actionId
					and marker.sequenceId == sequenceId
					and self.applied[operation.id]
				then
					attempt.matched = true
					release(attempt)
				end
			end
		end
	end

	if status == "Rejected" then
		release(attempt)
	end

	self:Step()
end

function Reconciliation.Match(self: Runtime, operation: Types.MotionOperation): (Attempt?, boolean)
	local marker = operation.prediction

	if not marker or marker.actorId ~= self.actorId then
		return nil, false
	end

	local pending: boolean = false

	for _, attempt: Attempt in self.attempts do
		if attempt.actionId == marker.actionId then
			if attempt.sequenceId == marker.sequenceId then
				return attempt, false
			end

			if not attempt.matched and attempt.status ~= "Rejected" and attempt.sequenceId == nil then
				pending = true
			end
		end
	end

	return nil, pending
end

function Reconciliation.Resolve(self: Runtime, operation: Types.MotionOperation): (boolean, Attempt?)
	local exact: Attempt?, pending: boolean = self:Match(operation)

	if exact then
		return true, exact
	end

	local marker = operation.prediction

	if
		marker
		and marker.actorId == self.actorId
		and operation.spec.kind == "Impulse"
		and (
			marker.sequenceId <= (self.retiredSequences[marker.actionId] or 0)
			or self.ambiguousActions[marker.actionId]
		)
	then
		self.port.Report("MovementCorrelationHistoryEvicted")
		self.seenImpulse = math.max(self.seenImpulse, operation.id)
		self.holds[operation.id] = nil

		return false, nil
	end

	if not pending then
		return true, nil
	end

	local deadline: number? = self.holds[operation.id]

	if deadline == nil then
		self.holds[operation.id] = self.port.Now() + Constants.CORRELATION_SECONDS

		return false, nil
	elseif deadline == -math.huge then
		return true, nil
	elseif self.port.Now() < deadline then
		return false, nil
	end

	self.port.Report("MovementCorrelationUnresolved")

	if operation.spec.kind == "Impulse" then
		self.seenImpulse = math.max(self.seenImpulse, operation.id)
		self.holds[operation.id] = nil

		return false, nil
	end

	self.holds[operation.id] = -math.huge

	for _, attempt in self.attempts do
		if marker and attempt.actionId == marker.actionId and attempt.sequenceId == nil then
			release(attempt)
		end
	end

	return true, nil
end

function Reconciliation.Step(self: Runtime): ()
	if self.destroyed then
		return
	end

	local now: number = self.port.Now()
	local executable: boolean = self.port.CanExecute()

	for _, key: string in table.clone(self.order) do
		local attempt: Attempt = self.attempts[key]

		if not executable and not attempt.matched then
			release(attempt)
		end

		if now >= attempt.expires and not attempt.expired then
			if not attempt.matched then
				release(attempt)
				self.port.Report("MovementPredictionUnconfirmed:" .. attempt.status)
			end

			attempt.expired = true
		end
	end

	local state: Types.MotionProjection? = self.state

	if not state then
		return
	end

	if not executable or not state.ready then
		if not self.readinessReported and (#state.active > 0 or #state.impulses > 0) then
			self.port.Report("MovementExecutionUnavailable")
			self.readinessReported = true
		end

		for _, record in self.applied do
			record.handle:Release()
		end

		table.clear(self.applied)

		-- An impulse observed while unavailable is inapplicable, rather than queued knockback.
		for _, operation in state.impulses do
			self.seenImpulse = math.max(self.seenImpulse, operation.id)
		end

		return
	end

	self.readinessReported = false

	local live: { [number]: boolean } = {}

	for _, operation: Types.MotionOperation in state.active do
		live[operation.id] = true

		local applied: Applied? = self.applied[operation.id]

		if applied and applied.revision >= operation.revision then
			continue
		end

		local resolved: boolean, attempt: Attempt? = self:Resolve(operation)

		if not resolved then
			continue
		end

		local handle: Types.MotionHandle<any>? = if applied then applied.handle else nil

		if not handle and attempt and not attempt.matched then
			if attempt.spec.kind == operation.spec.kind then
				handle = attempt.handle
			else
				release(attempt)
			end

			attempt.handle = nil
			attempt.matched = true
		end

		if handle then
			local updated: boolean = handle:Update(Descriptor.Options(operation.spec))

			if not updated then
				handle:Release()
				handle = nil
				self.applied[operation.id] = nil
			end
		end

		if not handle then
			handle = self.port.Create(operation.spec)
		end

		if handle then
			self.applied[operation.id] = { revision = operation.revision, handle = handle }
		end
	end

	for id: number, applied: Applied in self.applied do
		if not live[id] then
			applied.handle:Release()

			self.applied[id] = nil
		end
	end

	-- IDs are monotonically allocated. Hold every unresolved impulse independently;
	-- advancing the dedup fence must not discard an earlier pending operation.
	for _, operation: Types.MotionOperation in state.impulses do
		if operation.id <= self.seenImpulse and self.holds[operation.id] == nil then
			continue
		end

		local resolved: boolean, attempt: Attempt? = self:Resolve(operation)

		if not resolved then
			continue
		end

		self.holds[operation.id] = nil
		self.seenImpulse = math.max(self.seenImpulse, operation.id)

		if
			attempt
			and not attempt.matched
			and (attempt.fired or attempt.impulseAttempted)
			and attempt.spec.kind == "Impulse"
		then
			attempt.matched = true
			release(attempt)

			if attempt.spec.kind ~= "Impulse" or attempt.spec.impulse ~= operation.spec.impulse then
				self.port.Report("MovementImpulseDivergence")
			end
		elseif now - operation.createdAt >= 0 and now - operation.createdAt <= Constants.IMPULSE_FRESHNESS_SECONDS then
			if attempt then
				release(attempt)
				attempt.matched = true
			end

			self.port.ApplyImpulse(operation.spec.impulse :: Vector3)
		else
			self.port.Report("MovementImpulseExpired")
		end
	end
end

function Reconciliation.HasWork(self: Runtime): boolean
	if self.destroyed then
		return false
	end

	for _, attempt in self.attempts do
		if not attempt.expired then
			return true
		end
	end

	return next(self.holds) ~= nil or (self.state ~= nil and #self.state.active > 0)
end

function Reconciliation.Suspend(self: Runtime): ()
	for _, attempt in self.attempts do
		if not attempt.matched then
			release(attempt)
		end
	end

	for _, applied in self.applied do
		applied.handle:Release()
	end

	table.clear(self.applied)
end

function Reconciliation.Install(self: Runtime, state: Types.MotionProjection): ()
	if
		self.destroyed
		or state.epoch < self.epoch
		or (state.epoch == self.epoch and state.revision <= self.revision)
	then
		return
	end

	if self.epoch ~= 0 and state.epoch ~= self.epoch then
		for _, attempt in self.attempts do
			release(attempt)
		end

		for _, applied in self.applied do
			applied.handle:Release()
		end

		table.clear(self.applied)
		table.clear(self.attempts)
		table.clear(self.order)
		table.clear(self.holds)
		self.seenImpulse = 0
		table.clear(self.retiredSequences)
		table.clear(self.ambiguousActions)
	end

	local live: { [number]: boolean } = {}

	for _, operation in state.active do
		live[operation.id] = true
	end

	for _, operation in state.impulses do
		live[operation.id] = true
	end

	for id in self.holds do
		if not live[id] then
			self.holds[id] = nil
		end
	end

	self.epoch = state.epoch
	self.revision = state.revision
	self.state = state
	self:Step()
end

function Reconciliation.Destroy(self: Runtime): ()
	if self.destroyed then
		return
	end

	self.destroyed = true

	for _, attempt in self.attempts do
		release(attempt)
	end

	for _, applied in self.applied do
		applied.handle:Release()
	end

	table.clear(self.attempts)
	table.clear(self.applied)
	table.clear(self.holds)
	table.clear(self.order)
	self.state = nil
end

return Reconciliation
