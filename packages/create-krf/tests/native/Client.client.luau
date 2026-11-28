--!strict
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local packages = ReplicatedStorage:WaitForChild("Packages")
local KRF = require(packages:WaitForChild("KRF"))

local control: RemoteEvent = ReplicatedStorage:WaitForChild("StarterTestControl") :: RemoteEvent
local registry: KRF.ActorViewRegistry = KRF.ActorViewRegistry
local actions: KRF.ClientActionRuntime = KRF.ClientActionRuntime
local localPlayer: Player = Players.LocalPlayer

local TIMEOUT = 20
local SERVER_ONLY_TAG = "TestSecret"
local SLOT = "AbilitySlot1"
local SLOT_ROUTE: KRF.RouteKey = { kind = "Input", inputId = SLOT, gesture = "Pressed" }

local previousIds: { string } = {}
local focusStarted: { [string]: boolean } = {}
local focusedAdded: { [string]: boolean } = {}
local leaked: boolean = false
local watching: { [KRF.ActorView]: boolean } = {}

local function waitFor(description: string, predicate: () -> boolean, timeout: number?): ()
	local deadline: number = os.clock() + (timeout or TIMEOUT)

	while not predicate() do
		if os.clock() > deadline then
			error(`Timed out waiting for {description}`, 0)
		end

		task.wait(0.05)
	end
end

local function viewsFor(ids: { string }): { KRF.ActorView }
	local views: { KRF.ActorView } = {}

	waitFor("ActorViews for every player Actor", function()
		table.clear(views)

		for _, id: string in ids do
			local view: KRF.ActorView? = registry.GetActorViewById(id)

			if view == nil then
				return false
			end

			table.insert(views, view)
		end

		return true
	end)

	return views
end

local function ownView(): KRF.ActorView
	local found: KRF.ActorView? = nil

	waitFor("the local character's ActorView", function()
		local character: Model? = localPlayer.Character
		found = if character ~= nil then registry.GetActorViewByModel(character) else nil
		return found ~= nil
	end)

	return found :: KRF.ActorView
end

local function assertNoServerOnlyState(): ()
	assert(not leaked, "A ServerOnly Tag event reached the client")

	for _, view: KRF.ActorView in registry.GetAllActorViews() do
		local tags: KRF.TagsView = view:GetTags()
		assert(
			not tags:HasTag(SERVER_ONLY_TAG) and tags:GetTag(SERVER_ONLY_TAG) == nil,
			"ServerOnly Tag reached the client"
		)

		for _, snapshot: KRF.ActiveTagSnapshot in tags:GetActiveTags() do
			assert(snapshot.tagId ~= SERVER_ONLY_TAG, "ServerOnly Tag listed in TagsView")
		end

		for _, domainId: string in view:GetDomainIds() do
			local domain: KRF.DomainView? = view:GetDomain(domainId)
			local state: any = if domain ~= nil then domain:GetState() else nil
			local encoded: string = HttpService:JSONEncode(state)
			assert(not string.find(encoded, SERVER_ONLY_TAG, 1, true), `ServerOnly Tag found in domain {domainId}`)
		end
	end
end

local function watchView(view: KRF.ActorView): ()
	if watching[view] then
		return
	end

	watching[view] = true

	local id: string = view:GetId()
	local tags: KRF.TagsView = view:GetTags()

	view:GetActions().OnActionStarted:Connect(function(snapshot: KRF.ActionSnapshot)
		if snapshot.actionId == "Focus" then
			focusStarted[id] = true
		end
	end)

	for _, event: KRF.Event<string> in { tags.OnTagAdded, tags.OnTagRefreshed, tags.OnTagRemoved, tags.OnTagExpired } do
		event:Connect(function(tagId: string)
			if tagId == "Focused" then
				focusedAdded[id] = true
			elseif tagId == SERVER_ONLY_TAG then
				leaked = true
			end
		end)
	end
end

local function assertControlsOwnView(): ()
	local view: KRF.ActorView = ownView()

	waitFor("Controls to take the local character's ActorView", function()
		return actions.GetControlledActor() == view
	end)

	local route = actions.GetEffectiveRoute(view, SLOT_ROUTE) :: any
	assert(
		route ~= nil and route.status == "Mapped" and route.sourceId == "Loadout" and route.targetKind == "Dynamic",
		"The Loadout routes the ability slot"
	)
end

local function watch(payload: { actorIds: { string } }): ()
	local again: boolean, failure: KRF.ClientStartupFailure? = KRF.Client.Init()
	assert(not again and failure ~= nil, "Startup.client.luau owns the one Client.Init")

	registry.OnActorViewAdded:Connect(watchView)

	for _, view: KRF.ActorView in viewsFor(payload.actorIds) do
		watchView(view)
	end

	assertControlsOwnView()
end

local function press(payload: { hold: number }): ()
	assertControlsOwnView()
	local view: KRF.ActorView = ownView()
	local route = actions.GetEffectiveRoute(view, SLOT_ROUTE)
	local equipped = route ~= nil and route.status == "Mapped"

	local container: Instance = localPlayer:WaitForChild("PlayerScripts"):WaitForChild("KRFInputs", TIMEOUT) :: Instance
	local action: Instance = (container:WaitForChild("Gameplay", TIMEOUT) :: Instance):WaitForChild(
			SLOT,
			TIMEOUT
		) :: Instance
	local driver: InputBinding = Instance.new("InputBinding")
	driver.Type = Enum.InputBindingType.Scriptable
	driver.Parent = action
	task.wait()

	driver:Fire(true)
	task.delay(payload.hold, function()
		driver:Fire(false)
		driver:Destroy()
	end)

	if equipped then
		waitFor("the predicted Focus glow", function()
			local model = view:GetModel()
			local glow = if model ~= nil then model:FindFirstChild("FocusGlow") else nil
			return glow ~= nil and glow:GetAttribute("EntrySource") == "ActionPrediction"
		end)
	end
end

local function unequip(payload: { hold: number }): ()
	local loadout = require(
		localPlayer:WaitForChild("PlayerScripts"):WaitForChild("Game"):WaitForChild("Controls"):WaitForChild("Loadout")
	) :: any

	loadout.Equip(SLOT, nil)
	press(payload)
	task.wait(payload.hold + 1)
	loadout.Equip(SLOT, "Focus")
end

local function observe(payload: { actorIds: { string }, exampleRemoved: boolean? }): ()
	local views: { KRF.ActorView } = viewsFor(payload.actorIds)
	assert(#registry.GetAllActorViews() == #payload.actorIds, "The client sees every player Actor")
	previousIds = payload.actorIds

	if payload.exampleRemoved then
		local again: boolean = KRF.Client.Init()
		assert(not again, "Startup.client.luau owns the one Client.Init")
		assert(localPlayer.PlayerScripts:FindFirstChild("KRFInputs") == nil, "No input is installed without Controls")
		assert(localPlayer.PlayerGui:FindFirstChild("EnergyDisplay") == nil, "No Energy display without the example")
		return
	end

	waitFor("Focus and Focused on every visible Actor", function()
		for _, id: string in payload.actorIds do
			if not focusStarted[id] or not focusedAdded[id] then
				return false
			end
		end

		return true
	end)

	for _, view: KRF.ActorView in views do
		local resources: KRF.ResourcesView = view:GetResources()
		assert(resources:GetMax("Energy") == 100, "Energy max replicates")
		assert((resources:GetCurrent("Energy") or 0) >= 10, "Regenerated Energy replicates to every client")
		waitFor("Focus glow cleanup after release", function()
			local model = view:GetModel()
			return model == nil or model:FindFirstChild("FocusGlow") == nil
		end)
	end

	local own: KRF.ActorView = ownView()
	local label: TextLabel = localPlayer.PlayerGui:WaitForChild("EnergyDisplay"):WaitForChild("Energy") :: TextLabel
	waitFor("the Energy display to show the local Actor's Energy", function()
		local current: number = math.floor(own:GetResources():GetCurrent("Energy") or 0)
		return label.Text == `Energy {current}/100`
	end)

	assertNoServerOnlyState()
end

local function respawned(payload: { actorIds: { string } }): ()
	viewsFor(payload.actorIds)

	for _, id: string in previousIds do
		if not table.find(payload.actorIds, id) then
			waitFor("the respawned character's old view to be removed", function()
				return registry.GetActorViewById(id) == nil
			end)
		end
	end

	assert(#registry.GetAllActorViews() == #payload.actorIds, "Old views are released")
	assertControlsOwnView()
	assertNoServerOnlyState()
	previousIds = payload.actorIds
end

local function published(payload: { actorId: string }): ()
	local view: KRF.ActorView = viewsFor({ payload.actorId })[1]
	assert(view:GetModel() == nil, "The character has not replicated yet")
	assert(actions.GetControlledActor() == nil, "Nothing is controlled before Controls starts")

	local controls =
		require(localPlayer:WaitForChild("PlayerScripts"):WaitForChild("Game"):WaitForChild("Controls")) :: any
	controls.Start()
end

local function bound(): ()
	assertControlsOwnView()
end

local function requestFireball(): ()
	local view: KRF.ActorView = ownView()
	local sequenceId: number?, reason: string? = actions.RequestAction(view, "Fireball")
	assert(sequenceId ~= nil, `The Fireball request was refused: {reason}`)
end

local function sendCommand(): ()
	local view: KRF.ActorView = ownView()
	local outcome: KRF.CommandResult? = nil
	local connection = KRF.CommandRuntime.OnCommandResult:Connect(function(result: KRF.CommandResult)
		if result.commandId == "CastSpell" then
			outcome = result
		end
	end)

	local requestId: number?, reason: string? = KRF.CommandRuntime.Send("CastSpell", view, nil)
	assert(requestId ~= nil, `CastSpell could not be sent: {reason}`)
	waitFor("the CastSpell result", function()
		return outcome ~= nil
	end)
	connection:Disconnect()

	local result: KRF.CommandResult = outcome :: KRF.CommandResult
	assert(
		result.status == "Rejected" and result.reason == "NotImplemented",
		`The generated Command rejects requests, got {result.status} {result.reason}`
	)
end

local function sendHint(): ()
	local sent: boolean, reason: string? = KRF.ClientHintRuntime.Send("Ping", ownView(), {})
	assert(sent, `Ping could not be sent: {reason}`)
end

local PHASES: { [string]: (any) -> () } = {
	RequestFireball = requestFireball,
	SendCommand = sendCommand,
	SendHint = sendHint,
	Watch = watch,
	Published = published,
	Bound = bound,
	Observe = observe,
	Respawned = respawned,
}

control.OnClientEvent:Connect(function(phase: string, encoded: string)
	local handler = PHASES[phase]
		or (
			if string.sub(phase, 1, 5) == "Press"
				then press
				elseif string.sub(phase, 1, 7) == "Unequip" then unequip
				else nil
		)

	if handler == nil then
		return
	end

	local ok: boolean, failure: any = pcall(handler, HttpService:JSONDecode(encoded))
	control:FireServer(phase, ok, if ok then nil else tostring(failure))
end)
