--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local KRF = require(ReplicatedStorage.Packages.KRF)

local inputs: { [string]: KRF.InputDefinition } = {}
local keys = { Enum.KeyCode.F, Enum.KeyCode.Q, Enum.KeyCode.E, Enum.KeyCode.R }
local gamepad = { Enum.KeyCode.ButtonX, Enum.KeyCode.ButtonR1, Enum.KeyCode.ButtonL1, Enum.KeyCode.ButtonY }
for index, key in keys do
	inputs["AbilitySlot" .. tostring(index)] = {
		context = "Gameplay",
		type = Enum.InputActionType.Bool,
		bindings = { Keyboard = { keyCode = key }, Gamepad = { keyCode = gamepad[index] } },
	}
end
local keybinds: KRF.ControlChangeSet = {
	inputs = {
		{
			kind = "Set",
			sourceId = "Keybinds",
			definition = {
				contexts = { Gameplay = { priority = 1000, sink = false } },
				inputs = inputs,
			},
		},
	},
	contexts = { { contextId = "Gameplay", enabled = true } },
}
return keybinds
