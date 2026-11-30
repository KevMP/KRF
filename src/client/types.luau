--!strict
local SharedNetworkingTypes = require(script.Parent.Parent.shared.Networking.types)
local ActionRequestTypes = require(script.Parent.Parent.shared.ActionRequest.types)
local ActionTypes = require(script.Parent.Action.types)
local PresentationTypes = require(script.Parent.Presentation.types)
local NetworkingTypes = require(script.Parent.Networking.types)

local MovementTypes = require(script.Parent.Movement.types)
local types = {}

export type StartupFailure = { system: string, reason: string }

-- Optional client startup configuration. The request schemas are the same replicated
-- network-only module passed to Server.Init; omitting it keeps Client.Init() unchanged.
export type ClientInitConfig = {
	actionRequestSchemas: ActionRequestTypes.ActionRequestSchemas?,
	actionInputPolicies: ActionTypes.ActionInputPolicies?,
	actionPredictionPolicies: PresentationTypes.ActionPredictionPolicies?,
	hintPredictionPolicies: PresentationTypes.HintPredictionPolicies?,
	presentations: { PresentationTypes.PresentationDefinition }?,
	movementPredictions: MovementTypes.MovementPredictions?,
}

export type ClientUnreliableObserver = NetworkingTypes.ClientUnreliableObserver
export type ClientStepObserver = NetworkingTypes.ClientStepObserver
export type ActorViewStateReadinessSource = NetworkingTypes.ActorViewStateReadinessSource

export type ClientTransport = {
	ConnectReliable: (callback: (any, ...any) -> ()) -> () -> (),
	SendReliable: (payload: buffer) -> (),
	SendUnreliable: ((payload: buffer) -> ())?,
	ConnectUnreliable: ClientUnreliableObserver?,
}

-- Framework-private adapters for deterministic startup tests; no consumer hook.
export type Dependencies = {
	Now: () -> number,
	DiscoverTransport: (deadline: number) -> (ClientTransport?, string?),
	ScheduleTimeout: (seconds: number, callback: () -> ()) -> () -> (),
	Resume: (thread) -> (),
	ObserveStep: ClientStepObserver?,
	InstallConsumers: (
		protocol: SharedNetworkingTypes.ClientProtocol,
		manifest: SharedNetworkingTypes.ProtocolManifest?,
		installActorReceiver: (((any) -> ()) -> ())?,
		sendReliable: ((buffer) -> ())?,
		isReady: (() -> boolean)?,
		onTerminalFailure: (() -> ())?,
		sendUnreliable: ((buffer) -> ())?,
		connectUnreliable: ClientUnreliableObserver?,
		installReadiness: ((ActorViewStateReadinessSource) -> ())?
	) -> (boolean, string?, (() -> ())?),
}

export type Client = {
	Init: (config: ClientInitConfig?) -> (boolean, StartupFailure?),
	_IsInitialized: () -> boolean,
	_SetDependenciesForTests: (dependencies: Dependencies) -> (),
	_ResetForTests: () -> (),
}

return types
