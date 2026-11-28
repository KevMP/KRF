--!strict
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local KRF = require(ReplicatedStorage.Packages.KRF)
local Realms = require(ReplicatedStorage.Shared.Realms)
local LocalCharacter = require(script.Parent.LocalCharacter)
local DummyLabels = require(script.Parent.utils.DummyLabels)

local Hud = {}

local function watch(view: KRF.ActorView): ()
	local cultivation = view:GetDomain("Cultivation")
	local brokeThrough = if cultivation ~= nil then cultivation:GetEvent("BrokeThrough") else nil
	if brokeThrough ~= nil then
		brokeThrough:Connect(function(payload: { Realm: number })
			local model = view:GetModel()
			local name = if model ~= nil then model.Name else "A cultivator"
			print(`{name} reached {Realms.NAMES[payload.Realm]}`)
		end)
	end
end

function Hud.Start(): ()
	local gui = Instance.new("ScreenGui")
	gui.Name = "CultivationHud"
	gui.ResetOnSpawn = false
	gui.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
	local panel = Instance.new("TextLabel")
	panel.Position = UDim2.fromOffset(16, 8)
	panel.Size = UDim2.new(1, -32, 0, 78)
	panel.BackgroundColor3 = Color3.fromRGB(20, 29, 34)
	panel.BackgroundTransparency = 0.12
	panel.TextColor3 = Color3.fromRGB(237, 245, 235)
	panel.Font = Enum.Font.GothamMedium
	panel.TextSize = 16
	panel.TextWrapped = true
	panel.Text = "Connecting to the training ground..."
	panel.Parent = gui
	local constraint = Instance.new("UISizeConstraint")
	constraint.MaxSize = Vector2.new(440, 78)
	constraint.Parent = panel
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 12)
	corner.Parent = panel
	local message = Instance.new("TextLabel")
	message.Position = UDim2.fromOffset(16, 92)
	message.Size = UDim2.new(1, -32, 0, 42)
	message.BackgroundTransparency = 1
	message.TextColor3 = Color3.fromRGB(255, 233, 167)
	message.TextStrokeTransparency = 0.25
	message.TextSize = 16
	message.Font = Enum.Font.GothamMedium
	message.TextWrapped = true
	message.Text = ""
	message.Parent = gui
	gui.Parent = Players.LocalPlayer:WaitForChild("PlayerGui")

	local clearAt = 0
	KRF.ClientActionRuntime.OnActionRequest:Connect(function(event: KRF.ActionRequestEvent)
		if event.kind ~= "RequestOutcome" or event.operation ~= "Start" or event.status == "Accepted" then
			return
		end
		message.Text = if event.status == "Unknown"
			then "Waiting for the server. Try again in a moment."
			elseif event.actionId == "Breakthrough" then "Fill Qi, then hold Breakthrough for 5 seconds."
			else "Need more Qi, or the technique is still recovering."
		clearAt = os.clock() + 3
	end)

	DummyLabels.Start()
	KRF.ActorViewRegistry.OnActorViewAdded:Connect(watch)
	for _, view in KRF.ActorViewRegistry.GetAllActorViews() do
		watch(view)
	end
	RunService.RenderStepped:Connect(function()
		local camera = workspace.CurrentCamera
		if camera ~= nil then
			local size = camera.ViewportSize
			local width = math.min(440, if size.X > size.Y then size.X - 200 else size.X - 32)
			panel.Size = UDim2.fromOffset(width, 78)
			message.Size = UDim2.fromOffset(width, 42)
			panel.TextSize = if size.X < 600 then 14 else 16
		end
		local view = LocalCharacter.Get()
		if view == nil then
			panel.Text = "Connecting to the training ground..."
			return
		end
		local resources = view:GetResources()
		local domain = view:GetDomain("Cultivation")
		local realm: number = if domain ~= nil then domain:GetState().Realm else 1
		local state = if view:GetActions():IsActionActive("Breakthrough")
			then "Breaking through: keep holding!"
			elseif view:GetTags():HasTag("Meditating") then "Meditating: +11 Qi / second"
			else "Face a dummy. Tap Flame or Frost."
		panel.Text =
			`{Realms.NAMES[realm]}  |  Qi {math.floor(resources:GetCurrent("Qi") or 0)}/{resources:GetMax("Qi") or 100}\n{state}\nHold Meditate to refill Qi.`
		if clearAt > 0 and os.clock() > clearAt then
			message.Text = ""
			clearAt = 0
		end
	end)
end

return Hud
