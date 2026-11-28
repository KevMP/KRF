--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local KRF = require(ReplicatedStorage.Packages.KRF)

local StatusEffects = {}

function StatusEffects.Aura(color: Color3): (KRF.PresentationContext) -> ()
	return function(ctx: KRF.PresentationContext): ()
		local highlight: Highlight? = nil
		ctx:Own(function(): ()
			if highlight ~= nil then
				highlight:Destroy()
			end
		end)
		ctx:Watch(KRF.PresentationStates.Actor.Model, function(model: Model?)
			if highlight ~= nil then
				highlight:Destroy()
				highlight = nil
			end
			if model ~= nil and ctx:IsActive() then
				local created = Instance.new("Highlight")
				created.FillColor = color
				created.FillTransparency = 0.65
				created.OutlineColor = color
				created.OutlineTransparency = 0.15
				created.DepthMode = Enum.HighlightDepthMode.Occluded
				created.Adornee = model
				created.Parent = model
				highlight = created
			end
		end)
	end
end

return StatusEffects
