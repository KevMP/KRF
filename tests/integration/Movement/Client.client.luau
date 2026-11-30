--!strict
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local control: RemoteEvent = ReplicatedStorage:WaitForChild("MovementTestControl") :: RemoteEvent
local player: Player = Players.LocalPlayer

control.OnClientEvent:Connect(function(token: number)
	local character: Model? = player.Character
	local root: BasePart? = if character then character:FindFirstChild("HumanoidRootPart") :: BasePart? else nil

	if root then
		local constraints: number = 0

		for _, child: Instance in root:GetChildren() do
			if child:IsA("Constraint") and child.Name == "KRF_Motion" then
				constraints += 1
			end
		end

		control:FireServer(token, root.Position, root.AssemblyLinearVelocity, constraints)
	end
end)

control:FireServer("Ready")
