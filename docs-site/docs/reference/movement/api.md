---
title: Movement API
---

# Movement API

## MovementController

Retrieve the server Controller with `actor:GetController("MovementController") :: KRF.MovementController`. `Server.Init` supplies its definition, with `dependsOn = { "PropertyController" }` and automatic attachment enabled. Don't register a second definition with that key.

| Property | Humanoid field | Default |
| --- | --- | --- |
| `WalkSpeed` | `WalkSpeed` | 16 |
| `JumpPower` | `JumpPower`, with `UseJumpPower = true` | 50 |

The values come from `PropertyController:GetResolvedProperty`. Game definitions and Actor registration overrides apply through the ordinary Property lifecycle. An unassigned Property causes no write. The binding uses the Model's direct Humanoid child at construction and doesn't replace it during the Actor lifetime.

| Signature | Contract |
| --- | --- |
| `movement:Destroy() -> ()` | Idempotently stops synchronization, releases observations and references, and restores touched settings on the surviving original Humanoid |

ActorRuntime calls Destroy during normal teardown and registration rollback. Explicit destruction is also safe after PropertyController or the Model has been destroyed. It doesn't remove the Controller's attachment entry; normal Actor teardown can call it again.

There are no movement setters, events or configuration fields. Use [PropertyController](../properties/api) and [TagController](../tags/api) to change the resolved settings. This server-side binding doesn't expose motion primitives, client prediction or JumpHeight support.
