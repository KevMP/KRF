--!strict
local ClientTypes = require(script.types)
local SharedNetworkingTypes = require(script.Parent.shared.Networking.types)
local Constants = require(script.Parent.shared.Networking.utils.ProtocolConstants)
local ActorConstants = require(script.Parent.shared.Networking.utils.ActorProtocolConstants)
local CommandConstants = require(script.Parent.shared.Networking.utils.CommandConstants)
local ProtocolCodec = require(script.Parent.shared.Networking.ProtocolCodec)
local ManifestCompiler = require(script.Parent.shared.Networking.ManifestCompiler)
local Diagnostics = require(script.Networking.utils.NetworkingDiagnosticsState)
local SendMetrics = require(script.Parent.shared.Networking.utils.NetworkingSendMetrics)
local defaultDependencies: ClientTypes.Dependencies = require(script.Networking.utils.NativeClientDependencies)
local ControlInstallation = require(script.Controls.utils.ControlInstallation)
local InputInstallation = require(script.Input.utils.InputInstallation)
local ActionInstallation = require(script.Action.utils.ClientActionInstallation)
local ActionRequestTypes = require(script.Parent.shared.ActionRequest.types)
local ActionRequestCatalog = require(script.Parent.shared.ActionRequest.ActionRequestCatalog)
local ActionTypes = require(script.Action.types)
local PolicyValidator = require(script.Action.ActionInputPolicyValidator)
local ActionRequestInstallation = require(script.ActionRequest.utils.ClientActionRequestInstallation)
local ObservationInstallation = require(script.Action.utils.ActionObservationInstallation)

local MovementTypes = require(script.Movement.types)
local MovementValidator = require(script.Movement.MovementPredictionValidator)
local MovementInstallation = require(script.Movement.utils.MovementInstallation)
local ActionState = require(script.Action.utils.ClientActionRuntimeState)
local PredictionCoordinator = require(script.Action.utils.ActionPredictionCoordinator)

local PresentationTypes = require(script.Presentation.types)
local PresentationRegistry = require(script.Presentation.PresentationRegistry)
local PresentationRuntime = require(script.Presentation.PresentationRuntime)
local PredictionPolicyValidator = require(script.Action.ActionPredictionPolicyValidator)
local HintPolicyValidator = require(script.Presentation.HintPredictionPolicyValidator)
local ActionRequestState = require(script.ActionRequest.utils.ClientActionRequestState)

export type StartupFailure = ClientTypes.StartupFailure

local Client = {} :: ClientTypes.Client
local attempted: boolean = false
local initialized: boolean = false
local readyProtocol: SharedNetworkingTypes.ClientProtocol? = nil
local injectedDependencies: ClientTypes.Dependencies? = nil
local shutdown: (() -> ())? = nil

local CONFIG_FIELDS: { [string]: boolean } = {
	actionRequestSchemas = true,
	actionInputPolicies = true,
	actionPredictionPolicies = true,
	hintPredictionPolicies = true,
	presentations = true,
	movementPredictions = true,
}

table.freeze(CONFIG_FIELDS)

-- Configuration is validated and compiled before any transport or diagnostics work.
local function prepare(config: any): (
	ActionRequestTypes.ActionRequestCatalog?,
	ActionTypes.ActionInputCatalog?,
	PresentationTypes.PresentationCatalog?,
	StartupFailure?,
	ActionTypes.ActionPredictionPolicyCatalog?,
	MovementTypes.MovementPredictions?
)
	if config == nil then
		return nil,
			nil,
			nil,
			nil,
			table.freeze({}) :: ActionTypes.ActionPredictionPolicyCatalog,
			table.freeze({}) :: MovementTypes.MovementPredictions
	elseif type(config) ~= "table" then
		return nil, nil, nil, { system = "Client", reason = "ClientConfigInvalid" }, nil, nil
	end

	for field: any in next, config do
		if type(field) ~= "string" or not CONFIG_FIELDS[field] then
			return nil, nil, nil, { system = "Client", reason = "ClientConfigFieldUnknown" }, nil, nil
		end
	end

	local schemas: any = rawget(config, "actionRequestSchemas")

	local catalog: ActionRequestTypes.ActionRequestCatalog? = nil

	if schemas ~= nil then
		local reason: string?
		catalog, reason = ActionRequestCatalog.Compile(schemas)

		if catalog == nil then
			return nil, nil, nil, { system = "ActionRequest", reason = reason :: string }, nil, nil
		end
	end

	local policies: ActionTypes.ActionInputCatalog?, policyReason: string? =
		PolicyValidator.Compile(rawget(config, "actionInputPolicies"), catalog)

	if policies == nil then
		return nil, nil, nil, { system = "ActionInput", reason = policyReason :: string }, nil, nil
	end

	local predictions: PresentationTypes.ActionPredictionPolicyCatalog?, predictionReason: string? =
		PredictionPolicyValidator.Compile(rawget(config, "actionPredictionPolicies"), catalog)

	if predictions == nil then
		return nil, nil, nil, { system = "Presentation", reason = predictionReason :: string }, nil, nil
	end

	local hintPredictions: PresentationTypes.HintPredictionPolicyCatalog?, hintReason: string? =
		HintPolicyValidator.Compile(rawget(config, "hintPredictionPolicies"))

	if hintPredictions == nil then
		return nil, nil, nil, { system = "Presentation", reason = hintReason :: string }, nil, nil
	end

	local movementPredictions, movementReason =
		MovementValidator.Compile(rawget(config, "movementPredictions"), catalog, predictions)

	if movementPredictions == nil then
		return nil, nil, nil, { system = "Movement", reason = movementReason :: string }, nil, nil
	end

	local presentations: PresentationTypes.PresentationCatalog? = nil
	local rawPresentations: any = rawget(config, "presentations")

	if rawPresentations ~= nil then
		local reason: string?
		presentations, reason = PresentationRegistry.Prepare(rawPresentations, predictions, hintPredictions)

		if presentations == nil then
			return nil, nil, nil, { system = "Presentation", reason = reason :: string }, nil, nil
		end
	end

	return catalog, policies, presentations, nil, predictions, movementPredictions
end

local function dispose(callback: (() -> ())?): ()
	if callback == nil then
		return
	end

	local completed: boolean, reason: any = pcall(callback)

	if not completed then
		warn("[Networking] client cleanup failed: " .. tostring(reason))
	end
end

function Client.Init(config: ClientTypes.ClientInitConfig?): (boolean, StartupFailure?)
	if attempted then
		return false, { system = "Client", reason = "ClientInitAlreadyAttempted" }
	end

	attempted = true

	local requestCatalog: ActionRequestTypes.ActionRequestCatalog?, inputPolicies: ActionTypes.ActionInputCatalog?, presentations: PresentationTypes.PresentationCatalog?, configFailure: StartupFailure?, predictionPolicies: ActionTypes.ActionPredictionPolicyCatalog?, movementPredictions: MovementTypes.MovementPredictions? =
		prepare(config)

	if configFailure ~= nil then
		ObservationInstallation.ClearUninstalled()

		return false, configFailure
	end

	local diagnosticOwner = Diagnostics.Start()
	local dependencies: ClientTypes.Dependencies = injectedDependencies or defaultDependencies
	local deadline: number = dependencies.Now() + Constants.INIT_TIMEOUT_SECONDS
	local state: "AwaitBootstrap" | "AwaitAck" = "AwaitBootstrap"
	local finished: boolean = false
	local success: boolean = false
	local failure: StartupFailure? = nil
	local waitingThread: thread? = nil
	local disconnect: (() -> ())? = nil
	local cancelTimeout: (() -> ())? = nil
	local cleanupPresentation: (() -> ())? = nil
	local cleanupMovement: (() -> ())? = nil
	local predictionCore: ActionTypes.ActionPredictionCoordinator? = nil
	local cleanupConsumers: (() -> ())? = nil
	local cleanupInput: (() -> ())? = nil
	local cleanupActions: (() -> ())? = nil
	local cleanupControls: (() -> ())? = nil
	local cleanupActionRequests: (() -> ())? = nil

	local cleanupObservations: (() -> ())?, bindObservationRequests: () -> () =
		ObservationInstallation.Install(dependencies.Now)

	local protocol: SharedNetworkingTypes.ClientProtocol? = nil
	local receiveActors: ((any) -> ())? = nil
	local readiness: ClientTypes.ActorViewStateReadinessSource? = nil

	local function cancelTimer(): ()
		local cancel: (() -> ())? = cancelTimeout
		cancelTimeout = nil
		dispose(cancel)
	end

	local function cleanup(): ()
		local stopPresentation: (() -> ())? = cleanupPresentation
		cleanupPresentation = nil
		dispose(stopPresentation)
		dispose(cleanupMovement)
		cleanupMovement = nil

		if predictionCore then
			predictionCore.Destroy()
			predictionCore = nil
		end

		local stopControls: (() -> ())? = cleanupControls
		cleanupControls = nil
		dispose(stopControls)
		local stopActions: (() -> ())? = cleanupActions
		cleanupActions = nil
		dispose(stopActions)
		local stopInput: (() -> ())? = cleanupInput
		cleanupInput = nil
		dispose(stopInput)
		receiveActors = nil
		readiness = nil
		cancelTimer()
		local listener: (() -> ())? = disconnect
		disconnect = nil
		dispose(listener)
		local consumers: (() -> ())? = cleanupConsumers
		cleanupConsumers = nil
		dispose(consumers)
		local stopObservations: (() -> ())? = cleanupObservations
		cleanupObservations = nil
		dispose(stopObservations)
		-- After the command runtime, so its closing Unknown outcomes still correlate.
		local stopActionRequests: (() -> ())? = cleanupActionRequests
		cleanupActionRequests = nil
		dispose(stopActionRequests)
		protocol = nil
		Diagnostics.Stop(diagnosticOwner)
	end

	local function finish(accepted: boolean, reason: string?, system: string?): ()
		if finished then
			return
		end

		finished = true
		success = accepted

		if accepted then
			readyProtocol = protocol
			initialized = true
			cancelTimer()
		else
			failure = { system = system or "Networking", reason = reason :: string }
			cleanup()
		end

		if waitingThread ~= nil then
			local waiter: thread = waitingThread :: thread
			waitingThread = nil
			dependencies.Resume(waiter)
		end
	end

	local function terminate(reason: string): ()
		initialized = false
		readyProtocol = nil

		if finished then
			success = false
			cleanup()
		else
			finish(false, reason)
		end
	end

	shutdown = function(): ()
		terminate("ClientReset")
	end

	local discovered: boolean, endpoint: ClientTypes.ClientTransport?, discoveryReason: string? =
		pcall(dependencies.DiscoverTransport, deadline)

	if not discovered then
		finish(false, "StartupInternalFailure:" .. tostring(endpoint))
	elseif endpoint == nil then
		finish(false, discoveryReason or "TransportUnavailable")
	else
		local transport: ClientTypes.ClientTransport = endpoint

		local function sendReliable(payload: buffer): ()
			SendMetrics.Record(diagnosticOwner, true, payload)
			transport.SendReliable(payload)
		end

		local function receive(payload: any, ...: any): ()
			if finished then
				if
					success
					and receiveActors ~= nil
					and select("#", ...) == 0
					and typeof(payload) == "buffer"
					and buffer.len(payload) > 0
					and (
						buffer.readu8(payload, 0) == ActorConstants.PACKET_KIND
						or buffer.readu8(payload, 0) == CommandConstants.RESULT_KIND
					)
				then
					receiveActors(payload)
				end

				return
			end

			if select("#", ...) ~= 0 then
				finish(false, if state == "AwaitAck" then "ReadyRejected" else "MalformedBootstrap")

				return
			end

			local message: SharedNetworkingTypes.ProtocolMessage?, reason: string? = ProtocolCodec.Decode(payload)

			if message == nil then
				if reason == "UnknownMessageKind" then
					return
				end

				finish(
					false,
					if reason == "ProtocolMismatch"
							or reason == "UnsupportedSchema"
							or reason == "BootstrapTooLarge"
						then reason
						else if state == "AwaitAck" then "ReadyRejected" else "MalformedBootstrap"
				)

				return
			end

			if message.kind == "Reject" then
				finish(false, if message.reason == "MalformedPacket" then "MalformedBootstrap" else message.reason)
			elseif message.kind == "ReadyAck" then
				if state ~= "AwaitAck" then
					finish(false, "ReadyRejected")
				else
					-- All other installation steps and the handshake have succeeded.
					local requests = ActionRequestState.Get()

					if requests and movementPredictions and next(movementPredictions) ~= nil then
						predictionCore = PredictionCoordinator.new(predictionPolicies or {}, requests, readiness)
					end

					cleanupMovement = MovementInstallation.Install(movementPredictions or {}, predictionCore, readiness)

					if presentations ~= nil then
						local prediction: PresentationTypes.PresentationPredictionPort? = predictionCore

						if prediction == nil and requests ~= nil then
							prediction = {
								ObserveActionRequest = ActionState.ObserveActionRequest,
								ObserveStartPayloads = function(observer)
									return requests:ObserveStartPayloads(observer)
								end,
							}
						end

						local stopPresentation: (() -> ())?, presentationReason: string? =
							PresentationRuntime.Install(presentations, readiness, prediction)

						if stopPresentation == nil then
							finish(false, presentationReason, "Presentation")

							return
						end

						cleanupPresentation = stopPresentation
					end

					finish(true, nil)
				end
			elseif message.kind == "Bootstrap" and state == "AwaitBootstrap" then
				if message.manifest.version ~= Constants.PROTOCOL_VERSION then
					finish(false, "ProtocolMismatch")

					return
				end

				local reconstructed: SharedNetworkingTypes.ClientProtocol?, compileReason: string? =
					ManifestCompiler.Reconstruct(message.manifest)

				if reconstructed == nil then
					finish(false, compileReason or "UnsupportedSchema")

					return
				end

				protocol = reconstructed
				local installer: thread = coroutine.create(dependencies.InstallConsumers)

				local completed: boolean, installed: any, installReason: string?, consumerCleanup: (() -> ())? = coroutine.resume(
					installer,
					reconstructed,
					message.manifest,
					function(receiver: (any) -> ())
						receiveActors = receiver
					end,
					SendMetrics.Wrap(diagnosticOwner, true, transport.SendReliable),
					function(): boolean
						return initialized and success
					end,
					function(): ()
						terminate("ReliableConsumerFailed")
					end,
					if transport.SendUnreliable ~= nil
						then SendMetrics.Wrap(diagnosticOwner, false, transport.SendUnreliable)
						else nil,
					transport.ConnectUnreliable,
					function(source: ClientTypes.ActorViewStateReadinessSource): ()
						readiness = source
					end
				)

				if coroutine.status(installer) ~= "dead" then
					coroutine.close(installer)
					completed = false
					installed = "Yielded"
				end

				cleanupConsumers = consumerCleanup

				if not completed then
					finish(false, "StartupInternalFailure:" .. tostring(installed))

					return
				end

				if installed ~= true then
					finish(false, installReason or "InternalConsumerInitializationFailed")

					return
				end

				cleanupInput = InputInstallation.Install(function(): boolean
					return initialized and success
				end)

				if requestCatalog ~= nil then
					local stopRequests: (() -> ())?, requestReason: string? =
						ActionRequestInstallation.Install(requestCatalog, reconstructed)

					if stopRequests == nil then
						finish(false, requestReason, "ActionRequest")

						return
					end

					cleanupActionRequests = stopRequests
					bindObservationRequests()
				end

				cleanupActions = ActionInstallation.Install(function(): boolean
					return initialized and success
				end, inputPolicies)

				cleanupControls = ControlInstallation.Install(function(): boolean
					return initialized and success
				end)

				state = "AwaitAck"
				local ready: buffer?, readyReason: string? = ProtocolCodec.Encode({ kind = "Ready" })
				assert(ready ~= nil, readyReason)
				sendReliable(ready)
			end
		end

		local connected: boolean, connectReason: any = pcall(function(): ()
			disconnect = transport.ConnectReliable(function(payload: any, ...: any): ()
				local completed: boolean, reason: any = pcall(receive, payload, ...)

				if not completed then
					terminate("StartupInternalFailure:" .. tostring(reason))
				end
			end)

			cancelTimeout = dependencies.ScheduleTimeout(math.max(0, deadline - dependencies.Now()), function(): ()
				finish(false, "HandshakeTimeout")
			end)

			local hello: buffer?, reason: string? =
				ProtocolCodec.Encode({ kind = "Hello", version = Constants.PROTOCOL_VERSION })

			assert(hello ~= nil, reason)
			sendReliable(hello)
		end)

		if not connected then
			finish(false, "StartupInternalFailure:" .. tostring(connectReason))
		end
	end

	if not finished then
		waitingThread = coroutine.running()
		coroutine.yield()
	end

	return success, failure
end

function Client._IsInitialized(): boolean
	return initialized and readyProtocol ~= nil
end

function Client._SetDependenciesForTests(dependencies: ClientTypes.Dependencies): ()
	assert(not attempted, "ClientInitAlreadyAttempted")
	injectedDependencies = dependencies
end

function Client._ResetForTests(): ()
	if shutdown ~= nil then
		shutdown()
		shutdown = nil
	end

	ObservationInstallation.ClearUninstalled()

	attempted = false
	initialized = false
	readyProtocol = nil
	injectedDependencies = nil
end

return Client
