// Launcher provider registry. To add a provider: create launcher/<name>.js and list it here.
// A provider module exports:
//   var id = "name"            (action prefix; unique)
//   var feature = "l.name"     (optional Features.js flag; VorsLauncher skips the provider when disabled; a provider
//                               without `feature` gates itself with ctx.enabled(flag))
//   function getItems(query, ctx) -> [{name, icon, comment, action, categories}]   (query already without trigger)
//   function execute(action, ctx)   // action = item.action as returned by getItems (without the "<id>:" prefix)
// ctx = { pluginService, exec(argv), toast(msg), changed(), enabled(flag), run(id, argv, cb(out, code), debounceMs, timeoutMs),
//         setting(key, def), getVar(name, def), copy(text), home, hasBin(name), searchApps(q), launchApp(id), windows(), focusWindow(id) }
// Async results: cache them (see lib.js fetch) and call ctx.changed() when ready.
.import "answers.js" as Answers
.import "windows.js" as Windows
.import "snippets.js" as Snippets
.import "scripts.js" as Scripts
.import "actions.js" as Actions
.import "clipboard.js" as Clipboard
.import "quitApps.js" as QuitApps
.import "ports.js" as Ports
.import "files.js" as Files
.import "apps.js" as Apps

// Order = result order (instant answers first).
var list = [Answers, Windows, Snippets, Scripts, Actions, Clipboard, QuitApps, Ports, Apps, Files]
