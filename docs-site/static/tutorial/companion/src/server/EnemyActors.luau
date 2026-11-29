--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local KRF = require(ReplicatedStorage.Packages.KRF)

type EnemyRecord = {
	actor: KRF.Actor,
	template: Model,
	pivot: CFrame,
	died: RBXScriptConnection?,
}

local EnemyActors = {}
local records: { [Model]: EnemyRecord } = {}
local ordered: { Model } = {}
local folder: Folder? = nil
local spawnTemplate: Model? = nil

local function removed(model: Model): ()
	local record = records[model]
	if record == nil then
		return
	end
	records[model] = nil
	local index = table.find(ordered, model)
	if index ~= nil then
		table.remove(ordered, index)
	end
	if record.died ~= nil then
		record.died:Disconnect()
	end
	if KRF.ActorRegistry.GetActorByModel(model) == record.actor then
		KRF.ActorRuntime.UnregisterActor(record.actor, "EnemyRemoved")
	end
	record.template:Destroy()
end

local function added(model: Model): ()
	if records[model] ~= nil then
		return
	end
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	if humanoid == nil then
		return
	end
	humanoid.Health = humanoid.MaxHealth
	local actor: KRF.Actor?, reason: string? = KRF.ActorRuntime.RegisterActor(model)
	assert(actor ~= nil, `Could not register {model.Name}: {tostring(reason)}`)
	local record: EnemyRecord = {
		actor = actor,
		template = model:Clone(),
		pivot = model:GetPivot(),
		died = nil,
	}
	records[model] = record
	table.insert(ordered, model)
	if spawnTemplate == nil then
		spawnTemplate = record.template:Clone()
	end
	local root = model.PrimaryPart
	if root ~= nil and not root.Anchored then
		root:SetNetworkOwner(nil)
	end
	record.died = humanoid.Died:Connect(function(): ()
		task.delay(3, function(): ()
			if
				records[model] ~= record
				or model.Parent ~= folder
				or KRF.ActorRegistry.GetActorByModel(model) ~= record.actor
			then
				return
			end
			local replacement = record.template:Clone()
			replacement:PivotTo(record.pivot)
			model:Destroy()
			replacement.Parent = folder
		end)
	end)
end

function EnemyActors.Start(): ()
	if folder ~= nil then
		return
	end
	local enemies = workspace:FindFirstChild("Enemies")
	assert(enemies ~= nil and enemies:IsA("Folder"), "The tutorial world is missing Workspace.Enemies")
	folder = enemies
	enemies.ChildAdded:Connect(function(child: Instance): ()
		if child:IsA("Model") then
			added(child)
		end
	end)
	enemies.ChildRemoved:Connect(function(child: Instance): ()
		if child:IsA("Model") then
			removed(child)
		end
	end)
	for _, child in enemies:GetChildren() do
		if child:IsA("Model") then
			added(child)
		end
	end
end

function EnemyActors.SpawnInFrontOf(character: Model): ()
	local template = spawnTemplate
	if folder == nil or template == nil then
		return
	end
	if #ordered >= 4 then
		ordered[1]:Destroy()
	end
	local pivot = character:GetPivot()
	local position = pivot:PointToWorldSpace(Vector3.new(0, 0, -6))
	local enemy = template:Clone()
	enemy:PivotTo(CFrame.lookAt(position, Vector3.new(pivot.Position.X, position.Y, pivot.Position.Z)))
	enemy.Parent = folder
end

return EnemyActors
