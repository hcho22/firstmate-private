---
name: feature-map
description: >-
  Load when a captain request describes part of a project's user interface by position, appearance, or an informal name, before briefing work that adds, renames, moves, or removes a user-facing feature, after adding a project that has a graphical interface, and before dispatching work that creates a project's feature map.
user-invocable: false
metadata:
  internal: true
---

# feature-map

A project's feature map names its user-facing screens, areas, and features the way a user sees them, says where each one sits, and says what it does.
It exists so a description such as "the thing in the top-left" resolves to the same named feature for the captain, firstmate, and every worker.
This skill is the single owner of the map's location, ownership, format, and lifecycle.
Workers read this file at the path their brief's `# Feature map` section names.

## Location and ownership

The map is `FEATURE_MAP.md` at the root of the project's repository, committed with the code it describes.
It lives in the project rather than in the firstmate home so the change that alters a feature updates the map in the same commit and the same review, and so every agent working in the project can read it.
It is never part of the project's `AGENTS.md` or `CLAUDE.md`: those files load into every session and only deliberate human edits extend them (`AGENTS.md` section 6), while the map is read on demand.
Firstmate reads the map from the project's local clone and never writes it.
Workers maintain it through the project's normal delivery mode and merge authority.
`bin/fm-brief.sh` detects the map and adds a `# Feature map` section to ship and scout briefs; its header owns how the project directory is found.

## Format

```markdown
# Feature map

One line naming the app and the platforms it runs on.

## <Screen or area name>
Where: how a user gets here.
What: what a user does here.

### <Feature name>
Where: where it sits on the screen, such as the top-left corner or the bottom toolbar.
What: what a user does with it, in one line.
Also called: informal names people use for it.
Code: the entry-point file or component a worker should open first.
```

- Give each screen or area one `##` heading and each feature inside it one `###` heading.
- Name each entry the way the user sees it, using the visible label when there is one.
- Note platform differences inside the `Where:` line rather than duplicating the entry.
- `Also called:` and `Code:` are optional; drop a line that has nothing to say.
- Keep it user-facing: no architecture, data models, or implementation notes.
- Keep each line short, because the map is an index into the app, not its documentation.

## Keeping it current

A change that adds, renames, moves, or removes a user-facing screen or feature updates the map in that same change, including any `Code:` pointer the change moves.
When a task calls a feature by an informal name the map does not list, the change that delivers the task adds that name to the entry's `Also called:` line.
When a description fits no entry or several, the worker settles it from the code and states the resolution in its report or done line, or asks firstmate when the code cannot settle it.
A scout changes nothing that survives, so it uses the map's names in its report and notes any gap or stale entry it found.

## Firstmate use

When the captain describes part of a project's interface by position, appearance, or an informal name, read `FEATURE_MAP.md` in the project's local clone and resolve the description to an entry before writing the brief.
Add the resolved entry name next to the captain's words in `## Captain's intent` as context needed to read them, never in place of them.
When the description fits several entries, ask the captain one concise question rather than guessing.
When it fits none, the map has a gap: say so in `## Firstmate spec`, and the worker records the missing entry or alias as part of its change.
Use the entry's name when reporting the work back to the captain.

## Creating a missing map

A project with a graphical interface and no map gets one through its own ship task, whose only deliverable is the map, under the project's normal delivery mode and merge authority.
Firstmate files and dispatches that task when it adds such a project, or the first time a task needs the map because a captain request describes the interface informally or a ship will add, rename, move, or remove a user-facing feature.
Never widen the task that exposed the gap to create the map, and never hold that task waiting for the map.
Name this file's absolute path in that task's `## Firstmate spec`, because a brief gains its `# Feature map` section only once a map exists.
The worker builds the map from the app's navigation, routes, and screens in the code, and checks names and positions against the running app where it can launch one.
A library, service, or command-line tool has no screens to map and needs no map unless the captain asks for one.
When the repository belongs to someone else, such as an upstream contribution clone, ask the captain before adding a map, because it adds a file to their project.
