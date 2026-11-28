--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local KRF = require(ReplicatedStorage.Packages.KRF)

local Mobility: KRF.ControllerDefinition = {
	key = "Mobility",
	dependsOn = { "PropertyController" },
	factory = function(actor: KRF.Actor): KRF.Controller
		local properties = actor:GetController("PropertyController") :: KRF.PropertyController
		local model = actor.model
		local humanoid = if model ~= nil then model:FindFirstChildOfClass("Humanoid") else nil
		local originalSpeed = if humanoid ~= nil then humanoid.WalkSpeed else 16
		local function refresh(): ()
			if humanoid ~= nil then
				humanoid.WalkSpeed = properties:GetResolvedProperty("MoveSpeed") or originalSpeed
			end
		end
		local connection = properties.OnResolvedPropertyChanged:Connect(function(_, propertyName)
			if propertyName == "MoveSpeed" then
				refresh()
			end
		end)
		refresh()
		return {
			Destroy = function(): ()
				connection:Disconnect()
				if humanoid ~= nil and humanoid.Parent ~= nil then
					humanoid.WalkSpeed = originalSpeed
				end
			end,
		}
	end,
}

return Mobility
