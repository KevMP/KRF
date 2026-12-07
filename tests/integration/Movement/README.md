# Native movement checks

Run `npm run test:integration:movement` from the repository root with Roblox Studio
installed. The fixture uses the shared Studio launcher and reports a structured
pass/fail marker. Run logs stay under `build/movement-native/`.

The server creates a native R15 rig with `UseJumpPower = false`, registers it
through normal `Server.Init` and ActorRuntime startup, and measures physical
walking and jumping. A Tag halves WalkSpeed and reduces JumpPower; removing it
restores the resolved settings. Destroying MovementController restores the rig's
original settings, after which native walking and JumpHeight jumping must still
work. No Humanoid consumer installer or Property observer is replaced.

The unit suite covers assignment, modifier stacks and expiry, committed event
ordering, reentrant changes, non-Humanoid Actors and Actor cleanup/rollback. This
fixture adds physics checks that field assertions alone can't prove.

The same fixture also checks raw impulse mass dependence, continuous acceleration,
bounded target velocity and absolute root-position holds on an asymmetric welded
NPC assembly. It checks center-of-mass actuation for incidental torque, opposing
velocities, mixed influences and impulses under sustained controls, position
updates, collision with an anchored wall, momentum-preserving release and Actor
cleanup. MV1 Tag/Property updates are exercised while a hold is active.

Two actual clients initialize KRF with the normal native consumer installer. Each
owns a welded Character with fixed topology and mass, placed high above the floor.
PlatformStand isolates primitive physics from motor braking and avatar asset
loading; the earlier R15 checks exercise normal locomotion.

Server-authored velocity, force, position and impulses must execute on the owner
client. The server must have no KRF player constraints. The fixture checks actual
server network ownership, deliberately transfers it away and back, verifies local
suspension and recovery of current sustained intent, and checks teardown. Server-owned NPC
operations retain server execution. The test control RemoteEvent requests
observations and test Actions; production motion travels through ordinary KRF
Networking, never through that test channel.

Dash runs through the real shared Action schema and client request/Accepted path,
with zero Presentation definitions. A warm request calibrates scheduler overhead
before the fixture adds ordered transport delay and small jitter for target
50/100/200 ms measured request RTT. Results record measured RTT, input-to-first
local physics response and velocity change against an unpredicted baseline.
The automated feel gate requires a ready predicted response within 125 ms and a
single 8-stud/second velocity change (tolerance 4–12); exact frame timing is not
promised. Inspect trajectories and correction artifacts under the target game's
rigs, collision and constraints before shipping. This fixture does not establish
server trust in client-reported positions or prove deterministic positional
reconciliation.

Run this suite separately from `test:unit`: both runners use Studio plugins, and
simultaneous runs can attach the unit runner to the native fixture's place.

## Check client-owned NPC motion

Run only the NPC ownership fixture with:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tests/integration/studio/test-native.ps1 -Suite movement-npc
```

The fixture starts the normal server and two clients, then moves an NPC through
server ownership, each client owner and back to the server. It checks impulse and
target-velocity replication to the server and observer, owner-only local actuators,
private movement domain membership, isolation from unrelated Owner domains,
dropped work on transfer and native teardown. The test RemoteEvent only requests
observations; motion uses the production KRF consumer and transport. Logs remain
under `build/movement-npc-native/`.

Run native fixtures separately from each other and from the unit runner.
