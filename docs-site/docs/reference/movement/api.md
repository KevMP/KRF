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
| `movement:Destroy() -> ()` | Stops Property synchronization, releases every motion and restores touched settings on the surviving original Humanoid; idempotent |

ActorRuntime calls Destroy during normal teardown and registration rollback. Explicit destruction is also safe after PropertyController or the Model has been destroyed. It doesn't remove the Controller's attachment entry; normal Actor teardown can call it again.

Use [PropertyController](../properties/api) and [TagController](../tags/api) to change locomotion settings. Motion operations below act alongside those settings. JumpHeight is not supported. Player physics and optional Action-linked prediction are described below.

## Physical operations

All vectors are finite world-space `Vector3` values. Author calls run on the server; current player Characters execute the committed intent on their owning client. NPCs execute on the server when their motion root has no network owner, or on its owning client when it has one. Failure returns `false, reason` for impulse/update and `nil, reason` for creation; success returns `true, nil` or a handle and `nil`.

| Signature | Contract |
| --- | --- |
| `movement:ApplyImpulse(impulse: Vector3, metadata: KRF.MotionPredictionOptions?) -> (boolean, string?)` | Applies one raw physical impulse at the assembly center of mass. No handle or persistent contribution |
| `movement:TargetVelocity(options: KRF.VelocityMotionOptions, metadata: KRF.MotionPredictionOptions?) -> (KRF.VelocityMotionHandle?, string?)` | Creates an independent bounded `LinearVelocity` |
| `movement:ApplyForce(options: KRF.ForceMotionOptions, metadata: KRF.MotionPredictionOptions?) -> (KRF.ForceMotionHandle?, string?)` | Creates an independent `VectorForce` at the assembly center of mass |
| `movement:HoldPosition(options: KRF.PositionMotionOptions, metadata: KRF.MotionPredictionOptions?) -> (KRF.PositionMotionHandle?, string?)` | Creates an independent, non-rigid `AlignPosition` targeting the motion root's origin |
| `movement:GetActiveMotions() -> { KRF.MotionSnapshot }` | Returns a frozen array of frozen value records in creation order, without actuator Instances |

Impulse uses Roblox mass units multiplied by studs/second. It is not normalized by mass: `impulse = root.AssemblyMass * desiredVelocityChange`. Velocity uses studs/second; force and force caps use Roblox force units (mass units multiplied by studs/second squared). KRF doesn't compensate for gravity automatically.

### Options and updates

| Type | Required creation fields | Optional creation fields |
| --- | --- | --- |
| `VelocityMotionOptions` | `velocity: Vector3`, `maxForce: number` | None |
| `ForceMotionOptions` | `force: Vector3` | None |
| `PositionMotionOptions` | `position: Vector3`, `maxForce: number` | `maxVelocity: number = 100`, `responsiveness: number = 10` |

`maxForce` limits total force magnitude, and `maxVelocity` limits position actuation speed in studs/second. Both must be positive and within the native float range of approximately `1.401298464324817e-45` to `3.4028234663852886e38`; overflow and underflow are rejected. Native physics stores scalar settings with float precision. `responsiveness` must be finite and within Roblox's inclusive range of 5-200. Force/velocity vectors may be zero. Missing required fields, unknown fields, wrong types, NaN and infinity are rejected before native state changes.

Each handle is a frozen facade with these methods:

| Signature | Contract |
| --- | --- |
| `handle:Update(patch) -> (boolean, string?)` | Merges supplied fields with this handle's current settings. Fields have the same names/types as creation options, all optional. An empty patch is valid. Invalid patches preserve the current contribution |
| `handle:Release() -> ()` | Removes only this contribution and its owned constraint/attachment. Repeated release is safe; no velocity reset or position restoration |

The patch types are `VelocityMotionUpdate`, `ForceMotionUpdate` and `PositionMotionUpdate`. `MotionHandle<Update>` is the common generic contract. Released handles never reactivate. Holding a handle doesn't keep its destroyed Actor physically active. Consumers release at their gameplay boundary; KRF doesn't infer release from an Action ending, interruption, input or elapsed time.

### Motion root and assembly lifetime

At the first valid physical operation, KRF selects the Model's direct `HumanoidRootPart` when a direct Humanoid exists; otherwise it requires `Model.PrimaryPart`. The root must be a `BasePart` inside the bound Model, in Workspace, with a movable assembly of positive finite mass. A Humanoid Model with no valid HumanoidRootPart doesn't fall back to PrimaryPart. Unrelated disconnected assemblies are untouched.

The first successful impulse or fully installed sustained operation binds that root and its `AssemblyRootPart` for this Controller lifetime. Validation failures, rejected impulses and failed actuator installation leave initial selection open, so game code can repair or replace the designated root and retry. Later PrimaryPart changes don't retarget a successful binding. For server execution, removal, destruction, anchoring (including a welded anchored part), or a changed assembly root permanently retires physical operations. Owner-client execution retires unsafe local handles and can rebuild current authoritative sustained intent when the same root and assembly become usable again. It never retargets a replacement assembly. Direct local handles stay released after a loss; recovery does not revive them. Active local contributions are removed when next inspected, operated on, or before the next physics simulation. The Actor and Humanoid Property binding remain valid. Register a new Actor for a replacement rig/assembly.

Each contribution owns one attachment and constraint. Position targets refer to the root origin even when it differs from the assembly center of mass; force is applied at the center to avoid incidental torque. Velocity attachments track the assembly center before simulation. Only Controllers with active contributions subscribe to simulation steps; the subscription ends on last release. Teardown and registration rollback remove all contributions.

### Composition and inspection

Multiple handles, including multiple of one kind, coexist as independent physical influences. KRF never adds target velocities, selects a winning slot, cancels another motion, or assigns Action priorities. Opposed goals can resist one another; force caps and the Roblox solver determine the outcome. Position holds respect collision and can yield to sufficient forces. An impulse is still issued under a hold even when that hold quickly counters its visible displacement.

`MotionSnapshot` contains `id`, `kind` (`"Velocity"`, `"Force"`, `"Position"`) and the applicable option fields, including resolved position defaults. Each execution path allocates increasing IDs; an ID alone does not identify an operation across an NPC ownership change. Snapshots are historical copies; updating/releasing a handle doesn't change an earlier snapshot. This server inspection surface exposes authoritative sustained intent for client-executed Actors and live contributions for server-owned NPCs, without mutable native references. The private `KRF.Movement` domain carries recoverable intent to the executing client.

### Failure reasons

| Reason | Meaning |
| --- | --- |
| `MovementControllerDestroyed` | The Controller was explicitly destroyed or torn down |
| `MotionRootMissing` | No root matching the documented selection rule |
| `MotionRootAmbiguous` | A Humanoid Model has more than one direct child named HumanoidRootPart |
| `MotionAssemblyUnusable` | Initial root/assembly is outside Workspace, anchored or has unusable mass |
| `MotionAssemblyLost` | The bound root or assembly is unavailable or replaced; owner-client recovery requires the same usable assembly |
| `MotionOptionsInvalid` | Options/patch isn't a table |
| `MotionOptionUnknown:<field>` | Options contain a field for another primitive or an unknown field |
| `MotionVectorInvalid` | Required vector is missing, malformed or non-finite |
| `MotionLimitInvalid:<field>` | Invalid `maxForce`, `maxVelocity` or `responsiveness` |
| `MotionReleased` | Update targets a released/retired handle, or native update couldn't retain a usable contribution |
| `MotionActuationFailed` | Native impulse or constraint creation failed; partial owned resources are removed |
| `MotionImpulseRequiresServerOwnership` | An assembly became client-owned before server impulse actuation; ordinary client-owned NPC calls route to that client |
| `MotionOwnershipUnavailable` | Local simulation or replicated execution readiness is unavailable |
| `MovementLocalCharacterRequired` | The client API was given an unavailable, retired or non-local Character view |
| `MotionCapacityExceeded` | The client-executed Actor already has 16 authoritative sustained contributions |
| `MotionRateExceeded` | The Actor's create/update/impulse budget is exhausted; Release remains available |
| `MotionPredictionOriginInvalid` | Metadata does not identify a valid current self-directed player Character activation; NPC prediction markers are invalid |
| `MotionPredictionAlreadyMarked` | This activation was already marked or is behind the bounded marker fence |
| `MotionIdentityExhausted` | Identity/version headroom is exhausted; retire this Actor lifetime |


Destroyed-owner checks take precedence for new operations. Handle updates check liveness before validating the patch.

### Execution boundary

The server `MovementController` is the authoring API for both players and NPCs. A player's current Character receives committed intent on that player's client. For an NPC, KRF reads the selected motion root's `GetNetworkOwner()`: `nil` selects server execution, and a current Player selects that client's execution. Success on the client path confirms validated intent commit, not transport, client receipt, actuation or displacement.

KRF assigns the selected player Character assembly with `CanSetNetworkOwnership` / `SetNetworkOwner(player)` where permitted. For NPCs, the game or Roblox controls network ownership; KRF follows that choice without changing it. Action control delegation, Actor IDs and selecting an ActorView do not establish physical ownership. WalkSpeed and JumpPower remain server Property writes for every Actor.

When an NPC's network owner changes or leaves, KRF drops current sustained operations and pending impulses and invalidates their handles. It does not transfer or replay them. Author a new operation to move the NPC under its new ownership. Ownership is refreshed on author calls and while motion is active; server-owned contributions are removed before publishing client intent.

The executing client checks the live ActorView, projected owner, replicated readiness, selected-root marker and assembly availability. The local `ReceiveAge` simulator hint is an additional readiness check; Roblox decides actual simulation. Stream-out, anchoring or temporary unavailability can suspend local actuation. Current sustained intent can resume on the same usable assembly while its ownership epoch remains current; expired impulses cannot. KRF does not add a second server actuator for client-executed motion.

`KRF.Movement` is a private state projection over ordinary framework Networking. The client that owns an NPC's physics receives this domain without gaining the NPC's other `Owner` domains, Action control or prediction permission. On ownership changes, affected clients receive replacement baselines to gain or lose the movement domain. It contains operation identities, revisions, current sustained configuration and bounded recent impulses. It does not stream CFrames. Releases remove operations from current state, so recovery needs no historical release event. Roblox replicates simulated transforms to the server and observers.

Each client-executed Actor admits at most 16 sustained operations, retains at most 32 recent impulses, and permits 120 creates/updates/impulses per second. Release remains available at the rate limit. Impulses expire after **0.35 seconds** of server time; eviction, readiness loss or prolonged recovery may prevent application. Known identities are never replayed. Publication capture faults retry current state; a successful author call still promises only intent commit.

### Local client API

`KRF.ClientMovementRuntime.ApplyImpulse(actorView, impulse)` and `.TargetVelocity(actorView, options)`, `.ApplyForce(actorView, options)`, `.HoldPosition(actorView, options)` use the same vector/configuration/handle contracts. Call these with the local player's current Character ActorView after Client.Init. Other or retired views fail with `MovementLocalCharacterRequired`; unavailable simulation fails with `MotionOwnershipUnavailable`.

Direct client operations affect local physics only. They do not authorize Actions, spend Resources, create server intent or participate in automatic adoption. Games managing advanced prediction own their reconciliation. Neither a local operation nor a client's resulting position proves a trusted gameplay outcome.

### Action-linked prediction

Automatic motion prediction and prediction metadata apply only to the local player's current Character. A client-owned NPC executes unmarked server intent without a prediction catalog.

`Client.Init({ movementPredictions = { [actionId] = { predict = function(ctx) return motionSpec end } } })` declares at most one initial operation per locally admitted Action Start. `MotionSpec` uses `kind = "Impulse"` with `impulse`, or `kind = "Velocity"`, `"Force"`, `"Position"` with the corresponding MV2 options. Returning nil skips prediction. Producers must be synchronous, non-yielding and complete within 5 ms; malformed descriptors, faults, yields and over-budget producers skip prediction without changing the request.

Every catalog Action must exist in `actionRequestSchemas` and have an `actionPredictionPolicies` entry. Movement and Presentation share one eligibility verdict per original Start. The producer receives the exact wire-admitted parameters, original ActorView, Action ID and originalStartKey; policy parameter mutations are not reused. Admission occurs after egress for both direct requests and Input routes. Missing/blocked/unknown eligibility never blocks the original server request. No Presentation definition or client Action callback is required.

Pass optional second-argument metadata on the matching **server** call:

```lua
movement:ApplyImpulse(impulse, {
    prediction = { actor = ctx.actor, actionId = ctx.actionId, sequenceId = ctx.sequenceId },
})
```

The same metadata argument follows sustained creation options. It identifies one active, self-directed server activation on the moved owner Character. Duplicate, invalid or foreign origin markers fail before committing state. A bounded marker history rejects old identities conservatively rather than reusing them. Never mark victim knockback with the attacker's activation. Further operations are independent and normally unmarked. Action completion never releases an adopted server contribution.

KRF matches the original admitted request to its Accepted sequence within the same Actor lifetime and Action ID. Acceptance alone does not confirm motion. A marked operation may arrive first: unresolved same-Action correlation waits up to **1 second**. If an impulse remains ambiguous, KRF diagnoses potentially missed motion and suppresses a possible duplicate. An ambiguous sustained operation takes over current authoritative configuration after retiring unsupported speculative actuation. Proven-unmatched fresh operations execute normally, including when no prediction catalog exists.

Unsupported speculative constraints expire after **2 seconds**. Rejection removes them immediately; Unknown retains bounded state without rejecting or resending the Action. Compact fired-operation correlation remains after actuator expiry. Bounded history eviction can conservatively miss marked impulses; it cannot safely guess whether an old unresolved operation already fired. Mismatches and expiry emit `[Movement]` diagnostics. If a native impulse attempt fails its post-call readiness check, prediction reports uncertainty and keeps a conservative association tombstone: momentum may already have changed, so matching authority must not replay it.

A confirmed sustained match adopts one existing handle and updates its configuration in place. A confirmed impulse is not replayed; differing impulse parameters are diagnosed as physical divergence. An already-applied speculative impulse cannot be undone on rejection. Earlier velocity/displacement may remain. There is no rewind, resimulation, teleportation or compensating force. Server-authoritative gameplay validation and any separately authored safe correction remain game responsibilities. Client-owned physics is not cheat-proof.

See the [Movement guide](./guide) for knockback, sustained steering and separate attacker/victim holds.
