--!strict
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local KRF = require(ReplicatedStorage.Packages.KRF)
local Techniques = require(ReplicatedStorage.Shared.Techniques)
local Flinch = require(script.Parent.Parent.Flinch)
local TechniqueTargets = require(script.Parent.TechniqueTargets)

local TechniqueEffects = {}
local templates: Folder? = nil

function TechniqueEffects.Templates(): Folder
	if templates ~= nil then
		return templates
	end
	local folder = Instance.new("Folder")
	folder.Name = "TechniqueEffects"
	for _, technique in { Techniques.FlamePalm, Techniques.FrostWave } do
		local attachment = Instance.new("Attachment")
		attachment.Name = technique.id
		attachment.Parent = folder
		local sparks = Instance.new("ParticleEmitter")
		sparks.Name = "Sparks"
		sparks.Texture = if technique.id == "FlamePalm"
			then "rbxasset://textures/particles/fire_main.dds"
			else "rbxasset://textures/particles/sparkles_main.dds"
		sparks.Enabled = false
		sparks.Rate = 0
		sparks.Lifetime = NumberRange.new(0.2, 0.45)
		sparks.Speed = NumberRange.new(6, 14)
		sparks.SpreadAngle = Vector2.new(180, 180)
		sparks.Color = ColorSequence.new(technique.color)
		sparks.Size = NumberSequence.new(0.8, 0)
		sparks.LightEmission = 0.8
		sparks.Parent = attachment
		local sound = Instance.new("Sound")
		sound.Name = "Impact"
		sound.SoundId = "rbxasset://sounds/action_jump_land.mp3"
		sound.PlaybackSpeed = if technique.id == "FlamePalm" then 0.8 else 1.4
		sound.Volume = 0.6
		sound.Parent = attachment
	end
	templates = folder
	return folder
end

local function burst(ctx: KRF.PresentationContext, part: BasePart, technique: Techniques.Technique, kind: string): ()
	local template = TechniqueEffects.Templates():FindFirstChild(technique.id) :: Attachment
	local attachment = template:Clone()
	attachment.Name = technique.id .. "." .. kind
	attachment:SetAttribute("EntrySource", ctx.entry.source)
	attachment.Parent = part
	ctx:Own(function(): ()
		attachment:Destroy()
	end)
	local sparks = attachment:FindFirstChild("Sparks") :: ParticleEmitter
	local sound = attachment:FindFirstChild("Impact") :: Sound
	sparks:Emit(30)
	sound:Play()
end

local function wave(ctx: KRF.PresentationContext, root: BasePart, technique: Techniques.Technique): ()
	local part = Instance.new("Part")
	part.Name = technique.id .. "Wave"
	part.Shape = Enum.PartType.Ball
	part.Material = Enum.Material.Neon
	part.Color = technique.color
	part.Anchored = true
	part.CanCollide = false
	part.CanTouch = false
	part.CanQuery = false
	part.CastShadow = false
	part.Transparency = 0.25
	part.Size = Vector3.new(1.5, 1.5, 1.5)
	part.CFrame = root.CFrame * CFrame.new(0, 0, -2)
	part.Parent = workspace
	ctx:Own(function(): ()
		part:Destroy()
	end)
	local tween = TweenService:Create(part, TweenInfo.new(0.35, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		CFrame = root.CFrame * CFrame.new(0, if technique.id == "FrostWave" then -1.5 else 0, -technique.range),
		Size = if technique.id == "FrostWave" then Vector3.new(16, 0.6, 5) else Vector3.new(3, 3, 5),
		Transparency = 1,
	})
	ctx:Own(function(): ()
		tween:Cancel()
	end)
	tween:Play()
end

function TechniqueEffects.Cast(technique: Techniques.Technique): (KRF.PresentationContext) -> ()
	return function(ctx: KRF.PresentationContext): ()
		local actor = ctx.actor
		local model = if actor ~= nil then actor:GetModel() else nil
		local root = if model ~= nil then model:FindFirstChild("HumanoidRootPart") else nil
		if model == nil or root == nil or not root:IsA("BasePart") then
			ctx:Finish()
			return
		end

		local accepted = ctx.entry.source ~= "ActionPrediction"
		if not accepted then
			ctx:Watch(KRF.PresentationStates.Action.LocalPrediction, function(status: KRF.LocalPredictionSnapshot)
				accepted = status.startStatus == "Accepted"
				if status.startStatus == "Rejected" then
					ctx:Finish()
				end
			end)
		end
		ctx:Watch(KRF.PresentationStates.Action.Active, function(action: KRF.ActionSnapshot?)
			if accepted and action == nil then
				ctx:Finish()
			end
		end)

		if model == Players.LocalPlayer.Character then
			local playback = KRF.Animations.Play(model, Techniques.ANIMATION, { fadeTime = 0.05, speed = 1.5 })
			if playback ~= nil then
				ctx:Own(function(): ()
					playback:Stop(0.15)
				end)
			end
		end

		local hand = model:FindFirstChild("RightHand")
		burst(ctx, if hand ~= nil and hand:IsA("BasePart") then hand else root, technique, "Cast")
		task.delay(technique.windup, function(): ()
			if ctx:IsActive() and root.Parent ~= nil then
				wave(ctx, root, technique)
				if ctx.entry.source == "ActionPrediction" then
					for _, target in TechniqueTargets.Find(model, technique) do
						ctx:PredictHint(technique.id .. ".Impact", target)
					end
				end
			end
		end)
		-- A missing reply or baseline must never leave a cast effect running forever.
		task.delay(technique.windup + technique.recovery + 0.6, function(): ()
			ctx:Finish()
		end)
	end
end

function TechniqueEffects.Impact(technique: Techniques.Technique): (KRF.PresentationContext) -> ()
	return function(ctx: KRF.PresentationContext): ()
		local actor = ctx.actor
		local model = if actor ~= nil then actor:GetModel() else nil
		local root = if model ~= nil then model:FindFirstChild("HumanoidRootPart") else nil
		if model == nil or root == nil or not root:IsA("BasePart") then
			ctx:Finish()
			return
		end
		burst(ctx, root, technique, "Impact")
		ctx:Own(Flinch.Play(model))
		if ctx.entry.source == "HintPrediction" then
			ctx:Watch(KRF.PresentationStates.Action.LocalPrediction, function(status: KRF.LocalPredictionSnapshot)
				if status.startStatus == "Rejected" then
					ctx:Finish()
				end
			end)
		end
		task.delay(0.6, function(): ()
			ctx:Finish()
		end)
	end
end

function TechniqueEffects.Damage(technique: Techniques.Technique): (KRF.PresentationContext) -> ()
	return function(ctx: KRF.PresentationContext): ()
		local actor = ctx.actor
		local model = if actor ~= nil then actor:GetModel() else nil
		local root = if model ~= nil then model:FindFirstChild("HumanoidRootPart") else nil
		local entry = ctx.entry
		if root == nil or not root:IsA("BasePart") or entry.source ~= "Hint" then
			ctx:Finish()
			return
		end
		local damage: number = entry.payload.Damage
		local number = Instance.new("BillboardGui")
		number.Name = "HitDamage"
		number.Adornee = root
		number.Size = UDim2.fromOffset(110, 45)
		number.StudsOffset = Vector3.new(0, 3, 0)
		number.AlwaysOnTop = true
		number.Parent = root
		ctx:Own(function(): ()
			number:Destroy()
		end)
		local label = Instance.new("TextLabel")
		label.Size = UDim2.fromScale(1, 1)
		label.BackgroundTransparency = 1
		label.TextColor3 = technique.color
		label.TextStrokeTransparency = 0.25
		label.Font = Enum.Font.GothamBold
		label.TextSize = 30
		label.Text = `-{damage}`
		label.Parent = number
		local tween = TweenService:Create(number, TweenInfo.new(0.7), { StudsOffset = Vector3.new(0, 5, 0) })
		ctx:Own(function(): ()
			tween:Cancel()
		end)
		tween:Play()
		task.delay(0.75, function(): ()
			ctx:Finish()
		end)
	end
end

return TechniqueEffects
