--!strict
local ActionTypes = require(script.Parent.types)
local ActorTypes = require(script.Parent.Parent.Actor.types)
local TagTypes = require(script.Parent.Parent.Tags.types)
local SignalTypes = require(script.Parent.Parent.Parent.shared.Signal.types)
local SignalModule = require(script.Parent.Parent.Parent.shared.Signal.SignalModule)
local OwnedSignalsModule = require(script.Parent.Parent.Parent.shared.Signal.OwnedSignals)
local ActionRegistry = require(script.Parent.ActionRegistry)
local ActionControllerHooks = require(script.Parent.utils.ActionControllerHooks)
local ActionControllerGrantsModule = require(script.Parent.utils.ActionControllerGrants)
local ActionControllerInstancesModule = require(script.Parent.utils.ActionControllerInstances)
local ActionControllerTagRequirements = require(script.Parent.utils.ActionControllerTagRequirements)
local ActionControllerResources = require(script.Parent.utils.ActionControllerResources)

type Actor = ActorTypes.Actor
type ActionController = ActionTypes.InternalActionController
type ActionLifecycleEvent = ActionTypes.ActionLifecycleEvent
type ActionInterruptedEvent = ActionTypes.ActionInterruptedEvent
type ActionRequestResult = ActionTypes.ActionRequestResult
type LoadedActionDefinition = ActionTypes.LoadedActionDefinition
type ActionControllerGrants = ActionControllerGrantsModule.ActionControllerGrants
type ActionControllerInstances = ActionControllerInstancesModule.ActionControllerInstances

local ActionControllerModule = {}

function ActionControllerModule.new(actor: Actor): ActionController
	assert(ActionRegistry.IsLoaded(), "ActionRegistryNotLoaded")

	local catalog: { LoadedActionDefinition } = ActionRegistry.GetAll()
	local grantChangedSignal: SignalTypes.Signal<Actor, string, boolean> = SignalModule.new()
	local startedSignal: SignalTypes.Signal<ActionLifecycleEvent> = SignalModule.new()
	local endedSignal: SignalTypes.Signal<ActionLifecycleEvent> = SignalModule.new()
	local interruptedSignal: SignalTypes.Signal<ActionInterruptedEvent> = SignalModule.new()

	local ownedSignals: SignalTypes.OwnedSignals =
		OwnedSignalsModule.new({ grantChangedSignal, startedSignal, endedSignal, interruptedSignal })

	local controllerState: { destroyed: boolean } = { destroyed = false }

	local grants: ActionControllerGrants =
		ActionControllerGrantsModule.new(actor, catalog, ownedSignals, grantChangedSignal, controllerState)

	local instances: ActionControllerInstances = ActionControllerInstancesModule.new(
		actor,
		ownedSignals,
		startedSignal,
		endedSignal,
		interruptedSignal,
		controllerState
	)

	local controller: ActionController = {} :: ActionController
	local tags: TagTypes.TagController? = actor:GetController("TagController") :: TagTypes.TagController?
	local tagAddedConnection: SignalTypes.Connection? = nil

	if tags ~= nil then
		tagAddedConnection = tags.OnTagAdded:Connect(function(_actor: Actor, tagId: string): ()
			instances:InterruptForTag(tagId)
		end)
	end

	function controller:SetGrants(sourceId: string, actionIds: { string }): (boolean, string?)
		return grants:SetGrants(sourceId, actionIds)
	end

	function controller:IsActionGranted(actionId: string): boolean
		return grants:IsGranted(actionId)
	end

	function controller:GetGrantedActions(): { string }
		return grants:GetGrantedActions()
	end

	-- The optional guard is the framework-private network authority fence. It runs inside
	-- Start after every authored decision and before costs, preemption, Tags or commit.
	local function runGuard(actionId: string, guard: ActionTypes.ActionStartGuard): string?
		local succeeded: boolean, reason: any, _second: any, failureKind: string?, failureDetail: any =
			ActionControllerHooks.RunNonSuspending(guard)

		if not succeeded then
			ActionControllerHooks.WarnFailure(actor, actionId, "startGuard", failureDetail or failureKind)

			return if failureKind == "Yielded" then "ActionStartGuardYielded" else "ActionStartGuardFailed"
		end

		if reason ~= nil and (type(reason) ~= "string" or reason == "") then
			return "ActionStartGuardFailed"
		end

		return reason
	end

	local function requestAction(
		actionId: string,
		parameters: any?,
		guard: ActionTypes.ActionStartGuard?
	): ActionRequestResult
		if controllerState.destroyed then
			return { accepted = false, reason = "ActionControllerDestroyed" }
		end

		if not actor.enabled then
			return { accepted = false, reason = "ActorDisabled" }
		end

		if type(actionId) ~= "string" then
			return { accepted = false, reason = "ActionIdMustBeString" }
		end

		if actionId == "" then
			return { accepted = false, reason = "ActionIdCannotBeEmpty" }
		end

		local definition: LoadedActionDefinition? = ActionRegistry.Get(actionId)

		if definition == nil then
			return { accepted = false, reason = "UnknownActionId:" .. actionId }
		end

		if not grants:IsGranted(actionId) then
			return { accepted = false, reason = "ActionNotGranted" }
		end

		local tagReason: string? = ActionControllerTagRequirements.Validate(actor, definition)

		if tagReason ~= nil then
			return { accepted = false, reason = tagReason }
		end

		local _preflightPlan: ActionControllerResources.ResourcePlan?, resourceReason: string? =
			ActionControllerResources.Resolve(actor, definition)

		if resourceReason ~= nil then
			return { accepted = false, reason = resourceReason }
		end

		local implementation, factoryReason = ActionRegistry.CreateExecution(actionId)

		if implementation == nil then
			return { accepted = false, reason = factoryReason or "ActionFactoryInvalidResult" }
		end

		local callback = implementation.onCanStart

		if callback ~= nil then
			local startContext = table.freeze({ actor = actor, actionId = actionId, parameters = parameters })

			local succeeded: boolean, allowed: any, customReason: any, failureKind: string?, failureDetail: any =
				ActionControllerHooks.RunNonSuspending(callback, startContext)

			if not succeeded then
				ActionControllerHooks.WarnFailure(actor, actionId, "onCanStart", failureDetail or failureKind)

				return {
					accepted = false,
					reason = if failureKind == "Yielded" then "ActionCanStartYielded" else "ActionCanStartFailed",
				}
			end

			if type(allowed) ~= "boolean" then
				warn(
					"[ActionController] onCanStart invalid result actorId=" .. actor:GetId() .. " actionId=" .. actionId
				)

				return { accepted = false, reason = "ActionCanStartInvalidResult" }
			end

			if not allowed then
				return {
					accepted = false,
					reason = if type(customReason) == "string" and customReason ~= ""
						then customReason
						else "ActionCanStartRejected",
				}
			end
		end

		if controllerState.destroyed then
			return { accepted = false, reason = "ActionControllerDestroyed" }
		end

		if not actor.enabled then
			return { accepted = false, reason = "ActorDisabled" }
		end

		if not grants:IsGranted(actionId) then
			return { accepted = false, reason = "ActionNotGranted" }
		end

		local sequenceId: number?, lockReason: string? = instances:Start(
			actionId,
			implementation,
			parameters,
			definition,
			function(): string?
				if controllerState.destroyed then
					return "ActionControllerDestroyed"
				end

				if not actor.enabled then
					return "ActorDisabled"
				end

				if not grants:IsGranted(actionId) then
					return "ActionNotGranted"
				end

				local currentTagReason: string? = ActionControllerTagRequirements.Validate(actor, definition)

				if currentTagReason ~= nil then
					return currentTagReason
				end

				return if guard ~= nil then runGuard(actionId, guard) else nil
			end
		)

		if sequenceId == nil then
			return { accepted = false, reason = lockReason or "ActionLockConflict" }
		end

		return { accepted = true, sequenceId = sequenceId }
	end

	function controller:RequestAction(actionId: string, parameters: any?): ActionRequestResult
		return requestAction(actionId, parameters, nil)
	end

	function controller:_requestGuardedAction(
		actionId: string,
		parameters: any?,
		guard: ActionTypes.ActionStartGuard
	): ActionRequestResult
		return requestAction(actionId, parameters, guard)
	end

	function controller:RequestStop(sequenceId: number, parameters: any?): (boolean, string?)
		return instances:RequestStop(sequenceId, parameters)
	end

	function controller:EndAction(sequenceId: number): (boolean, string?)
		return instances:EndAction(sequenceId)
	end

	function controller:InterruptAction(sequenceId: number, reason: string): (boolean, string?)
		return instances:InterruptAction(sequenceId, reason)
	end

	function controller:_observeMutations(callback: ({ ActionTypes.ActionReplicationMutation }) -> ()): () -> ()
		return instances:ObserveMutations(callback)
	end

	function controller:_getActiveReplicationState(): { ActionTypes.ActionReplicationIdentity }
		return instances:GetActiveReplicationState()
	end

	function controller:Destroy(): ()
		if controllerState.destroyed then
			return
		end

		controllerState.destroyed = true

		if tagAddedConnection ~= nil then
			tagAddedConnection:Disconnect()
			tagAddedConnection = nil
		end

		local success: boolean, failure: any = pcall(instances.Destroy, instances)
		grants:Destroy()
		ownedSignals:Destroy()

		if not success then
			error(failure, 0)
		end
	end

	controller.OnActionGrantChanged = SignalModule.wrapEvent(grantChangedSignal)
	controller.OnActionStarted = SignalModule.wrapEvent(startedSignal)
	controller.OnActionEnded = SignalModule.wrapEvent(endedSignal)
	controller.OnActionInterrupted = SignalModule.wrapEvent(interruptedSignal)

	return controller
end

return ActionControllerModule
