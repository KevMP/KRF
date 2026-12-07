# Movement

For a slow, sprint or jump-strength buff, use the built-in `WalkSpeed` and `JumpPower` Properties. MovementController applies their resolved values to the Actor's Humanoid automatically. Roblox still handles walking and jumping.

## Change settings through Properties and Tags

Use `PropertyController:SetBaseProperty` for lasting stat changes and Tag modifiers for temporary effects. Generate a slow with:

```bash
npm run createTag -- --name Slowed --duration 3 --duplicate-behavior Refresh --property WalkSpeed:multiply=0.5 --yes --json
```

Include the generated definition in the server Tag catalog and apply it with `TagController:AddTag("Slowed")`. MovementController updates the Humanoid before public Property and Tag notifications. Removing or expiring the Tag recomputes the resolved value and applies it again. Tag names have no built-in movement meaning; gate Actions separately when a status should prevent abilities.

Don't generate or register MovementController yourself. `Server.Init` supplies it, and Actor registration attaches it after PropertyController has received initial Actor overrides. Don't add another writer or observer for the same Humanoid fields. Direct Humanoid writes bypass the supported contract and aren't monitored or policed.

## Respect the binding lifetime

WalkSpeed defaults to 16 and JumpPower to 50. Game Property definitions may override them. If `autoAssign = false` leaves a Property unassigned, its Humanoid field stays untouched until assignment. JumpPower application enables `UseJumpPower`; JumpHeight isn't supported.

Actors without Humanoids remain valid. MovementController doesn't create a Humanoid or bind a replacement during the Actor's lifetime. Register each respawn as a new Actor.

On unregister or explicit Controller destruction, KRF releases its observation and restores touched settings to their pre-attachment values if the original Humanoid remains attached to the bound Model.

## Launch, steer, push or hold an Actor

Retrieve `actor:GetController("MovementController") :: KRF.MovementController` on the server. Choose the operation by physical intent:

| Need | API | Ownership |
| --- | --- | --- |
| Instant knockback/launch | `ApplyImpulse(worldImpulse)` | One raw physical impulse, no handle |
| Maintain a velocity | `TargetVelocity({ velocity = worldVelocity, maxForce = limit })` | Independent `VelocityMotionHandle` |
| Apply continuing force | `ApplyForce({ force = worldForce })` | Independent `ForceMotionHandle` |
| Drive/hold the root at a point | `HoldPosition({ position = worldPoint, maxForce = limit })` | Independent `PositionMotionHandle` |

Creation returns `handle, nil` or `nil, reason`. Explicitly type returned handles as `KRF.VelocityMotionHandle?`, `KRF.ForceMotionHandle?` or `KRF.PositionMotionHandle?`, including in documentation examples. Check for a missing handle before using it; the check narrows away `nil`. Impulse and handle `Update(patch)` return `true, nil` or `false, reason`. Handle failure at the relevant gameplay boundary. Keep examples focused on the movement behavior; don't wrap routine calls in assertions. Updates merge only that handle's supplied fields; invalid updates preserve its existing configuration. `Release()` is idempotent and doesn't reset momentum. A released handle cannot reactivate.

All vectors are finite world-space `Vector3` values. Impulse has raw mass-times-velocity units: use `root.AssemblyMass * desiredVelocityChange` when you want a mass-independent launch. Velocity is studs/second; force uses Roblox force units. Velocity/position require a positive finite total-magnitude `maxForce`. Position optionally accepts positive finite `maxVelocity` (default 100 studs/second) and `responsiveness` in 5-200 (default 10). No automatic gravity compensation or lifetime is inferred.

At the first successful operation KRF binds the direct HumanoidRootPart for a Model with a direct Humanoid, otherwise its explicitly designated PrimaryPart. Failed or rejected operations don't commit the initial binding; repair or replace the designated root and retry. Position means that root's origin, not the Model pivot or another Actor. Only its movable assembly is affected; disconnected parts aren't implicitly included. Missing/anchored/unusable roots fail while the Actor remains valid. After binding, server-executed root/assembly loss permanently retires physical motion. Owner-client execution removes unsafe local handles and can rebuild current authoritative sustained intent when the same root and assembly become usable again; direct local handles stay released. Changing PrimaryPart never retargets a successful binding. Register a replacement Actor for a replacement assembly.

Multiple handles of every kind coexist physically, including opposing velocity/position goals. Target velocities aren't summed and KRF doesn't choose priorities or cancel another influence. Stronger holds may resist knockback even though the impulse was issued. Use separate world-position holds for an attacker and victim; the game chooses both targets and their sequencing. Don't implement a second motion Controller, anchor/weld Actors together, teleport them, or overwrite assembly velocity as a substitute.

Consumers release handles at their own gameplay boundary. In an Action factory, keep each activation's handles in its private closure and release them explicitly from `onEnd` and `onInterrupt`; see [actions.md](actions.md). Finishing an Action without release intentionally leaves motion active. KRF supplies safety cleanup on Controller/Actor/assembly teardown only. Failed setup after creating one handle must release it before returning an error.

`GetActiveMotions()` returns frozen historical value snapshots, without actuator Instances. Server calls author intent for current player Characters; the owning client executes their physics. For NPCs, KRF uses the selected motion root's network owner: `nil` means server execution; a current Player means execution on that client. KRF follows NPC ownership set by the game or Roblox. On the client path, success confirms validated intent commit, not client receipt or displacement. Do not add game remotes, server-to-client Commands or a second actuator for client-executed motion.

KRF sends its private movement domain to the executing client; Roblox carries physical transforms to the server and observers. This grants no other Owner domains or Action control. When an NPC owner changes or leaves, KRF drops active motions and pending impulses and invalidates handles. Create new work for the new owner; never resend an old impulse to continue a transfer.

## Predict one Action's initial motion

Automatic prediction and prediction metadata apply only to player Characters. Client-owned NPCs execute ordinary unmarked server motion without a prediction catalog. For a responsive dash, configure `Client.Init.movementPredictions[actionId] = { predict = function(ctx) return motionSpec end }`, the shared Action request schema and `actionPredictionPolicies[actionId]`. Return one descriptor: `{ kind = "Impulse", impulse = worldImpulse }`, or Velocity/Force/Position with its MV2 options. Return nil to skip. The producer is a bounded synchronous descriptor callback, never a place for physics side effects. It receives exact wire-admitted parameters and the original ActorView/request identity. Direct and routed admitted Starts share the same path; raw input and send refusal cannot start prediction. Presentation is optional and Action code stays server-executed.

Show the server half alongside every predicted example: `movement:ApplyImpulse(impulse, { prediction = { actor = ctx.actor, actionId = ctx.actionId, sequenceId = ctx.sequenceId } })`. Sustained calls accept the same second metadata argument. Mark exactly one self-directed initial operation while the activation is active. Never use attacker metadata for a victim's movement. Additional operations remain independent; consumers explicitly Update/Release sustained handles, including after adoption.

Use `KRF.ClientMovementRuntime.ApplyImpulse(actorView, impulse)` and its TargetVelocity/ApplyForce/HoldPosition peers only for explicitly game-managed local physics on the owner's current Character. These calls cannot approve Actions or create authoritative gameplay. Direct local handles are not automatically adopted.

Account for physical readiness and traditional ownership. KRF assigns/verifies the selected player assembly server-side, suspends unsafe local work on loss, and recovers current sustained intent. It does not fall back to server player actuation. Fresh impulses are retained for 0.35 seconds (at most 32), sustained operations are capped at 16 and author creates/updates/impulses at 120/second. Release remains available. No delivery or displacement guarantee survives expiry, eviction, reassociation or unavailable simulation.

Reconciliation suppresses a proven-matched impulse and adopts a sustained handle in place. An impulse failure after native issuance can still leave momentum; preserve KRF's uncertain-attempt correlation instead of retrying it. It never undoes speculative impulse displacement or corrects a mismatched impulse by replaying it. Rejection removes speculative constraints; Unknown is not rejection and must not resend an Action. Unsupported speculative constraints expire after 2 seconds. Ambiguous marked operations wait at most 1 second: impulses may be conservatively missed to avoid double application; sustained authority takes over after speculative cleanup. Bounded correlation history can also force missed-motion diagnostics. These are operation-level limits, without rollback, teleports or continuous position correction. Validate hits, costs and critical outcomes on the server.

## Exact APIs

- [Movement guide](docs/movement/guide.md): knockback, updated velocity/force, separate attacker/victim holds, a complete two-sided predicted Dash and explicit Action cleanup examples.
- [Movement API](docs/movement/api.md): configuration types, signatures, physical units, exact root selection, composition, snapshots, lifetime and stable failure reasons.

## Related references

- [properties.md](properties.md) for base and resolved values.
- [tags.md](tags.md) for temporary modifiers.
- [actors-and-controllers.md](actors-and-controllers.md) for registration and respawn.
