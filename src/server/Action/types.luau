--!strict
local PropertyTypes = require(script.Parent.Parent.Property.types)

export type ActionVisibility = "ServerOnly" | "ClientVisible"
export type ActionTagApplicationOptions = { id: string, duration: number? }
export type ActionTagApplication = string | ActionTagApplicationOptions

export type ActionResourceRequirement = {
	min: number?,
	max: number?,
	minPercent: number?,
	maxPercent: number?,
}

export type ActionResourceCost = {
	amount: number?,
	percent: number?,
	multiplierProperty: string?,
}

local ActorTypes = require(script.Parent.Parent.Actor.types)
local SignalTypes = require(script.Parent.Parent.Parent.shared.Signal.types)

export type ActionStartContext = {
	read actor: ActorTypes.Actor,
	read actionId: string,
	read parameters: any?,
}

export type ActionStopRequest = {
	parameters: any?,
}

export type ActionInterruptionContext = {
	read actor: ActorTypes.Actor,
	read actionId: string,
	read parameters: any?,
}

export type LockClaim = {
	Release: (self: LockClaim) -> (),
}

export type ActionExecutionContext = {
	read actor: ActorTypes.Actor,
	read actionId: string,
	read sequenceId: number,
	read parameters: any?,
	read IsActive: (self: ActionExecutionContext) -> boolean,
	read End: (self: ActionExecutionContext) -> (boolean, string?),
	read Interrupt: (self: ActionExecutionContext, reason: string) -> (boolean, string?),
	read ClaimLocks: (self: ActionExecutionContext, lockIds: { string }) -> (LockClaim?, string?),
}

export type ActionRequestAccepted = { accepted: true, sequenceId: number }
export type ActionRequestRejected = { accepted: false, reason: string }
export type ActionRequestResult = ActionRequestAccepted | ActionRequestRejected

export type ActionLifecycleEvent = {
	actor: ActorTypes.Actor,
	actionId: string,
	sequenceId: number,
}

export type ActionInterruptedEvent = ActionLifecycleEvent & { reason: string }

-- Framework-private replication identities; execution context and parameters stay server-owned.
export type ActionReplicationIdentity = { read actionId: string, read sequenceId: number }
export type ActionReplicationMutationKind = "Started" | "Ended" | "Interrupted"
export type ActionReplicationMutation = ActionReplicationIdentity & { read kind: ActionReplicationMutationKind }

export type ActionController = {
	Destroy: (self: ActionController) -> (),
	SetGrants: (self: ActionController, sourceId: string, actionIds: { string }) -> (boolean, string?),
	IsActionGranted: (self: ActionController, actionId: string) -> boolean,
	GetGrantedActions: (self: ActionController) -> { string },
	RequestAction: (self: ActionController, actionId: string, parameters: any?) -> ActionRequestResult,
	RequestStop: (self: ActionController, sequenceId: number, parameters: any?) -> (boolean, string?),
	EndAction: (self: ActionController, sequenceId: number) -> (boolean, string?),
	InterruptAction: (self: ActionController, sequenceId: number, reason: string) -> (boolean, string?),
	OnActionGrantChanged: SignalTypes.Event<ActorTypes.Actor, string, boolean>,
	OnActionStarted: SignalTypes.Event<ActionLifecycleEvent>,
	OnActionEnded: SignalTypes.Event<ActionLifecycleEvent>,
	OnActionInterrupted: SignalTypes.Event<ActionInterruptedEvent>,
}

-- Framework-private network authority fence. A non-nil reason rejects before costs,
-- preemption, Tags or instance creation; the guard runs after authored callbacks.
export type ActionStartGuard = () -> string?

export type InternalActionController = ActionController & {
	_observeMutations: (self: InternalActionController, callback: ({ ActionReplicationMutation }) -> ()) -> () -> (),
	_getActiveReplicationState: (self: InternalActionController) -> { ActionReplicationIdentity },
	_requestGuardedAction: (
		self: InternalActionController,
		actionId: string,
		parameters: any?,
		guard: ActionStartGuard
	) -> ActionRequestResult,
}

export type OnCanStart = (ActionStartContext) -> (boolean, string?)
export type OnStart = (ActionExecutionContext) -> ()
export type OnStopRequested = (ActionExecutionContext, ActionStopRequest) -> ()
export type OnUpdate = (ActionExecutionContext, number) -> ()
export type OnEnd = (ActionExecutionContext) -> ()
export type OnInterrupt = (ActionExecutionContext, string) -> ()
export type CanBeInterruptedBy = (ActionExecutionContext, ActionInterruptionContext) -> boolean

export type ActionDefinition = {
	id: string,
	visibility: ActionVisibility,
	autoGrant: boolean?,
	requiredTags: { string }?,
	blockedTags: { string }?,
	interruptingTags: { string }?,
	activeTags: { ActionTagApplication }?,
	appliedTags: { ActionTagApplication }?,
	resourceRequirements: { [string]: ActionResourceRequirement }?,
	costs: { [string]: number | ActionResourceCost }?,
	locks: { string }?,
	interruptibleBy: { string }?,
	onCanStart: OnCanStart?,
	onStart: OnStart?,
	onStopRequested: OnStopRequested?,
	onUpdate: OnUpdate?,
	onEnd: OnEnd?,
	onInterrupt: OnInterrupt?,
	canBeInterruptedBy: CanBeInterruptedBy?,
}

export type ActionFactory = () -> ActionDefinition

export type InternalActionImplementation = {
	onCanStart: OnCanStart?,
	onStart: OnStart?,
	onStopRequested: OnStopRequested?,
	onUpdate: OnUpdate?,
	onEnd: OnEnd?,
	onInterrupt: OnInterrupt?,
	canBeInterruptedBy: CanBeInterruptedBy?,
}

export type LoadedActionDefinition = {
	read id: string,
	read visibility: ActionVisibility,
	read autoGrant: boolean,
	read requiredTags: { string },
	read blockedTags: { string },
	read interruptingTags: { string },
	read activeTags: { ActionTagApplicationOptions },
	read appliedTags: { ActionTagApplicationOptions },
	read resourceRequirements: { [string]: ActionResourceRequirement },
	read costs: { [string]: number | ActionResourceCost },
	read locks: { string },
	read interruptibleBy: { string },
}

export type PreparedActionCatalog = {
	definitionsById: { [string]: LoadedActionDefinition },
	orderedDefinitions: { LoadedActionDefinition },
	factoriesById: { [string]: ActionFactory },
}

export type ActionRegistry = {
	Get: (actionId: string) -> LoadedActionDefinition?,
	GetAll: () -> { LoadedActionDefinition },
	GetAllById: () -> { [string]: LoadedActionDefinition },
	IsLoaded: () -> boolean,
}

export type InternalActionRegistry = ActionRegistry & {
	Load: (
		factories: { ActionFactory },
		preparedTagIds: { [string]: boolean },
		preparedResourceIds: { [string]: boolean },
		preparedProperties: { [string]: PropertyTypes.PropertyDefinition }?
	) -> (boolean, string?),
	Prepare: (
		factories: { ActionFactory },
		preparedTagIds: { [string]: boolean },
		preparedResourceIds: { [string]: boolean },
		preparedProperties: { [string]: PropertyTypes.PropertyDefinition }?
	) -> (PreparedActionCatalog?, string?),
	Publish: (prepared: PreparedActionCatalog) -> (boolean, string?),
	CreateExecution: (actionId: string) -> (InternalActionImplementation?, string?),
	_resetForTests: () -> (),
	_RollbackStartup: () -> (),
}

return {}
