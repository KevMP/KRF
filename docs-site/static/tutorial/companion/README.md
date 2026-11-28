# Cultivation tutorial companion

Use these files alongside the KRF docs tutorial. The `src` directory is a complete
reference snapshot of the finished game's source, and `tests` contains its focused
combat and cultivation tests. The chapters say which files to copy at each step.

For a fresh generated project, you can replace its entire `src` directory with
this one to inspect the completed game. Keep the generated project configuration,
tool scripts, package manifests and starter tests. This source expects KRF at
`ReplicatedStorage.Packages.KRF` and the shared game modules at
`ReplicatedStorage.Shared`, as in the Full starter.

The source-preview setup is required: extract the KRF source at revision
`83f3d9522b8ce9eeb3f9991f348fb4e038577467` into `vendor/KRF` and mount
`vendor/KRF/src` as the KRF ModuleScript. The setup chapter gives the Rojo mapping.
The starter's pinned KRF 0.2.1 package predates Presentation, prediction, Animations
and Assets. This companion does not contain a copy of the framework.

The game uses R15 rigs. Its cast animation ID is in `src/shared/Techniques.luau`.
The editable visual recipes in `src/client/utils/TechniqueEffects.luau` create
ordinary Roblox particle and sound Instances using built-in content paths.
`AssetPreload` fetches the chosen content without delaying startup, and the cast
recipe uses `KRF.Animations.Play` for cached animation playback. Casts predict
cosmetic hit Hints from local target views; matching server Hints skip those
visuals, while separate server-only entries show confirmed damage numbers.

Both attacks are granted on each new character. Qi starts at 0. Hold F to meditate,
Q casts Flame Palm, E casts Frost Wave, and hold R with full Qi to advance.
Gamepad bindings use the same Action routes.

Only training dummies take damage. Their 200 Health recovers three seconds after
reaching 0. Burning drains Health over time; Chilled halves the movement Property
for four seconds. Character progression resets on respawn.
