# KRF documentation site

The site has two primary sections:

- `docs/reference/` contains system guides and API contracts.
- `docs/tutorial/` contains the cultivation game tutorial.

`sidebarsReference.ts` explicitly orders the Reference by system, with each guide
beside its API. `sidebarsTutorial.ts` orders the tutorial chapters. Add new
pages to the appropriate sidebar rather than relying on filename sorting.

The homepage in `src/pages/index.tsx` links to both sections.

## Local development

Use Node.js 20 or newer and npm. Run from `docs-site/`:

```powershell
npm ci
npm start
```

Open `http://localhost:3000/`. Most content edits update without restarting.

## Preview a production build

```powershell
npm run typecheck
npm run build
npm run serve
```

The build writes ignored `build/` output and reports broken internal links.
Check Reference's folder ordering and Tutorial's chapter navigation after
changing `docusaurus.config.ts` or either sidebar.

From the repository root, prefix commands with `npm --prefix docs-site`.

## Editing content

Use the package entrypoint and current source contracts as the API authority.
Explain ownership and lifecycle in guides; keep signatures, data shapes, events
and failure behavior in API pages. Cross-link systems where an interaction matters.
Planned capabilities belong in the charter, not in examples of shipped APIs.

## Tutorial companion files

`static/tutorial/companion/` holds the tutorial game's source and editable effect
recipes. Tutorial pages use ordinary Markdown code fences so they can also be
read directly on GitHub. When a companion module shown in a chapter changes,
update that chapter's code block from the same file before rebuilding the ZIP.

After changing companion files, regenerate both downloads from the repository
root (Node workspace dependencies and Python 3 must be installed):

```bash
npm --prefix docs-site run tutorial:pack
```

The packaging command generates `starter.zip` from the current Full template,
adds the supplied enemy world and its Actor lifecycle helper, and writes
`companion.zip` from the finished game. Keep the enemy model in
`static/tutorial/companion/world/Workspace/Enemies.rbxm`. It is a prebuilt R15
scene asset; the tutorial does not teach rig construction.

Keep KRF itself out of the companion. The setup chapter uses the released Wally
package and matching npm tools. Validate companion changes in a fresh generated
game project with those installed packages, in addition to the docs build and type check.

## Deployment

`.github/workflows/docs-deploy.yml` deploys the site when documentation changes
reach `main`. It reads the origin and mount path from GitHub Pages before the
build. GitHub hosts the KRF project site at `https://kevmp.github.io/KRF/`. A
custom domain configured on this project can serve it from `/`.

For a different host, set `KRF_DOCS_ORIGIN` to the public origin before the build.
Set `KRF_DOCS_BASE_PATH` only when the host serves the site from a subdirectory.
