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

Use [PropertyController](../properties/api) and [TagController](../tags/api) to change locomotion settings. Motion operations below act alongside those settings. There are no movement events, client prediction or JumpHeight APIs.

## Physical operations

All vectors are finite world-space `Vector3` values. Calls run on the server. Failure returns `false, reason` for impulse/update and `nil, reason` for creation; success returns `true, nil` or a handle and `nil`.

| Signature | Contract |
| --- | --- |
| `movement:ApplyImpulse(impulse: Vector3) -> (boolean, string?)` | Applies one raw physical impulse at the assembly center of mass. No handle or persistent contribution |
| `movement:TargetVelocity(options: KRF.VelocityMotionOptions) -> (KRF.VelocityMotionHandle?, string?)` | Creates an independent bounded `LinearVelocity` |
| `movement:ApplyForce(options: KRF.ForceMotionOptions) -> (KRF.ForceMotionHandle?, string?)` | Creates an independent `VectorForce` at the assembly center of mass |
| `movement:HoldPosition(options: KRF.PositionMotionOptions) -> (KRF.PositionMotionHandle?, string?)` | Creates an independent, non-rigid `AlignPosition` targeting the motion root's origin |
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

The first successful impulse or fully installed sustained operation binds that root and its `AssemblyRootPart` for this Controller lifetime. Validation failures, rejected impulses and failed actuator installation leave initial selection open, so game code can repair or replace the designated root and retry. Later PrimaryPart changes don't retarget a successful binding. Once bound, removal, destruction, anchoring (including a welded anchored part), or a changed assembly root permanently retires physical operations. Active contributions are removed when next inspected, operated on, or before the next physics simulation. The Actor and Humanoid Property binding remain valid. Register a new Actor for a replacement rig/assembly.

Each contribution owns one attachment and constraint. Position targets refer to the root origin even when it differs from the assembly center of mass; force is applied at the center to avoid incidental torque. Velocity attachments track the assembly center before simulation. Only Controllers with active contributions subscribe to simulation steps; the subscription ends on last release. Teardown and registration rollback remove all contributions.

### Composition and inspection

Multiple handles, including multiple of one kind, coexist as independent physical influences. KRF never adds target velocities, selects a winning slot, cancels another motion, or assigns Action priorities. Opposed goals can resist one another; force caps and the Roblox solver determine the outcome. Position holds respect collision and can yield to sufficient forces. An impulse is still issued under a hold even when that hold quickly counters its visible displacement.

`MotionSnapshot` contains `id`, `kind` (`"Velocity"`, `"Force"`, `"Position"`) and the applicable option fields, including resolved position defaults. IDs are monotonically increasing within one Controller. Snapshots are historical copies; updating/releasing a handle doesn't change an earlier snapshot. This server-only inspection surface has no replication domain or mutable native references.

### Failure reasons

| Reason | Meaning |
| --- | --- |
| `MovementControllerDestroyed` | The Controller was explicitly destroyed or torn down |
| `MotionRootMissing` | No root matching the documented selection rule |
| `MotionRootAmbiguous` | A Humanoid Model has more than one direct child named HumanoidRootPart |
| `MotionAssemblyUnusable` | Initial root/assembly is outside Workspace, anchored or has unusable mass |
| `MotionAssemblyLost` | A previously bound assembly was lost or replaced; physical operations cannot resume |
| `MotionOptionsInvalid` | Options/patch isn't a table |
| `MotionOptionUnknown:<field>` | Options contain a field for another primitive or an unknown field |
| `MotionVectorInvalid` | Required vector is missing, malformed or non-finite |
| `MotionLimitInvalid:<field>` | Invalid `maxForce`, `maxVelocity` or `responsiveness` |
| `MotionReleased` | Update targets a released/retired handle, or native update couldn't retain a usable contribution |
| `MotionActuationFailed` | Native impulse or constraint creation failed; partial owned resources are removed |
| `MotionImpulseRequiresServerOwnership` | The assembly is currently client-owned; MV2 cannot deliver a server-issued impulse to its owner reliably |

Destroyed-owner checks take precedence for new operations. Handle updates check liveness before validating the patch.

### Execution boundary

This API initially issues native physics operations from the server, including sustained operations for player Characters. It doesn't change network ownership or introduce a motion remote. Roblox still simulates client-owned Characters on their owners and replicates server-created constraints. The native two-client fixture verifies velocity, force and position behavior on owner clients.

**Impulses currently require server ownership.** `ApplyImpulse` returns `false, "MotionImpulseRequiresServerOwnership"` when the assembly has a client owner, before issuing an impulse. Server-owned NPCs and explicitly server-owned Characters support server impulses. If game code chooses server ownership, it owns that decision and its consequences; KRF never transfers ownership temporarily or silently. See Roblox's [ApplyImpulse ownership contract](https://create.roblox.com/docs/reference/engine/classes/BasePart#ApplyImpulse). Client-owned impulse execution remains a limitation until the planned owner-client executor lands.

This isn't a server-authoritative movement security system; other physics scripts, Humanoid control and ownership/replication latency affect results. The planned owner-client execution/prediction work preserves these authoring methods and handles while moving player physical execution to a single owning-client executor. NPCs continue to execute on the server.

See the [Movement guide](./guide) for knockback, sustained steering and separate attacker/victim holds.
