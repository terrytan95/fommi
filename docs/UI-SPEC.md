# Selected UI · v0.2

[Original manifest](design/selected/selected_manifest.json) · [Runtime evidence](VALIDATION.md)

| State | Source | Implemented behavior |
| --- | --- | --- |
| M08 | [Recent Connections](design/selected/design/M08-recent-connections.png) | Sidebar, first two ordered favorites, success history, search, add, settings and local sharing summary. Empty libraries have no sample computers. |
| M09 | [Session Canvas](design/selected/design/M09-session-canvas.png) | An attended, aspect-fitted canvas with an isolated view-only Demo, collapsible computer drawer, session controls and optional docked picture pane. The viewport shrinks to keep the entire remote menu and dock accessible. |
| B01 | [Quick List](design/selected/design/B01-quick-list.png) | One status popover. Up to five deduplicated favorites and recent computers, cancellation for pending attempts, local role and explicit new-connection switch. |
| B09 | [Peek](design/selected/design/B09-peek.png) | Same panel and session. Preview, open, disconnect, picture and computer switching. Demo has no Live badge. |
| O01 | [Floating Postcard](design/selected/design/O01-floating-postcard.png) | Welcome, roles, applicable checks, local review and completion. Finder reveals the actual bundle. The settings illustration is a labeled guide. |

## Interaction rules

- A row selects its computer. The primary action and Return share a command. A pending action can be cancelled. The Demo menu can hold attempts for explicit approval. A switch requires confirmation and invalidates the previous stream first.
- Recent history stores one success date per record. Manual records have no trust or route proof. A user may store multiple candidates in one record. Never infer that two devices sharing an address are the same.
- The toolbar edits defaults. A device can inherit or override them. A session change is temporary until **Save for this computer**. Both selectors derive their options from the same advertised pairs. Before connecting, the offered limits come from the local codec profile. Live settings require the remote offer and an actual decoded frame.
- The mock desktops and nominal rates are illustrations. Numeric Demo resolutions change the actual dimensions of the in-memory image. A rate is a target or negotiated cap. Without telemetry there is no measured rate.
- Apple settings persist language and appearance separately from the device library. Switching changes the labels, menu and in-app artwork without remounting an active session. Demo changes stay in memory.
- The app uses system fonts and symbols, semantic backgrounds, mint accents and native glass on controls. Under reduced transparency, controls use solid surfaces. Under reduced motion, nonessential transitions stop. Long names truncate visually and retain accessible names and help text.
- Setup completion never enables listening. The user can start the host after screen preflight and approve each incoming request. Incoming identity and Stop control remain visible while browsing, viewing a session or opening the panel.

The reference dates, wallpaper, system chrome, permissions and computer statuses are not used as data. The normal canvas requires verified peer identity, a local grant and a decoded frame. Route claims require independent evidence.
