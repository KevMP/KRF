---
title: Animate the attacks
sidebar_label: 6. Animate the attacks
sidebar_position: 7
description: Add predicted casts and cosmetic impacts, KRF animation playback, preloaded effects and confirmed damage numbers.
---

# Animate the attacks

Your attacks can already damage an enemy. Let's make an eligible cast visible as soon as the player presses and predict its cosmetic impact when it reaches a target. The server will confirm the damage before we show a damage number.

We'll use [Presentation](/reference/presentation/guide) to own the visuals, `KRF.Animations.Play` to play a cast animation and `KRF.Assets.Preload` to fetch the content early. The server's attack timer will keep deciding when damage happens.

## Install the supplied visual recipes

Copy these files from the companion into your project:

| File | What it supplies |
| --- | --- |
| `src/client/utils/TechniqueEffects.luau` | Editable Flame and Frost particle templates, cast waves, predicted impact bursts and confirmed damage labels. |
| `src/client/utils/TechniqueTargets.luau` | Projects living enemy ActorViews into the shared hit geometry for local cosmetic prediction. |
| `src/client/utils/StatusEffects.luau` | An aura that follows its Actor's Model and releases itself with the Presentation. |
| `src/client/Flinch.luau` | A brief joint reaction for a struck R15 enemy, with cleanup that respects a newer reaction. |

The effect templates are built from ordinary Roblox Instances and built-in content paths. You can run them without importing a particle model or publishing your own textures.

The cast uses the R15 slash animation ID in `Techniques.ANIMATION`, the same ID used by the QA prototype. Use an R15 avatar for this tutorial. If you replace it with your own animation, update that one constant. Check the rig and animation's asset access if the track doesn't move the character; a returned playback handle doesn't prove that the content loaded successfully.

## Play the animation through KRF

Inside `TechniqueEffects.Cast`, the supplied recipe starts animation playback like this:

```lua
local playback = KRF.Animations.Play(model, Techniques.ANIMATION, {
    fadeTime = 0.05,
    speed = 1.5,
})

if playback ~= nil then
    ctx:Own(function(): ()
        playback:Stop(0.15)
    end)
end
```

KRF caches the loaded track on its Animator. Repeated casts reuse it, and the playback handle keeps an older cast's cleanup from stopping a newer playback of the same track.

The recipe plays the animation on the local player's own character. Roblox's animation replication carries that playback to other clients. Each client creates its own particles and waves from Presentation, so those objects don't need to replicate from the server.

The recipe waits for the shared windup before showing its wave. That wait only coordinates the visual. Missing content, slow loading or a stopped animation cannot cause the server to miss its hit timer.

## Register cast Presentations

Copy the companion's `src/client/Presentations` folder into your project. Flame Palm's cast entry is:

```lua title="src/client/Presentations/FlamePalmCast.luau"
--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local KRF = require(ReplicatedStorage.Packages.KRF)
local Techniques = require(ReplicatedStorage.Shared.Techniques)
local TechniqueEffects = require(script.Parent.Parent.utils.TechniqueEffects)
local definition: KRF.PresentationDefinition = {
	id = "FlamePalmCast",
	entry = { event = KRF.PresentationEvents.Action.Started, id = "FlamePalm" },
	predict = true,
	create = TechniqueEffects.Cast(Techniques.FlamePalm),
}
return definition
```

Frost Wave uses the same recipe with its own settings. Each accepted entry creates a separate instance, and `ctx:Own` releases that instance's effects, animation playback and tweens when it retires.

The cast recipe watches its activation with `KRF.PresentationStates.Action.Active`. It finishes when that activation is gone. It also has a short maximum lifetime so a missing server reply cannot leave the cast running forever.

In client startup, add the catalog require:

```lua
local Presentations = require(script.Parent.Presentations)
```

Pass it to `KRF.Client.Init`:

```lua
presentations = Presentations,
```

## Predict the local cast

Copy the companion's `src/client/ActionPredictionPolicies` folder into your project. Flame Palm's policy reads its cost from our shared settings:

```lua title="src/client/ActionPredictionPolicies/FlamePalm.luau"
--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local KRF = require(ReplicatedStorage.Packages.KRF)
local Techniques = require(ReplicatedStorage.Shared.Techniques)
local policies: KRF.ActionPredictionPolicies = {
	FlamePalm = {
		costs = { Qi = Techniques.FlamePalm.cost },
		blockedTags = { "FlamePalmCooldown", "Attacking", "Meditating" },
	},
}
return policies
```

Add this require in client startup:

```lua
local ActionPredictionPolicies = require(script.Parent.ActionPredictionPolicies)
```

Then pass the policies to `KRF.Client.Init`:

```lua
actionPredictionPolicies = ActionPredictionPolicies,
```

The policy and `predict = true` work together. When the client sends an eligible Start, KRF begins this player's cast Presentation before the server answers. A matching accepted reply adopts that instance; the replicated Start doesn't replay its visual.

The policy is an estimate using replicated Tags and Qi. It skips an early cast while Attacking or Meditating is visible. An attack can still interrupt meditation on the server, in which case the visual begins from the confirmed Start. Server-side locks and other decisions can also reject a predicted cast. The supplied recipe watches `KRF.PresentationStates.Action.LocalPrediction` and finishes on rejection.

Prediction never spends Qi or applies damage. Other clients use the authoritative Action entry for their copy of the cast.

## Predict the cosmetic impact

The server's impact Hint now identifies the attacking Actor and the activation that caused the hit. In `TechniqueAction`, those fields come from the server's execution context:

```lua
attackerId = context.actor:GetId(),
sequenceId = context.sequenceId,
```

The supplied Hint definitions declare those fields along with `Damage`. Copy the companion's `src/client/HintPredictionPolicies` folder, require it in client startup and pass it to `Client.Init`:

```lua
local HintPredictionPolicies = require(script.Parent.HintPredictionPolicies)

-- Inside KRF.Client.Init:
hintPredictionPolicies = HintPredictionPolicies,
```

Each policy names the payload fields used to match the authoritative Hint to a predicted cast:

```lua
["FlamePalm.Impact"] = {
    actorIdField = "attackerId",
    sequenceIdField = "sequenceId",
},
```

When the predicted cast reaches its windup, the recipe checks nearby enemy ActorViews with the shared geometry. For each target it calls:

```lua
ctx:PredictHint(technique.id .. ".Impact", target)
```

The impact Presentation has `predict = true`, so that call starts its particles, sound and flinch immediately. A matching server Hint for this cast and target is consumed for that definition, instead of playing the same impact again. Other players get the ordinary server Hint.

This is a cosmetic guess. The call sends nothing to the server and changes no Health. The client and server can disagree about positions or line of sight. If the server misses, the short predicted burst simply finishes; no hit confirmation arrives to validate it. The recipe also watches the cast's local prediction status so rejection can clean up the burst.

## Show the impact and confirmed damage

The impact files you copied use the Hints sent by the server's hit code:

```lua title="src/client/Presentations/FlamePalmImpact.luau"
--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local KRF = require(ReplicatedStorage.Packages.KRF)
local Techniques = require(ReplicatedStorage.Shared.Techniques)
local TechniqueEffects = require(script.Parent.Parent.utils.TechniqueEffects)
local definition: KRF.PresentationDefinition = {
	id = "FlamePalmImpact",
	entry = { event = KRF.PresentationEvents.Hint.Received, id = "FlamePalm.Impact" },
	predict = true,
	create = TechniqueEffects.Impact(Techniques.FlamePalm),
}
return definition
```

The impact recipe emits particles, plays a sound and flinches the enemy. Its short lifetime gives the burst time to finish before cleaning up. The cast animation and the cosmetic impact can both start before their server confirmations.

The separate `FlamePalmDamage` and `FrostWaveDamage` definitions listen to the same Hints without `predict = true`. They show the actual `Damage` from the server's payload only after confirmation. A speculative spark must never be presented as confirmed damage. See the [Hint prediction guide](/reference/presentation/guide#show-the-hit-before-the-server-confirms-it) for matching limits and the cases where timing can still produce a second visual.

## Keep statuses visible

The supplied Burning, Chilled and Meditating entries use current Tag state:

```lua title="src/client/Presentations/Burning.luau"
--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local KRF = require(ReplicatedStorage.Packages.KRF)
local Techniques = require(ReplicatedStorage.Shared.Techniques)
local StatusEffects = require(script.Parent.Parent.utils.StatusEffects)
local definition: KRF.PresentationDefinition = {
	id = "Burning",
	entry = { state = KRF.PresentationStates.Tag.Active, id = "Burning" },
	create = StatusEffects.Aura(Techniques.FlamePalm.color),
}
return definition
```

A state entry can create an aura for a Tag that's already active when a client joins. KRF retires the instance when the Tag disappears. `StatusEffects` watches the Model so it can reattach the highlight if the Model changes.

The Breakthrough entry uses the Action's active state in the same way. It gives the attempt a gold aura and releases it on completion or interruption.

## Preload without delaying gameplay

Copy `src/client/AssetPreload.luau` from the companion:

```lua title="src/client/AssetPreload.luau"
--!strict
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local KRF = require(ReplicatedStorage.Packages.KRF)
local Techniques = require(ReplicatedStorage.Shared.Techniques)
local TechniqueEffects = require(script.Parent.utils.TechniqueEffects)

local AssetPreload = {}

function AssetPreload.Start(): ()
	KRF.Assets.Preload({
		{ kind = "Animation", assetId = Techniques.ANIMATION },
		TechniqueEffects.Templates(),
	})
end

return AssetPreload
```

Require it near the top of client startup:

```lua
local AssetPreload = require(script.Parent.AssetPreload)
```

Call it once before `KRF.Client.Init`:

```lua
AssetPreload.Start()
```

`Preload` starts fetching the animation, textures and sounds in our effect templates. It doesn't yield or hold up initialization. It also doesn't load an AnimationTrack; `KRF.Animations.Play` does that when the rig needs one.

Preloading is best effort. A failed fetch must leave the server's attack and the client's controls working. For a larger game, preload the relevant content when an ability is equipped or an encounter approaches, rather than loading every possible effect on join.

## Try it

Restart Play. With enough Qi, press Q while facing an enemy. You should see an orange cast wave and the cast animation, followed by its predicted cosmetic impact. Confirmed damage and the Burning aura follow the server's hit. Press E to see the wider blue wave and Chilled aura.

Face away from every enemy and cast again. The cast should still play, while impacts and damage labels stay absent. Spend your Qi, then try another cast: a rejected request must leave no stuck wave, particles or animation.

Start a local server with two clients. Both should see casts and impacts. In Studio's network emulation settings, add latency and check that an eligible local cast and its predicted impact begin before confirmation. The matching server messages should not replay those visuals, while a damage label should still wait for the server.

Next, we'll [test the completed game](./test-the-game.md).
