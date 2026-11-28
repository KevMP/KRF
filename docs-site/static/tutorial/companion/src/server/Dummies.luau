--!strict
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local KRF = require(ReplicatedStorage.Packages.KRF)
local Techniques = require(ReplicatedStorage.Shared.Techniques)

local Dummies = {}

local LIMIT: number = 4
local DISTANCE: number = 6

local spawned: { Model } = {}
local folder: Folder? = nil
local pending: number = 0

local function container(): Folder
	local current: Folder? = folder

	if current == nil then
		local created: Folder = Instance.new("Folder")
		created.Name = "Dummies"
		created.Parent = workspace
		current = created
		folder = created
	end

	return current :: Folder
end

local function remove(model: Model): ()
	local index: number? = table.find(spawned, model)

	if index ~= nil then
		table.remove(spawned, index)
	end

	local actor: KRF.Actor? = KRF.ActorRegistry.GetActorByModel(model)

	if actor ~= nil then
		KRF.ActorRuntime.UnregisterActor(actor, "DummyRemoved")
	end

	model:Destroy()
end

local function build(): Model?
	local description: HumanoidDescription = Instance.new("HumanoidDescription")
	description.HeadColor = Color3.fromRGB(200, 170, 120)
	description.TorsoColor = Color3.fromRGB(120, 90, 60)
	description.LeftArmColor = description.HeadColor
	description.RightArmColor = description.HeadColor
	description.LeftLegColor = description.TorsoColor
	description.RightLegColor = description.TorsoColor

	local ok: boolean, created: Model | string = pcall(function(): Model
		return Players:CreateHumanoidModelFromDescriptionAsync(description, Enum.HumanoidRigType.R15)
	end)

	if not ok then
		warn(`Could not build a dummy rig: {tostring(created)}`)
		return nil
	end

	return created :: Model
end

function Dummies.Spawn(at: CFrame): ()
	if pending >= LIMIT then
		return
	end
	pending += 1
	local model: Model? = build()
	pending -= 1

	if model == nil then
		return
	end

	while #spawned >= LIMIT do
		remove(spawned[1])
	end

	local humanoid: Humanoid = model:FindFirstChildOfClass("Humanoid") :: Humanoid
	humanoid.DisplayName = "Dummy"
	humanoid.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
	model.Name = "Dummy"

	model:PivotTo(at + Vector3.new(0, 3, 0))
	model.Parent = container()
	table.insert(spawned, model)

	local root: BasePart? = model.PrimaryPart

	if root ~= nil then
		root:SetNetworkOwner(nil)
	end

	local actor: KRF.Actor?, reason: string? = KRF.ActorRuntime.RegisterActor(model)

	if actor == nil then
		warn(`Could not register a dummy as an Actor: {reason}`)
		remove(model)
		return
	end

	local resources = actor:GetController("ResourceController") :: KRF.ResourceController
	local tags = actor:GetController("TagController") :: KRF.TagController
	local restoring = false
	resources.OnResourceChanged:Connect(function(change: KRF.ResourceChange)
		if change.resourceId ~= "Health" or change.currentNewValue > 0 or restoring then
			return
		end
		restoring = true
		task.delay(3, function(): ()
			if KRF.ActorRegistry.GetActorByModel(model) ~= actor then
				return
			end
			tags:RemoveTag("Burning")
			tags:RemoveTag("Chilled")
			resources:SetCurrent("Health", Techniques.DUMMY_HEALTH)
			restoring = false
		end)
	end)
end

function Dummies.SpawnInFrontOf(model: Model): ()
	local pivot: CFrame = model:GetPivot()
	local position: Vector3 = pivot:PointToWorldSpace(Vector3.new(0, 0, -DISTANCE))
	local facing: Vector3 = Vector3.new(pivot.Position.X, position.Y, pivot.Position.Z)

	task.spawn(Dummies.Spawn, CFrame.lookAt(position, facing))
end

function Dummies.Start(): ()
	local spawnLocation: SpawnLocation? = workspace:FindFirstChildWhichIsA("SpawnLocation", true)
	local origin: Vector3 = if spawnLocation ~= nil then spawnLocation.Position else Vector3.zero
	for _, offset: number in { -5, 0, 5 } do
		local position: Vector3 = origin + Vector3.new(offset, 0, -10)
		task.spawn(Dummies.Spawn, CFrame.lookAt(position, Vector3.new(origin.X, position.Y, origin.Z)))
	end
end

return Dummies
