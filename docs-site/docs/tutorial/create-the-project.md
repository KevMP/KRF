---
title: Create a KRF project
sidebar_label: 0. Create a KRF project
sidebar_position: 1
description: Use the KRF template generator to create a project and run it in Studio.
---

# Create a KRF project

You'll need Node.js 22.12 or later and Roblox Studio.

## Generate the project

```bash
npm create krf@latest my-game
```

Choose Full when the template generator asks for a project mode. Rojo will build the whole place from your project files. The GitHub Actions workflow is optional.

The generated project includes setup scripts for tools such as Rojo and packages from Wally. Install them with:

```bash
cd my-game
npm install
```

## Run the game

```bash
npm run dev
```

The command will open `my-game.rbxl` in Studio and start Rojo. Open the Rojo plugin and click Connect. Keep the terminal running so Rojo can sync your code changes to Studio.

If the Rojo plugin is missing, run `rojo plugin install` from the project folder and restart Studio.

Press Play. You should see `Energy 0/100` in the bottom-left corner. Hold F to increase Energy, then release F to stop.

## Use the Presentation-enabled source

The attack chapters use Presentation, Action prediction, `KRF.Animations` and `KRF.Assets`. The starter's pinned KRF `0.2.1` package predates those APIs. For this preview of the tutorial, mount the tested source revision instead.

Download the [KRF source archive for revision 83f3d95](https://github.com/KevMP/KRF/archive/83f3d9522b8ce9eeb3f9991f348fb4e038577467.zip). Extract it into `vendor/KRF` inside your game project. Check that `vendor/KRF/src/init.luau` exists; the archive's outer directory should not add another folder between `KRF` and `src`.

In `default.project.json`, replace the `ReplicatedStorage.Packages` entry with:

```json
"Packages": {
  "$className": "Folder",
  "KRF": { "$path": "vendor/KRF/src" }
}
```

If you created named places, make this change in each `places/<name>.project.json` instead, using `../vendor/KRF/src` because those project files are one directory deeper. Keep the Wally dependency declaration; the project's tools still use it to identify the KRF package alias. Rojo will mount the source copy at `ReplicatedStorage.Packages.KRF`.

Restart `npm run dev`, reconnect Rojo and check the Energy meter again. This setup also lets the existing build and test commands use the same runtime as the new chapters.

The [companion download](../../static/tutorial/companion.zip) contains the tutorial's game code and effect recipes, without a second copy of KRF. Keep it beside your project and copy the files called out by each chapter. Its `src` directory is also a complete reference snapshot of the finished game.

## Next

In [Gather Qi](./gather-qi.md), you'll replace the starter's Energy meter with Qi.
