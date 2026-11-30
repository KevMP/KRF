--!strict
local RunService = game:GetService("RunService")
local MovementTypes = require(script.Parent.Parent.types)
local MotionConfig = require(script.Parent.MotionConfig)
local MotionActuator = require(script.Parent.MotionActuator)

type Record = { id: number, config: MotionConfig.Config, actuator: MotionActuator.Actuator }

type RuntimeState = {
	model: Model?,
	root: BasePart?,
	assembly: BasePart?,
	lost: boolean,
	destroyed: boolean,
	nextId: number,
	records: { [number]: Record },
	connection: RBXScriptConnection?,
	canExecute: ((BasePart) -> boolean)?,
	allowRecovery: boolean,
	selectRoot: ((Model) -> BasePart?)?,
}

local MotionRuntime = {}
MotionRuntime.__index = MotionRuntime

export type Runtime = typeof(setmetatable({} :: RuntimeState, MotionRuntime))

function MotionRuntime.new(
	model: Model?,
	canExecute: ((BasePart) -> boolean)?,
	allowRecovery: boolean?,
	selectRoot: ((Model) -> BasePart?)?
): Runtime
	return setmetatable({
		model = model,
		root = nil,
		assembly = nil,
		lost = false,
		destroyed = false,
		nextId = 0,
		records = {},
		connection = nil,
		canExecute = canExecute,
		allowRecovery = allowRecovery == true,
		selectRoot = selectRoot,
	}, MotionRuntime)
end

function MotionRuntime.Release(self: Runtime, id: number): ()
	local record: Record? = self.records[id]

	if record == nil then
		return
	end

	self.records[id] = nil

	if next(self.records) == nil and self.connection then
		self.connection:Disconnect()
		self.connection = nil
	end

	MotionActuator.Destroy(record.actuator)
end

function MotionRuntime.Clear(self: Runtime): ()
	for id: number in self.records do
		self:Release(id)
	end
end

function MotionRuntime.Resolve(self: Runtime, candidateRoot: BasePart?): (BasePart?, string?, BasePart?)
	if self.destroyed then
		return nil, "MovementControllerDestroyed", nil
	end

	if self.lost then
		local bound: BasePart? = self.root

		if
			self.allowRecovery
			and bound
			and self.model
			and self.model:IsDescendantOf(workspace)
			and bound:IsDescendantOf(self.model)
			and bound.AssemblyRootPart == self.assembly
			and not bound.Anchored
			and self.assembly
			and not self.assembly.Anchored
		then
			self.lost = false
		else
			return nil, "MotionAssemblyLost", nil
		end
	end

	local model: Model? = self.model
	local root: BasePart? = self.root or candidateRoot

	if root == nil and model ~= nil and self.selectRoot then
		root = self.selectRoot(model)
	elseif root == nil and model ~= nil then
		if model:FindFirstChildOfClass("Humanoid") ~= nil then
			local candidate: Instance? = nil

			for _, child: Instance in model:GetChildren() do
				if child.Name == "HumanoidRootPart" then
					if candidate ~= nil then
						return nil, "MotionRootAmbiguous", nil
					end

					candidate = child
				end
			end

			root = if candidate and candidate:IsA("BasePart") then candidate else nil
		else
			root = model.PrimaryPart
		end
	end

	if root == nil then
		return nil, "MotionRootMissing", nil
	end

	if self.canExecute and not self.canExecute(root) then
		self:Clear()

		return nil, "MotionOwnershipUnavailable", nil
	end

	local assembly: BasePart? = root.AssemblyRootPart

	local usable: boolean = model ~= nil
		and model:IsDescendantOf(workspace)
		and root:IsDescendantOf(model)
		and assembly ~= nil
		and not root.Anchored
		and not assembly.Anchored
		and root.AssemblyMass > 0
		and root.AssemblyMass < math.huge

	if not usable or (self.assembly ~= nil and assembly ~= self.assembly) then
		if self.root ~= nil then
			self.lost = true
			self:Clear()

			return nil, "MotionAssemblyLost", nil
		end

		return nil, "MotionAssemblyUnusable", nil
	end

	return root, nil, assembly
end

function MotionRuntime.Step(self: Runtime): ()
	local root: BasePart? = self:Resolve()

	if not root then
		return
	end

	for id: number, record: Record in self.records do
		local actuator: MotionActuator.Actuator = record.actuator

		if actuator.constraint.Parent ~= root or actuator.attachment.Parent ~= root then
			self:Release(id)
		else
			MotionActuator.RefreshCenter(actuator, root, record.config)
		end
	end
end

function MotionRuntime.AttemptImpulse(self: Runtime, impulse: Vector3): (boolean, string?, boolean)
	if self.destroyed then
		return false, "MovementControllerDestroyed", false
	end

	if not MotionConfig.IsVector(impulse) then
		return false, "MotionVectorInvalid", false
	end

	local root: BasePart?, reason: string?, assembly: BasePart? = self:Resolve()

	if root == nil then
		return false, reason, false
	end

	local success: boolean, applied: any, impulseReason: string? = pcall(MotionActuator.ApplyImpulse, root, impulse)

	if not success then
		return false, "MotionActuationFailed", true
	end

	if not applied then
		return false, impulseReason, false
	end

	local stillUsable: BasePart?, finalReason: string?, currentAssembly: BasePart? = self:Resolve(root)

	if stillUsable ~= root or currentAssembly ~= assembly then
		return false, finalReason or "MotionActuationFailed", true
	end

	self.root = root
	self.assembly = assembly

	return true, nil, true
end

function MotionRuntime.ApplyImpulse(self: Runtime, impulse: Vector3): (boolean, string?)
	local applied: boolean, reason: string? = self:AttemptImpulse(impulse)

	return applied, reason
end

function MotionRuntime.Update(self: Runtime, id: number, options: any): (boolean, string?)
	local record: Record? = self.records[id]

	if record == nil then
		return false, "MotionReleased"
	end

	local root: BasePart? = self:Resolve()

	if root == nil or self.records[id] ~= record then
		return false, "MotionReleased"
	end

	local config: MotionConfig.Config?, reason: string? =
		MotionConfig.Prepare(record.config.kind, options, record.config)

	if config == nil then
		return false, reason
	end

	local success: boolean = pcall(MotionActuator.Update, record.actuator, config, root)

	-- Native property callbacks may release the handle or destroy its owner.
	if not success or self.records[id] ~= record then
		self:Release(id)

		return false, "MotionReleased"
	end

	record.config = config

	return true, nil
end

function MotionRuntime.Create(
	self: Runtime,
	kind: MovementTypes.MotionKind,
	options: any
): (MovementTypes.MotionHandle<any>?, string?)
	if self.destroyed then
		return nil, "MovementControllerDestroyed"
	end

	local config: MotionConfig.Config?, reason: string? = MotionConfig.Prepare(kind, options, nil)

	if config == nil then
		return nil, reason
	end

	local root: BasePart?, rootReason: string?, assembly: BasePart? = self:Resolve()

	if root == nil then
		return nil, rootReason
	end

	local actuator: MotionActuator.Actuator?, actuatorReason: string? = MotionActuator.Create(root, config)

	if actuator == nil then
		return nil, actuatorReason
	end

	-- Parenting an actuator can synchronously invoke consumer teardown.
	local stillUsable: BasePart?, finalReason: string?, currentAssembly: BasePart? = self:Resolve(root)

	if
		stillUsable ~= root
		or currentAssembly ~= assembly
		or actuator.attachment.Parent ~= root
		or actuator.constraint.Parent ~= root
	then
		MotionActuator.Destroy(actuator)

		return nil, finalReason or "MotionActuationFailed"
	end

	self.root = root
	self.assembly = assembly
	self.nextId += 1

	local id: number = self.nextId

	self.records[id] = { id = id, config = config, actuator = actuator }

	if self.connection == nil then
		self.connection = RunService.PreSimulation:Connect(function()
			self:Step()
		end)
	end

	local runtime: Runtime = self

	local handle: MovementTypes.MotionHandle<any> = {
		Update = function(_handle: MovementTypes.MotionHandle<any>, patch: any): (boolean, string?)
			return runtime:Update(id, patch)
		end,
		Release = function(_handle: MovementTypes.MotionHandle<any>): ()
			runtime:Release(id)
		end,
	}

	return table.freeze(handle), nil
end

function MotionRuntime.GetActiveMotions(self: Runtime): { MovementTypes.MotionSnapshot }
	-- Also enforce loss synchronously when inspected between simulation steps.
	if next(self.records) ~= nil then
		self:Step()
	end

	local snapshots: { MovementTypes.MotionSnapshot } = {}

	for id: number, record: Record in self.records do
		local config: MotionConfig.Config = record.config

		local snapshot: MovementTypes.MotionSnapshot = table.freeze({
			id = id,
			kind = config.kind,
			velocity = config.velocity,
			force = config.force,
			position = config.position,
			maxForce = config.maxForce,
			maxVelocity = config.maxVelocity,
			responsiveness = config.responsiveness,
		})

		table.insert(snapshots, snapshot)
	end

	table.sort(snapshots, function(left: MovementTypes.MotionSnapshot, right: MovementTypes.MotionSnapshot): boolean
		return left.id < right.id
	end)

	return table.freeze(snapshots)
end

function MotionRuntime.Destroy(self: Runtime): ()
	if self.destroyed then
		return
	end

	self.destroyed = true
	self:Clear()
	self.root = nil
	self.assembly = nil
	self.model = nil
end

return MotionRuntime
