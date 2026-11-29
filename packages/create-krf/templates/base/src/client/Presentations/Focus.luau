--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local KRF = require(ReplicatedStorage.Packages.KRF)

local Focus: KRF.PresentationDefinition = {
	id = "Focus.Glow",
	entry = { event = KRF.PresentationEvents.Action.Started, id = "Focus" },
	predict = true,
	create = function(context: KRF.PresentationContext): ()
		local actor = context.actor
		local model = if actor ~= nil then actor:GetModel() else nil
		if model == nil then
			context:Finish()
			return
		end

		local glow = Instance.new("Highlight")
		glow.Name = "FocusGlow"
		glow:SetAttribute("EntrySource", context.entry.source)
		glow.FillColor = Color3.fromRGB(100, 200, 255)
		glow.FillTransparency = 0.7
		glow.OutlineTransparency = 1
		glow.DepthMode = Enum.HighlightDepthMode.Occluded
		glow.Adornee = model
		glow.Parent = model
		context:Own(function(): ()
			glow:Destroy()
		end)

		local accepted = context.entry.source ~= "ActionPrediction"
		if not accepted then
			context:Watch(KRF.PresentationStates.Action.LocalPrediction, function(status: KRF.LocalPredictionSnapshot)
				accepted = status.startStatus == "Accepted"
				if status.startStatus == "Rejected" then
					context:Finish()
				end
			end)
			-- An unanswered request must not leave a glow on the character.
			task.delay(3, function(): ()
				if not accepted then
					context:Finish()
				end
			end)
		end
		context:Watch(KRF.PresentationStates.Action.Active, function(action: KRF.ActionSnapshot?)
			if accepted and action == nil then
				context:Finish()
			end
		end)
	end,
}

return Focus
