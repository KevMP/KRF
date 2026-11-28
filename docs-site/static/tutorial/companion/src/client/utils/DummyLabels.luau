--!strict
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local KRF = require(ReplicatedStorage.Packages.KRF)

local DummyLabels = {}
type Label = { gui: BillboardGui, text: TextLabel, view: KRF.ActorView }

function DummyLabels.Start(): ()
	local labels: { [KRF.ActorView]: Label } = {}
	local playerGui = Players.LocalPlayer:WaitForChild("PlayerGui")
	RunService.Heartbeat:Connect(function()
		local seen: { [KRF.ActorView]: boolean } = {}
		for _, view in KRF.ActorViewRegistry.GetAllActorViews() do
			local model = view:GetModel()
			local folder = workspace:FindFirstChild("Dummies")
			local root = if model ~= nil then model:FindFirstChild("HumanoidRootPart") else nil
			if model == nil or folder == nil or model.Parent ~= folder or root == nil or not root:IsA("BasePart") then
				continue
			end
			seen[view] = true
			local label = labels[view]
			if label == nil then
				local gui = Instance.new("BillboardGui")
				gui.Name = "TrainingDummyHealth"
				gui.Size = UDim2.fromOffset(200, 68)
				gui.StudsOffset = Vector3.new(0, 4.5, 0)
				gui.MaxDistance = 65
				gui.AlwaysOnTop = true
				gui.Parent = playerGui
				local text = Instance.new("TextLabel")
				text.Size = UDim2.fromScale(1, 1)
				text.BackgroundColor3 = Color3.fromRGB(20, 29, 34)
				text.BackgroundTransparency = 0.15
				text.TextColor3 = Color3.fromRGB(237, 245, 235)
				text.Font = Enum.Font.GothamMedium
				text.TextSize = 16
				text.TextWrapped = true
				text.Parent = gui
				local corner = Instance.new("UICorner")
				corner.CornerRadius = UDim.new(0, 8)
				corner.Parent = text
				label = { gui = gui, text = text, view = view }
				labels[view] = label
			end
			label.gui.Adornee = root
			local resources = view:GetResources()
			local health = resources:GetCurrent("Health") or 0
			local text = `Training dummy\n{math.ceil(health)}/{resources:GetMax("Health") or 200} Health`
			if health <= 0 then
				text ..= "\nRecovering..."
			else
				local tags = view:GetTags()
				if tags:HasTag("Burning") then
					text ..= "\nBurning: 4 damage / second"
				end
				if tags:HasTag("Chilled") then
					text ..= "\nChilled: 50% movement speed"
				end
			end
			label.text.Text = text
		end
		for view, label in labels do
			if not seen[view] then
				label.gui:Destroy()
				labels[view] = nil
			end
		end
	end)
end

return DummyLabels
