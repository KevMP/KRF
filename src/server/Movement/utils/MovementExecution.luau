--!strict
local RunService = game:GetService("RunService")
local ActorTypes = require(script.Parent.Parent.Parent.Actor.types)
local ActionTypes = require(script.Parent.Parent.Parent.Action.types)
local Types = require(script.Parent.Parent.types)
local Shared = require(script.Parent.Parent.Parent.Parent.shared.Movement.types)
local Physics = require(script.Parent.Parent.Parent.Parent.shared.Movement.utils.MotionRuntime)
local Intent = require(script.Parent.MotionIntent)
local Config = require(script.Parent.Parent.Parent.Parent.shared.Movement.utils.MotionConfig)
local Ownership = require(script.Parent.MovementOwnership)

export type ExecutionPlatform = {
	ResolveOwner: () -> Player?,
	ResolveCharacterOwner: () -> Player?,
	Assign: (BasePart, Player) -> (),
	IsReady: (BasePart, Player) -> boolean,
	Observe: ((Model) -> ()) -> () -> (),
}

local Execution = {}
Execution.__index = Execution

type State = {
	actor: ActorTypes.Actor,
	physical: Physics.Runtime,
	intent: Intent.Runtime,
	destroyed: boolean,
	disconnect: () -> (),
	connections: { RBXScriptConnection },
	partConnections: { [BasePart]: { RBXScriptConnection } },
	step: RBXScriptConnection?,
	lastStep: number,
	marked: BasePart?,
	resolveOwner: () -> Player?,
	refreshOwnership: () -> (),
}

export type Runtime = typeof(setmetatable({} :: State, Execution))

function Execution.new(actor: ActorTypes.Actor, platform: ExecutionPlatform?): Runtime
	local physical: Physics.Runtime = Physics.new(actor.model)

	local native: ExecutionPlatform = platform
		or {
			ResolveOwner = function()
				return Ownership.ResolveOwner(actor, nil, physical.root)
			end,
			ResolveCharacterOwner = function()
				return Ownership.ResolveCharacterOwner(actor)
			end,
			Assign = Ownership.Assign,
			IsReady = Ownership.IsReady,
			Observe = Ownership.Observe,
		}

	local resolveOwner = native.ResolveOwner

	physical.allowRecovery = resolveOwner() ~= nil

	physical.canExecute = function(root: BasePart): boolean
		return (if platform then resolveOwner() else Ownership.ResolveOwner(actor, nil, root)) == nil
	end

	local function ready(): boolean
		local player: Player? = resolveOwner()
		local root: BasePart? = physical:Resolve(nil, true)

		if not player or not root then
			return false
		end

		return native.IsReady(root, player)
	end

	local intent: Intent.Runtime = Intent.new(actor, {
		Now = function()
			return workspace:GetServerTimeNow()
		end,
		OwnerId = function()
			local player = resolveOwner()

			return if player then player.UserId else 0
		end,
		Ready = ready,
		ValidateActivation = function(actionId: string, sequenceId: number): boolean
			if native.ResolveCharacterOwner() == nil then
				return false
			end

			local controller = actor:GetController("ActionController") :: ActionTypes.InternalActionController?

			if controller then
				for _, activation in controller:_getActiveReplicationState() do
					if activation.actionId == actionId and activation.sequenceId == sequenceId then
						return true
					end
				end
			end

			return false
		end,
	})

	local self: Runtime = setmetatable({
		actor = actor,
		physical = physical,
		intent = intent,
		destroyed = false,
		disconnect = function() end,
		connections = {},
		partConnections = {},
		step = nil,
		lastStep = 0,
		marked = nil,
		resolveOwner = resolveOwner,
		refreshOwnership = function() end,
	}, Execution)

	local function refreshOwnership(): ()
		if self.destroyed then
			return
		end

		local player: Player? = resolveOwner()
		local root: BasePart? = physical:Resolve(nil, true)

		physical.allowRecovery = player ~= nil

		if self.marked and (self.marked ~= root or not player) then
			self.marked:SetAttribute("KRF_MotionActor", nil)
			self.marked = nil
		end

		if player and root then
			root:SetAttribute("KRF_MotionActor", actor:GetId())
			self.marked = root
		end

		if intent.ownerId ~= (if player then player.UserId else 0) then
			physical:Clear()
		end

		intent:Refresh()

		if player and not intent.ready then
			self:Watch()
		end
	end

	local function assign(): ()
		if self.destroyed then
			return
		end

		local player: Player? = resolveOwner()
		local root: BasePart? = physical:Resolve(nil, true)

		-- NPC ownership belongs to the game/engine; only Characters are assigned here.
		if player and root and native.ResolveCharacterOwner() == player then
			pcall(native.Assign, root, player)
		end

		refreshOwnership()
	end

	self.refreshOwnership = refreshOwnership

	self.disconnect = native.Observe(function(model: Model): ()
		if model == actor.model then
			assign()
		end
	end)

	if actor.model then
		table.insert(self.connections, actor.model:GetPropertyChangedSignal("PrimaryPart"):Connect(assign))
		table.insert(self.connections, actor.model.AncestryChanged:Connect(assign))

		local function unwatchPart(child: Instance): ()
			if not child:IsA("BasePart") then
				return
			end

			local listeners = self.partConnections[child]

			if listeners then
				self.partConnections[child] = nil

				for _, connection in listeners do
					connection:Disconnect()
				end
			end
		end

		local function watchPart(child: Instance): ()
			if child:IsA("BasePart") and not self.partConnections[child] then
				self.partConnections[child] = {
					child:GetPropertyChangedSignal("Name"):Connect(assign),
					child:GetPropertyChangedSignal("Anchored"):Connect(assign),
				}
			end
		end

		for _, child in actor.model:GetDescendants() do
			watchPart(child)
		end

		table.insert(self.connections, actor.model.DescendantAdded:Connect(watchPart))

		table.insert(
			self.connections,
			actor.model.DescendantAdded:Connect(function(child: Instance)
				if child.Parent == actor.model and (child:IsA("BasePart") or child:IsA("Humanoid")) then
					assign()
				end
			end)
		)

		table.insert(
			self.connections,
			actor.model.DescendantRemoving:Connect(function(child: Instance)
				unwatchPart(child)
				intent:Refresh()
			end)
		)
	end

	assign()

	return self
end

function Execution.Watch(self: Runtime): ()
	if self.destroyed or self.step then
		return
	end

	self.step = RunService.Heartbeat:Connect(function()
		self:Step()
	end)
end

function Execution.Step(self: Runtime): ()
	if self.destroyed then
		return
	end

	if os.clock() - self.lastStep < 0.05 then
		return
	end

	self.lastStep = os.clock()
	self.refreshOwnership()

	if self.intent.destroyed then
		if self.step then
			self.step:Disconnect()
			self.step = nil
		end

		return
	end

	local state = self.intent:Snapshot()

	if
		#state.active == 0
		and #state.impulses == 0
		and next(self.physical.records) == nil
		and (state.ready or state.ownerId == 0)
		and self.step
	then
		self.step:Disconnect()
		self.step = nil
	end
end

function Execution.ApplyImpulse(
	self: Runtime,
	impulse: Vector3,
	metadata: Types.MotionPredictionOptions?
): (boolean, string?)
	if self.destroyed then
		return false, "MovementControllerDestroyed"
	end

	if not Config.IsVector(impulse) then
		return false, "MotionVectorInvalid"
	end

	self.refreshOwnership()

	if not self.resolveOwner() then
		if metadata ~= nil and (type(metadata) ~= "table" or next(metadata :: any) ~= nil) then
			return false, "MotionPredictionOriginInvalid"
		end

		return self.physical:ApplyImpulse(impulse)
	end

	local root, reason, assembly = self.physical:Resolve(nil, true)

	if not root then
		return false, reason
	end

	local success: boolean, failure: string? = self.intent:ApplyImpulse(impulse, metadata, function()
		self.physical.root = root
		self.physical.assembly = assembly
	end)

	if success and not self.destroyed then
		self:Watch()
	end

	return success, failure
end

function Execution.Create(
	self: Runtime,
	kind: Shared.MotionKind,
	options: any,
	metadata: Types.MotionPredictionOptions?
): (Shared.MotionHandle<any>?, string?)
	if self.destroyed then
		return nil, "MovementControllerDestroyed"
	end

	local validated, configReason = Config.Prepare(kind, options, nil)

	if not validated then
		return nil, configReason
	end

	self.refreshOwnership()

	if not self.resolveOwner() then
		if metadata ~= nil and (type(metadata) ~= "table" or next(metadata :: any) ~= nil) then
			return nil, "MotionPredictionOriginInvalid"
		end

		local handle, reason = self.physical:Create(kind, options)

		if handle then
			self:Watch()
		end

		return handle, reason
	end

	local root, reason, assembly = self.physical:Resolve(nil, true)

	if not root then
		return nil, reason
	end

	local handle, failure = self.intent:Create(kind, options, metadata, function()
		self.physical.root = root
		self.physical.assembly = assembly
	end)

	if handle and not self.destroyed then
		self:Watch()
	end

	return handle, failure
end

function Execution.GetActiveMotions(self: Runtime): { Shared.MotionSnapshot }
	self.refreshOwnership()

	if not self.resolveOwner() then
		return self.physical:GetActiveMotions()
	end

	local snapshots: { Shared.MotionSnapshot } = {}

	for _, record in self.intent:Snapshot().active do
		local snapshot: any = table.clone(record.spec)
		snapshot.id = record.id
		table.insert(snapshots, table.freeze(snapshot) :: Shared.MotionSnapshot)
	end

	return table.freeze(snapshots)
end

function Execution.Destroy(self: Runtime): ()
	if self.destroyed then
		return
	end

	self.destroyed = true
	self.disconnect()

	for _, connection in self.connections do
		connection:Disconnect()
	end

	for _, listeners in self.partConnections do
		for _, connection in listeners do
			connection:Disconnect()
		end
	end

	table.clear(self.partConnections)

	if self.step then
		self.step:Disconnect()
		self.step = nil
	end

	if self.marked then
		self.marked:SetAttribute("KRF_MotionActor", nil)
		self.marked = nil
	end

	self.intent:Destroy()
	self.physical:Destroy()
end

return Execution
