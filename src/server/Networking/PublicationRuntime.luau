--!strict
local Types = require(script.Parent.types)
local PublicationCapture = require(script.Parent.utils.PublicationCapture)
local ReplicationTypes = require(script.Parent.Parent.Replication.types)
local ActorTypes = require(script.Parent.Parent.Actor.types)
local SchemaCollectionUtils = require(script.Parent.Parent.Parent.shared.Networking.utils.SchemaCollectionUtils)

local PublicationRuntime = {}
PublicationRuntime.__index = PublicationRuntime

type Attachment = {
	sequence: number,
	baselineBytes: number,
	captures: { [string]: Types.PublicationCaptureResult },
	disconnects: { { domainId: string, callback: () -> () } },
	active: boolean,
	depth: number,
	touched: { [string]: boolean },
	retryGroups: { [string]: { [string]: boolean } },
	events: { Types.PublicationEvent },
	eventFailure: string?,
}

type CommitObserver = { callback: (Types.PublicationCommit) -> (), active: boolean }

type RuntimeState = {
	domains: { ReplicationTypes.LoadedReplicationDomainDefinition },
	plans: { [string]: Types.PublicationCapturePlan },
	eventsByDomain: { [string]: { [string]: Types.PublicationCapturePlan } },
	options: Types.PublicationRuntimeOptions?,
	attachments: { [ActorTypes.Actor]: Attachment },
	orderedActors: { ActorTypes.Actor },
	observers: { CommitObserver },
	pendingCommits: { Types.PublicationCommit },
	dispatching: boolean,
	destroyed: boolean,
}

type Runtime = typeof(setmetatable({} :: RuntimeState, PublicationRuntime))

local function runSync(callback: (...any) -> ...any, ...: any): (boolean, string, ...any)
	local thread = coroutine.create(callback)
	local success, first, second = coroutine.resume(thread, ...)

	if not success then
		return false, "Error", first
	end

	if coroutine.status(thread) ~= "dead" then
		pcall(task.cancel, thread)
		pcall(coroutine.close, thread)

		return false, "Yielded"
	end

	return true, "", first, second
end

local function fault(self: Runtime, actor: ActorTypes.Actor, domainId: string, reason: string): ()
	if self.options ~= nil and self.options.ReportFault ~= nil then
		runSync(self.options.ReportFault, { actorId = actor:GetId(), domainId = domainId, reason = reason })
	end
end

local function eventsFor(
	self: Runtime,
	actor: ActorTypes.Actor,
	attachment: Attachment,
	domainId: string,
	reported: any
): ()
	if reported == nil then
		return
	end

	local definitions = self.eventsByDomain[domainId]
	local stagedEvents: { Types.PublicationEvent } = {}
	local count: number? = SchemaCollectionUtils.GetArrayLength(reported)

	if count == nil then
		if attachment.depth > 0 then
			attachment.eventFailure = attachment.eventFailure or "InvalidPublicationEvent:" .. domainId
		end

		fault(self, actor, domainId, "InvalidPublicationEvent")
		error("InvalidPublicationEvent:" .. domainId, 0)
	end

	for index: number = 1, count do
		local event: any = rawget(reported, index)
		local plan = if type(event) == "table" then definitions[event.id] else nil
		local captured = if plan ~= nil then plan:Capture(event.payload, nil) else nil

		if captured == nil then
			if attachment.depth > 0 then
				attachment.eventFailure = attachment.eventFailure or "InvalidPublicationEvent:" .. domainId
			end

			fault(self, actor, domainId, "InvalidPublicationEvent")
			error("InvalidPublicationEvent:" .. domainId, 0)
		end

		table.insert(
			stagedEvents,
			table.freeze({
				domainId = domainId,
				eventId = event.id,
				payload = captured.value,
			})
		)
	end

	for _, event in stagedEvents do
		table.insert(attachment.events, event)
	end
end

local function captureDomain(
	self: Runtime,
	actor: ActorTypes.Actor,
	domain: ReplicationTypes.LoadedReplicationDomainDefinition,
	previous: Types.PublicationCaptureResult?
): Types.PublicationCaptureResult
	local ok, kind, value = runSync(function(): any
		return domain.snapshot(actor)
	end)

	if not ok then
		local reason = "PublicationSnapshot" .. kind
		fault(self, actor, domain.id, reason)
		error(reason .. ":" .. domain.id, 0)
	end

	local captured = self.plans[domain.id]:Capture(value, previous)

	if captured == nil then
		fault(self, actor, domain.id, "InvalidPublicationSnapshot")
		error("InvalidPublicationSnapshot:" .. domain.id, 0)
	end

	return captured
end

local function dispatchCommits(self: Runtime): ()
	if self.dispatching then
		return
	end

	self.dispatching = true

	local failed = false
	local failure: any = nil

	while #self.pendingCommits > 0 and not self.destroyed do
		local commit: Types.PublicationCommit = table.remove(self.pendingCommits, 1) :: Types.PublicationCommit

		for _, observer in table.clone(self.observers) do
			if self.destroyed then
				break
			end

			if not observer.active then
				continue
			end

			local success, kind, reason = runSync(observer.callback, commit)

			if not success and not failed then
				failed = true
				failure = if kind == "Yielded" then "PublicationObserverYielded" else reason
			end
		end
	end

	self.dispatching = false

	if failed then
		error(failure, 0)
	end
end

local function includeRetryGroups(attachment: Attachment, touched: { [string]: boolean }): boolean
	local retrying: boolean = false

	-- Failed groups retain only their own dependencies. An unrelated notification
	-- must neither retry a faulty producer nor become coupled to its recovery.
	for domainId: string, dependencies in attachment.retryGroups do
		if touched[domainId] then
			retrying = true

			for dependencyId: string in dependencies do
				touched[dependencyId] = true
			end
		end
	end

	return retrying
end

local function retainRetryGroup(attachment: Attachment, touched: { [string]: boolean }): ()
	for domainId: string in touched do
		attachment.retryGroups[domainId] = touched
	end
end

local function publish(self: Runtime, actor: ActorTypes.Actor, attachment: Attachment, grouped: boolean?): ()
	if not attachment.active then
		return
	end

	local touched = attachment.touched
	local events = attachment.events

	attachment.touched = {}
	attachment.events = {}

	local retrying: boolean = includeRetryGroups(attachment, touched)

	local staged: { [string]: Types.PublicationCaptureResult } = {}
	local patches: { Types.PublicationDomainPatch } = {}

	local success: boolean, failure: any = pcall(function()
		for _, domain in self.domains do
			if not attachment.active then
				break
			end

			if touched[domain.id] then
				local captured = captureDomain(self, actor, domain, attachment.captures[domain.id])

				staged[domain.id] = captured

				if captured.patch ~= nil then
					table.insert(patches, table.freeze({ domainId = domain.id, patch = captured.patch }))
				end
			end
		end
	end)

	if not success then
		-- Overlapping groups join; disjoint groups remain independently recoverable.
		-- Each domain belongs to at most one set, bounded by the loaded catalog.
		if grouped or retrying then
			retainRetryGroup(attachment, touched)
		end

		error(failure, 0)
	end

	if not attachment.active then
		return
	end

	for domainId: string in touched do
		attachment.retryGroups[domainId] = nil
	end

	if #patches == 0 and #events == 0 then
		return
	end

	for domainId, captured in staged do
		attachment.baselineBytes += captured.encodedSizeBytes - attachment.captures[domainId].encodedSizeBytes
		attachment.captures[domainId] = captured
	end

	attachment.sequence += 1

	local commit = table.freeze({
		actor = actor,
		sequence = attachment.sequence,
		patches = table.freeze(patches),
		events = table.freeze(events),
	})

	table.insert(self.pendingCommits, commit)
	dispatchCommits(self)
end

function PublicationRuntime.new(
	catalog: ReplicationTypes.PreparedReplicationDomainCatalog,
	options: Types.PublicationRuntimeOptions?
): Types.PublicationRuntime
	local domains: { ReplicationTypes.LoadedReplicationDomainDefinition } = table.clone(catalog.orderedDefinitions)

	table.sort(
		domains,
		function(
			first: ReplicationTypes.LoadedReplicationDomainDefinition,
			second: ReplicationTypes.LoadedReplicationDomainDefinition
		): boolean
			return first.id < second.id
		end
	)

	local plans: { [string]: Types.PublicationCapturePlan } = {}
	local eventsByDomain: { [string]: { [string]: Types.PublicationCapturePlan } } = {}

	for _, domain in domains do
		plans[domain.id] = PublicationCapture.Compile(domain.state)

		local eventPlans: { [string]: Types.PublicationCapturePlan } = {}

		for _, event in domain.events do
			eventPlans[event.id] = PublicationCapture.Compile(event.payload)
		end

		eventsByDomain[domain.id] = eventPlans
	end

	local state: RuntimeState = {
		domains = domains,
		plans = plans,
		eventsByDomain = eventsByDomain,
		options = options,
		attachments = {},
		orderedActors = {},
		observers = {},
		pendingCommits = {},
		dispatching = false,
		destroyed = false,
	}

	local runtime: Runtime = setmetatable(state, PublicationRuntime)

	-- Erase private fields only at the interface boundary, matching other runtimes.
	return runtime :: Types.PublicationRuntime
end

function PublicationRuntime.ValidateEventBounds(
	catalog: ReplicationTypes.PreparedReplicationDomainCatalog,
	maxEventBytes: number
): (boolean, string?)
	for _, domain in catalog.orderedDefinitions do
		for _, event in domain.events do
			if event.payload.maxEncodedBytes > maxEventBytes then
				return false, "PublicationEventTooLarge:" .. domain.id .. ":" .. event.id
			end
		end
	end

	return true, nil
end

function PublicationRuntime.AttachActor(self: Runtime, actor: ActorTypes.Actor): (boolean, string?)
	if self.destroyed then
		return false, "PublicationRuntimeDestroyed"
	end

	if self.attachments[actor] ~= nil then
		return true, nil
	end

	local attachment: Attachment = {
		sequence = 0,
		baselineBytes = 4,
		captures = {},
		disconnects = {},
		active = true,
		depth = 0,
		touched = {},
		retryGroups = {},
		events = {},
		eventFailure = nil,
	}

	local success, failure = pcall(function()
		for _, domain in self.domains do
			attachment.captures[domain.id] = captureDomain(self, actor, domain, nil)
			attachment.baselineBytes += 4 + attachment.captures[domain.id].encodedSizeBytes

			if domain.observe ~= nil then
				local ok, kind, disconnect = runSync(function(): (() -> ())?
					return domain.observe(actor, function(reported: { ReplicationTypes.ReplicationDomainEvent }?): ()
						if not attachment.active then
							return
						end

						-- Invalid grouped events still participate in atomic recovery.
						if attachment.depth > 0 then
							attachment.touched[domain.id] = true
						end

						eventsFor(self, actor, attachment, domain.id, reported)
						attachment.touched[domain.id] = true

						if attachment.depth == 0 then
							publish(self, actor, attachment)
						end
					end)
				end)

				if not ok then
					error("PublicationObserve" .. kind .. ":" .. domain.id, 0)
				end

				if disconnect ~= nil then
					table.insert(attachment.disconnects, { domainId = domain.id, callback = disconnect })
				end
			end
		end
	end)

	if not success then
		attachment.active = false

		for _, connection in attachment.disconnects do
			runSync(connection.callback)
		end

		return false, tostring(failure)
	end

	self.attachments[actor] = attachment
	table.insert(self.orderedActors, actor)

	return true, nil
end

function PublicationRuntime.DetachActor(self: Runtime, actor: ActorTypes.Actor): ()
	local attachment: Attachment? = self.attachments[actor]

	if attachment == nil then
		return
	end

	self.attachments[actor] = nil
	attachment.active = false

	for index, attachedActor in self.orderedActors do
		if attachedActor == actor then
			table.remove(self.orderedActors, index)
			break
		end
	end

	for _, connection in attachment.disconnects do
		local success: boolean, kind: string = runSync(connection.callback)

		if not success then
			fault(self, actor, connection.domainId, "PublicationDisconnect" .. kind)
		end
	end
end

function PublicationRuntime.GetActorSequence(self: Runtime, actor: ActorTypes.Actor): number
	local attachment: Attachment? = self.attachments[actor]

	return if attachment == nil then 0 else attachment.sequence
end

function PublicationRuntime.IsActorAttached(self: Runtime, actor: ActorTypes.Actor): boolean
	return not self.destroyed and self.attachments[actor] ~= nil
end

-- Use N3's already-measured canonical weights. Public membership selection
-- only walks catalogue metadata; it never measures or encodes values again.
function PublicationRuntime.GetBaselineWeight(
	self: Runtime,
	actor: ActorTypes.Actor,
	publicOnly: boolean?,
	privateDomainId: string?
): number
	local attachment = self.attachments[actor]

	if attachment == nil then
		return 0
	end

	if not publicOnly then
		return attachment.baselineBytes
	end

	local bytes = 4

	for _, domain in self.domains do
		if domain.audience == "All" or domain.id == privateDomainId then
			bytes += 4 + attachment.captures[domain.id].encodedSizeBytes
		end
	end

	return bytes
end

function PublicationRuntime.GetAttachedActors(self: Runtime): { ActorTypes.Actor }
	return table.clone(self.orderedActors)
end

function PublicationRuntime.CaptureBaseline(
	self: Runtime,
	actor: ActorTypes.Actor,
	publicOnly: boolean?,
	privateDomainId: string?
): Types.PublicationBaseline?
	local attachment: Attachment? = self.attachments[actor]

	if attachment == nil then
		return nil
	end

	local domains: { [string]: Types.PublicationDomainTruth } = {}

	-- Audience membership is cheap metadata selection at the locked anchor
	-- boundary. Hidden values must never enter retained public ownership.
	for _, domain in self.domains do
		if not publicOnly or domain.audience == "All" or domain.id == privateDomainId then
			domains[domain.id] = table.freeze({ value = attachment.captures[domain.id].value })
		end
	end

	return table.freeze({ sequence = attachment.sequence, domains = table.freeze(domains) })
end

function PublicationRuntime.ObserveCommits(self: Runtime, observer: (Types.PublicationCommit) -> ()): () -> ()
	assert(not self.destroyed, "PublicationRuntimeDestroyed")
	local registration: CommitObserver = { callback = observer, active = true }
	table.insert(self.observers, registration)

	return function(): ()
		if not registration.active then
			return
		end

		registration.active = false

		for index, existing in self.observers do
			if existing == registration then
				table.remove(self.observers, index)
				break
			end
		end
	end
end

function PublicationRuntime.WithActorCommit(self: Runtime, actor: ActorTypes.Actor, callback: () -> ()): ()
	local attachment: Attachment? = self.attachments[actor]

	if attachment == nil then
		local ok, kind, failure = runSync(callback)

		if not ok then
			error(if kind == "Yielded" then "PublicationCommitYielded" else failure, 0)
		end

		return
	end

	attachment.depth += 1
	local ok, kind, failure = runSync(callback)
	attachment.depth -= 1

	if attachment.depth == 0 then
		local eventFailure: string? = attachment.eventFailure

		if eventFailure ~= nil then
			includeRetryGroups(attachment, attachment.touched)
			retainRetryGroup(attachment, attachment.touched)
			attachment.touched = {}
			attachment.events = {}
			attachment.eventFailure = nil
			error(eventFailure, 0)
		else
			local previousSequence: number = attachment.sequence
			local published: boolean, publicationFailure: any = pcall(publish, self, actor, attachment, true)

			-- Admission advances sequence before downstream observers. Their failure
			-- cannot replace an earlier authoritative error; rejected captures can.
			if not published and (ok or attachment.sequence == previousSequence) then
				error(publicationFailure, 0)
			end
		end
	end

	if not ok then
		error(if kind == "Yielded" then "PublicationCommitYielded" else failure, 0)
	end
end

function PublicationRuntime.Destroy(self: Runtime): ()
	if self.destroyed then
		return
	end

	self.destroyed = true
	table.clear(self.pendingCommits)

	for _, actor in table.clone(self.orderedActors) do
		self:DetachActor(actor)
	end

	for _, observer: CommitObserver in self.observers do
		observer.active = false
	end

	table.clear(self.observers)
end

return PublicationRuntime
